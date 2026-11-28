import CryptoKit
import Darwin
import XCTest
@testable import ExplorerCore

@MainActor
final class RecoveryVolumeTests: XCTestCase {
    func testRealENOSPCWithSafetyCopiesAndExport() async throws {
        guard let mountPath = ProcessInfo.processInfo.environment["EXPLORER_P0_TEST_MOUNT"] else {
            throw XCTSkip("Requires the dedicated bounded image")
        }
        let fm = FileManager.default, mount = URL(fileURLWithPath: mountPath).resolvingSymlinksInPath()
        let miB = 1_048_576
        let capacity = try XCTUnwrap((fm.attributesOfFileSystem(forPath: mount.path)[.systemSize] as? NSNumber)?.intValue)
        guard mount.deletingLastPathComponent().deletingLastPathComponent().path == URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path,
              mount.deletingLastPathComponent().lastPathComponent.hasPrefix("explorer-p0-volume."),
              mount.lastPathComponent == "mount", capacity <= 256 * miB,
              try FileOperationEngine.fileVolume(mount) != FileOperationEngine.fileVolume(fm.temporaryDirectory) else {
            XCTFail("Refusing a non-dedicated or unbounded volume"); return
        }
        let local = fm.temporaryDirectory.appendingPathComponent("explorer-recovery-volume-\(UUID())")
        let image = mount.appendingPathComponent("explorer-recovery-volume-\(UUID())")
        for root in [local, image] { try fm.createDirectory(at: root, withIntermediateDirectories: false) }
        defer { try? fm.removeItem(at: local); try? fm.removeItem(at: image) }
        var random = Data(count: miB)
        random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        func write(_ url: URL, blocks: Int) throws {
            try Data().write(to: url)
            let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }
            for _ in 0..<blocks { try handle.write(contentsOf: random) }
            try handle.synchronize()
        }
        func hash(_ url: URL) throws -> String { SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() }
        let source = local.appendingPathComponent("日本語元データ.bin")
        try write(source, blocks: 32)
        let originalHash = try hash(source)
        let filler = image.appendingPathComponent("filler")
        let free = try XCTUnwrap((fm.attributesOfFileSystem(forPath: mount.path)[.systemFreeSize] as? NSNumber)?.intValue)
        try write(filler, blocks: max(0, free / miB - 12))
        let probe = image.appendingPathComponent("probe")
        XCTAssertThrowsError(try fm.copyItem(at: source, to: probe)) { error in
            var cause = error as NSError
            for _ in 0..<8 {
                if cause.domain == NSPOSIXErrorDomain { break }
                guard let underlying = cause.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
                cause = underlying
            }
            XCTAssertEqual(cause.domain, NSPOSIXErrorDomain); XCTAssertEqual(cause.code, Int(ENOSPC))
            print("REAL_ENOSPC: \(cause), source device=\(try! FileOperationEngine.fileVolume(source)), target device=\(try! FileOperationEngine.fileVolume(image))")
        }
        if fm.fileExists(atPath: probe.path) { try fm.removeItem(at: probe) }
        // Every engine below has recovery enabled, unlike the earlier baseline volume test.
        for savingOnFullVolume in [true, false] {
            for moving in [false, true] {
                let folder = (savingOnFullVolume ? local : image).appendingPathComponent("target-\(savingOnFullVolume)-\(moving)")
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                let destination = folder.appendingPathComponent(source.lastPathComponent)
                try Data("old destination".utf8).write(to: destination)
                let journal = (savingOnFullVolume ? image : local).appendingPathComponent("Journal-\(savingOnFullVolume)-\(moving)")
                let engine = FileOperationEngine(trashItem: { _ in
                    XCTFail("ENOSPC must precede Trash")
                    throw FileOperationError("Unexpected Trash")
                }, recoveryDirectory: journal)
                let operation: FileOperation = moving ? .move([source], to: folder) : .copy([source], to: folder)
                let result = await engine.perform(operation, resolve: { _ in ConflictResolution(.replace) })
                XCTAssertNotNil(result.error)
                XCTAssertTrue(result.failure?.description.contains("not enough free space") == true)
                XCTAssertTrue(result.completed.isEmpty); XCTAssertTrue(result.consumedSources.isEmpty)
                XCTAssertEqual(try hash(source), originalHash)
                XCTAssertEqual(try Data(contentsOf: destination), Data("old destination".utf8))
                let undo = await engine.undoTitle; XCTAssertNil(undo)
                if !savingOnFullVolume {
                    let entry = try XCTUnwrap(RecoveryJournal.entries(in: journal).first)
                    let record = journal.appendingPathComponent(entry.id.uuidString)
                    XCTAssertEqual(try hash(record.appendingPathComponent("source-0")), originalHash)
                    XCTAssertEqual(try Data(contentsOf: record.appendingPathComponent("previous-destination")), Data("old destination".utf8))
                }
                print("ENOSPC recoveryEnabled=true safetyVolumeFull=\(savingOnFullVolume) moving=\(moving): \(result.error ?? "unexpected success") sha256=\(originalHash)")
            }
        }
        let journal = local.appendingPathComponent("ExportJournal")
        let record = try RecoveryTransaction(root: journal, operation: "Copy", sources: [source], destination: nil, checkpoint: { _ in })
        _ = try record.preserve(source, name: "source-0"); try record.advance("protected")
        try Data("external update".utf8).write(to: source)
        let exports = image.appendingPathComponent("Exports")
        try fm.createDirectory(at: exports, withIntermediateDirectories: false)
        XCTAssertThrowsError(try RecoveryJournal.export(from: journal, to: exports)) { error in
            let detail = OperationFailure.capture(error)
            XCTAssertTrue(detail.description.contains("not enough free space"))
            XCTAssertTrue(detail.description.contains("Export destination"))
            print("ENOSPC export: \(detail.description)")
        }
        XCTAssertEqual(try hash(record.directory.appendingPathComponent("source-0")), originalHash)
        XCTAssertEqual(try Data(contentsOf: source), Data("external update".utf8))
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: exports.path).isEmpty, "Partial output stays discoverable")
    }
}
