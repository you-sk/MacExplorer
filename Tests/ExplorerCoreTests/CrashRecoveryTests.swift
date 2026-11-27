import XCTest
import Darwin
@testable import ExplorerCore

@MainActor
final class CrashRecoveryTests: XCTestCase {
    private let fm = FileManager.default

    // Runs in an independent xctest process. The parent sends SIGKILL at a durable checkpoint.
    func testCrashChild() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MACEXPLORER_CRASH_ROOT"] else { throw XCTSkip("Subprocess entry only") }
        let root = URL(fileURLWithPath: path)
        guard root.lastPathComponent.hasPrefix("explorer-crash-") else { XCTFail("Unsafe fixture path"); return }
        if environment["MACEXPLORER_CRASH_MODE"] == "recover" {
            let exported = try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
            try Data(exported.path.utf8).write(to: root.appendingPathComponent("export-path"))
            return
        }
        let phase = environment["MACEXPLORER_CRASH_PHASE"]!
        let kind = environment["MACEXPLORER_CRASH_KIND"]!
        let engine = FileOperationEngine(trashItem: { source in
            let target = root.appendingPathComponent("Trash/\(UUID())")
            try FileManager().moveItem(at: source, to: target)
            let gap = source.path.contains("/Destination/") ? "trash-destination-return-gap" : "trash-source-return-gap"
            if phase == gap {
                try Data(String(getpid()).utf8).write(to: root.appendingPathComponent("ready"))
                raise(SIGSTOP)
            }
            return target
        }, volumeID: { url in kind == "crossMove" && url.path.contains("/Source/") ? 1 : 2 },
           afterTransferCommit: { _ in }, recoveryDirectory: root.appendingPathComponent("Journal"),
           recoveryCheckpoint: { checkpoint in
            if checkpoint == phase {
                try Data(String(getpid()).utf8).write(to: root.appendingPathComponent("ready"))
                raise(SIGSTOP)
            }
        })
        let source = root.appendingPathComponent("Source/item.txt")
        let target = root.appendingPathComponent("Destination")
        let operation: FileOperation
        switch kind {
        case "copy", "undo": operation = .copy([source], to: target)
        case "compress": operation = .compress([source], to: target.appendingPathComponent("item.txt"))
        case "trash": operation = .trash([source])
        case "rename": operation = .rename(source, to: "ITEM.txt")
        default: operation = .move([source], to: target)
        }
        let report = await engine.perform(operation, resolve: { _ in ConflictResolution(.replace) })
        if kind == "undo" { _ = await engine.undo() }
        XCTFail("Checkpoint was not reached: \(phase), \(report.error ?? "no error")")
    }

    private func fixture() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-crash-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in ["Source", "Destination", "Trash", "Exports"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: false)
        }
        try Data("source original".utf8).write(to: root.appendingPathComponent("Source/item.txt"))
        try Data("destination original".utf8).write(to: root.appendingPathComponent("Destination/item.txt"))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func child(root: URL, kind: String, phase: String, recover: Bool = false) throws -> Process {
        let process = Process()
        // Resolve the runner from the active toolchain, without invoking a shell.
        let locator = Process(), pipe = Pipe()
        locator.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        locator.arguments = ["--find", "xctest"]; locator.standardOutput = pipe
        try locator.run(); locator.waitUntilExit()
        let runner = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.executableURL = URL(fileURLWithPath: runner)
        process.arguments = ["-XCTest", "ExplorerCoreTests.CrashRecoveryTests/testCrashChild", Bundle(for: Self.self).bundleURL.path]
        var environment = ProcessInfo.processInfo.environment
        environment["MACEXPLORER_CRASH_ROOT"] = root.path
        environment["MACEXPLORER_CRASH_KIND"] = kind
        environment["MACEXPLORER_CRASH_PHASE"] = phase
        environment["MACEXPLORER_CRASH_MODE"] = recover ? "recover" : "operate"
        process.environment = environment
        let log = root.appendingPathComponent(recover ? "restart.log" : "child.log")
        fm.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        process.standardOutput = output; process.standardError = output
        try process.run()
        try output.close()
        return process
    }

    private func waitFor(_ condition: () -> Bool, process: Process) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            if !process.isRunning { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        throw FileOperationError("Child process did not reach its checkpoint")
    }

    func testSIGKILLThenIndependentRestartPreservesBothVersionsAndExternalEdits() async throws {
        let cases: [(String, String)] = [
            ("copy", "protected"), ("copy", "staged"), ("copy", "destination-trashed"), ("copy", "committed"),
            ("move", "destination-trashed"), ("move", "committed"),
            ("crossMove", "committed"), ("crossMove", "source-trashed"),
            ("trash", "source-trashed"), ("rename", "rename-staged"), ("undo", "undo-committed"),
            ("copy", "trash-destination-return-gap"), ("trash", "trash-source-return-gap"),
            ("compress", "destination-trashed"), ("compress", "committed")
        ]
        for (kind, phase) in cases {
            let root = try fixture()
            let process = try child(root: root, kind: kind, phase: phase)
            defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
            do { try await waitFor({ fm.fileExists(atPath: root.appendingPathComponent("ready").path) }, process: process) }
            catch {
                XCTFail("\(kind)/\(phase): \(try String(contentsOf: root.appendingPathComponent("child.log"), encoding: .utf8))")
                throw error
            }
            XCTAssertEqual(kill(process.processIdentifier, SIGKILL), 0)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationReason, .uncaughtSignal)
            XCTAssertEqual(process.terminationStatus, SIGKILL)
            // Other applications may recreate or update either path before restart.
            for path in ["Source/item.txt", "Destination/item.txt"] {
                try Data("external edit".utf8).write(to: root.appendingPathComponent(path))
            }
            let restart = try child(root: root, kind: kind, phase: phase, recover: true)
            try await waitFor({ !restart.isRunning }, process: restart)
            restart.waitUntilExit()
            XCTAssertEqual(restart.terminationStatus, 0, "\(kind)/\(phase)")
            let exportedPath = try String(contentsOf: root.appendingPathComponent("export-path"), encoding: .utf8)
            let exported = URL(fileURLWithPath: exportedPath)
            let files = fm.enumerator(at: exported, includingPropertiesForKeys: nil)!.allObjects.compactMap { $0 as? URL }
            let texts = files.filter { $0.lastPathComponent != "operation.json" }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            XCTAssertTrue(texts.contains("source original"), "\(kind)/\(phase): \(texts)")
            if ["copy", "move", "crossMove", "compress"].contains(kind) {
                XCTAssertTrue(texts.contains("destination original"), "\(kind)/\(phase)")
            }
            for path in ["Source/item.txt", "Destination/item.txt"] {
                XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8), "external edit")
            }
            XCTAssertFalse(try RecoveryJournal.entries(in: root.appendingPathComponent("Journal")).isEmpty)
        }
    }

    func testSuccessfulOperationCleansJournalAndStorageFailureLeavesOriginals() async throws {
        let root = try fixture(), journal = root.appendingPathComponent("Journal")
        let trash: FileOperationEngine.TrashItem = { source in
            let target = root.appendingPathComponent("Trash/\(UUID())")
            try FileManager().moveItem(at: source, to: target); return target
        }
        let source = root.appendingPathComponent("Source/item.txt"), target = root.appendingPathComponent("Destination")
        let engine = FileOperationEngine(trashItem: trash, recoveryDirectory: journal)
        let report = await engine.perform(.copy([source], to: target), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNil(report.error)
        XCTAssertTrue(try RecoveryJournal.entries(in: journal).isEmpty)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: journal.path).isEmpty)
        let undo = await engine.undo(); XCTAssertNil(undo.error)
        try fm.removeItem(at: journal)
        try Data("blocks journal creation".utf8).write(to: journal)
        let failure = await engine.perform(.move([source], to: target), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(failure.error)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "source original")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("item.txt"), encoding: .utf8), "destination original")
    }
    func testDirectorySafetyCopyPreservesNestedContentAndSymbolicLinks() async throws {
        let root = try fixture(), folder = root.appendingPathComponent("Source/Folder")
        try fm.createDirectory(at: folder.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        let longName = String(repeating: "a", count: 250)
        try Data("nested payload".utf8).write(to: folder.appendingPathComponent("Nested/" + longName))
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: "Nested/" + longName)
        let journal = root.appendingPathComponent("Journal")
        let engine = FileOperationEngine(recoveryDirectory: journal)
        let result = await engine.perform(.copy([folder], to: root.appendingPathComponent("Destination")))
        XCTAssertNil(result.error)
        let copy = root.appendingPathComponent("Destination/Folder")
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("Nested/" + longName)), Data("nested payload".utf8))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("link").path), "Nested/" + longName)
        XCTAssertTrue(try RecoveryJournal.entries(in: journal).isEmpty)
    }

    func testExportRejectsStorageRecursionAndMalformedRecordsWithoutRemovingData() throws {
        let root = try fixture(), journal = root.appendingPathComponent("Journal")
        let transaction = try RecoveryTransaction(root: journal, operation: "Copy",
            sources: [root.appendingPathComponent("Source/item.txt")], destination: nil, checkpoint: { _ in })
        _ = try transaction.preserve(root.appendingPathComponent("Source/item.txt"), name: "source-0")
        XCTAssertThrowsError(try RecoveryJournal.export(from: journal, to: journal))
        let manifest = transaction.directory.appendingPathComponent("operation.json")
        try Data("invalid json".utf8).write(to: manifest)
        XCTAssertThrowsError(try RecoveryJournal.entries(in: journal))
        XCTAssertEqual(try String(contentsOf: transaction.directory.appendingPathComponent("source-0"), encoding: .utf8), "source original")
        XCTAssertEqual(try String(contentsOf: manifest, encoding: .utf8), "invalid json")
    }

}
