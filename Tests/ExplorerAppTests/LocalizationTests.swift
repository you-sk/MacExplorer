import AppKit
import Foundation
import Testing
@testable import ExplorerApp

@MainActor
struct LocalizationTests {
    @Test func japanesePresentationResourcesPreserveFormatArguments() throws {
        let resourceURL = try #require(L10n.bundle.url(forResource: "ja", withExtension: "lproj"))
        let japanese = try #require(Bundle(url: resourceURL))
        for (key, expected) in [
            ("Name", "名前"), ("Date modified", "更新日時"), ("Type", "種類"), ("Size", "サイズ"),
            ("New", "新規"), ("Open", "開く"), ("Copy", "コピー"),
            ("Open in New Tab", "新規タブで開く"), ("Copy as Path", "パスとしてコピー")
        ] {
            #expect(japanese.localizedString(forKey: key, value: key, table: nil) == expected)
        }
        let template = japanese.localizedString(forKey: "Open with %@", value: nil, table: nil)
        #expect(String(format: template, "Example Editor") == "Example Editorで開く")
        #expect(L10n.text("Unknown localization key") == "Unknown localization key")
    }

    @Test func translatedColumnsRetainSortAndCommandIdentifiers() throws {
        _ = NSApplication.shared
        let browser = BrowserViewController(urls: [FileManager.default.temporaryDirectory], active: 0)
        _ = browser.view
        defer { browser.suspend() }
        let column = try #require(browser.table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("modified")))
        #expect(column.title == L10n.text("Date modified"))
        #expect(column.sortDescriptorPrototype?.key == "modified")
        #expect(browser.operationButtons[.newFolder]?.title == L10n.text("New"))
        let menu = NSMenu()
        ContextMenu.addFileActions(to: menu, enabled: { _ in true }, perform: { _ in })
        let palette = try #require(menu.items.first?.submenu)
        #expect(palette.items.map(\.title).contains(L10n.text("Copy")))
        #expect(palette.items.allSatisfy { $0.action != nil && $0.target != nil })
    }
}
