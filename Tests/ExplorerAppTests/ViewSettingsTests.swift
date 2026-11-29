import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

@Suite(.serialized) @MainActor
struct ViewSettingsTests {
    private func fixture() throws -> (URL, String, UserDefaults) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-view-settings-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Alpha/Nested"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Beta/Child"), withIntermediateDirectories: true)
        try Data("preserve 日本語 %@".utf8).write(to: root.appendingPathComponent("file.txt"))
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden"))
        let suite = "Explorer.ViewSettingsTests.\(UUID())"
        return (root, suite, try #require(UserDefaults(suiteName: suite)))
    }
    private func finish(_ workspace: WorkspaceViewController) async {
        await workspace.sidebar.syncTask?.value
        await workspace.left.tab.loadTask?.value; await workspace.left.tab.sortTask?.value
    }
    private func node(_ sidebar: FolderSidebar, _ url: URL) throws -> FolderNode {
        let found = (0..<sidebar.outline.numberOfRows).compactMap { sidebar.outline.item(atRow: $0) as? FolderNode }.first { $0.url.map(SidebarNodeID.path) == SidebarNodeID.path(url) }
        return try #require(found)
    }
    @Test func savedSessionRecreatesExpandedSiblingCollapsedSelectionWidthsAndColumns() async throws {
        if let path = ProcessInfo.processInfo.environment["EXPLORER_VIEW_RESTART_ROOT"] {
            try await separateProcessRestart(URL(fileURLWithPath: path)); return
        }
        let (root, suite, defaults) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let favorite = Favorite(url: root)
        func sidebar() -> FolderSidebar {
            FolderSidebar(sources: SidebarSources(favorites: { [favorite] }, locations: { [] }, refresh: {}, showsStartupDisk: false), notifications: NotificationCenter())
        }
        let initial = WorkspaceSession(left: PaneSession(paths: [root.path], modes: ["details"]))
        let first = WorkspaceViewController(session: initial, sidebar: sidebar(), persistSession: { SessionStore.save($0, defaults: defaults) })
        defer { first.shutdown() }
        _ = first.view; first.view.layoutSubtreeIfNeeded(); first.viewDidAppear(); await finish(first)
        let tree = first.sidebar
        tree.outline.expandItem(try node(tree, root)); await finish(first)
        tree.outline.expandItem(try node(tree, root.appendingPathComponent("Beta"))); await finish(first)
        tree.outline.selectRowIndexes(IndexSet(integer: tree.outline.row(forItem: try node(tree, root.appendingPathComponent("Alpha")))), byExtendingSelection: false)
        await finish(first)
        tree.outline.collapseItem(try node(tree, root)); await finish(first)
        let browser = first.left
        let size = try #require(browser.table.tableColumn(withIdentifier: .init("size")))
        size.width = 233; browser.table.moveColumn(browser.table.column(withIdentifier: .init("size")), toColumn: 1)
        let hide = NSMenuItem(); hide.representedObject = "kind"; browser.toggleColumn(hide)
        first.view.subviews.compactMap { $0 as? NSSplitView }.first?.setPosition(287, ofDividerAt: 0)
        first.saveSession()
        let data = try #require(defaults.data(forKey: "explorer.session.v2"))
        let file = root.appendingPathComponent("session.json"); try data.write(to: file)
        let stored = try JSONDecoder().decode(WorkspaceSession.self, from: Data(contentsOf: file))
        #expect(stored.sidebarWidth == 287)
        #expect(stored.left.columns?.first { $0.id == "size" }?.width == 233)
        first.shutdown()
        let reloadedDefaults = try #require(UserDefaults(suiteName: suite))
        let second = WorkspaceViewController(session: SessionStore.load(defaults: reloadedDefaults), sidebar: sidebar(), persistSession: { _ in })
        defer { second.shutdown() }
        _ = second.view; second.view.layoutSubtreeIfNeeded(); second.viewDidAppear(); await finish(second)
        #expect(!second.sidebar.outline.isItemExpanded(try node(second.sidebar, root)))
        #expect(second.left.tab.history.current.path == root.appendingPathComponent("Alpha").path)
        #expect(abs(second.sidebar.view.frame.width - 287) < 2)
        #expect(second.left.table.tableColumns[1].identifier.rawValue == "size")
        #expect(abs((second.left.table.tableColumn(withIdentifier: .init("size"))?.width ?? 0) - 233) < 1)
        #expect(second.left.table.tableColumn(withIdentifier: .init("kind"))?.isHidden == true)
        second.sidebar.outline.expandItem(try node(second.sidebar, root)); await finish(second)
        #expect(second.sidebar.outline.isItemExpanded(try node(second.sidebar, root.appendingPathComponent("Beta"))))
        #expect(second.left.tab.history.current.path == root.appendingPathComponent("Alpha").path)
        #expect(try Data(contentsOf: root.appendingPathComponent("file.txt")) == Data("preserve 日本語 %@".utf8))
    }
    @Test func corruptSessionLegacyFallbackMissingPathAndHiddenPreferenceStaySafe() async throws {
        let (root, suite, defaults) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        defaults.set(Data("broken".utf8), forKey: "explorer.session.v2")
        defaults.set(Data("{\"paths\":[\"\(root.path)\"],\"active\":0}".utf8), forKey: "explorer.session.v1")
        #expect(SessionStore.load(defaults: defaults).left.paths == [root.path])
        defaults.set(Data("{}".utf8), forKey: "explorer.session.v2")
        #expect(SessionStore.load(defaults: defaults).left.paths == [root.path])
        defaults.removeObject(forKey: "explorer.session.v1")
        #expect(SessionStore.load(defaults: defaults).left.paths.isEmpty)
        let preferences = AppPreferences(defaults: defaults); preferences.showHidden = true
        let browser = BrowserViewController(session: PaneSession(paths: [root.path], modes: ["details"]))
        browser.viewPreferences = preferences; browser.applyHiddenPreference()
        defer { browser.suspend() }
        _ = browser.view; await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        #expect(browser.showHidden); #expect(browser.tab.visible.contains { $0.name == ".hidden" })
        let created = NSMenuItem(); created.representedObject = "created"; browser.toggleColumn(created)
        #expect(browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == false)
        browser.setViewMode(.content); browser.setViewMode(.details)
        #expect(browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == false)
        let missing = root.appendingPathComponent("missing")
        browser.navigate(missing); await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        #expect(browser.tab.error != nil); #expect(!FileManager.default.fileExists(atPath: missing.path))
        #expect(try Data(contentsOf: root.appendingPathComponent("file.txt")) == Data("preserve 日本語 %@".utf8))
    }
    @Test func independentPanesKeepColumnsAndRatioAcrossViewAppearances() async throws {
        let (root, suite, defaults) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let sidebar = FolderSidebar(sources: SidebarSources(favorites: { [] }, locations: { [] }, refresh: {}, showsStartupDisk: false), notifications: NotificationCenter())
        let value = WorkspaceSession(left: PaneSession(paths: [root.path], modes: ["details"], columns: [.init(id: "size", width: 220, visible: false)]),
            right: PaneSession(paths: [root.path], modes: ["details"], columns: [.init(id: "kind", width: 310)]), dualPane: true, activeRight: true, sidebarWidth: 230, paneFraction: 0.6)
        let workspace = WorkspaceViewController(session: value, sidebar: sidebar, persistSession: { SessionStore.save($0, defaults: defaults) })
        defer { workspace.shutdown() }
        _ = workspace.view; workspace.view.frame.size.width = 1500; workspace.view.layoutSubtreeIfNeeded(); workspace.viewDidAppear(); await finish(workspace)
        let right = try #require(workspace.right)
        await right.tab.loadTask?.value; await right.tab.sortTask?.value
        #expect(workspace.activeBrowser === right)
        #expect(workspace.left.table.tableColumns.first?.identifier.rawValue == "size")
        #expect(right.table.tableColumns.first?.identifier.rawValue == "kind")
        #expect(workspace.left.table.tableColumn(withIdentifier: .init("size"))?.isHidden == true)
        workspace.viewDidAppear()
        workspace.toggleDualPane(); workspace.toggleDualPane(); workspace.activate(right, force: true)
        workspace.saveSession()
        let saved = SessionStore.load(defaults: defaults)
        #expect(saved.activeRight); #expect(saved.dualPane)
        #expect(abs((saved.paneFraction ?? 0) - 0.6) < 0.02)
        #expect(abs((saved.sidebarWidth ?? 0) - 230) < 2)
        #expect(saved.left.columns?.first?.id == "size")
        #expect(saved.right?.columns?.first?.id == "kind")
        workspace.view.frame.size.width = 900; workspace.view.layoutSubtreeIfNeeded()
        workspace.saveSession()
        #expect(workspace.sidebar.view.frame.width <= 166)
        #expect(workspace.sidebar.view.frame.width >= 164)
        #expect(workspace.left.table.tableColumns.first?.identifier.rawValue == "size")
    }
    @Test func sessionSizeLimitAndHeaderMenuProtectTheNameColumn() async throws {
        let (root, suite, defaults) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        defaults.set(Data(repeating: 0x20, count: 1_048_577), forKey: "explorer.session.v2")
        #expect(SessionStore.load(defaults: defaults).left.paths.isEmpty)
        let browser = BrowserViewController(session: PaneSession(paths: [root.path], modes: ["details"]))
        defer { browser.suspend() }
        _ = browser.view; await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        let header = try #require(browser.detailsHeaderView?.menu)
        browser.menuNeedsUpdate(header)
        #expect(header.items.count == 6); #expect(!header.autoenablesItems)
        #expect(header.items.first { ($0.representedObject as? String) == "name" }?.isEnabled == false)
        let name = NSMenuItem(); name.representedObject = "name"; browser.toggleColumn(name)
        #expect(browser.table.tableColumn(withIdentifier: .init("name"))?.isHidden == false)
        let kind = try #require(header.items.first { ($0.representedObject as? String) == "kind" })
        browser.toggleColumn(kind)
        #expect(browser.table.tableColumn(withIdentifier: .init("kind"))?.isHidden == true)
        let location = NSMenuItem(); location.representedObject = "location"; browser.toggleColumn(location)
        browser.tab.query = "file"; browser.tab.searchScope = .subfolders; browser.applyPresentationMode()
        #expect(browser.table.tableColumn(withIdentifier: .init("location"))?.isHidden == true)
    }
    private func separateProcessRestart(_ root: URL) async throws {
        let phase = ProcessInfo.processInfo.environment["EXPLORER_VIEW_RESTART_PHASE"] ?? ""
        try #require(["write", "read"].contains(phase))
        try #require(root.lastPathComponent.hasPrefix("explorer-view-restart-"))
        _ = NSApplication.shared
        let suite = "Explorer.ViewRestart." + root.lastPathComponent
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { if phase == "read" { defaults.removePersistentDomain(forName: suite); defaults.synchronize() } }
        let favorite = Favorite(id: UUID(uuidString: "11111111-1111-4111-8111-111111111118")!, url: root)
        let branch = "favorite:\(favorite.id)"
        if phase == "write" {
            defaults.removePersistentDomain(forName: suite)
            AppPreferences(defaults: defaults).showHidden = true
            let state = SidebarSession(expanded: [.init(branch: "section:favorites"), .init(branch: "overview"),
                .init(branch: branch, path: root.appendingPathComponent("Beta").path)],
                selected: .init(branch: branch, path: root.appendingPathComponent("Alpha").path), selectedPath: root.appendingPathComponent("Alpha").path)
            SessionStore.save(WorkspaceSession(left: PaneSession(paths: [root.appendingPathComponent("Alpha").path], modes: ["details"],
                columns: [.init(id: "size", width: 246), .init(id: "kind", width: 110, visible: false)]),
                sidebar: state, sidebarWidth: 289), defaults: defaults)
            try #require(defaults.synchronize())
        }
        let stored = SessionStore.load(defaults: defaults)
        #expect(stored.left.paths == [root.appendingPathComponent("Alpha").path])
        let sidebar = FolderSidebar(sources: SidebarSources(favorites: { [favorite] }, locations: { [] }, refresh: {}, showsStartupDisk: false), notifications: NotificationCenter())
        let workspace = WorkspaceViewController(session: stored, sidebar: sidebar, persistSession: { _ in })
        defer { workspace.shutdown() }
        workspace.left.viewPreferences = AppPreferences(defaults: defaults); workspace.left.applyHiddenPreference()
        _ = workspace.view; workspace.view.layoutSubtreeIfNeeded(); workspace.viewDidAppear(); await finish(workspace)
        #expect(abs(sidebar.view.frame.width - 289) < 2)
        #expect(workspace.left.table.tableColumns.first?.identifier.rawValue == "size")
        #expect(workspace.left.table.tableColumn(withIdentifier: .init("size"))?.width == 246)
        #expect(workspace.left.table.tableColumn(withIdentifier: .init("kind"))?.isHidden == true)
        #expect(workspace.left.showHidden); #expect(sidebar.showHidden)
        #expect(workspace.left.tab.visible.contains { $0.name == ".hidden" })
        #expect(!sidebar.outline.isItemExpanded(try node(sidebar, root)))
        sidebar.outline.expandItem(try node(sidebar, root)); await finish(workspace)
        #expect(sidebar.outline.isItemExpanded(try node(sidebar, root.appendingPathComponent("Beta"))))
        #expect(workspace.left.tab.history.current.path == root.appendingPathComponent("Alpha").path)
        let evidence: [String: String] = ["phase": phase, "pid": String(ProcessInfo.processInfo.processIdentifier), "suite": suite, "status": "verified"]
        try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]).write(to: root.appendingPathComponent(phase + ".json"))
        print("VIEW_RESTART phase=\(phase) pid=\(ProcessInfo.processInfo.processIdentifier) persistedLayout=verified root=\(root.path)")
    }
    @Test func displayChangeClampsOffscreenOversizedAndCorruptFrames() {
        let screen = NSRect(x: 0, y: 0, width: 1280, height: 720)
        for frame in [NSRect(x: 6000, y: -4000, width: 3000, height: 2000), NSRect(x: 20, y: 20, width: 200, height: 100), NSRect(x: CGFloat.nan, y: 0, width: CGFloat.infinity, height: -1)] {
            let result = WindowPlacement.constrain(frame, to: [screen])
            #expect(screen.contains(result)); #expect(result.width >= 900); #expect(result.height >= 520)
        }
        let second = NSRect(x: -1600, y: 0, width: 1600, height: 900)
        let retained = NSRect(x: -1400, y: 50, width: 1000, height: 600)
        #expect(WindowPlacement.constrain(retained, to: [screen, second]) == retained)
        let small = NSRect(x: -800, y: 0, width: 800, height: 450)
        #expect(WindowPlacement.constrain(NSRect(x: -700, y: 0, width: 1200, height: 900), to: [small]) == small)
    }
}
