import AppKit
import ExplorerCore

@MainActor
enum RecoveryUI {
    private static var reviews: [Int: RecoveryStorageController] = [:]
    static var storageRoot: URL { DemoData.active ? DemoData.root.appendingPathComponent("Recovery") : RecoveryJournal.applicationDirectory }
    static func review(in window: NSWindow, onlyIfNeeded: Bool = false, root: URL? = nil) {
        guard window.attachedSheet == nil else { return }
        let root = root ?? storageRoot
        Task {
            if onlyIfNeeded {
                let result = await Task.detached { Result { try RecoveryStorage.records(in: root) } }.value
                if case .success(let records) = result, records.allSatisfy(\.isAuxiliary) { return }
            }
            guard window.isVisible, window.attachedSheet == nil else { return }
            let controller = RecoveryStorageController(root: root)
            let key = window.windowNumber; reviews[key] = controller
            controller.onClose = { reviews.removeValue(forKey: key) }
            if let sheet = controller.window { window.beginSheet(sheet, completionHandler: { _ in reviews.removeValue(forKey: key) }) }
        }
    }
}
