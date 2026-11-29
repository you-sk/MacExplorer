import XCTest
import Darwin
@testable import ExplorerCore

@MainActor final class RecoveryStorageTests: XCTestCase {
    private let fm = FileManager.default
    private func fixture() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-recovery-storage-\(UUID())").resolvingSymlinksInPath()
        for path in ["Journal", "Exports", "Trash"] { try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true) }
        addTeardownBlock { try? FileManager().removeItem(at: root) }; return root
    }
    private func record(_ root: URL) throws -> URL {
        let original = root.appendingPathComponent("元 %@ 100%.txt")
        try Data("AAAA".utf8).write(to: original)
        let transaction = try RecoveryTransaction(root: root.appendingPathComponent("Journal"), operation: "Copy", sources: [original], destination: root.appendingPathComponent("転送先"), checkpoint: { _ in })
        _ = try transaction.preserve(original, name: "source-0"); try transaction.advance("protected")
        return transaction.directory
    }
    private func receipt(_ root: URL, _ record: URL) throws -> RecoveryStorage.ExportReceipt {
        try RecoveryStorage.export(record: record, in: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
    }
    private func trash(_ root: URL) -> @Sendable (URL) throws -> URL {
        { source in let target = root.appendingPathComponent("Trash/\(source.lastPathComponent)"); try FileManager().moveItem(at: source, to: target); return target }
    }
    func testInventoryShowsHealthyAndMalformedRecordsIndependentlyAndCountsAllBytes() throws {
        let root = try fixture(), good = try record(root), bad = root.appendingPathComponent("Journal/\(UUID())")
        try fm.createDirectory(at: bad, withIntermediateDirectories: false)
        try Data("{broken}".utf8).write(to: bad.appendingPathComponent("operation.json"))
        try Data("partial".utf8).write(to: good.appendingPathComponent("unrecorded-partial"))
        let records = try RecoveryStorage.records(in: root.appendingPathComponent("Journal"))
        XCTAssertEqual(records.count, 2)
        let valid = try XCTUnwrap(records.first { $0.directory.lastPathComponent == good.lastPathComponent })
        XCTAssertTrue(valid.canExport); XCTAssertEqual(valid.entry?.sources.first?.lastPathComponent, "元 %@ 100%.txt")
        let manifestBytes = try Data(contentsOf: good.appendingPathComponent("operation.json")).count
        XCTAssertEqual(valid.bytes, Int64(manifestBytes + 4 + 7))
        let broken = try XCTUnwrap(records.first { $0.directory.lastPathComponent == bad.lastPathComponent })
        XCTAssertFalse(broken.canExport); XCTAssertNotNil(broken.issue); XCTAssertEqual(broken.bytes, 8)
        XCTAssertThrowsError(try receipt(root, bad)); XCTAssertTrue(fm.fileExists(atPath: bad.path))
    }
    func testVerifiedExportIncludesPartialDataAndRetirementIsOnlyAMoveToOwnedTrash() throws {
        let root = try fixture(), folder = try record(root)
        try Data("partial kept".utf8).write(to: folder.appendingPathComponent("unrecorded"))
        let result = try receipt(root, folder)
        XCTAssertTrue(fm.fileExists(atPath: folder.path))
        let saved = result.exportDirectory.appendingPathComponent(folder.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: saved.appendingPathComponent("unrecorded")), Data("partial kept".utf8))
        let parked = try RecoveryStorage.moveToTrash(result, trash: trash(root))
        XCTAssertFalse(fm.fileExists(atPath: folder.path)); XCTAssertTrue(fm.fileExists(atPath: parked.path))
        XCTAssertEqual(try Data(contentsOf: parked.appendingPathComponent("source-0")), Data("AAAA".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("元 %@ 100%.txt")), Data("AAAA".utf8))
        XCTAssertEqual(try Data(contentsOf: saved.appendingPathComponent("source-0")), Data("AAAA".utf8))
        XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: trash(root)))
    }
    func testSameSizeExternalUpdatesWithRestoredModificationDateBlockRetirement() throws {
        for editExport in [false, true] {
            let root = try fixture(), folder = try record(root), result = try receipt(root, folder)
            let target = (editExport ? result.exportDirectory.appendingPathComponent(folder.lastPathComponent) : folder).appendingPathComponent("source-0")
            let modified = try XCTUnwrap(fm.attributesOfItem(atPath: target.path)[.modificationDate] as? Date)
            try Data("BBBB".utf8).write(to: target); try fm.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
            XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: trash(root)))
            XCTAssertEqual(try Data(contentsOf: target), Data("BBBB".utf8)); XCTAssertTrue(fm.fileExists(atPath: folder.path))
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Trash").path).isEmpty)
        }
    }
    func testMissingExportOrSavedPayloadBlocksRetirementWithoutTouchingOtherData() throws {
        for missingExport in [false, true] {
            let root = try fixture(), folder = try record(root), result = try receipt(root, folder)
            let target = missingExport ? result.exportDirectory : folder.appendingPathComponent("source-0")
            try fm.moveItem(at: target, to: root.appendingPathComponent("offline-aside"))
            XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: trash(root)))
            XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("offline-aside").path)); XCTAssertTrue(fm.fileExists(atPath: folder.path))
        }
    }
    func testTrashRefusalKeepsOriginalAndExportAndDoesNotReportSuccess() throws {
        let root = try fixture(), folder = try record(root), result = try receipt(root, folder)
        XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: { _ in throw CocoaError(.fileWriteNoPermission) }))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("source-0")), Data("AAAA".utf8))
        XCTAssertTrue(fm.fileExists(atPath: result.exportDirectory.path))
        XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: { $0 }))
    }
    func testChangesAfterTrashAreKeptAndReportedAlongsideTheExport() throws {
        let root = try fixture(), folder = try record(root), result = try receipt(root, folder)
        let parked = root.appendingPathComponent("Trash/\(folder.lastPathComponent)")
        XCTAssertThrowsError(try RecoveryStorage.moveToTrash(result, trash: { source in
            try FileManager().moveItem(at: source, to: parked)
            try Data("BBBB".utf8).write(to: parked.appendingPathComponent("source-0")); return parked
        })) { error in
            let failure = OperationFailure.capture(error)
            XCTAssertEqual(failure.locations.map(\.label), ["Recovery files", "Trash location", "Export destination"])
        }
        XCTAssertEqual(try Data(contentsOf: parked.appendingPathComponent("source-0")), Data("BBBB".utf8))
        XCTAssertEqual(try Data(contentsOf: result.exportDirectory.appendingPathComponent(folder.lastPathComponent + "/source-0")), Data("AAAA".utf8))
    }
    func testOutOfSpaceOrCorruptExportNeverCreatesACleanupReceipt() throws {
        for corrupt in [false, true] {
            let root = try fixture(), folder = try record(root)
            XCTAssertThrowsError(try RecoveryStorage.export(record: folder, in: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"), copy: { source, target in
                try FileManager().copyItem(at: source, to: target)
                if corrupt { try Data("BBBB".utf8).write(to: target.appendingPathComponent("source-0")) }
                else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)) }
            }))
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("source-0")), Data("AAAA".utf8))
            XCTAssertFalse(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Exports").path).isEmpty)
        }
    }
    func testSourceChangeDuringExportIsDetectedAndBothVersionsRemainAvailable() throws {
        let root = try fixture(), folder = try record(root)
        XCTAssertThrowsError(try RecoveryStorage.export(record: folder, in: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"), copy: { source, target in
            try FileManager().copyItem(at: source, to: target)
            try Data("BBBB".utf8).write(to: source.appendingPathComponent("source-0"))
        }))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("source-0")), Data("BBBB".utf8))
        let output = try XCTUnwrap(fm.contentsOfDirectory(at: root.appendingPathComponent("Exports"), includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(folder.lastPathComponent + "/source-0")), Data("AAAA".utf8))
    }
    func testSymlinksAreCopiedAsLinksWithoutCountingOrTouchingTheirExternalTargets() throws {
        let root = try fixture(), folder = try record(root), outside = root.appendingPathComponent("outside")
        try Data(repeating: 7, count: 1024 * 1024).write(to: outside)
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: outside.path)
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("broken-link").path, withDestinationPath: root.appendingPathComponent("missing").path)
        let info = try XCTUnwrap(RecoveryStorage.records(in: root.appendingPathComponent("Journal")).first)
        XCTAssertLessThan(try XCTUnwrap(info.bytes), 1024 * 1024)
        let result = try receipt(root, folder), parked = try RecoveryStorage.moveToTrash(result, trash: trash(root))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: parked.appendingPathComponent("link").path), outside.path)
        XCTAssertEqual(try Data(contentsOf: outside).count, 1024 * 1024)
    }
    func testMalformedUnsafeEmptyUnknownAndLinkedManifestsStayInReview() throws {
        for kind in ["missing", "unsafe", "empty", "unknown", "manifest-link", "record-link"] {
            let root = try fixture(), folder = try record(root), manifest = folder.appendingPathComponent("operation.json")
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
            if kind == "unsafe" { json["savedItems"] = ["../outside"] }
            if kind == "empty" { json["savedItems"] = [] }
            if kind == "unknown" { json["phase"] = "unknown-success" }
            try JSONSerialization.data(withJSONObject: json).write(to: manifest)
            if kind == "missing" { try fm.removeItem(at: manifest) }
            if kind == "manifest-link" {
                let outside = root.appendingPathComponent("outside-manifest"); try fm.moveItem(at: manifest, to: outside)
                try fm.createSymbolicLink(at: manifest, withDestinationURL: outside)
            }
            if kind == "record-link" {
                let outside = root.appendingPathComponent("outside-record"); try fm.moveItem(at: folder, to: outside)
                try fm.createSymbolicLink(at: folder, withDestinationURL: outside)
            }
            let info = try XCTUnwrap(RecoveryStorage.records(in: root.appendingPathComponent("Journal")).first)
            XCTAssertFalse(info.canExport); XCTAssertNotNil(info.issue)
            XCTAssertThrowsError(try receipt(root, folder))
            XCTAssertTrue(fm.fileExists(atPath: folder.path))
        }
    }
    func testExportInsideRecoveryOrUnrelatedRecordIsRejected() throws {
        let root = try fixture(), folder = try record(root)
        XCTAssertThrowsError(try RecoveryStorage.export(record: folder, in: root.appendingPathComponent("Journal"), to: folder))
        XCTAssertThrowsError(try RecoveryStorage.export(record: root.appendingPathComponent("Source"), in: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports")))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Exports").path).isEmpty)
    }
    func testMissingStorageIsAbsentWhilePermissionFailureIsNotAnEmptySuccess() throws {
        let root = try fixture()
        XCTAssertTrue(try RecoveryStorage.records(in: root.appendingPathComponent("NeverCreated/Recovery")).isEmpty)
        let journal = root.appendingPathComponent("Journal"), folder = try record(root)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journal.path) }
        XCTAssertThrowsError(try RecoveryStorage.records(in: journal))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journal.path)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("source-0")), Data("AAAA".utf8))
    }
    func testReceiptMetadataAndUsageReflectTheVersionActuallyExported() throws {
        let root = try fixture(), folder = try record(root), manifest = folder.appendingPathComponent("operation.json")
        _ = try RecoveryStorage.records(in: root.appendingPathComponent("Journal"))
        var entry = try JSONDecoder().decode(RecoveryJournal.Entry.self, from: Data(contentsOf: manifest))
        entry.phase = "staged"; try JSONEncoder().encode(entry).write(to: manifest)
        try Data("longer externally updated copy".utf8).write(to: folder.appendingPathComponent("source-0"))
        let result = try receipt(root, folder)
        XCTAssertEqual(result.record.entry?.phase, "staged")
        XCTAssertEqual(result.record.bytes, Int64(try Data(contentsOf: manifest).count + Data("longer externally updated copy".utf8).count))
        XCTAssertTrue(result.record.canExport)
    }
    func testFinderMetadataIsMeasuredButNotTreatedAsABrokenRecoveryRecord() throws {
        let root = try fixture(), metadata = root.appendingPathComponent("Journal/.DS_Store")
        try Data("finder metadata".utf8).write(to: metadata)
        let records = try RecoveryStorage.records(in: root.appendingPathComponent("Journal"))
        let info = try XCTUnwrap(records.first)
        XCTAssertTrue(info.isAuxiliary); XCTAssertNil(info.issue); XCTAssertFalse(info.canExport)
        XCTAssertEqual(info.bytes, 15)
        XCTAssertThrowsError(try receipt(root, metadata))
        XCTAssertEqual(try Data(contentsOf: metadata), Data("finder metadata".utf8))
    }
}
