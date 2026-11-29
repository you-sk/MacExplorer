import AppKit
import ExplorerCore

enum FileAction: String, CaseIterable {
    case cut, copy, paste, move, rename, newFolder, trash, compress, extract, properties, undo, cancel
    var title: String {
        switch self {
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .move: "Move to Folder…"
        case .rename: "Rename…"
        case .newFolder: "New Folder…"
        case .trash: "Move to Trash"
        case .compress: "Compress to ZIP"
        case .extract: "Extract All…"
        case .properties: "Properties"
        case .undo: "Undo"
        case .cancel: "Cancel Operation"
        }
    }
}

@MainActor
final class FileOperationController {
    static let shared = FileOperationController()
    static let changed = Notification.Name("ExplorerFileOperationsChanged")
    static let finished = Notification.Name("ExplorerFileOperationsFinished")
    private let engine: FileOperationEngine
    let pasteboard: NSPasteboard
    let notifications: NotificationCenter
    private var task: Task<Void, Never>?
    private var cutChangeCount: Int?
    private var cutURLs: [URL] = []
    private var clipboardTimer: Timer?
    private(set) var busy = false
    private(set) var recoveryBusy = false
    private(set) var statusText = ""
    private(set) var undoTitle: String?
    var canPaste: Bool { !busy && !clipboardURLs.isEmpty }
    var cutPaths: Set<String> {
        guard cutChangeCount == pasteboard.changeCount else { return [] }
        return Set(cutURLs.map(\.path))
    }
    static func itemPath(_ url: URL) -> String {
        let item = url.standardizedFileURL
        return item.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(item.lastPathComponent).path
    }
    private var clipboardURLs: [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter(\.isFileURL)
    }
    init(engine: FileOperationEngine = FileOperationEngine(recoveryDirectory: RecoveryJournal.applicationDirectory),
         pasteboard: NSPasteboard = .general, notifications: NotificationCenter = .default) {
        self.engine = engine; self.pasteboard = pasteboard; self.notifications = notifications
        // NSPasteboard has no change notification. Poll only while a cut is pending.
    }
    private func notify() { notifications.post(name: Self.changed, object: nil) }
    func copy(_ urls: [URL], cut: Bool) {
        guard !busy, !urls.isEmpty else { return }
        pasteboard.clearContents(); pasteboard.writeObjects(urls as [NSURL])
        cutURLs = cut ? urls : []; cutChangeCount = cut ? pasteboard.changeCount : nil
        clipboardTimer?.invalidate(); clipboardTimer = nil
        if cut {
            clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.cutChangeCount != self.pasteboard.changeCount { self.clearCut() }
                }
            }
        }
        statusText = cut ? L10n.format("%ld cut · Paste to move", urls.count) : L10n.format("%ld copied", urls.count)
        notify()
    }
    func beginRecoveryWork() -> Bool {
        guard !busy else { return false }
        busy = true; recoveryBusy = true; statusText = L10n.text("Checking recovery files…"); notify(); return true
    }
    func endRecoveryWork(status: String) {
        guard recoveryBusy else { return }
        recoveryBusy = false; busy = false; statusText = status; notify()
    }
    func recoveryExportFinished(succeeded: Bool) {
        statusText = L10n.text(succeeded ? "Recovery files exported" : "Recovery export failed")
        notify()
    }
    func clearCut() {
        cutURLs = []; cutChangeCount = nil; clipboardTimer?.invalidate(); clipboardTimer = nil; statusText = ""; notify()
    }
    func paste(into folder: URL, window: NSWindow) {
        let urls = clipboardURLs
        guard !busy, !urls.isEmpty else { return }
        let cut = cutChangeCount == pasteboard.changeCount
        let clipboardVersion = pasteboard.changeCount
        run(cut ? .move(urls, to: folder) : .copy(urls, to: folder), window: window) { [weak self] report in
            guard let self, cut, self.cutChangeCount == clipboardVersion,
                  self.pasteboard.changeCount == clipboardVersion else { return }
            let remaining = Self.remainingCutURLs(urls, after: report)
            if remaining.isEmpty {
                self.pasteboard.clearContents(); self.clearCut()
            } else if remaining.count != urls.count { self.copy(remaining, cut: true) }
        }
    }
    static func remainingCutURLs(_ urls: [URL], after report: OperationReport) -> [URL] {
        let consumed = Set(report.consumedSources.map(itemPath))
        return urls.filter { !consumed.contains(itemPath($0)) }
    }
    func cancel() {
        guard !recoveryBusy else { return }
        guard busy else { clearCut(); return }
        task?.cancel(); statusText = L10n.text("Cancelling after the current item…"); notify()
    }
    func run(_ operation: FileOperation, window: NSWindow, completion: ((OperationReport) -> Void)? = nil) {
        // Sheet completion handlers run just before AppKit detaches the sheet.
        // The queued Task starts after that handler returns.
        guard !busy else { return }
        busy = true; statusText = L10n.format("Preparing %@…", OperationPresentation().title(operation.title)); notify()
        task = Task {
            let report = await engine.perform(operation, resolve: { [weak self, weak window] conflict in
                guard let self, let window else { return ConflictResolution(.cancel) }
                return await self.resolve(conflict, window: window)
            }, progress: { [weak self] progress in await self?.showProgress(progress) })
            undoTitle = await engine.undoTitle
            busy = false; task = nil; completion?(report)
            finish(report, title: operation.title, window: window)
        }
    }
    func undo(window: NSWindow) {
        guard !busy, undoTitle != nil, window.attachedSheet == nil else { return }
        busy = true; statusText = L10n.text("Checking items for undo…"); notify()
        task = Task {
            let report = await engine.undo(progress: { [weak self] progress in await self?.showProgress(progress) })
            undoTitle = await engine.undoTitle; busy = false; task = nil
            finish(report, title: "Undo", window: window)
        }
    }
    private func showProgress(_ progress: OperationProgress) {
        statusText = L10n.format("%@ · %ld of %ld · %@", OperationPresentation().title(progress.title), progress.index, progress.total, progress.item); notify()
    }
    static func resultStatus(_ report: OperationReport, title: String, bundle: Bundle = L10n.bundle) -> String {
        OperationPresentation(bundle: bundle).status(report, title: title)
    }

    static func failureAlert(_ report: OperationReport, title: String, bundle: Bundle = L10n.bundle) -> NSAlert {
        let strings = OperationPresentation(bundle: bundle)
        let alert = NSAlert(); alert.alertStyle = .warning
        alert.messageText = strings.format("%@ couldn’t finish", strings.title(title))
        if let detail = report.failure { alert.informativeText = strings.failure(detail) }
        else if let error = report.error { alert.informativeText = strings.format("System details: %@", error) }
        if !report.completed.isEmpty {
            alert.informativeText += "\n\n" + strings.text(title == "Undo"
                ? "Some steps were already undone." : "Completed items are still available in Undo.")
        }
        alert.addButton(withTitle: strings.text("OK"))
        return alert
    }

    private func finish(_ report: OperationReport, title: String, window: NSWindow) {
        statusText = Self.resultStatus(report, title: title)
        notify()
        notifications.post(name: Self.finished, object: nil,
                                        userInfo: ["completed": report.completed, "metadataOnly": report.metadataOnly])
        if report.error != nil { Self.failureAlert(report, title: title).beginSheetModal(for: window) }
    }

    private func resolve(_ conflict: FileConflict, window: NSWindow) async -> ConflictResolution {
        guard !Task.isCancelled else { return ConflictResolution(.cancel) }
        let alert = Self.conflictAlert(conflict)
        let response = await alert.beginSheetModal(for: window)
        let choice: ConflictChoice
        switch response {
        case .alertFirstButtonReturn: choice = .keepBoth
        case .alertSecondButtonReturn: choice = .replace
        case .alertThirdButtonReturn: choice = .skip
        default: choice = .cancel
        }
        return ConflictResolution(choice, applyToAll: alert.suppressionButton?.state == .on)
    }

    static func conflictAlert(_ conflict: FileConflict, bundle: Bundle = L10n.bundle) -> NSAlert {
        let strings = OperationPresentation(bundle: bundle)
        let alert = NSAlert(); alert.alertStyle = .warning
        alert.messageText = strings.format("“%@” already exists", conflict.destination.lastPathComponent)
        alert.informativeText = strings.format("From: %@\nTo: %@", conflict.source.path, conflict.destination.path) + "\n\n" +
            strings.text(conflict.destinationIsDirectory ? "Replace sends the entire existing folder to Trash; folders are not merged." : "Replace sends the existing item to Trash so it can be restored with Undo.")
        // Keep Both is the safe default. Escape cancels the remaining batch.
        ["Keep Both", "Replace", "Skip", "Cancel"].forEach { alert.addButton(withTitle: strings.text($0)) }
        alert.buttons[3].keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true; alert.suppressionButton?.title = strings.text("Apply to all remaining conflicts")
        return alert
    }

    static func nameAlert(title: String, initial: String, bundle: Bundle = L10n.bundle) -> (NSAlert, NSTextField) {
        let strings = DailyPresentation(bundle: bundle)
        let alert = NSAlert(); alert.messageText = strings.text(title)
        alert.addButton(withTitle: strings.text(title == "New Folder" ? "Create" : "Rename"))
        alert.addButton(withTitle: strings.text("Cancel"))
        alert.buttons[0].keyEquivalent = "\r"; alert.buttons[1].keyEquivalent = "\u{1b}"
        let field = NSTextField(string: initial); field.frame = NSRect(x: 0, y: 0, width: 340, height: 26)
        field.setAccessibilityLabel(strings.text("Name")); alert.accessoryView = field; alert.window.initialFirstResponder = field
        return (alert, field)
    }
    static func invalidNameAlert(_ error: Error, bundle: Bundle = L10n.bundle) -> NSAlert {
        let alert = NSAlert(); alert.messageText = DailyPresentation(bundle: bundle).text("That name can’t be used")
        alert.informativeText = OperationPresentation(bundle: bundle).error(error)
        alert.addButton(withTitle: DailyPresentation(bundle: bundle).text("OK"))
        return alert
    }

    func askName(title: String, initial: String, selectStem: Bool, window: NSWindow,
                 submit: @escaping (String) -> Void) {
        guard !busy, window.attachedSheet == nil else { return }
        let (alert, field) = Self.nameAlert(title: title, initial: initial)
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do { try FileOperationEngine.validateName(field.stringValue); submit(field.stringValue) }
            catch {
                Self.invalidNameAlert(error).beginSheetModal(for: window)
            }
        }
        field.selectText(nil)
        if selectStem, let editor = field.currentEditor() {
            let ext = (initial as NSString).pathExtension
            let length = (initial as NSString).length - (ext.isEmpty ? 0 : (ext as NSString).length + 1)
            editor.selectedRange = NSRange(location: 0, length: length)
        }
    }
}
