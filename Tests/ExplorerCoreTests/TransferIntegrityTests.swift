import CryptoKit
import XCTest
@testable import ExplorerCore

@MainActor
final class TransferIntegrityTests: XCTestCase {
    private let fm = FileManager.default
    private func fixture() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-integrity-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        for name in ["Source", "Destination", "Trash", "Aside", "Exports"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    @discardableResult private func file(_ root: URL, _ path: String, _ value: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try Data(value.utf8).write(to: url); return url
    }
    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    private func trash(_ root: URL, _ source: URL) throws -> URL {
        let target = root.appendingPathComponent("Trash/\(UUID())")
        try fm.moveItem(at: source, to: target); return target
    }
    func testCorruptedTransferIsRejectedBeforeTrashAndKeepsBothOriginals() async throws {
        for moving in [false, true] {
            let root = try fixture(), source = try file(root, "Source/item", "original"), target = try file(root, "Destination/item", "previous")
            let engine = FileOperationEngine(trashItem: { _ in
                XCTFail("Content mismatch must precede all Trash mutations")
                throw FileOperationError("Unexpected Trash")
            }, volumeID: { url in url.path.contains("/Source/") ? 1 : 2 }, afterTransferCommit: { _ in },
               recoveryDirectory: root.appendingPathComponent("Journal"), copyItem: { from, to in
                try FileManager().copyItem(at: from, to: to)
                if to.lastPathComponent.hasPrefix(".explorer-staging-") {
                    let date = try FileManager().attributesOfItem(atPath: to.path)[.modificationDate]!
                    try Data("corrupt!".utf8).write(to: to) // Same byte count; reset mtime too.
                    try FileManager().setAttributes([.modificationDate: date], ofItemAtPath: to.path)
                }
            })
            let report = await engine.perform(moving ? .move([source], to: target.deletingLastPathComponent()) : .copy([source], to: target.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertNotNil(report.error); XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
            XCTAssertEqual(try read(source), "original"); XCTAssertEqual(try read(target), "previous")
            let retained = try fm.contentsOfDirectory(at: target.deletingLastPathComponent(), includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix(".explorer-staging-") }
            XCTAssertEqual(retained.count, 1)
            if let staged = retained.first { XCTAssertEqual(try read(staged), "corrupt!"); XCTAssertTrue(report.error?.contains(staged.resolvingSymlinksInPath().path) == true) }
            let title = await engine.undoTitle; XCTAssertNil(title)
        }
    }
    func testTrashRejectsLateExternalUpdateAndRestoresItWithoutOverwriting() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original")
        let engine = FileOperationEngine(trashItem: { item in
            try Data("external update".utf8).write(to: item)
            let target = root.appendingPathComponent("Trash/changed")
            try FileManager().moveItem(at: item, to: target); return target
        }, recoveryDirectory: root.appendingPathComponent("Journal"))
        let result = await engine.perform(.trash([source]))
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(source), "external update")
        let entry = try XCTUnwrap(RecoveryJournal.entries(in: root.appendingPathComponent("Journal")).first)
        XCTAssertEqual(try read(root.appendingPathComponent("Journal/\(entry.id.uuidString)/source-0")), "original")
    }
    func testUndoTrashDoesNotAdoptAnUpdateAfterItsLastValidation() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original")
        let target = root.appendingPathComponent("Destination/item")
        let engine = FileOperationEngine(trashItem: { item in
            try Data("external update".utf8).write(to: item)
            let trash = root.appendingPathComponent("Trash/changed")
            try FileManager().moveItem(at: item, to: trash); return trash
        }, recoveryDirectory: root.appendingPathComponent("Journal"))
        let copy = await engine.perform(.copy([source], to: target.deletingLastPathComponent())); XCTAssertNil(copy.error)
        let result = await engine.undo()
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(target), "external update"); XCTAssertEqual(try read(source), "original")
        let title = await engine.undoTitle; XCTAssertNotNil(title)
    }
    private func engine(_ root: URL, crossVolume: Bool = false,
                        mutate: @escaping @Sendable (FileOperationEngine.Mutation, URL, URL?) throws -> Void = { _, _, _ in },
                        failAfterCommit: Bool = false) -> FileOperationEngine {
        FileOperationEngine(trashItem: { source in
            let target = root.appendingPathComponent("Trash/\(UUID())")
            try FileManager().moveItem(at: source, to: target); return target
        }, volumeID: { url in crossVolume && url.path.contains("/Source/") ? 1 : 2 },
           afterTransferCommit: { _ in if failAfterCommit { throw FileOperationError("Injected commit failure") } },
           recoveryDirectory: root.appendingPathComponent("Journal"), beforeMutation: mutate)
    }
    private func assertJournal(_ root: URL, source: String, previous: String? = nil) throws {
        let records = try RecoveryJournal.entries(in: root.appendingPathComponent("Journal"))
        let record = try XCTUnwrap(records.last)
        let directory = root.appendingPathComponent("Journal/" + record.id.uuidString)
        XCTAssertEqual(try read(directory.appendingPathComponent("source-0")), source)
        if let previous { XCTAssertEqual(try read(directory.appendingPathComponent("previous-destination")), previous) }
        let exported = try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
        XCTAssertEqual(try read(exported.appendingPathComponent(record.id.uuidString + "/source-0")), source)
    }
    private func assertDataOrLink(_ url: URL, linked: Bool, target: URL) throws {
        if linked {
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: url.path), target.path)
            XCTAssertEqual(try read(target), "link target untouched")
        } else { XCTAssertEqual(try read(url), "external update") }
    }
    func testDestinationAppearingAfterValidationIsNeverOverwrittenOrFollowed() async throws {
        for linked in [false, true] {
            let root = try fixture(), source = try file(root, "Source/item", "original")
            let destination = root.appendingPathComponent("Destination/item"), target = try file(root, "Aside/target", "link target untouched")
            let engine = engine(root, mutate: { event, from, to in
                if event == .move, from.lastPathComponent.hasPrefix(".explorer-staging-"), let to {
                    if linked { try FileManager().createSymbolicLink(at: to, withDestinationURL: target) }
                    else { try Data("external update".utf8).write(to: to) }
                }
            })
            let result = await engine.perform(.copy([source], to: destination.deletingLastPathComponent()))
            XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
            XCTAssertEqual(try read(source), "original")
            try assertDataOrLink(destination, linked: linked, target: target)
            try assertJournal(root, source: "original")
        }
    }
    func testReplacingDestinationChangedAfterValidationIsReturnedAndNeverPublishedOver() async throws {
        for linked in [false, true] {
            let root = try fixture(), source = try file(root, "Source/item", "original"), destination = try file(root, "Destination/item", "previous")
            let aside = root.appendingPathComponent("Aside/old"), target = try file(root, "Aside/target", "link target untouched")
            let engine = engine(root, mutate: { event, item, _ in
                if event == .trash, item.deletingLastPathComponent().lastPathComponent == "Destination" {
                    try FileManager().moveItem(at: item, to: aside)
                    if linked { try FileManager().createSymbolicLink(at: item, withDestinationURL: target) }
                    else { try Data("external update".utf8).write(to: item) }
                }
            })
            let result = await engine.perform(.copy([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
            XCTAssertEqual(try read(source), "original"); XCTAssertEqual(try read(aside), "previous")
            try assertDataOrLink(destination, linked: linked, target: target)
            try assertJournal(root, source: "original", previous: "previous")
        }
    }
    func testSourceReplacedAfterMoveValidationIsDetectedAndAllVersionsRemain() async throws {
        for linked in [false, true] {
            let root = try fixture(), source = try file(root, "Source/item", "original"), destination = try file(root, "Destination/item", "previous")
            let aside = root.appendingPathComponent("Aside/original"), target = try file(root, "Aside/target", "link target untouched")
            let engine = engine(root, mutate: { event, item, _ in
                if event == .move, item.deletingLastPathComponent().lastPathComponent == "Source" {
                    try FileManager().moveItem(at: item, to: aside)
                    if linked { try FileManager().createSymbolicLink(at: item, withDestinationURL: target) }
                    else { try Data("external update".utf8).write(to: item) }
                }
            })
            let result = await engine.perform(.move([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty); XCTAssertTrue(result.consumedSources.isEmpty)
            XCTAssertTrue(result.error?.contains("Recovery also stopped") == true)
            XCTAssertEqual(try read(aside), "original")
            try assertDataOrLink(destination, linked: linked, target: target)
            try assertJournal(root, source: "original", previous: "previous")
        }
    }
    func testCrossVolumeSourceUpdateBeforeTrashStopsAndRestoresOldDestination() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), destination = try file(root, "Destination/item", "previous")
        let engine = engine(root, crossVolume: true, mutate: { event, item, _ in
            if event == .trash, item.deletingLastPathComponent().lastPathComponent == "Source" {
                try Data("external update".utf8).write(to: item)
            }
        })
        let result = await engine.perform(.move([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty); XCTAssertTrue(result.consumedSources.isEmpty)
        XCTAssertEqual(try read(source), "external update"); XCTAssertEqual(try read(destination), "previous")
        let outputs = try fm.contentsOfDirectory(at: root.appendingPathComponent("Trash"), includingPropertiesForKeys: nil)
        XCTAssertTrue(try outputs.map { try read($0) }.contains("original"))
        try assertJournal(root, source: "original", previous: "previous")
    }
    func testChangedTrashItemIsRetainedIfOriginalPathWasRecreated() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), changed = root.appendingPathComponent("Trash/changed")
        let engine = FileOperationEngine(trashItem: { item in
            try Data("external update".utf8).write(to: item)
            try FileManager().moveItem(at: item, to: changed)
            try Data("new occupant".utf8).write(to: item)
            return changed
        }, recoveryDirectory: root.appendingPathComponent("Journal"))
        let result = await engine.perform(.trash([source]))
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(source), "new occupant"); XCTAssertEqual(try read(changed), "external update")
        XCTAssertTrue(result.error?.contains(changed.path) == true)
        try assertJournal(root, source: "original")
    }
    func testUndoRestoreDetectsChangeAfterValidationWithoutAdoptingIt() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), destination = root.appendingPathComponent("Destination/item")
        let engine = engine(root, mutate: { event, item, to in
            if event == .move, item.deletingLastPathComponent().lastPathComponent == "Destination", to?.deletingLastPathComponent().lastPathComponent == "Source" {
                try Data("external update".utf8).write(to: item)
            }
        })
        let move = await engine.perform(.move([source], to: destination.deletingLastPathComponent())); XCTAssertNil(move.error)
        let result = await engine.undo()
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(source), "external update")
        let title = await engine.undoTitle; XCTAssertNotNil(title)
        try assertJournal(root, source: "original")
    }
    func testRollbackBackupChangedAfterValidationIsNotLostOrUsedAsSuccess() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), destination = try file(root, "Destination/item", "previous")
        let engine = engine(root, mutate: { event, item, to in
            if event == .move, item.deletingLastPathComponent().lastPathComponent == "Trash", to?.deletingLastPathComponent().lastPathComponent == "Destination" {
                try Data("external update".utf8).write(to: item)
            }
        }, failAfterCommit: true)
        let result = await engine.perform(.copy([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(source), "original"); XCTAssertEqual(try read(destination), "external update")
        XCTAssertTrue(result.error?.contains("Recovery also stopped") == true)
        try assertJournal(root, source: "original", previous: "previous")
    }
    func testDirectoryContentsAndSymbolicLinksMustMatchBeforeAnyReplacement() async throws {
        for damage in ["bytes", "link", "missing"] {
            let root = try fixture(), source = root.appendingPathComponent("Source/Folder"), destination = root.appendingPathComponent("Destination/Folder")
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            try file(source, "data", "original"); try file(destination, "old", "previous")
            try fm.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "data")
            let engine = FileOperationEngine(trashItem: { _ in
                XCTFail("Mismatching tree must not replace anything")
                throw FileOperationError("Unexpected Trash")
            }, volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in }, recoveryDirectory: root.appendingPathComponent("Journal"), copyItem: { from, to in
                try FileManager().copyItem(at: from, to: to)
                if to.lastPathComponent.hasPrefix(".explorer-staging-") {
                    switch damage {
                    case "bytes": try Data("corrupt!".utf8).write(to: to.appendingPathComponent("data"))
                    case "link":
                        try FileManager().removeItem(at: to.appendingPathComponent("link"))
                        try FileManager().createSymbolicLink(atPath: to.appendingPathComponent("link").path, withDestinationPath: "else")
                    default: try FileManager().removeItem(at: to.appendingPathComponent("data"))
                    }
                }
            })
            let result = await engine.perform(.copy([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertNotNil(result.error); XCTAssertTrue(result.error?.contains("does not match") == true)
            XCTAssertEqual(try read(source.appendingPathComponent("data")), "original")
            XCTAssertEqual(try read(destination.appendingPathComponent("old")), "previous")
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: source.appendingPathComponent("link").path), "data")
        }
    }

    func testModifiedSourceKeepsTheCompletedSnapshotInsteadOfDeletingIt() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), target = root.appendingPathComponent("Destination/item")
        let engine = FileOperationEngine(trashItem: { _ in throw FileOperationError("Unexpected Trash") },
            volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in }, recoveryDirectory: root.appendingPathComponent("Journal"), copyItem: { from, to in
                try FileManager().copyItem(at: from, to: to)
                if to.lastPathComponent.hasPrefix(".explorer-staging-") { try Data("external update".utf8).write(to: from) }
            })
        let result = await engine.perform(.copy([source], to: target.deletingLastPathComponent()))
        XCTAssertNotNil(result.error); XCTAssertEqual(try read(source), "external update")
        let staged = try XCTUnwrap(fm.contentsOfDirectory(at: target.deletingLastPathComponent(), includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try read(staged), "original")
        try assertJournal(root, source: "original")
    }
    func testChangedStagingAfterValidationIsRetainedInsteadOfCleanedUp() async throws {
        let root = try fixture(), source = try file(root, "Source/item", "original"), target = try file(root, "Destination/item", "previous")
        let engine = engine(root, mutate: { event, item, _ in
            if event == .trash, item.deletingLastPathComponent().lastPathComponent == "Destination" {
                let staged = try FileManager().contentsOfDirectory(at: item.deletingLastPathComponent(), includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix(".explorer-staging-") }!
                try Data("external staging".utf8).write(to: staged)
            }
        })
        let result = await engine.perform(.copy([source], to: target.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(result.error); XCTAssertEqual(try read(source), "original"); XCTAssertEqual(try read(target), "previous")
        let staged = try XCTUnwrap(fm.contentsOfDirectory(at: target.deletingLastPathComponent(), includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix(".explorer-staging-") })
        XCTAssertEqual(try read(staged), "external staging")
        XCTAssertTrue(result.error?.contains(staged.resolvingSymlinksInPath().path) == true)
        try assertJournal(root, source: "original", previous: "previous")
    }
    func testLargeTransferValidationCost() async throws {
        guard ProcessInfo.processInfo.environment["EXPLORER_INTEGRITY_BENCHMARK"] == "1" else {
            throw XCTSkip("Set EXPLORER_INTEGRITY_BENCHMARK=1 for the bounded 64 MiB timing sample")
        }
        let root = try fixture(), source = root.appendingPathComponent("Source/large.bin")
        try Data().write(to: source)
        let writer = try FileHandle(forWritingTo: source)
        var block = Data(count: 1_048_576)
        block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        for _ in 0..<64 { try writer.write(contentsOf: block) }
        try writer.synchronize(); try writer.close()
        let raw = root.appendingPathComponent("Aside/raw.bin")
        let start = ContinuousClock.now
        try fm.copyItem(at: source, to: raw)
        let rawDuration = start.duration(to: .now)
        let application = engine(root)
        let checkedStart = ContinuousClock.now
        let result = await application.perform(.copy([source], to: root.appendingPathComponent("Destination")))
        let checkedDuration = checkedStart.duration(to: .now)
        XCTAssertNil(result.error)
        let output = try XCTUnwrap(result.completed.first)
        func hash(_ url: URL) throws -> String {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            var digest = SHA256()
            while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty { digest.update(data: bytes) }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        }
        let sourceHash = try hash(source)
        XCTAssertEqual(try hash(output), sourceHash); XCTAssertEqual(try hash(raw), sourceHash)
        print("INTEGRITY_TIMING bytes=67108864 rawFileManager=\(rawDuration) checkedEngineWithRecovery=\(checkedDuration) sha256=\(sourceHash)")
    }

    func testDirectoryChildUpdateAfterMoveValidationKeepsTheUpdatedTreeAndOriginalBackup() async throws {
        let root = try fixture(), source = root.appendingPathComponent("Source/Folder"), target = root.appendingPathComponent("Destination/Folder")
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        try file(source, "data", "original"); try file(target, "old", "previous")
        let engine = engine(root, mutate: { event, from, _ in
            if event == .move, from.deletingLastPathComponent().lastPathComponent == "Source" {
                try Data("external nested update".utf8).write(to: from.appendingPathComponent("data"))
            }
        })
        let result = await engine.perform(.move([source], to: target.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(result.error); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try read(target.appendingPathComponent("data")), "external nested update")
        let entry = try XCTUnwrap(RecoveryJournal.entries(in: root.appendingPathComponent("Journal")).first)
        let record = root.appendingPathComponent("Journal/" + entry.id.uuidString)
        XCTAssertEqual(try read(record.appendingPathComponent("source-0/data")), "original")
        XCTAssertEqual(try read(record.appendingPathComponent("previous-destination/old")), "previous")
        let output = try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
        XCTAssertEqual(try read(output.appendingPathComponent(entry.id.uuidString + "/source-0/data")), "original")
        XCTAssertEqual(try read(target.appendingPathComponent("data")), "external nested update")
    }

}
