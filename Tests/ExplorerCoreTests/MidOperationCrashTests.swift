import CryptoKit
import Darwin
import XCTest
@testable import ExplorerCore

private func crashMarker(_ root: URL, extra: [String: String] = [:]) throws {
    var fields = extra; fields["pid"] = String(getpid())
    try JSONSerialization.data(withJSONObject: fields).write(to: root.appendingPathComponent("ready.json"), options: .atomic)
    raise(SIGSTOP)
}

/// Do not let a broken/stalled test worker block the test runner on a full pipe.
private func writeStream(_ bytes: Data, to handle: FileHandle) throws {
    let fd = handle.fileDescriptor
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
          fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    defer { _ = fcntl(fd, F_SETFL, flags) }
    let deadline = ContinuousClock.now + .seconds(10)
    try bytes.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            guard ContinuousClock.now < deadline else { throw FileOperationError("ZIP feeder deadline exceeded") }
            let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
            if count > 0 { offset += count }
            else if count < 0 && [EAGAIN, EINTR].contains(errno) { usleep(1000) }
            else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
    }
}

private final class CopyPause {
    let root: URL
    let size: Int64
    init(root: URL, size: Int64) { self.root = root; self.size = size }
}

/// Test-only native copying, without APFS cloning: stop inside copyfile's DATA progress callback.
private func copyUntilPartial(_ source: URL, _ destination: URL, root: URL) throws {
    let context = CopyPause(root: root, size: (try FileManager.default.attributesOfItem(atPath: source.path)[.size] as! NSNumber).int64Value)
    let state = copyfile_state_alloc()!
    defer { copyfile_state_free(state) }
    let callback: copyfile_callback_t = { what, stage, state, _, destination, opaque in
        guard what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS,
              let opaque, let destination else { return COPYFILE_CONTINUE }
        let context = Unmanaged<CopyPause>.fromOpaque(opaque).takeUnretainedValue()
        var copied: off_t = 0
        guard copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0,
              copied > 0, copied < context.size else { return COPYFILE_CONTINUE }
        do {
            try crashMarker(context.root, extra: ["partialPath": String(cString: destination), "copied": String(copied)])
            return COPYFILE_CONTINUE
        } catch { return COPYFILE_QUIT }
    }
    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque())
    var block: size_t = 65_536
    copyfile_state_set(state, UInt32(COPYFILE_STATE_BSIZE), &block)
    let result = withExtendedLifetime(context) {
        copyfile(source.path, destination.path, state, copyfile_flags_t(COPYFILE_ALL | COPYFILE_EXCL))
    }
    if result != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    throw FileOperationError("The partial-copy checkpoint was never reached")
}

private final class PhasePause: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let root: URL
    let phase: String
    let occurrence: Int
    init(root: URL, phase: String, occurrence: Int) {
        self.root = root; self.phase = phase; self.occurrence = occurrence
    }
    func visit(_ phase: String) throws {
        guard phase == self.phase else { return }
        lock.lock(); count += 1; let current = count; lock.unlock()
        if current == occurrence { try crashMarker(root, extra: ["phase": phase, "occurrence": String(current)]) }
    }
}

private final class StreamingZIP: @unchecked Sendable {
    let pipe = Pipe()
    let root: URL
    let freezeWorker: Bool
    init(root: URL, freezeWorker: Bool) { self.root = root; self.freezeWorker = freezeWorker }
    func configure(_ process: Process) throws {
        var args = process.arguments!
        let index = args.firstIndex(of: "-f")!
        args[index + 1] = "-" // Real bsdtar, with a deliberately incomplete ZIP stream.
        process.arguments = args
        process.standardInput = freezeWorker ? pipe.fileHandleForReading : FileHandle.standardInput
    }
    func started(_ process: Process, directory: URL) throws {
        try Data(String(process.processIdentifier).utf8).write(to: root.appendingPathComponent("worker.pid"), options: .atomic)
        if freezeWorker {
            try pipe.fileHandleForReading.close()
            let archive = try FileHandle(forReadingFrom: root.appendingPathComponent("Source/archive.zip"))
            defer { try? archive.close() }
            let prefix = try archive.read(upToCount: 512 * 1024)!
            try writeStream(prefix, to: pipe.fileHandleForWriting)
        } // Otherwise the independent test parent owns and feeds stdin, surviving app death.
        // The remaining input stays withheld. Observe actual output, rather than guessing timing.
        let fm = FileManager.default
        for _ in 0..<5000 {
            let files = fm.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects.compactMap { $0 as? URL } ?? []
            if let partial = files.first(where: {
                guard let attributes = try? fm.attributesOfItem(atPath: $0.path),
                      attributes[.type] as? FileAttributeType == .typeRegular,
                      let size = attributes[.size] as? NSNumber else { return false }
                return size.int64Value > 0 && size.int64Value < 4 * 1_048_576
            }) {
                if freezeWorker {
                    guard kill(process.processIdentifier, SIGSTOP) == 0 else { throw FileOperationError("Could not stop owned tar worker") }
                    var stopped = false
                    for _ in 0..<5000 {
                        var status: Int32 = 0
                        let result = waitpid(process.processIdentifier, &status, WUNTRACED | WNOHANG)
                        if result == process.processIdentifier { stopped = status & 0xff == 0x7f; break }
                        if result < 0 { break }
                        usleep(1000)
                    }
                    guard stopped else { throw FileOperationError("Worker did not stop within the deadline") }
                }
                let size = (try fm.attributesOfItem(atPath: partial.path)[.size] as! NSNumber).int64Value
                try crashMarker(root, extra: ["partialPath": partial.path, "copied": String(size), "tarPID": String(process.processIdentifier)])
                return
            }
            if !process.isRunning { break }
            usleep(1000)
        }
        throw FileOperationError("ZIP produced no partial output within the deadline")
    }
}

