import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

private actor SidebarLoadGate {
    private var armed: Set<String> = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    func arm(_ url: URL) { armed.insert(SidebarNodeID.path(url)) }
    func pause(_ url: URL) async {
        let path = SidebarNodeID.path(url)
        if armed.remove(path) != nil { await withCheckedContinuation { waiting[path] = $0 } }
    }
    func isWaiting(_ url: URL) -> Bool { waiting[SidebarNodeID.path(url)] != nil }
    func release() { let pending = waiting.values; waiting.removeAll(); for continuation in pending { continuation.resume() } }
}

@MainActor private final class SidebarFixture {
    let root: URL
    let notifications = NotificationCenter()
    var favorites: [Favorite]
    var locations: [StorageLocation] = []
    var sidebar: FolderSidebar!
    var navigations: [String] = []
    var rightURL: URL?
    init(gate: SidebarLoadGate? = nil) throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-sidebar-\(UUID())").resolvingSymlinksInPath()
        favorites = [Favorite(url: root)]
        for path in ["Alpha/Nested/Deep", "Beta/Child/Grandchild", ".Hidden/Nested", ".OtherHidden/Child"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        sidebar = FolderSidebar(sources: SidebarSources(favorites: { [weak self] in self?.favorites ?? [] },
            locations: { [weak self] in self?.locations ?? [] }, refresh: {}, showsStartupDisk: false),
            notifications: notifications, listFolders: { url in
                let items = try await Task.detached { try FileSystem.list(url).filter(\.isNavigable) }.value
                await gate?.pause(url)
                return items
            })
        sidebar.onNavigate = { [weak self] url in
            guard let self else { return }
            self.navigations.append(SidebarNodeID.path(url)); self.rightURL = url; self.sidebar.sync(to: url)
        }
        _ = sidebar.view
    }
    func close() { sidebar.onNavigate = nil; sidebar.suspend(); try? FileManager.default.removeItem(at: root) }
    func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    func node(_ path: String = "", branch: String? = nil) -> FolderNode? {
        let target = SidebarNodeID.path(path.isEmpty ? root : url(path))
        return (0..<sidebar.outline.numberOfRows).compactMap { sidebar.outline.item(atRow: $0) as? FolderNode }
            .first { $0.url.map(SidebarNodeID.path) == target && (branch == nil || $0.identity.branch == branch) }
    }
    func settle() async { await sidebar.syncTask?.value }
    func expand(_ path: String = "", branch: String? = nil) async throws {
        let item = try #require(node(path, branch: branch)); sidebar.outline.expandItem(item); await settle()
    }
    func collapse(_ path: String, branch: String? = nil) async throws {
        let item = try #require(node(path, branch: branch)); sidebar.outline.collapseItem(item); await settle()
    }
    func select(_ path: String, branch: String? = nil) async throws {
        let item = try #require(node(path, branch: branch))
        sidebar.outline.selectRowIndexes(IndexSet(integer: sidebar.outline.row(forItem: item)), byExtendingSelection: false)
        await settle()
    }
    var selectedPath: String? {
        (sidebar.outline.item(atRow: sidebar.outline.selectedRow) as? FolderNode)?.url.map(SidebarNodeID.path)
    }
    func expanded(_ path: String = "", branch: String? = nil) -> Bool {
        node(path, branch: branch).map { sidebar.outline.isItemExpanded($0) } ?? false
    }
}

