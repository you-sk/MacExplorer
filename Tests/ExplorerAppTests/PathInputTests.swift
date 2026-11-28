import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

@Suite(.serialized) @MainActor
struct PathInputTests {
    private func field(in bar: PathBar) throws -> NSTextField {
        try #require(bar.subviews.compactMap { $0 as? NSTextField }.first)
    }
    private func key(_ code: UInt16, text: String, window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }
    private func control() -> (NSWindow, PathBar) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 90), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let bar = PathBar(frame: NSRect(x: 0, y: 0, width: 800, height: 40))
        window.contentView = bar; bar.update(FileManager.default.temporaryDirectory)
        window.makeKeyAndOrderFront(nil)
        return (window, bar)
    }
    @Test func beginningPathEditingKeepsTheFieldVisibleAndFocused() throws {
        let (window, bar) = control(); defer { window.close() }
        bar.beginEditing()
        let field = try field(in: bar)
        #expect(!field.isHidden)
        let editor = try #require(field.currentEditor())
        #expect(window.firstResponder === editor)
        #expect(editor.selectedRange == NSRange(location: 0, length: (field.stringValue as NSString).length))
        print("PATH_BEGIN fieldVisible=\(!field.isHidden) editorFocused=\(window.firstResponder === editor)")
    }
    @Test func editButtonAndRepeatedEntryPreserveTheDraftAndSelection() throws {
        let (window, bar) = control(); defer { window.close() }
        let button = try #require(bar.subviews.compactMap { $0 as? ActionButton }.first)
        button.performClick(nil)
        let field = try field(in: bar)
        let editor = try #require(field.currentEditor())
        let draft = "/tmp/日本語 %@ 100%/入力途中"
        editor.string = draft
        bar.beginEditing()
        #expect(!field.isHidden); #expect(window.firstResponder === editor)
        #expect(editor.string == draft)
        #expect(editor.selectedRange == NSRange(location: 0, length: (draft as NSString).length))
    }
    @Test func escapeCancelsWithoutCommittingAndAllowsReentry() throws {
        let (window, bar) = control(); defer { window.close() }
        var commits: [String] = []; bar.onCommit = { commits.append($0) }
        bar.beginEditing()
        let field = try field(in: bar)
        let editor = try #require(field.currentEditor()); editor.string = "/tmp/not-committed"
        try key(53, text: "\u{1b}", window: window)
        #expect(field.isHidden); #expect(commits.isEmpty)
        bar.beginEditing()
        #expect(!field.isHidden)
        #expect(field.stringValue == FileManager.default.temporaryDirectory.path)
    }
    @Test func returnCommitsTheCompleteLiteralDraftOnce() throws {
        let (window, bar) = control(); defer { window.close() }
        var commits: [String] = []
        bar.onCommit = { [weak bar] value in commits.append(value); bar?.update(URL(fileURLWithPath: value)) }
        bar.beginEditing()
        let field = try field(in: bar), editor = try #require(field.currentEditor())
        let draft = "/tmp/日本語 %@ 100%/入力確認"
        editor.string = draft
        try key(36, text: "\r", window: window)
        #expect(commits == [draft])
        #expect(field.isHidden)
    }
    @Test(arguments: [false, true])
    func browserPathEditingSurvivesWindowIntegration(searching: Bool) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("explorer-path-input-\(UUID())")
        let destination = root.appendingPathComponent("日本語 %@ 100%")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: root.appendingPathComponent("sample.txt"))
        defer { try? fm.removeItem(at: root) }
        // Exercise the real browser and window without constructing the sidebar,
        // which would enumerate the user's actual root/home outside this fixture.
        let browser = BrowserViewController(urls: [root], active: 0)
        _ = browser.view
        let window = ExplorerWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.browser = browser
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        window.contentView = host
        browser.view.frame = NSRect(x: 0, y: 0, width: 1000, height: 500)
        browser.headerView.frame = NSRect(x: 0, y: 500, width: 1000, height: 60)
        host.addSubview(browser.view); host.addSubview(browser.headerView)
        defer { browser.suspend(); window.close() }
        window.makeKeyAndOrderFront(nil)
        await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        if searching {
            browser.search.stringValue = "sample"; browser.searchQueryChanged()
            await browser.tab.searchTask?.value; await browser.tab.sortTask?.value
        }
        window.makeKeyAndOrderFront(nil)
        browser.editPath()
        let field = try field(in: browser.pathBar)
        #expect(!field.isHidden)
        let editor = try #require(field.currentEditor())
        #expect(window.firstResponder === editor)
        editor.string = destination.path
        try key(36, text: "\r", window: window)
        await browser.tab.loadTask?.value; await browser.tab.sortTask?.value
        #expect(browser.tab.history.current.resolvingSymlinksInPath() == destination.resolvingSymlinksInPath())
        #expect(browser.tab.query.isEmpty)
        #expect(field.isHidden)
        print("PATH_BROWSER searching=\(searching) literalDestination=\(destination.lastPathComponent) navigation=success")
    }
}
