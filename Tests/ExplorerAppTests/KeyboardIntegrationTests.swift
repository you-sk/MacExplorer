import AppKit
import Testing
@testable import ExplorerCore
@testable import ExplorerApp

@MainActor private final class KeyboardFixture {
    let root: URL
    let defaults: UserDefaults
    let suite: String
    let operations: FileOperationController
    let browser: BrowserViewController
    let window: ExplorerWindow
    let sidebar: FolderSidebar
    let workspace: WorkspaceViewController
    init(mode: FileViewMode = .details, failSecondMove: Bool = false) throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-keyboard-\(UUID())").resolvingSymlinksInPath()
        for path in ["Source/Folder/Child", "Destination", "Trash"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data("alpha 日本語".utf8).write(to: root.appendingPathComponent("Source/a.txt"))
        try Data("beta".utf8).write(to: root.appendingPathComponent("Source/b.txt"))
        suite = "Explorer.KeyboardTests.\(UUID())"
        defaults = UserDefaults(suiteName: suite)!
        let trash = root.appendingPathComponent("Trash")
        let engine = FileOperationEngine(trashItem: { source in
            let target = trash.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
            try FileManager().moveItem(at: source, to: target); return target
        }, volumeID: { _ in 2 }, afterTransferCommit: { _ in }, beforeMutation: { kind, source, _ in
            if failSecondMove, kind == .move, source.lastPathComponent == "b.txt" { throw CocoaError(.fileWriteNoPermission) }
        })
        operations = FileOperationController(engine: engine, pasteboard: NSPasteboard(name: .init(suite)), notifications: NotificationCenter())
        browser = BrowserViewController(urls: [root.appendingPathComponent("Source")], active: 0, operations: operations)
        browser.keyboardPreferences = AppPreferences(defaults: defaults); browser.tab.viewMode = mode
        let favorite = Favorite(url: root)
        sidebar = FolderSidebar(sources: SidebarSources(favorites: { [favorite] }, locations: { [] }, refresh: {}, showsStartupDisk: false), notifications: NotificationCenter())
        workspace = WorkspaceViewController(session: WorkspaceSession(left: PaneSession(paths: [root.appendingPathComponent("Source").path])), initialBrowser: browser, sidebar: sidebar, persistSession: { _ in })
        window = ExplorerWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.browser = browser; window.workspace = workspace
        window.contentViewController = workspace
        window.makeKeyAndOrderFront(nil); _ = window.makeFirstResponder(browser.activeFileView)
    }
    func close() {
        if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
        operations.clearCut(); operations.pasteboard.clearContents()
        workspace.shutdown(); window.close(); defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    func settle() async {
        await browser.tab.loadTask?.value; await browser.tab.sortTask?.value; await sidebar.syncTask?.value
    }
    func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "", repeatKey: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: code))
    }
    @discardableResult func send(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "", repeatKey: Bool = false) throws -> Bool {
        window.performKeyEquivalent(with: try key(code, flags: flags, text: text, repeatKey: repeatKey))
    }
    func select(_ names: Set<String>) {
        let ids = Set(browser.tab.visible.filter { names.contains($0.name) }.map(\.id))
        browser.reloadFilePresentation(selected: ids)
        _ = window.makeFirstResponder(browser.activeFileView)
    }
    func treeNode(_ suffix: String) -> FolderNode? {
        (0..<sidebar.outline.numberOfRows).compactMap { sidebar.outline.item(atRow: $0) as? FolderNode }
            .first { $0.url?.lastPathComponent == suffix }
    }
    func finished() async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while operations.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!operations.busy); await settle()
    }
}

