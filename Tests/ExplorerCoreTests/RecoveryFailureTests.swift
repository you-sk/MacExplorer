import XCTest
import Darwin
@testable import ExplorerCore

@MainActor
final class RecoveryFailureTests: XCTestCase {
    private let fm = FileManager.default
    private func fixture() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-recovery-failure-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        for name in ["Journal", "Exports", "Destination"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func record(_ root: URL) throws -> RecoveryTransaction {
        let source = root.appendingPathComponent("日本語元データ.txt")
        try Data("saved original".utf8).write(to: source)
        let record = try RecoveryTransaction(root: root.appendingPathComponent("Journal"), operation: "Copy", sources: [source], destination: nil, checkpoint: { _ in })
        _ = try record.preserve(source, name: "source-0")
        try record.advance("protected")
        try Data("external update".utf8).write(to: source)
        return record
    }

    func testMalformedMissingAndUnsafeRecordsNeverRemoveSavedOrExternalData() throws {
        for kind in ["json", "identity", "manifest", "payload", "unsafe", "empty"] {
            let root = try fixture(), transaction = try record(root)
            let manifest = transaction.directory.appendingPathComponent("operation.json")
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
            switch kind {
            case "json": try Data("broken json".utf8).write(to: manifest)
            case "manifest": try fm.moveItem(at: manifest, to: transaction.directory.appendingPathComponent("unreadable-record.json"))
            case "payload": try fm.moveItem(at: transaction.directory.appendingPathComponent("source-0"), to: transaction.directory.appendingPathComponent("saved-aside"))
            default:
                if kind == "identity" { json["id"] = UUID().uuidString }
                if kind == "unsafe" { json["savedItems"] = ["../日本語元データ.txt"] }
                if kind == "empty" { json["savedItems"] = [] }
                try JSONSerialization.data(withJSONObject: json).write(to: manifest)
            }
            if ["json", "identity", "manifest"].contains(kind) {
                XCTAssertThrowsError(try RecoveryJournal.entries(in: root.appendingPathComponent("Journal")))
            }
            XCTAssertThrowsError(try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))) { error in
                let detail = OperationFailure.capture(error)
                XCTAssertEqual(detail.key, "Recovery files could not be exported. Saved files were kept.")
                XCTAssertTrue(detail.description.contains(root.appendingPathComponent("Journal").path))
                XCTAssertTrue(detail.description.contains("Export destination"))
            }
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Exports").path).isEmpty)
            let payload = transaction.directory.appendingPathComponent(kind == "payload" ? "saved-aside" : "source-0")
            XCTAssertEqual(try Data(contentsOf: payload), Data("saved original".utf8))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("日本語元データ.txt")), Data("external update".utf8))
            XCTAssertTrue(fm.fileExists(atPath: transaction.directory.path))
        }
    }

    func testExportPermissionDeniedPreservesCopiesAndProvidesBothLocations() throws {
        let root = try fixture(), transaction = try record(root), exports = root.appendingPathComponent("Exports")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: exports.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exports.path) }
        XCTAssertThrowsError(try RecoveryJournal.export(from: root.appendingPathComponent("Journal"), to: exports)) { error in
            let detail = OperationFailure.capture(error)
            XCTAssertTrue(detail.description.contains("Access was denied"))
            XCTAssertEqual(detail.locations.map(\.label), ["Recovery files", "Export destination"])
        }
        XCTAssertEqual(try Data(contentsOf: transaction.directory.appendingPathComponent("source-0")), Data("saved original".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("日本語元データ.txt")), Data("external update".utf8))
    }

    func testSafetyDirectoryPermissionDeniedStopsBeforeMoveOrTrash() async throws {
        let root = try fixture(), source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("Destination/source")
        try Data("source original".utf8).write(to: source)
        try Data("old destination".utf8).write(to: destination)
        let journal = root.appendingPathComponent("Journal")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: journal.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journal.path) }
        let engine = FileOperationEngine(trashItem: { _ in
            XCTFail("Safety-copy failure must occur before any Trash mutation")
            throw FileOperationError("Unexpected Trash")
        }, recoveryDirectory: journal)
        let report = await engine.perform(.move([source], to: destination.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
        XCTAssertNotNil(report.error); XCTAssertNotNil(report.failure)
        XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), Data("source original".utf8))
        XCTAssertEqual(try Data(contentsOf: destination), Data("old destination".utf8))
        let undo = await engine.undoTitle; XCTAssertNil(undo)
    }
    func testCancellationWithSafetyCopiesRemainsCancellationAfterSafeRollback() async throws {
        for phase in ["protected", "staged"] {
            let root = try fixture(), source = root.appendingPathComponent("source")
            let target = root.appendingPathComponent("Destination/source")
            try Data("source original".utf8).write(to: source)
            try Data("old destination".utf8).write(to: target)
            let journal = root.appendingPathComponent("Journal")
            let engine = FileOperationEngine(trashItem: { _ in
                XCTFail("Cancellation at this stage must precede Trash")
                throw FileOperationError("Unexpected Trash")
            }, volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in },
               recoveryDirectory: journal, recoveryCheckpoint: { checkpoint in
                if checkpoint == phase { throw CancellationError() }
            })
            let result = await engine.perform(.copy([source], to: target.deletingLastPathComponent()), resolve: { _ in ConflictResolution(.replace) })
            XCTAssertTrue(result.cancelled); XCTAssertNil(result.error)
            XCTAssertTrue(result.completed.isEmpty); XCTAssertTrue(result.consumedSources.isEmpty)
            XCTAssertEqual(try Data(contentsOf: source), Data("source original".utf8))
            XCTAssertEqual(try Data(contentsOf: target), Data("old destination".utf8))
            XCTAssertFalse(try RecoveryJournal.entries(in: journal).isEmpty)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.deletingLastPathComponent().path), ["source"])
        }
    }

}
