import Foundation
import AppKit
import ExplorerCore

struct RecoveryStoragePresentation {
    let strings: OperationPresentation
    init(bundle: Bundle = L10n.bundle) { strings = OperationPresentation(bundle: bundle) }
    func size(_ value: Int64?) -> String {
        value.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? strings.text("Unknown")
    }
    func state(_ record: RecoveryStorage.Record) -> String {
        if record.isAuxiliary { return strings.text("Auxiliary metadata; not a recovery record") }
        if record.issue != nil { return strings.text("Needs review") }
        return strings.text("Saved copies available; not restored")
    }
    func phase(_ value: String) -> String {
        if value.hasPrefix("saved-") { return strings.text("A safety copy was saved") }
        let titles = ["protected": "Safety copies saved", "staged": "Transfer was being prepared", "destination-trashed": "Previous destination was moved to Trash",
                      "source-trashed": "Original was moved to Trash", "rename-staged": "Rename was being prepared", "committed": "Transfer was recorded",
                      "undo-committed": "Undo step was recorded", "completed": "Operation was marked completed", "prepared": "Safety copies were being prepared"]
        return titles[value].map(strings.text) ?? strings.text("Unknown state")
    }
    func detail(_ record: RecoveryStorage.Record, receipt: RecoveryStorage.ExportReceipt?) -> String {
        var lines = [strings.text("Recovery record") + ": " + record.directory.lastPathComponent]
        if let entry = record.entry {
            lines += [strings.text("Operation") + ": " + strings.title(entry.operation),
                      strings.text("Saved at") + ": " + entry.created.formatted(date: .abbreviated, time: .standard),
                      strings.text("Recorded state") + ": " + phase(entry.phase),
                      strings.text("Original locations") + ":\n" + entry.sources.map(\.path).joined(separator: "\n"),
                      strings.text("Destination") + ": " + (entry.destination?.path ?? strings.text("None"))]
        }
        lines += [strings.text("Logical size") + ": " + size(record.bytes),
                  strings.text("Saved storage") + ": " + record.directory.path,
                  strings.text("Original and destination availability has not been checked. Exporting does not restore the original locations.")]
        if let receipt { lines.append(strings.text("Verified export") + ": " + receipt.exportDirectory.path) }
        if record.isAuxiliary { lines.append(strings.text("Finder metadata is included in usage but cannot be organized here.")) }
        if let issue = record.issue { lines.append(strings.failure(issue)) }
        return lines.joined(separator: "\n\n")
    }
    @MainActor func confirmation(_ record: RecoveryStorage.Record, receipt: RecoveryStorage.ExportReceipt) -> NSAlert {
        let alert = NSAlert(); alert.alertStyle = .warning
        alert.messageText = strings.text("Move this recovery record to Trash?")
        alert.informativeText = strings.text("Only this saved record will move to Trash. Original files and the verified export stay in place. Trash does not free space until you empty it yourself. Nothing is deleted automatically.")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 220))
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false; text.isSelectable = true; text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        text.font = .systemFont(ofSize: 12); text.string = detail(record, receipt: receipt)
        text.setAccessibilityLabel(strings.text("Recovery record to organize"))
        scroll.documentView = text; alert.accessoryView = scroll
        alert.addButton(withTitle: strings.text("Cancel"))
        alert.addButton(withTitle: strings.text("Move to Trash"))
        alert.buttons.last?.hasDestructiveAction = true
        // AppKit assigns Escape to an English “Cancel” button automatically.
        // Make the safe Return default explicit in every localization.
        alert.layout()
        let cancel = alert.buttons[0]
        cancel.keyEquivalent = "\r"; cancel.keyEquivalentModifierMask = []
        alert.buttons[1].keyEquivalent = ""
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
        return alert
    }
}
