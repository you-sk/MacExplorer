import CryptoKit
import Darwin
import XCTest
@testable import ExplorerCore

@MainActor
final class TransferVolumeTests: XCTestCase {
    func testTransferFailuresOnDedicatedVolume() async throws {
        guard let mountPath = ProcessInfo.processInfo.environment["EXPLORER_P0_TEST_MOUNT"] else {
            throw XCTSkip("Set EXPLORER_P0_TEST_MOUNT to run the dedicated image test")
        }
        let mount = URL(fileURLWithPath: mountPath).resolvingSymlinksInPath()
        let fm = FileManager.default
        let sourceRoot = fm.temporaryDirectory.appendingPathComponent("explorer-p0-\(UUID())")
        let targetRoot = mount.appendingPathComponent("explorer-p0-\(UUID())")
        // Refuse to fill an ordinary temporary directory or a larger volume.
        let fs = try fm.attributesOfFileSystem(forPath: mount.path)
        let capacity = try XCTUnwrap((fs[.systemSize] as? NSNumber)?.intValue)
        let temporaryPath = URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path
        let miB = 1_048_576
        guard mount.deletingLastPathComponent().deletingLastPathComponent().path == temporaryPath,
              mount.deletingLastPathComponent().lastPathComponent.hasPrefix("explorer-p0-volume."),
              mount.lastPathComponent == "mount",
              try FileOperationEngine.fileVolume(mount) != FileOperationEngine.fileVolume(fm.temporaryDirectory),
              capacity <= 256 * miB else {
            XCTFail("Expected a separate, bounded test image under \(temporaryPath). Got \(mount.path) with \(capacity) bytes")
            return
        }
        try fm.createDirectory(at: sourceRoot, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: sourceRoot) }
        try fm.createDirectory(at: targetRoot, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: targetRoot) }
        let source = sourceRoot.appendingPathComponent("payload.bin")
        let oldData = Data("original destination\n".utf8)
        var randomBlock = Data(count: miB)
        randomBlock.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        func writeBlocks(to url: URL, count: Int) throws {
            try Data().write(to: url)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            for _ in 0..<count { try handle.write(contentsOf: randomBlock) }
            try handle.synchronize()
        }
        try writeBlocks(to: source, count: 32)
        func digest(_ url: URL) throws -> SHA256.Digest {
            try SHA256.hash(data: Data(contentsOf: url, options: .mappedIfSafe))
        }
        let sourceHash = try digest(source)

        // First exercise failures after commit while the image has room.
        for recoveryBlocked in [false, true] {
            let folder = targetRoot.appendingPathComponent("recovery-\(recoveryBlocked)")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            let backup = targetRoot.appendingPathComponent("old-\(recoveryBlocked)")
            let output = targetRoot.appendingPathComponent("output-\(recoveryBlocked)")
            try oldData.write(to: destination)
            let engine = FileOperationEngine(trashItem: { item in
                if item.lastPathComponent == source.lastPathComponent,
                   item.deletingLastPathComponent().lastPathComponent == sourceRoot.lastPathComponent {
                    throw FileOperationError("Injected source Trash failure")
                }
                if FileManager.default.fileExists(atPath: backup.path) {
                    try FileManager.default.moveItem(at: item, to: output)
                    if recoveryBlocked {
                        // An outside writer occupies the destination before restore.
                        try Data("external writer".utf8).write(to: destination)
                    }
                    return output
                }
                try FileManager.default.moveItem(at: item, to: backup)
                return backup
            })
            let report = await engine.perform(.move([source], to: folder), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertTrue(report.error?.contains("Injected source Trash failure") == true)
            XCTAssertTrue(report.consumedSources.isEmpty)
            XCTAssertTrue(report.completed.isEmpty)
            XCTAssertEqual(try digest(source), sourceHash)
            XCTAssertEqual(try digest(output), sourceHash)
            if recoveryBlocked {
                XCTAssertEqual(try Data(contentsOf: destination), Data("external writer".utf8))
                XCTAssertEqual(try Data(contentsOf: backup), oldData)
                XCTAssertTrue(report.error?.contains(backup.path) == true)
                XCTAssertTrue(report.error?.contains(output.path) == true)
            } else {
                XCTAssertEqual(try Data(contentsOf: destination), oldData)
                XCTAssertFalse(fm.fileExists(atPath: backup.path))
            }
            print("Source Trash failure, recovery blocked=\(recoveryBlocked): \(report.error ?? "none")")
            try fm.removeItem(at: output)
        }

        let filler = targetRoot.appendingPathComponent("filler.bin")
        let available = try XCTUnwrap((fm.attributesOfFileSystem(forPath: mount.path)[.systemFreeSize] as? NSNumber)?.intValue)
        try writeBlocks(to: filler, count: max(0, available / miB - 12))
        let free = try XCTUnwrap((fm.attributesOfFileSystem(forPath: mount.path)[.systemFreeSize] as? NSNumber)?.intValue)
        XCTAssertLessThan(free, 24 * miB)
        // Capture the actual POSIX cause on the same image before exercising the engine.
        let probe = targetRoot.appendingPathComponent("probe.bin")
        XCTAssertThrowsError(try fm.copyItem(at: source, to: probe)) { error in
            var cause: NSError? = error as NSError
            while let current = cause, current.domain != NSPOSIXErrorDomain {
                cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            XCTAssertEqual(cause?.code, Int(ENOSPC))
            print("Filesystem probe: \(String(describing: cause)); available=\(free)")
        }
        if fm.fileExists(atPath: probe.path) { try fm.removeItem(at: probe) }

        for moving in [false, true] {
            for replacing in [false, true] {
                let folder = targetRoot.appendingPathComponent("full-\(moving)-\(replacing)")
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                let destination = folder.appendingPathComponent(source.lastPathComponent)
                if replacing { try oldData.write(to: destination) }
                let engine = FileOperationEngine(trashItem: { _ in
                    XCTFail("Capacity failure must precede Trash")
                    throw FileOperationError("Unexpected Trash")
                })
                let operation: FileOperation = moving ? .move([source], to: folder) : .copy([source], to: folder)
                let report = await engine.perform(operation, resolve: { _ in ConflictResolution(.replace) })
                XCTAssertNotNil(report.error)
                XCTAssertTrue(report.completed.isEmpty)
                XCTAssertTrue(report.consumedSources.isEmpty)
                let undoTitle = await engine.undoTitle
                XCTAssertNil(undoTitle)
                XCTAssertEqual(try digest(source), sourceHash)
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), replacing ? [source.lastPathComponent] : [])
                if replacing { XCTAssertEqual(try Data(contentsOf: destination), oldData) }
                print("Capacity failure moving=\(moving) replacing=\(replacing): \(report.error ?? "none")")
            }
        }

        let smallSource = sourceRoot.appendingPathComponent("small.bin")
        try oldData.write(to: smallSource)
        let batchFolder = targetRoot.appendingPathComponent("partial-batch")
        try fm.createDirectory(at: batchFolder, withIntermediateDirectories: false)
        let smallDestination = batchFolder.appendingPathComponent(smallSource.lastPathComponent)
        let sourceBackup = sourceRoot.appendingPathComponent("small-backup")
        let outputBackup = targetRoot.appendingPathComponent("small-output")
        let engine = FileOperationEngine(trashItem: { item in
            let backup = item.deletingLastPathComponent().lastPathComponent == sourceRoot.lastPathComponent
                ? sourceBackup : outputBackup
            try FileManager.default.moveItem(at: item, to: backup)
            return backup
        })
        let batch = await engine.perform(.move([smallSource, source], to: batchFolder))
        XCTAssertNotNil(batch.error)
        XCTAssertEqual(batch.completed.map(\.path), [smallDestination.path])
        XCTAssertEqual(batch.consumedSources.map(\.lastPathComponent), [smallSource.lastPathComponent])
        XCTAssertEqual(try digest(source), sourceHash)
        XCTAssertFalse(fm.fileExists(atPath: smallSource.path))
        XCTAssertEqual(try Data(contentsOf: smallDestination), oldData)
        let undo = await engine.undo()
        XCTAssertNil(undo.error)
        XCTAssertEqual(try Data(contentsOf: smallSource), oldData)
        XCTAssertFalse(fm.fileExists(atPath: smallDestination.path))
        XCTAssertEqual(try digest(source), sourceHash)
        print("Partial batch: only the completed move was consumed and undone")
    }
}
