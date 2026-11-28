import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

@MainActor
struct DailyLocalizationTests {
    private func bundle(_ language: String) throws -> Bundle {
        let url = try #require(L10n.bundle.url(forResource: language, withExtension: "lproj"))
        return try #require(Bundle(url: url))
    }
    @Test func countsHandleZeroOneAndManyInBothLanguages() throws {
        for language in ["ja", "en"] {
            let strings = DailyPresentation(bundle: try bundle(language))
            let operations = OperationPresentation(bundle: try bundle(language))
            #expect(strings.format("Undo %@", operations.title("Rename")) == (language == "ja" ? "名前変更を取り消す" : "Undo Rename"))
            for count in [0, 1, 2, 20_000] {
                #expect(strings.count(count, .items) == (language == "ja" ? "\(count.formatted())件" : "\(count.formatted()) \(count == 1 ? "item" : "items")"))
                #expect(strings.count(count, .results) == (language == "ja" ? "\(count.formatted())件の検索結果" : "\(count.formatted()) \(count == 1 ? "result" : "results")"))
                #expect(strings.count(count, .locations) == (language == "ja" ? "\(count.formatted())か所" : "\(count.formatted()) \(count == 1 ? "location" : "locations")"))
                #expect(strings.count(count, .selected).contains(count.formatted()))
                #expect(strings.count(count, .unreadableFolders).contains(count.formatted()))
            }
        }
    }
    @Test func kindsGroupsAndNamesKeepCoreIdentityAndUserText() throws {
        let name = String(repeating: "長い日本語名", count: 15) + " Folder %@ 100%.txt"
        let url = URL(fileURLWithPath: "/tmp/" + name)
        let file = FileItem(url: url, name: name, isDirectory: false)
        for language in ["ja", "en"] {
            let strings = DailyPresentation(bundle: try bundle(language))
            #expect(strings.kind(file) == (language == "ja" ? "TXTファイル" : "TXT file"))
            let folder = FileItem(url: url.deletingPathExtension(), name: "Search", isDirectory: true)
            #expect(strings.kind(folder) == (language == "ja" ? "フォルダ" : "Folder"))
            let group = try #require(FileGrouping(key: .kind).sections(from: [file]).first)
            #expect(strings.groupTitle(group) == strings.kind(file))
            #expect(group.id == "kind:TXT file"); #expect(file.kind == "TXT file")
            #expect(file.name == name); #expect(file.url == url)
            let searchTitle = strings.format("%@ — Search Results in %@", "%@", name)
            #expect(searchTitle.contains("%@")); #expect(searchTitle.contains(name))
            let base = language == "ja" ? "新しいフォルダ" : "New folder"
            #expect(strings.newFolderName(existing: [base, base + " (2)"]) == base + " (3)")
        }
        let custom = StorageLocation(url: url, title: "Local disk", detail: "Network drive", kind: .cloud)
        #expect(DailyPresentation(bundle: try bundle("ja")).storageDetail(custom) == "Network drive")
        #expect(custom.detailLocalizationKey == nil) // Never translate user/provider descriptions by value.
        let volume = StorageDiscovery.volume(URL(fileURLWithPath: "/"))
        #expect(volume.detailLocalizationKey == volume.detail)
        #expect(DailyPresentation(bundle: try bundle("ja")).storageOverview([volume], query: "ローカル").map(\.id) == [volume.id])
        #expect(DailyPresentation(bundle: try bundle("en")).storageOverview([volume], query: "Local").map(\.id) == [volume.id])
    }
    @Test func inputDialogsPreserveLiteralNamesAndTranslateValidation() throws {
        _ = NSApplication.shared
        let literal = "Search Folder 日本語 %@ 100%.txt"
        for language in ["ja", "en"] {
            let resource = try bundle(language)
            for title in ["New Folder", "Rename"] {
                let (alert, field) = FileOperationController.nameAlert(title: title, initial: literal, bundle: resource)
                #expect(field.stringValue == literal)
                #expect(alert.window.initialFirstResponder === field)
                #expect(alert.buttons.count == 2)
                #expect(alert.buttons[0].keyEquivalent == "\r")
                #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
                #expect(alert.buttons[0].title == (language == "ja" ? (title == "New Folder" ? "作成" : "名前を変更") : (title == "New Folder" ? "Create" : "Rename")))
            }
            for invalid in ["", ".", "..", "a/b", "a:b", "a\0b"] {
                do { try FileOperationEngine.validateName(invalid); Issue.record("Invalid name was accepted") }
                catch {
                    let alert = FileOperationController.invalidNameAlert(error, bundle: resource)
                    #expect(alert.informativeText.contains(language == "ja" ? "使用できません" : "Enter a name"))
                }
            }
            try FileOperationEngine.validateName(literal)
        }
    }
    @Test func resourceFormatsRetainPlaceholders() throws {
        let enURL = try #require(L10n.bundle.url(forResource: "en", withExtension: "lproj"))
        let jaURL = try #require(L10n.bundle.url(forResource: "ja", withExtension: "lproj"))
        let english = try #require(NSDictionary(contentsOf: enURL.appendingPathComponent("Localizable.strings")) as? [String: String])
        let japanese = try #require(NSDictionary(contentsOf: jaURL.appendingPathComponent("Localizable.strings")) as? [String: String])
        let regex = try NSRegularExpression(pattern: "%[@dulf]+")
        func formats(_ value: String) -> [String] {
            regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).map { (value as NSString).substring(with: $0.range) }
        }
        for (key, value) in english {
            let translation = try #require(japanese[key], "Missing Japanese key: \(key)")
            #expect(formats(value) == formats(translation), "Changed arguments: \(key)")
        }
    }
}
