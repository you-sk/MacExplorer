import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

@Suite(.serialized) @MainActor
struct LargeDirectoryUITests {
    @Test func listingAndDefaultTreeLoaderYieldAndStaleNavigationDoesNotWin() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("explorer-performance-ui-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        for index in 0..<40 { try fm.createDirectory(at: root.appendingPathComponent("Folder-\(index)"), withIntermediateDirectories: false) }
        for index in 0..<1200 { try Data("preserve".utf8).write(to: root.appendingPathComponent("match-\(index)")) }
        let browser = BrowserViewController(urls: [root], active: 0)
        let sidebar = FolderSidebar(sources: SidebarSources(favorites: { [Favorite(url: root)] },
            locations: { [] }, refresh: {}, showsStartupDisk: false), notifications: NotificationCenter())
        defer { browser.suspend(); sidebar.suspend() }
        var beats = 0, navigations = 0
        sidebar.onNavigate = { _ in navigations += 1 }
        let ticker = Task { @MainActor in
            while !Task.isCancelled { beats += 1; try? await Task.sleep(for: .milliseconds(1)) }
        }
        defer { ticker.cancel() }
        let start = ContinuousClock.now
        _ = browser.view; _ = sidebar.view
        await sidebar.syncTask?.value
        let node = try #require((0..<sidebar.outline.numberOfRows).compactMap { sidebar.outline.item(atRow: $0) as? FolderNode }.first { $0.url.map(SidebarNodeID.path) == SidebarNodeID.path(root) })
        sidebar.outline.expandItem(node)
        await sidebar.syncTask?.value
        await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        #expect(browser.tab.visible.count == 1240)
        #expect(node.children?.count == 40)
        #expect(navigations == 0)
        #expect(beats > 0)
        print("PERFORMANCE_UI entries=1240 treeFolders=40 seconds=\(start.duration(to: .now)) mainActorBeats=\(beats)")
        browser.loadFolder(clear: true)
        let previous = browser.tab.loadTask
        browser.navigate(root.appendingPathComponent("Folder-0"))
        await previous?.value; await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        #expect(SidebarNodeID.path(browser.tab.history.current) == SidebarNodeID.path(root.appendingPathComponent("Folder-0")))
        #expect(browser.tab.visible.isEmpty)
        #expect(try Data(contentsOf: root.appendingPathComponent("match-0")) == Data("preserve".utf8))
    }
}
