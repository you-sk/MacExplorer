import CryptoKit
import XCTest
@testable import ExplorerCore

private final class OwnedTestVolume: @unchecked Sendable {
    let root: URL
    let mount: URL
    let image: URL
    private let token: String
    private let fm = FileManager()
    private let lock = NSLock()
    private var failures: [String] = []
    init(path: String) throws {
        root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        mount = root.appendingPathComponent("mount"); image = root.appendingPathComponent("test.dmg")
        guard root.deletingLastPathComponent() == URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath(),
              root.lastPathComponent.hasPrefix("explorer-p0-volume."),
              try fm.attributesOfItem(atPath: image.path)[.type] as? FileAttributeType == .typeRegular else {
            throw FileOperationError("Refusing an unowned test image")
        }
        token = try String(contentsOf: root.appendingPathComponent("owner.txt"), encoding: .utf8)
        guard UUID(uuidString: token.trimmingCharacters(in: .whitespacesAndNewlines)) != nil else { throw FileOperationError("Invalid ownership token") }
        try validate()
    }
    func validate() throws {
        guard try String(contentsOf: mount.appendingPathComponent(".macexplorer-test-owner"), encoding: .utf8) == token,
              try FileOperationEngine.fileVolume(mount) != FileOperationEngine.fileVolume(root),
              let capacity = try fm.attributesOfFileSystem(forPath: mount.path)[.systemSize] as? NSNumber,
              capacity.int64Value <= 256 * 1_048_576 else { throw FileOperationError("Refusing to operate on a non-dedicated volume") }
    }
    private func run(_ args: [String]) throws {
        let log = root.appendingPathComponent("command-\(UUID()).log")
        fm.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log); defer { try? output.close() }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = args; process.standardInput = FileHandle.nullDevice
        process.standardOutput = output; process.standardError = output
        try process.run()
        let deadline = ContinuousClock.now + .seconds(30)
        while process.isRunning && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { process.terminate(); throw FileOperationError("Owned hdiutil command timed out") }
        process.waitUntilExit()
        let text = try String(contentsOf: log, encoding: .utf8)
        print("OWNED_VOLUME_COMMAND \(args) exit=\(process.terminationStatus)\n\(text)")
        guard process.terminationStatus == 0 else { throw FileOperationError(text) }
    }
    func detach() throws { try validate(); try run(["detach", mount.path]) }
    func attach(readOnly: Bool = false) throws {
        guard !fm.fileExists(atPath: mount.appendingPathComponent(".macexplorer-test-owner").path) else { throw FileOperationError("Already mounted") }
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard try fm.contentsOfDirectory(atPath: mount.path).isEmpty else { throw FileOperationError("Host mountpoint is not empty; preserve its data before mounting") }
        try run(["attach", "-nobrowse"] + (readOnly ? ["-readonly"] : []) + ["-mountpoint", mount.path, image.path])
        try validate()
        var fresh = URL(fileURLWithPath: mount.path); fresh.removeAllCachedResourceValues()
        guard try fresh.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == readOnly else { throw FileOperationError("Unexpected read-only state") }
    }
    func remount(readOnly: Bool) throws { try detach(); try attach(readOnly: readOnly) }
    func note(_ error: Error) { lock.lock(); failures.append(error.localizedDescription); lock.unlock() }
    var errors: [String] { lock.lock(); defer { lock.unlock() }; return failures }
    func ensureWritable() throws {
        if fm.fileExists(atPath: mount.appendingPathComponent(".macexplorer-test-owner").path) {
            var fresh = URL(fileURLWithPath: mount.path); fresh.removeAllCachedResourceValues()
            if try fresh.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == true { try remount(readOnly: false) }
        } else { try attach() }
    }
}

private final class OSCallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    var entries: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