@Suite(.serialized) @MainActor
struct SidebarStateTests {
    private func waiting(_ gate: SidebarLoadGate, _ url: URL) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await gate.isWaiting(url)), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await gate.isWaiting(url))
    }
    @Test func rebuildPreservesAnUnselectedExpandedSiblingWithoutNavigation() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        try await f.expand(); try await f.expand("Alpha"); try await f.select("Alpha/Nested"); try await f.expand("Beta")
        f.sidebar.rebuild(); f.sidebar.sync(to: f.url("Alpha/Nested")); await f.settle()
        #expect(f.expanded("Beta")); #expect(f.selectedPath == SidebarNodeID.path(f.url("Alpha/Nested")))
        #expect(f.navigations == [SidebarNodeID.path(f.url("Alpha/Nested"))])
        #expect(f.rightURL.map(SidebarNodeID.path) == f.selectedPath)
    }
    @Test func virtualOverviewSelectionSurvivesRebuild() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        f.sidebar.sync(to: BrowserLocation.thisMac); await f.settle()
        #expect(f.sidebar.state.selectedNode == .overview)
        #expect(f.selectedPath == SidebarNodeID.path(BrowserLocation.thisMac))
        f.sidebar.rebuild(); await f.settle()
        #expect(f.selectedPath == SidebarNodeID.path(BrowserLocation.thisMac)); #expect(f.navigations.isEmpty)
    }
    @Test func explicitNavigationRevealsPathThroughCollapsedSectionWithoutNavigatingAgain() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        let section = try #require(f.sidebar.outline.item(atRow: 0) as? FolderNode)
        f.sidebar.outline.collapseItem(section); await f.settle()
        f.sidebar.sync(to: f.url("Alpha/Nested")); await f.settle()
        #expect(f.selectedPath == SidebarNodeID.path(f.url("Alpha/Nested")))
        #expect(f.navigations.isEmpty)
    }
    @Test func collapsingSelectedAncestorKeepsLogicalSelectionAndLatentExpansion() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        try await f.expand(); try await f.expand("Alpha"); try await f.expand("Alpha/Nested"); try await f.select("Alpha/Nested/Deep")
        try await f.collapse("Alpha")
        #expect(f.selectedPath == nil); #expect(f.sidebar.state.selectedURL.map(SidebarNodeID.path) == SidebarNodeID.path(f.url("Alpha/Nested/Deep")))
        f.sidebar.rebuild(); f.sidebar.sync(to: f.url("Alpha/Nested/Deep")); await f.settle()
        #expect(!f.expanded("Alpha")); #expect(f.selectedPath == nil)
        try await f.expand("Alpha")
        #expect(f.expanded("Alpha/Nested")); #expect(f.selectedPath == SidebarNodeID.path(f.url("Alpha/Nested/Deep")))
        #expect(f.navigations.count == 1)
    }
    @Test func favoriteReorderAndRemovalDoNotNavigateOrSelectAnAncestor() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        try await f.expand(); try await f.expand("Alpha"); try await f.select("Alpha/Nested"); try await f.expand("Beta")
        let original = f.favorites[0]
        f.favorites.insert(Favorite(url: f.url("Beta")), at: 0)
        f.notifications.post(name: FavoriteStore.changed, object: nil); await f.settle()
        #expect(f.expanded("Beta", branch: "favorite:\(original.id)"))
        #expect(f.sidebar.state.selectedNode?.branch == "favorite:\(original.id)")
        f.favorites.removeAll { $0.id == original.id }
        f.notifications.post(name: FavoriteStore.changed, object: nil); await f.settle()
        #expect(f.selectedPath == nil); #expect(f.navigations.count == 1)
    }
    @Test func hiddenSettingKeepsSelectedHiddenChainAndUnrelatedExpansionLatent() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        f.sidebar.showHidden = true; f.sidebar.rebuild(); await f.settle()
        try await f.expand(); try await f.expand(".Hidden"); try await f.select(".Hidden/Nested"); try await f.expand(".OtherHidden")
        f.sidebar.showHidden = false; f.sidebar.rebuild(); f.sidebar.sync(to: f.url(".Hidden/Nested")); await f.settle()
        #expect(f.selectedPath == SidebarNodeID.path(f.url(".Hidden/Nested")))
        #expect(f.node(".OtherHidden") == nil)
        f.sidebar.showHidden = true; f.sidebar.rebuild(); await f.settle()
        #expect(f.expanded(".OtherHidden")); #expect(f.navigations.count == 1)
    }
    @Test func unavailableVolumeRootCanReturnWithoutChangingTheRightFolder() async throws {
        let f = try SidebarFixture(); defer { f.close() }
        f.favorites = []; f.locations = [StorageLocation(url: f.root, title: "Fixture", kind: .externalDrive)]
        f.notifications.post(name: StorageStore.changed, object: nil); await f.settle()
        try await f.expand(); try await f.expand("Alpha"); try await f.select("Alpha/Nested"); try await f.expand("Beta")
        f.locations = []; f.notifications.post(name: StorageStore.changed, object: nil); await f.settle()
        #expect(f.selectedPath == nil); #expect(f.rightURL.map(SidebarNodeID.path) == SidebarNodeID.path(f.url("Alpha/Nested")))
        f.locations = [StorageLocation(url: f.root, title: "Fixture returned", kind: .externalDrive)]
        f.notifications.post(name: StorageStore.changed, object: nil); await f.settle()
        #expect(f.expanded("Beta")); #expect(f.selectedPath == SidebarNodeID.path(f.url("Alpha/Nested"))); #expect(f.navigations.count == 1)
    }
    @Test func duplicateURLBranchesRetainIndependentExpansionAndExactSelection() async throws {
        let f = try SidebarFixture(); defer { f.close() }
        f.locations = [StorageLocation(url: f.root, title: "Fixture", kind: .externalDrive)]
        f.sidebar.rebuild(); await f.settle()
        let pin = "favorite:\(f.favorites[0].id)", volume = "volume:" + f.root.path
        try await f.expand(branch: pin); try await f.expand(branch: volume)
        try await f.expand("Alpha", branch: pin); try await f.expand("Beta", branch: volume)
        try await f.select("Beta/Child", branch: volume)
        try await f.collapse("", branch: pin)
        f.sidebar.rebuild(); await f.settle()
        #expect(!f.expanded(branch: pin)); #expect(f.expanded("Beta", branch: volume))
        #expect(f.sidebar.state.selectedNode?.branch == volume); #expect(f.navigations.count == 1)
    }
    @Test func missingSelectedFolderNeverFallsBackToItsParent() async throws {
        let f = try SidebarFixture(); defer { f.close() }; await f.settle()
        try await f.expand(); try await f.expand("Alpha"); try await f.select("Alpha/Nested")
        try FileManager.default.removeItem(at: f.url("Alpha/Nested"))
        f.sidebar.rebuild(); await f.settle()
        #expect(f.selectedPath == nil); #expect(f.navigations.count == 1)
        try FileManager.default.createDirectory(at: f.url("Alpha/Nested"), withIntermediateDirectories: true)
        f.sidebar.rebuild(); await f.settle()
        #expect(f.selectedPath == SidebarNodeID.path(f.url("Alpha/Nested")))
    }
    @Test func delayedOldNavigationCannotReplaceLatestSelection() async throws {
        let gate = SidebarLoadGate(), f = try SidebarFixture(gate: gate); defer { f.close() }; await f.settle()
        await gate.arm(f.url("Alpha")); f.sidebar.sync(to: f.url("Alpha/Nested"))
        let pending = f.sidebar.syncTask
        do {
            try await waiting(gate, f.url("Alpha"))
            f.sidebar.sync(to: f.url("Beta/Child")); await f.settle()
            #expect(f.selectedPath == SidebarNodeID.path(f.url("Beta/Child")))
        } catch { await gate.release(); throw error }
        await gate.release(); await pending?.value; await f.settle()
        #expect(f.selectedPath == SidebarNodeID.path(f.url("Beta/Child"))); #expect(f.navigations.isEmpty)
    }
    @Test func oldGenerationListingCannotReinsertRemovedChildren() async throws {
        let gate = SidebarLoadGate(), f = try SidebarFixture(gate: gate); defer { f.close() }; await f.settle(); try await f.expand()
        await gate.arm(f.url("Beta"))
        let beta = try #require(f.node("Beta")); f.sidebar.outline.expandItem(beta)
        let pending = f.sidebar.syncTask
        do {
            try await waiting(gate, f.url("Beta"))
            try FileManager.default.removeItem(at: f.url("Beta/Child"))
            try FileManager.default.createDirectory(at: f.url("Beta/Fresh"), withIntermediateDirectories: true)
            f.sidebar.rebuild(); await f.settle()
            #expect(f.node("Beta/Fresh") != nil); #expect(f.node("Beta/Child") == nil)
        } catch { await gate.release(); throw error }
        await gate.release(); await pending?.value; await f.settle()
        #expect(f.node("Beta/Fresh") != nil); #expect(f.node("Beta/Child") == nil); #expect(f.navigations.isEmpty)
    }
    @Test func collapseDuringLoadingWinsOverLateExpansion() async throws {
        let gate = SidebarLoadGate(), f = try SidebarFixture(gate: gate); defer { f.close() }; await f.settle(); try await f.expand()
        await gate.arm(f.url("Alpha")); let alpha = try #require(f.node("Alpha")); f.sidebar.outline.expandItem(alpha)
        let pending = f.sidebar.syncTask
        do {
            try await waiting(gate, f.url("Alpha"))
            let alpha = try #require(f.node("Alpha")); f.sidebar.outline.collapseItem(alpha)
        } catch { await gate.release(); throw error }
        await gate.release(); await pending?.value; await f.settle()
        #expect(!f.expanded("Alpha")); #expect(f.navigations.isEmpty)
    }
}
