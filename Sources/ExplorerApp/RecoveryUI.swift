import AppKit
import ExplorerCore

@MainActor
enum RecoveryUI {
    static func review(in window: NSWindow, onlyIfNeeded: Bool = false) {
        guard window.attachedSheet == nil else { return }
        let root = RecoveryJournal.applicationDirectory
        Task {
            let result = await Task.detached { Result { try RecoveryJournal.entries(in: root) } }.value
            guard window.isVisible, window.attachedSheet == nil else { return }
            switch result {
            case .success(let records):
                if records.isEmpty && onlyIfNeeded { return }
                let alert = NSAlert()
                alert.messageText = L10n.text(records.isEmpty ? "No Recovery Files" : "Saved Recovery Files")
                alert.informativeText = L10n.text("Interrupted operations may have saved safety copies. Export them to a new folder to review and restore your files.")
                if records.isEmpty {
                    alert.addButton(withTitle: L10n.text("OK"))
                    alert.beginSheetModal(for: window, completionHandler: { _ in })
                    return
                }
                alert.informativeText += "\n\n" + root.path
                alert.addButton(withTitle: L10n.text("Export Recovery Files…"))
                alert.addButton(withTitle: L10n.text("Show Recovery Storage"))
                alert.addButton(withTitle: L10n.text("Later"))
                alert.beginSheetModal(for: window) { response in
                    if response == .alertFirstButtonReturn {
                        // Schedule after AppKit detaches the review sheet.
                        Task { @MainActor in chooseDestination(root: root, window: window) }
                    } else if response == .alertSecondButtonReturn {
                        (NSApp.delegate as? AppDelegate)?.newWindow(urls: [root])
                    }
                }
            case .failure(let error):
                showError(error, root: root, window: window)
            }
        }
    }

    private static func chooseDestination(root: URL, window: NSWindow) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = false
        panel.message = L10n.text("Choose where to create a new recovery folder.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let parent = panel.url else { return }
            Task {
                do {
                    let recovered = try await Task.detached { try RecoveryJournal.export(from: root, to: parent) }.value
                    FileOperationController.shared.recoveryExportFinished(succeeded: true)
                    (NSApp.delegate as? AppDelegate)?.newWindow(urls: [recovered])
                } catch {
                    FileOperationController.shared.recoveryExportFinished(succeeded: false)
                    showError(error, root: root, window: window)
                }
            }
        }
    }

    private static func showError(_ error: Error, root: URL, window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = L10n.text("Recovery Files Need Review")
        alert.informativeText = OperationPresentation().error(error) + "\n\n" + L10n.text("Recovery files") + ": " + root.path
        alert.addButton(withTitle: L10n.text("Show Recovery Storage"))
        alert.addButton(withTitle: L10n.text("Later"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { (NSApp.delegate as? AppDelegate)?.newWindow(urls: [root]) }
        }
    }
}