@Suite(.serialized) @MainActor
struct KeyboardIntegrationTests {
    @Test(arguments: FileViewMode.allCases)
    func deleteUsesOwnedTrashAndUndoRestoresContent(mode: FileViewMode) async throws {
        let f = try KeyboardFixture(mode: mode); defer { f.close() }; await f.settle()
        f.select(["a.txt"])
        let original = f.browser.tab.history.current
        #expect(try f.send(51, text: "\u{7f}")); try await f.finished()
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("Source/a.txt").path))
        #expect(f.browser.tab.history.current == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.appendingPathComponent("Trash").path).count == 1)
        #expect(try f.send(6, flags: .command, text: "z")); try await f.finished()
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/a.txt"), encoding: .utf8) == "alpha 日本語")
    }
    @Test func editorsSheetsVoiceOverAndRepeatedDeleteAreProtected() async throws {
        let f = try KeyboardFixture(); defer { f.close() }; await f.settle(); f.select(["a.txt"])
        #expect(try f.send(51, repeatKey: true)); #expect(!f.operations.busy)
        #expect(try !f.send(51, flags: [.control, .option]))
        f.browser.editPath()
        let editor = try #require(f.window.firstResponder as? NSTextView); editor.string = "日本語入力中"
        #expect(try !f.send(51)); #expect(try !f.send(123, flags: .option)); #expect(try !f.send(96))
        #expect(editor.string == "日本語入力中"); #expect(!f.operations.busy)
        _ = f.window.makeFirstResponder(f.browser.activeFileView)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        f.window.beginSheet(sheet, completionHandler: nil)
        for _ in 0..<100 where f.window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
        let sheetAttached = f.window.attachedSheet != nil
        let sameWindow = f.browser.view.window === f.window
        print("KEYBOARD sheetAttached=\(sheetAttached) browserInWindow=\(sameWindow)")
        try #require(sheetAttached)
        let handledInSheet = f.browser.handleFileShortcut(try f.key(51))
        #expect(!handledInSheet)
        _ = try f.send(51); _ = try f.send(126, flags: .option)
        #expect(!f.operations.busy)
        f.window.endSheet(sheet); sheet.orderOut(nil)
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/a.txt"), encoding: .utf8) == "alpha 日本語")
    }
    @Test func enterRenameNewFolderAndNavigationUseTheSameRouting() async throws {
        let f = try KeyboardFixture(); defer { f.close() }; await f.settle()
        f.select(["Folder"]); #expect(try f.send(36, text: "\r")); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Folder")
        #expect(try f.send(123, flags: [.option, .function, .numericPad])); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Source")
        #expect(try f.send(124, flags: .option)); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Folder")
        #expect(try f.send(126, flags: .option)); await f.settle()
        f.select(["a.txt"]); #expect(try f.send(120, flags: .function))
        let rename = try #require(f.window.attachedSheet)
        f.window.endSheet(rename, returnCode: .cancel); rename.orderOut(nil)
        // AppKit detaches sheets asynchronously before accepting the next command.
        for _ in 0..<10 where f.window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(10)) }
        _ = f.window.makeFirstResponder(f.browser.activeFileView)
        #expect(try f.send(45, flags: [.control, .shift], text: "N"))
        let folder = try #require(f.window.attachedSheet)
        f.window.endSheet(folder, returnCode: .cancel); folder.orderOut(nil)
    }
    @Test func customPrimaryAndLegacyDeleteTakeEffectWithoutRestart() async throws {
        let f = try KeyboardFixture(); defer { f.close() }; await f.settle()
        var map = f.browser.keyboardPreferences.fileKeyMap
        #expect({ map.assign(.init(99, [], "F3"), to: .open) }()); map.deleteGoesBack = true
        f.browser.keyboardPreferences.fileKeyMap = map
        f.select(["Folder"]); #expect(try f.send(99)); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Folder")
        #expect(try f.send(51)); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Source")
        #expect(!f.operations.busy)
        #expect({ map.assign(.init(4, .control, "H"), to: .back) }())
        f.browser.keyboardPreferences.fileKeyMap = map; f.browser.updateKeyboardHints()
        #expect(f.browser.backButton.toolTip?.contains("⌃H") == true)
        f.browser.keyboardPreferences.fileKeyMap = FileKeyMap(); f.browser.updateKeyboardHints()
        #expect(f.browser.backButton.toolTip == L10n.text("Back (⌘[ or ⌥←)"))
    }
    @Test func partialCutFailureKeepsRemainingCutAndUndoPreservesBothSources() async throws {
        let f = try KeyboardFixture(failSecondMove: true); defer { f.close() }; await f.settle()
        f.select(["a.txt", "b.txt"]); #expect(try f.send(7, flags: .command, text: "x"))
        #expect(f.operations.cutPaths.count == 2)
        f.browser.navigate(f.root.appendingPathComponent("Destination")); await f.settle()
        #expect(try f.send(9, flags: .command, text: "v")); try await f.finished()
        #expect(f.operations.cutPaths.count == 1)
        #expect(f.operations.cutPaths.first?.hasSuffix("/b.txt") == true)
        #expect(try String(contentsOf: f.root.appendingPathComponent("Destination/a.txt"), encoding: .utf8) == "alpha 日本語")
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/b.txt"), encoding: .utf8) == "beta")
        if let sheet = f.window.attachedSheet { f.window.endSheet(sheet); sheet.orderOut(nil) }
        for _ in 0..<10 where f.window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(10)) }
        _ = f.window.makeFirstResponder(f.browser.activeFileView)
        #expect(try f.send(6, flags: .command, text: "z")); try await f.finished()
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/a.txt"), encoding: .utf8) == "alpha 日本語")
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/b.txt"), encoding: .utf8) == "beta")
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("Destination/a.txt").path))
        #expect(f.operations.cutPaths.count == 1)
    }
    @Test func controlCopyPasteSelectAllAndTabCyclingKeepSourceData() async throws {
        let f = try KeyboardFixture(mode: .content); defer { f.close() }; await f.settle()
        #expect(try f.send(0, flags: .control, text: "a"))
        #expect(f.browser.selectedItems.count == 3)
        f.select(["a.txt", "b.txt"]); #expect(try f.send(8, flags: .control, text: "c"))
        f.browser.navigate(f.root.appendingPathComponent("Destination")); await f.settle()
        #expect(try f.send(9, flags: .control, text: "v")); try await f.finished()
        #expect(try String(contentsOf: f.root.appendingPathComponent("Source/a.txt"), encoding: .utf8) == "alpha 日本語")
        #expect(try String(contentsOf: f.root.appendingPathComponent("Destination/a.txt"), encoding: .utf8) == "alpha 日本語")
        #expect(try String(contentsOf: f.root.appendingPathComponent("Destination/b.txt"), encoding: .utf8) == "beta")
        #expect(try f.send(6, flags: .control, text: "z")); try await f.finished()
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("Destination/a.txt").path))
        f.browser.newTab(url: f.root.appendingPathComponent("Source")); await f.settle()
        let current = f.browser.activeIndex
        #expect(try f.send(48, flags: .control)); await f.settle()
        #expect(f.browser.activeIndex != current)
        #expect(try f.send(48, flags: [.control, .shift])); await f.settle()
        #expect(f.browser.activeIndex == current)
        _ = try f.send(48, flags: [.control, .option]); #expect(f.browser.activeIndex == current)
    }
    @Test func treeArrowsAndTabKeepFocusAndExpansionIndependent() async throws {
        let f = try KeyboardFixture(); defer { f.close() }; await f.settle()
        let source = try #require(f.treeNode("Source"))
        f.sidebar.outline.selectRowIndexes(IndexSet(integer: f.sidebar.outline.row(forItem: source)), byExtendingSelection: false)
        _ = f.window.makeFirstResponder(f.sidebar.outline)
        let before = f.browser.tab.history.current
        f.sidebar.outline.keyDown(with: try f.key(124)); await f.sidebar.syncTask?.value
        #expect(f.sidebar.outline.isItemExpanded(source)); #expect(f.browser.tab.history.current == before)
        f.sidebar.outline.keyDown(with: try f.key(124)); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Folder")
        #expect(f.window.firstResponder === f.sidebar.outline)
        f.sidebar.outline.keyDown(with: try f.key(123)); await f.settle()
        #expect(f.browser.tab.history.current.lastPathComponent == "Source")
        #expect(f.window.firstResponder === f.sidebar.outline)
        f.sidebar.outline.keyDown(with: try f.key(123)); await f.settle()
        #expect(!f.sidebar.outline.isItemExpanded(source))
        #expect(try f.send(48)); #expect(f.window.firstResponder === f.browser.activeFileView)
        #expect(try f.send(48, flags: .shift)); #expect(f.window.firstResponder === f.sidebar.outline)
        #expect(try !f.send(48, flags: [.control, .option]))
        f.sidebar.outline.keyDown(with: try f.key(125)); await f.settle()
        #expect(f.window.firstResponder === f.sidebar.outline)
        f.sidebar.outline.keyDown(with: try f.key(126)); await f.settle()
        #expect(f.window.firstResponder === f.sidebar.outline)
    }
}