@MainActor
final class MidOperationCrashTests: XCTestCase {
    private let fm = FileManager.default
    private let payloadSize = 4 * 1_048_576

    func testCrashChild() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["MACEXPLORER_MID_CRASH_ROOT"] else { throw XCTSkip("Subprocess entry only") }
        let root = URL(fileURLWithPath: path)
        guard root.lastPathComponent.hasPrefix("explorer-mid-crash-"),
              fm.fileExists(atPath: root.appendingPathComponent("fixture-token").path) else {
            XCTFail("Unsafe fixture"); return
        }
        if env["MACEXPLORER_MID_CRASH_MODE"] == "recover" {
            do {
                let exported = try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
                try Data(exported.path.utf8).write(to: root.appendingPathComponent("export-path"))
            } catch {
                try Data(error.localizedDescription.utf8).write(to: root.appendingPathComponent("recovery-error"))
            }
            return
        }
        let kind = env["MACEXPLORER_MID_CRASH_KIND"]!
        let pause = PhasePause(root: root, phase: kind == "batch" ? "destination-trashed" : "protected", occurrence: kind == "batch" ? 2 : 3)
        let stream = StreamingZIP(root: root, freezeWorker: kind == "zip")
        let hooks = kind.hasPrefix("zip") ? ZIPProcessHooks(configure: { try stream.configure($0) }, started: { try stream.started($0, directory: $1) }) : nil
        let engine = FileOperationEngine(trashItem: { source in
            let target = root.appendingPathComponent("Trash/\(UUID())")
            try FileManager().moveItem(at: source, to: target); return target
        }, volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in },
           recoveryDirectory: root.appendingPathComponent("Journal"), recoveryCheckpoint: { phase in
            if kind == "batch" || kind == "undo" { try pause.visit(phase) }
        }, copyItem: { source, destination in
            let safety = destination.path.contains("/Journal/")
            if (kind == "safety" && safety) || (kind == "transfer" && destination.lastPathComponent.hasPrefix(".explorer-staging-")) {
                try copyUntilPartial(source, destination, root: root)
            } else { try FileManager().copyItem(at: source, to: destination) }
        }, zipProcessHooks: hooks)
        let source = root.appendingPathComponent("Source/item.bin"), target = root.appendingPathComponent("Destination")
        let operation: FileOperation
        switch kind {
        case "zip", "zip-parent-only": operation = .extract(root.appendingPathComponent("Source/archive.zip"), to: target.appendingPathComponent("Extracted"))
        case "batch": operation = .move([source, root.appendingPathComponent("Source/second.bin")], to: target)
        default: operation = .copy([source], to: target)
        }
        let report = await engine.perform(operation, resolve: { _ in ConflictResolution(.replace) })
        if kind == "undo", report.error == nil { _ = await engine.undo() }
        XCTFail("Checkpoint not reached: \(kind), \(report.error ?? "no error")")
    }

    private func finishCommand(_ process: Process) throws {
        for _ in 0..<10_000 {
            if !process.isRunning { process.waitUntilExit(); return }
            usleep(1000)
        }
        kill(process.processIdentifier, SIGKILL)
        throw FileOperationError("Fixture command deadline exceeded")
    }

    private func fixture(_ kind: String) throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-mid-crash-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        for name in ["Source", "Destination", "Trash", "Exports"] { try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false) }
        try Data("owned fixture".utf8).write(to: root.appendingPathComponent("fixture-token"))
        var bytes = Data(count: payloadSize)
        bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try bytes.write(to: root.appendingPathComponent("Source/item.bin"))
        try Data("old destination".utf8).write(to: root.appendingPathComponent("Destination/item.bin"))
        if kind == "batch" {
            try Data("second original".utf8).write(to: root.appendingPathComponent("Source/second.bin"))
            try Data("second old".utf8).write(to: root.appendingPathComponent("Destination/second.bin"))
        }
        if kind.hasPrefix("zip") {
            try fm.createDirectory(at: root.appendingPathComponent("Destination/Extracted"), withIntermediateDirectories: false)
            try Data("old extracted".utf8).write(to: root.appendingPathComponent("Destination/Extracted/old.txt"))
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-c", "--format", "zip", "--no-mac-metadata", "-f", root.appendingPathComponent("Source/archive.zip").path, "-C", root.appendingPathComponent("Source").path, "item.bin"]
            try process.run(); try finishCommand(process); XCTAssertEqual(process.terminationStatus, 0)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func child(_ root: URL, kind: String, recover: Bool = false, input: FileHandle? = nil) throws -> Process {
        let locator = Process(), pipe = Pipe()
        locator.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); locator.arguments = ["--find", "xctest"]; locator.standardOutput = pipe
        try locator.run(); try finishCommand(locator)
        let runner = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let process = Process(); process.executableURL = URL(fileURLWithPath: runner)
        process.arguments = ["-XCTest", "ExplorerCoreTests.MidOperationCrashTests/testCrashChild", Bundle(for: Self.self).bundleURL.path]
        var env = ProcessInfo.processInfo.environment
        env["MACEXPLORER_MID_CRASH_ROOT"] = root.path; env["MACEXPLORER_MID_CRASH_KIND"] = kind
        env["MACEXPLORER_MID_CRASH_MODE"] = recover ? "recover" : "operate"
        process.environment = env
        process.standardInput = input ?? FileHandle.nullDevice
        let log = root.appendingPathComponent(recover ? "restart.log" : "child.log")
        fm.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log); process.standardOutput = handle; process.standardError = handle
        try process.run(); try handle.close()
        return process
    }
    private func wait(_ process: Process, until condition: () -> Bool) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            if !process.isRunning { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        throw FileOperationError("Subprocess deadline exceeded")
    }
    private func hash(_ url: URL) throws -> String { SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() }
    private func files(_ root: URL) -> [URL] { fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects.compactMap { $0 as? URL } ?? [] }
    private func stamps(_ root: URL) throws -> [String: String] {
        var values: [String: String] = [:]
        for item in files(root) where (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            values[item.path] = try hash(item)
        }
        return values
    }

    func testSIGKILLDuringPartialWritesBatchAndLaterUndoThenIndependentRecovery() async throws {
        for kind in ["safety", "transfer", "zip", "zip-parent-only", "batch", "undo"] {
            let root = try fixture(kind), source = root.appendingPathComponent("Source/item.bin"), destination = root.appendingPathComponent("Destination/item.bin")
            let sourceHash = try hash(source), oldHash = try hash(destination)
            let archiveHash = kind.hasPrefix("zip") ? try hash(root.appendingPathComponent("Source/archive.zip")) : ""
            let input = kind == "zip-parent-only" ? Pipe() : nil
            if let input { _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) }
            let process = try child(root, kind: kind, input: input?.fileHandleForReading)
            var tarPID: Int32?
            var workerExited = false
            defer {
                try? input?.fileHandleForWriting.close()
                try? input?.fileHandleForReading.close()
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                if let tarPID { kill(tarPID, SIGKILL) }
                else if let value = try? String(contentsOf: root.appendingPathComponent("worker.pid"), encoding: .utf8),
                        let pid = Int32(value), !workerExited { kill(pid, SIGKILL) }
            }
            do {
                if let input {
                    try input.fileHandleForReading.close()
                    try await wait(process, until: {
                        guard let value = try? String(contentsOf: root.appendingPathComponent("worker.pid"), encoding: .utf8),
                              let pid = Int32(value) else { return false }
                        return pid > 1
                    })
                    let zip = try Data(contentsOf: root.appendingPathComponent("Source/archive.zip"))
                    try writeStream(Data(zip.prefix(512 * 1024)), to: input.fileHandleForWriting)
                }
                try await wait(process, until: {
                    guard let data = try? Data(contentsOf: root.appendingPathComponent("ready.json")),
                          let marker = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return false }
                    return marker["pid"] == String(process.processIdentifier)
                })
            } catch {
                XCTFail("\(kind): \(try String(contentsOf: root.appendingPathComponent("child.log"), encoding: .utf8))")
                throw error
            }
            let marker = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("ready.json"))) as? [String: String])
            if kind.hasPrefix("zip") { tarPID = try XCTUnwrap(marker["tarPID"].flatMap(Int32.init)) }
            XCTAssertEqual(kill(process.processIdentifier, SIGKILL), 0)
            try await wait(process, until: { !process.isRunning }); process.waitUntilExit()
            XCTAssertEqual(process.terminationReason, .uncaughtSignal); XCTAssertEqual(process.terminationStatus, SIGKILL)
            if kind == "zip-parent-only", let pid = tarPID {
                // Only the app process dies. An independent feeder finishes the valid ZIP,
                // letting the real worker complete without ever publishing its private output.
                let zip = try Data(contentsOf: root.appendingPathComponent("Source/archive.zip"))
                try writeStream(Data(zip.dropFirst(512 * 1024)), to: input!.fileHandleForWriting)
                try input!.fileHandleForWriting.close()
                var exited = false
                for _ in 0..<500 {
                    if kill(pid, 0) != 0 && errno == ESRCH { exited = true; break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard exited else { throw FileOperationError("Owned tar worker did not exit after parent SIGKILL") }
                tarPID = nil; workerExited = true
                let unpacked = files(root.appendingPathComponent("Destination")).filter { $0.lastPathComponent == "item.bin" && $0.path.contains(".explorer-archive-") }
                XCTAssertEqual(unpacked.count, 1)
                XCTAssertEqual(try hash(try XCTUnwrap(unpacked.first)), sourceHash)
                print("ZIP parent-only SIGKILL: tar completed valid archive without a signal; output remained unpublished")
            }
            let entries = try RecoveryJournal.entries(in: root.appendingPathComponent("Journal"))
            let entry = try XCTUnwrap(entries.first); XCTAssertEqual(entries.count, 1)
            let record = root.appendingPathComponent("Journal/" + entry.id.uuidString)
            switch kind {
            case "safety":
                XCTAssertEqual(entry.phase, "prepared"); XCTAssertTrue(entry.savedItems.isEmpty)
            case "transfer":
                XCTAssertEqual(entry.phase, "protected")
                XCTAssertEqual(try hash(record.appendingPathComponent("source-0")), sourceHash)
                XCTAssertEqual(try hash(record.appendingPathComponent("previous-destination")), oldHash)
            case "zip", "zip-parent-only":
                XCTAssertEqual(entry.phase, "protected")
                XCTAssertEqual(try hash(record.appendingPathComponent("source-0")), archiveHash)
                XCTAssertEqual(try String(contentsOf: record.appendingPathComponent("previous-destination/old.txt"), encoding: .utf8), "old extracted")
            case "batch":
                XCTAssertEqual(marker["occurrence"], "2"); XCTAssertEqual(entry.phase, "destination-trashed")
                XCTAssertEqual(try Data(contentsOf: record.appendingPathComponent("source-0")), Data("second original".utf8))
                XCTAssertEqual(try Data(contentsOf: record.appendingPathComponent("previous-destination")), Data("second old".utf8))
            case "undo":
                XCTAssertEqual(marker["occurrence"], "3"); XCTAssertEqual(entry.phase, "protected")
                XCTAssertEqual(entry.savedItems, ["source-0"])
                XCTAssertEqual(try hash(record.appendingPathComponent("source-0")), oldHash)
            default: XCTFail("Unknown scenario")
            }
            let journalBefore = try stamps(root.appendingPathComponent("Journal")), trashBefore = try stamps(root.appendingPathComponent("Trash"))
            var privateOutput: [String: String] = [:]
            for folder in try fm.contentsOfDirectory(at: root.appendingPathComponent("Destination"), includingPropertiesForKeys: nil) where folder.lastPathComponent.hasPrefix(".explorer-") {
                if (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { privateOutput.merge(try stamps(folder)) { _, new in new } }
                else { privateOutput[folder.path] = try hash(folder) }
            }
            if kind == "zip-parent-only" {
                let bytes = try XCTUnwrap(marker["copied"].flatMap(Int.init))
                XCTAssertGreaterThan(bytes, 0); XCTAssertLessThan(bytes, payloadSize)
                print("SIGKILL zip-parent-only: observed partial output \(bytes)/\(payloadSize) bytes before parent death")
            } else if let path = marker["partialPath"] {
                let partial = URL(fileURLWithPath: path)
                let bytes = (try fm.attributesOfItem(atPath: path)[.size] as! NSNumber).intValue
                XCTAssertGreaterThan(bytes, 0); XCTAssertLessThan(bytes, payloadSize)
                XCTAssertNotEqual(try hash(partial), sourceHash)
                print("SIGKILL \(kind): actual partial output \(bytes)/\(payloadSize) bytes; sha256=\(try hash(partial))")
            }
            switch kind {
            case "safety":
                XCTAssertTrue(entry.savedItems.isEmpty)
                XCTAssertEqual(try hash(source), sourceHash); XCTAssertEqual(try hash(destination), oldHash)
            case "batch":
                XCTAssertFalse(fm.fileExists(atPath: source.path)); XCTAssertEqual(try hash(destination), sourceHash)
                XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Source/second.bin"), encoding: .utf8), "second original")
                XCTAssertTrue(trashBefore.values.contains(oldHash))
            case "undo":
                XCTAssertFalse(fm.fileExists(atPath: destination.path)); XCTAssertEqual(try hash(source), sourceHash)
                XCTAssertTrue(trashBefore.values.contains(sourceHash)); XCTAssertTrue(trashBefore.values.contains(oldHash))
            default:
                XCTAssertEqual(try hash(source), sourceHash); XCTAssertEqual(try hash(destination), oldHash)
                if kind.hasPrefix("zip") {
                    XCTAssertEqual(try hash(root.appendingPathComponent("Source/archive.zip")), archiveHash)
                    XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Destination/Extracted/old.txt"), encoding: .utf8), "old extracted")
                }
            }
            // Outside edits occur only after the application has died.
            let external = root.appendingPathComponent("Source/external-edit.txt")
            try Data("external update".utf8).write(to: external)
            if kind != "safety" { try Data("external destination".utf8).write(to: destination) }
            let originalsBefore = try stamps(root.appendingPathComponent("Source"))
            let destinationsBefore = try stamps(root.appendingPathComponent("Destination"))
            let restart = try child(root, kind: kind, recover: true)
            defer { if restart.isRunning { kill(restart.processIdentifier, SIGKILL) } }
            try await wait(restart, until: { !restart.isRunning }); restart.waitUntilExit(); XCTAssertEqual(restart.terminationStatus, 0)
            if kind == "safety" {
                XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("export-path").path))
                let message = try String(contentsOf: root.appendingPathComponent("recovery-error"), encoding: .utf8)
                XCTAssertTrue(message.contains("No completed safety copies"))
                XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Exports").path).isEmpty)
            } else {
                let exported = URL(fileURLWithPath: try String(contentsOf: root.appendingPathComponent("export-path"), encoding: .utf8))
                let recovered = try stamps(exported)
                XCTAssertEqual(recovered.count, journalBefore.count)
                for (path, digest) in journalBefore {
                    // Foundation's enumerator may spell /var as /private/var. Compare
                    // the logical path inside Journal, not two absolute URL strings.
                    let components = URL(fileURLWithPath: path).pathComponents
                    let container = try XCTUnwrap(components.lastIndex(of: "Journal"))
                    let relative = components.dropFirst(container + 1).joined(separator: "/")
                    XCTAssertEqual(try hash(exported.appendingPathComponent(relative)), digest, "\(kind): missing or changed retained payload")
                }
                XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "external destination")
            }
            XCTAssertEqual(try stamps(root.appendingPathComponent("Journal")), journalBefore)
            XCTAssertEqual(try stamps(root.appendingPathComponent("Trash")), trashBefore)
            XCTAssertEqual(try stamps(root.appendingPathComponent("Source")), originalsBefore)
            XCTAssertEqual(try stamps(root.appendingPathComponent("Destination")), destinationsBefore)
            for (path, digest) in privateOutput { XCTAssertEqual(try hash(URL(fileURLWithPath: path)), digest) }
            print("EVIDENCE \(kind): originalSHA256=\(sourceHash), previousDestinationSHA256=\(oldHash), journal=\(journalBefore), trash=\(trashBefore)")
            print("SIGKILL \(kind): independent restart verified; original, Trash, journal, private partial output and outside edits retained")
        }
    }
}