@MainActor
final class VolumeAvailabilityTests: XCTestCase {
    private let fm = FileManager.default
    private func volume() throws -> OwnedTestVolume {
        guard let path = ProcessInfo.processInfo.environment["EXPLORER_VOLUME_FAILURE_ROOT"] else { throw XCTSkip("Requires the owned removable test image") }
        return try OwnedTestVolume(path: path)
    }
    private func local() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-volume-failure-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        for dir in ["Source", "Target", "Trash", "Journal", "Exports", "FallbackEvidence"] { try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: false) }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func hash(_ url: URL) throws -> String { SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() }

    func testDetachBetweenBatchItemsDoesNotWriteToTheHostMountpoint() async throws {
        let volume = try volume(), local = try local(), id = UUID().uuidString
        defer { try? volume.ensureWritable() }
        let one = local.appendingPathComponent("Source/MacExplorer-\(id)-one"), two = local.appendingPathComponent("Source/MacExplorer-\(id)-two")
        try Data("first original".utf8).write(to: one); try Data("second original".utf8).write(to: two)
        let oneHash = try hash(one), twoHash = try hash(two)
        let engine = FileOperationEngine(recoveryDirectory: local.appendingPathComponent("Journal"))
        let result = await engine.perform(.copy([one, two], to: volume.mount), progress: { progress in
            if progress.index == 2 { do { try volume.detach() } catch { volume.note(error) } }
        })
        XCTAssertTrue(volume.errors.isEmpty, "\(volume.errors)")
        XCTAssertNotNil(result.error); XCTAssertEqual(result.completed.count, 1)
        XCTAssertTrue(result.consumedSources.isEmpty)
        // A custom mountpoint can remain as an ordinary host directory after unmount.
        // If an old implementation wrote there, preserve that owned fixture as evidence.
        let fallback = volume.mount.appendingPathComponent(two.lastPathComponent)
        if fm.fileExists(atPath: fallback.path) {
            XCTAssertEqual(try hash(fallback), twoHash)
            try fm.moveItem(at: fallback, to: local.appendingPathComponent("FallbackEvidence/" + two.lastPathComponent))
            XCTFail("The second copy escaped onto the host filesystem")
        }
        XCTAssertEqual(try hash(one), oneHash); XCTAssertEqual(try hash(two), twoHash)
        try volume.attach()
        let firstOutput = volume.mount.appendingPathComponent(one.lastPathComponent)
        XCTAssertEqual(try hash(firstOutput), oneHash)
        XCTAssertFalse(fm.fileExists(atPath: volume.mount.appendingPathComponent(two.lastPathComponent).path))
        try fm.removeItem(at: firstOutput)
        print("DETACH_BATCH sourceDevice=\(try FileOperationEngine.fileVolume(one)) imageDevice=\(try FileOperationEngine.fileVolume(volume.mount)) firstSHA256=\(oneHash) secondSHA256=\(twoHash) report=\(result.error ?? "unexpected success")")
    }
    private func imageCase(_ volume: OwnedTestVolume) throws -> URL {
        let folder = volume.mount.appendingPathComponent("MacExplorer-case-\(UUID())")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
    private func record(_ report: OperationReport, kind: String, operation: String, inputs: [URL], volume: OwnedTestVolume) throws {
        func detail(_ failure: OperationFailure) -> [String: Any] {
            ["key": failure.key, "arguments": failure.arguments, "causes": failure.causes.map(detail),
             "locations": failure.locations.map { ["label": $0.label, "path": $0.path] }]
        }
        let file = volume.root.appendingPathComponent("ui-reports.json")
        var records = ((try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]]) ?? []
        records.removeAll { $0["kind"] as? String == kind }
        var entry: [String: Any] = ["kind": kind, "operation": operation, "inputs": inputs.map(\.absoluteString),
            "canonicalInputs": inputs.map { $0.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent($0.lastPathComponent).path },
            "completed": report.completed.map(\.absoluteString), "consumedSources": report.consumedSources.map(\.absoluteString),
            "cancelled": report.cancelled, "skipped": report.skipped, "error": report.error ?? ""]
        if let failure = report.failure { entry["failure"] = detail(failure) }
        records.append(entry)
        try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
    }
    func testRealCrossDeviceCopyMoveAndUndoWithRecoveryEnabled() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? fm.removeItem(at: image) }
        let imageTrash = image.appendingPathComponent("Trash")
        try fm.createDirectory(at: imageTrash, withIntermediateDirectories: false)
        for moving in [false, true] {
            for replacing in [false, true] {
                let name = "payload-\(moving)-\(replacing)"
                let source = local.appendingPathComponent("Source/" + name), target = image.appendingPathComponent(name)
                try Data(repeating: 0x5a, count: 1_048_576).write(to: source)
                let digest = try hash(source)
                if replacing { try Data("old destination".utf8).write(to: target) }
                let engine = FileOperationEngine(trashItem: { item in
                    let parent = try FileOperationEngine.fileVolume(item) == FileOperationEngine.fileVolume(volume.mount) ? imageTrash : local.appendingPathComponent("Trash")
                    let result = parent.appendingPathComponent(UUID().uuidString)
                    try FileManager().moveItem(at: item, to: result); return result
                }, recoveryDirectory: local.appendingPathComponent("Journal"))
                XCTAssertNotEqual(try FileOperationEngine.fileVolume(source), try FileOperationEngine.fileVolume(image))
                let result = await engine.perform(moving ? .move([source], to: image) : .copy([source], to: image), resolve: { _ in ConflictResolution(.replace) })
                XCTAssertNil(result.error); XCTAssertEqual(result.completed.count, 1)
                XCTAssertEqual(result.consumedSources.count, moving ? 1 : 0)
                XCTAssertEqual(try hash(target), digest)
                let undo = await engine.undo(); XCTAssertNil(undo.error)
                XCTAssertEqual(try hash(source), digest)
                if replacing { XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "old destination") }
                else { XCTAssertFalse(fm.fileExists(atPath: target.path)) }
                print("REAL_CROSS_DEVICE moving=\(moving) replacing=\(replacing) sourceDevice=\(try FileOperationEngine.fileVolume(source)) targetDevice=\(try FileOperationEngine.fileVolume(image)) sha256=\(digest) undo=success")
            }
        }
    }
    func testPartialMoveDetachAndUndoBeforeAndAfterRemount() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? volume.ensureWritable(); try? fm.removeItem(at: image) }
        let imageTrash = image.appendingPathComponent("Trash")
        try fm.createDirectory(at: imageTrash, withIntermediateDirectories: false)
        let one = local.appendingPathComponent("Source/one"), two = local.appendingPathComponent("Source/two")
        try Data("first original".utf8).write(to: one); try Data("second original".utf8).write(to: two)
        let hashOne = try hash(one), hashTwo = try hash(two)
        let engine = FileOperationEngine(trashItem: { item in
            let parent = try FileOperationEngine.fileVolume(item) == FileOperationEngine.fileVolume(volume.mount) ? imageTrash : local.appendingPathComponent("Trash")
            let target = parent.appendingPathComponent(UUID().uuidString)
            try FileManager().moveItem(at: item, to: target); return target
        }, recoveryDirectory: local.appendingPathComponent("Journal"))
        let result = await engine.perform(.move([one, two], to: image), progress: { progress in
            if progress.index == 2 { do { try volume.detach() } catch { volume.note(error) } }
        })
        XCTAssertTrue(volume.errors.isEmpty); XCTAssertNotNil(result.error)
        XCTAssertEqual(result.completed.count, 1); XCTAssertEqual(result.consumedSources.map(\.lastPathComponent), ["one"])
        XCTAssertFalse(fm.fileExists(atPath: one.path)); XCTAssertEqual(try hash(two), hashTwo)
        let backups = try fm.contentsOfDirectory(at: local.appendingPathComponent("Trash"), includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 1); XCTAssertEqual(try hash(try XCTUnwrap(backups.first)), hashOne)
        let offlineUndo = await engine.undo()
        XCTAssertNotNil(offlineUndo.error); XCTAssertTrue(offlineUndo.completed.isEmpty)
        XCTAssertEqual(try hash(try XCTUnwrap(backups.first)), hashOne)
        try record(result, kind: "partial", operation: "Move", inputs: [one, two], volume: volume)
        try volume.attach()
        XCTAssertEqual(try hash(image.appendingPathComponent("one")), hashOne)
        XCTAssertFalse(fm.fileExists(atPath: image.appendingPathComponent("two").path))
        let remountedUndo = await engine.undo()
        if remountedUndo.error == nil {
            XCTAssertEqual(try hash(one), hashOne); XCTAssertFalse(fm.fileExists(atPath: image.appendingPathComponent("one").path))
        } else {
            XCTAssertTrue(remountedUndo.completed.isEmpty)
            XCTAssertEqual(try hash(image.appendingPathComponent("one")), hashOne)
            XCTAssertEqual(try hash(try XCTUnwrap(backups.first)), hashOne)
        }
        XCTAssertEqual(try hash(two), hashTwo)
        print("PARTIAL_MOVE completed=1 consumed=one remaining=two firstSHA256=\(hashOne) secondSHA256=\(hashTwo) offlineUndo=refused remountedUndo=\(remountedUndo.error ?? "success")")
    }
    func testDetachAfterCommitPreservesImageOutputAndHostSafetyCopies() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? volume.ensureWritable(); try? fm.removeItem(at: image) }
        let imageTrash = image.appendingPathComponent("Trash")
        try fm.createDirectory(at: imageTrash, withIntermediateDirectories: false)
        let source = local.appendingPathComponent("Source/item"), destination = image.appendingPathComponent("item")
        try Data("new data".utf8).write(to: source); try Data("old data".utf8).write(to: destination)
        let sourceHash = try hash(source), previousHash = try hash(destination)
        let engine = FileOperationEngine(trashItem: { item in
            let target = imageTrash.appendingPathComponent(UUID().uuidString)
            try FileManager().moveItem(at: item, to: target); return target
        }, volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in try volume.detach() }, recoveryDirectory: local.appendingPathComponent("Journal"))
        let report = await engine.perform(.move([source], to: image), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(report.error); XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
        XCTAssertEqual(try hash(source), sourceHash)
        let entry = try XCTUnwrap(RecoveryJournal.entries(in: local.appendingPathComponent("Journal")).first)
        let safety = local.appendingPathComponent("Journal/" + entry.id.uuidString)
        XCTAssertEqual(try hash(safety.appendingPathComponent("source-0")), sourceHash)
        XCTAssertEqual(try hash(safety.appendingPathComponent("previous-destination")), previousHash)
        _ = try RecoveryJournal.export(from: local.appendingPathComponent("Journal"), to: local.appendingPathComponent("Exports"))
        try volume.attach()
        XCTAssertEqual(try hash(destination), sourceHash)
        let previous = try XCTUnwrap(fm.contentsOfDirectory(at: imageTrash, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try hash(previous), previousHash)
        print("DETACH_AFTER_COMMIT sourceSHA256=\(sourceHash) oldSHA256=\(previousHash) report=\(report.error ?? "unexpected success")")
    }
    func testRealOSTrashRefusalOnReadOnlyImageAndCrossDeviceRollback() async throws {
        let volume = try volume(), image = try imageCase(volume)
        defer { try? volume.ensureWritable(); try? fm.removeItem(at: image) }
        for name in ["trash", "move", "blocked"] {
            try Data("MacExplorer test original".utf8).write(to: image.appendingPathComponent("MacExplorer-\(UUID())-" + name))
        }
        let sources = try fm.contentsOfDirectory(at: image, includingPropertiesForKeys: nil)
        try volume.remount(readOnly: true)
        for source in sources {
            let local = try local(), initial = try hash(source)
            let blocked = source.lastPathComponent.hasSuffix("blocked")
            let moving = !source.lastPathComponent.hasSuffix("trash")
            let target = local.appendingPathComponent("Target/" + source.lastPathComponent)
            if moving { try Data("old destination".utf8).write(to: target) }
            let osCalls = OSCallLog()
            let engine = FileOperationEngine(trashItem: { item in
                if item.path.hasPrefix(volume.mount.path + "/") {
                    do {
                        let value = try FileOperationEngine.systemTrash(item)
                        osCalls.append("UNEXPECTED OS TRASH SUCCESS \(value.path)")
                        return value
                    } catch {
                        let ns = error as NSError
                        osCalls.append("ACTUAL_OS_TRASH_REFUSAL domain=\(ns.domain) code=\(ns.code) details=\(ns)")
                        throw error
                    }
                }
                let trash = local.appendingPathComponent("Trash/\(UUID())")
                let isTransferredOutput = (try? Data(contentsOf: item)) == Data("MacExplorer test original".utf8)
                try FileManager().moveItem(at: item, to: trash)
                if blocked, isTransferredOutput, item.path == target.path { try Data("external occupant".utf8).write(to: target) }
                return trash
            }, recoveryDirectory: local.appendingPathComponent("Journal"))
            let report = await engine.perform(moving ? .move([source], to: target.deletingLastPathComponent()) : .trash([source]), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertEqual(osCalls.entries.count, 1); XCTAssertTrue(osCalls.entries.first?.contains("ACTUAL_OS_TRASH_REFUSAL") == true)
            XCTAssertNotNil(report.error); XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
            XCTAssertEqual(try hash(source), initial)
            let entry = try XCTUnwrap(RecoveryJournal.entries(in: local.appendingPathComponent("Journal")).first)
            let saved = local.appendingPathComponent("Journal/" + entry.id.uuidString)
            XCTAssertEqual(try hash(saved.appendingPathComponent("source-0")), initial)
            if moving {
                XCTAssertEqual(try String(contentsOf: saved.appendingPathComponent("previous-destination"), encoding: .utf8), "old destination")
                if blocked {
                    XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "external occupant")
                    let retained = try fm.contentsOfDirectory(at: local.appendingPathComponent("Trash"), includingPropertiesForKeys: nil)
                    XCTAssertTrue(try retained.map { try hash($0) }.contains(initial))
                    XCTAssertTrue(try retained.map { try String(contentsOf: $0, encoding: .utf8) }.contains("old destination"))
                } else { XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "old destination") }
            }
            _ = try RecoveryJournal.export(from: local.appendingPathComponent("Journal"), to: local.appendingPathComponent("Exports"))
            let title = await engine.undoTitle; XCTAssertNil(title)
            if !moving { try record(report, kind: "os-refusal", operation: "Trash", inputs: [source], volume: volume) }
            print("\(osCalls.entries) moving=\(moving) rollbackBlocked=\(blocked) sha256=\(initial) report=\(report.error ?? "unexpected success")")
        }
    }
    func testDestinationPermissionDeniedPreservesSourceAndOldData() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: image.path); try? fm.removeItem(at: image) }
        let source = local.appendingPathComponent("Source/item"), target = image.appendingPathComponent("item")
        try Data("original".utf8).write(to: source); try Data("previous".utf8).write(to: target)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: image.path)
        let engine = FileOperationEngine(recoveryDirectory: local.appendingPathComponent("Journal"))
        let result = await engine.perform(.move([source], to: image), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty); XCTAssertTrue(result.consumedSources.isEmpty)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "previous")
        print("ACTUAL_PERMISSION_REFUSAL report=\(result.error ?? "unexpected success")")
    }

    func testDetachedSourceCannotBeReplacedByHostMountpointData() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? volume.ensureWritable(); try? fm.removeItem(at: image) }
        let source = image.appendingPathComponent("item")
        try Data("image original".utf8).write(to: source)
        let expected = try hash(source)
        let engine = FileOperationEngine(recoveryDirectory: local.appendingPathComponent("Journal"))
        let report = await engine.perform(.copy([source], to: local.appendingPathComponent("Target")), progress: { _ in
            do {
                try volume.detach()
                try FileManager().createDirectory(at: image, withIntermediateDirectories: true)
                try Data("unrelated host data".utf8).write(to: source)
            } catch { volume.note(error) }
        })
        XCTAssertTrue(volume.errors.isEmpty)
        XCTAssertNotNil(report.error); XCTAssertTrue(report.completed.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: local.appendingPathComponent("Target/item").path))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "unrelated host data")
        try fm.moveItem(at: image, to: local.appendingPathComponent("FallbackEvidence/host-data"))
        try volume.attach()
        XCTAssertEqual(try hash(source), expected)
        print("DETACHED_SOURCE originalSHA256=\(expected) unrelatedHostData=preserved")
    }
    func testReadOnlyDestinationAndMissingDestinationPreserveOriginals() async throws {
        let volume = try volume(), local = try local(), image = try imageCase(volume)
        defer { try? volume.ensureWritable(); try? fm.removeItem(at: image) }
        let source = local.appendingPathComponent("Source/item"), target = image.appendingPathComponent("item")
        try Data("original".utf8).write(to: source); try Data("previous".utf8).write(to: target)
        try volume.remount(readOnly: true)
        for destination in [image, local.appendingPathComponent("not-mounted/missing")] {
            let engine = FileOperationEngine(recoveryDirectory: local.appendingPathComponent("Journal"))
            let report = await engine.perform(.move([source], to: destination), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertNotNil(report.error); XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "previous")
            if destination == image { XCTAssertTrue(report.failure?.description.contains("read-only") == true) }
            print("UNAVAILABLE_DESTINATION path=\(destination.path) report=\(report.error ?? "unexpected success")")
        }
    }

}
