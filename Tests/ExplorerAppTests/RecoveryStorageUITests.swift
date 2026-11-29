import AppKit
import Testing
@testable import ExplorerCore
@testable import ExplorerApp

@Suite(.serialized) @MainActor
struct RecoveryStorageUITests {
    private func fixture() throws -> (URL, URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-recovery-ui-\(UUID())").resolvingSymlinksInPath()
        for path in ["Journal", "Exports", "Trash"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true) }
        let source = root.appendingPathComponent("日本語 %@ 元.txt"); try Data("original".utf8).write(to: source)
        let tx = try RecoveryTransaction(root: root.appendingPathComponent("Journal"), operation: "Move", sources: [source], destination: root.appendingPathComponent("日本語 %@ 先"), checkpoint: { _ in })
        _ = try tx.preserve(source, name: "source-0"); try tx.advance("protected")
        return (root, tx.directory)
    }
    private func controller(_ root: URL) -> (RecoveryStorageController, FileOperationController) {
        let operations = FileOperationController(engine: FileOperationEngine(), pasteboard: NSPasteboard(name: .init("Explorer.RecoveryUI.\(UUID())")), notifications: NotificationCenter())
        let ui = RecoveryStorageController(root: root.appendingPathComponent("Journal"), operations: operations, trash: { source in
            let target = root.appendingPathComponent("Trash/\(source.lastPathComponent)"); try FileManager().moveItem(at: source, to: target); return target
        }, showFolder: { _ in })
        return (ui, operations)
    }
    @Test func inspectionExportAndConfirmedOrganizationUpdateButtonsWithoutChangingOriginals() async throws {
        let (root, folder) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let (ui, operations) = controller(root); defer { ui.close(); operations.pasteboard.clearContents() }
        await ui.task?.value
        #expect(ui.records.count == 1); #expect(ui.exportButton.isEnabled); #expect(!ui.organizeButton.isEnabled)
        let record = try #require(ui.records.first)
        ui.export(record: record, to: root.appendingPathComponent("Exports")); #expect(operations.busy)
        await ui.task?.value
        #expect(!operations.busy); #expect(ui.organizeButton.isEnabled)
        let receipt = try #require(ui.receipts[record.directory.path])
        let resource = try #require(L10n.bundle.url(forResource: "ja", withExtension: "lproj"))
        let japanese = try #require(Bundle(url: resource))
        let strings = RecoveryStoragePresentation(bundle: japanese)
        let detail = strings.detail(record, receipt: receipt)
        #expect(detail.contains("日本語 %@ 元.txt")); #expect(detail.contains("保全日時")); #expect(detail.contains("論理サイズ"))
        #expect(detail.contains("元と転送先の利用可否は未検査"))
        let confirm = strings.confirmation(record, receipt: receipt)
        #expect(confirm.buttons.map(\.title) == ["キャンセル", "ゴミ箱に入れる"])
        #expect(confirm.buttons[0].keyEquivalent == "\r"); #expect(confirm.buttons[1].keyEquivalent != "\r")
        let scroll = try #require(confirm.accessoryView as? NSScrollView)
        let text = try #require(scroll.documentView as? NSTextView)
        #expect(text.string.contains(receipt.exportDirectory.path)); #expect(confirm.informativeText.contains("空き容量は増えません"))
        #expect(japanese.localizedString(forKey: "Close", value: nil, table: nil) == "閉じる")
        // Cancelling the confirmation invokes no core action.
        #expect(FileManager.default.fileExists(atPath: folder.path))
        ui.organize(record: record, receipt: receipt); await ui.task?.value
        #expect(ui.records.isEmpty); #expect(!operations.busy); #expect(!ui.organizeButton.isEnabled)
        #expect(try Data(contentsOf: root.appendingPathComponent("日本語 %@ 元.txt")) == Data("original".utf8))
        #expect(try Data(contentsOf: receipt.exportDirectory.appendingPathComponent(folder.lastPathComponent + "/source-0")) == Data("original".utf8))
    }
    @Test func externalUpdatesInvalidateReceiptAndFailureCannotLookLikeCompletion() async throws {
        let (root, folder) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let (ui, operations) = controller(root); defer { ui.close(); operations.pasteboard.clearContents() }; await ui.task?.value
        let record = try #require(ui.records.first)
        ui.export(record: record, to: root.appendingPathComponent("Exports")); await ui.task?.value
        let receipt = try #require(ui.receipts[record.directory.path])
        try Data("external".utf8).write(to: folder.appendingPathComponent("source-0"))
        ui.organize(record: record, receipt: receipt); await ui.task?.value
        #expect(ui.records.count == 1); #expect(!ui.organizeButton.isEnabled); #expect(!ui.exportButton.isEnabled); #expect(!operations.busy)
        #expect(try Data(contentsOf: folder.appendingPathComponent("source-0")) == Data("external".utf8))
        #expect(!ui.status.stringValue.contains("moved to Trash"))
        ui.reload(); await ui.task?.value
        #expect(!ui.organizeButton.isEnabled)
    }
    @Test func busyLeaseBlocksOtherOperationsAndMalformedRowsCannotBeExported() async throws {
        let (root, _) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let bad = root.appendingPathComponent("Journal/\(UUID())"); try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: false)
        try Data("{bad}".utf8).write(to: bad.appendingPathComponent("operation.json"))
        let (ui, operations) = controller(root); defer { ui.close(); operations.pasteboard.clearContents() }; await ui.task?.value
        let badRow = try #require(ui.records.firstIndex { $0.issue != nil })
        ui.table.selectRowIndexes(IndexSet(integer: badRow), byExtendingSelection: false)
        #expect(!ui.exportButton.isEnabled); #expect(!ui.organizeButton.isEnabled)
        let acquired = operations.beginRecoveryWork(); #expect(acquired)
        let second = operations.beginRecoveryWork(); #expect(!second)
        let window = try #require(ui.window)
        operations.run(.newFolder(in: root, name: "must-not-exist"), window: window)
        operations.cancel(); #expect(operations.busy)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("must-not-exist").path))
        operations.endRecoveryWork(status: "test finished"); #expect(!operations.busy)
    }
    @Test func longLiteralPathsRemainCopyableInABoundedConfirmation() throws {
        let (root, folder) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let manifest = folder.appendingPathComponent("operation.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        let literal = "/日本語 %@/" + String(repeating: "長いパス", count: 600)
        json["sources"] = [URL(fileURLWithPath: literal).absoluteString]
        try JSONSerialization.data(withJSONObject: json).write(to: manifest)
        let records = try RecoveryStorage.records(in: root.appendingPathComponent("Journal"))
        let record = try #require(records.first)
        let receipt = try RecoveryStorage.export(record: folder, in: root.appendingPathComponent("Journal"), to: root.appendingPathComponent("Exports"))
        let alert = RecoveryStoragePresentation().confirmation(record, receipt: receipt)
        let scroll = try #require(alert.accessoryView as? NSScrollView)
        let text = try #require(scroll.documentView as? NSTextView)
        #expect(scroll.frame.height <= 240); #expect(text.isSelectable); #expect(!text.isEditable)
        #expect(text.string.contains(literal)); #expect(alert.buttons[0].keyEquivalent == "\r")
    }
}
