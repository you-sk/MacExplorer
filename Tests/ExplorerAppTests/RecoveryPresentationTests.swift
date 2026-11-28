import AppKit
import Testing
@testable import ExplorerApp
@testable import ExplorerCore

@MainActor
struct RecoveryPresentationTests {
    private func bundle(_ language: String) throws -> Bundle {
        let url = try #require(L10n.bundle.url(forResource: language, withExtension: "lproj"))
        return try #require(Bundle(url: url))
    }
    @Test func japaneseAndEnglishOutcomesKeepCountsAndOperationIdentifiers() throws {
        for language in ["en", "ja"] {
            let strings = OperationPresentation(bundle: try bundle(language))
            var report = OperationReport()
            #expect(strings.status(report, title: "Copy") == (language == "ja" ? "コピーが完了しました" : "Copy complete"))
            report.error = "failure"
            report.completed = [URL(fileURLWithPath: "/tmp/日本語.txt")]; report.skipped = 2
            #expect(strings.status(report, title: "Move") == (language == "ja"
                ? "移動に失敗しました · 停止するまでに1件が完了 · 2件をスキップ"
                : "Move failed · 1 completed before stopping · 2 skipped"))
            report.error = nil; report.cancelled = true
            #expect(strings.status(report, title: "Undo").contains(language == "ja" ? "取り消しを中断しました" : "Undo cancelled"))
            report.cancelled = false; report.completed = []
            #expect(strings.status(report, title: "Copy").contains(language == "ja" ? "変更した項目はありません" : "no items changed"))
        }
    }
    @Test func conflictButtonsRetainSafeDefaultAndActionOrderInBothLanguages() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-conflict-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("元/Folder"), target = root.appendingPathComponent("先/Folder")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        // Obtain the actual conflict through the public engine without mutating either folder.
        let conflict = FileConflict(source: source, destination: target, destinationIsDirectory: true)
        for language in ["en", "ja"] {
            let alert = FileOperationController.conflictAlert(conflict, bundle: try bundle(language))
            #expect(alert.buttons.map(\.title) == (language == "ja" ? ["両方を残す", "置き換える", "スキップ", "キャンセル"] : ["Keep Both", "Replace", "Skip", "Cancel"]))
            #expect(alert.buttons[0].keyEquivalent == "\r")
            #expect(alert.buttons[3].keyEquivalent == "\u{1b}")
            #expect(alert.informativeText.contains(source.path)); #expect(alert.informativeText.contains(target.path))
            #expect(alert.informativeText.contains(language == "ja" ? "統合されません" : "not merged"))
            #expect(alert.suppressionButton?.state == .off)
        }
    }
    @Test func actualFilesystemPermissionFailureIsJapaneseAndPreservesLiteralPaths() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("explorer-ja-failure-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent("Journal").path); try? fm.removeItem(at: root) }
        let journal = root.appendingPathComponent("Journal")
        try fm.createDirectory(at: journal, withIntermediateDirectories: false)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: journal.path)
        let source = root.appendingPathComponent("日本語 %@ 100%.txt")
        try Data("original".utf8).write(to: source)
        let engine = FileOperationEngine(recoveryDirectory: journal)
        let report = await engine.perform(.trash([source]))
        #expect(report.error != nil)
        let alert = FileOperationController.failureAlert(report, title: "Trash", bundle: try bundle("ja"))
        #expect(alert.messageText == "ゴミ箱への移動を完了できませんでした")
        #expect(alert.informativeText.contains("アクセスが拒否されました"))
        #expect(alert.informativeText.contains("操作を開始しませんでした"))
        #expect(alert.informativeText.contains("保全先: " + journal.path))
        #expect(try Data(contentsOf: source) == Data("original".utf8))
        let detail = FileOperationError("%@ has changed since this operation was recorded. Check the reported locations before retrying.", arguments: [source.path])
        let translated = OperationPresentation(bundle: try bundle("ja")).error(detail)
        #expect(translated.contains(source.path)); #expect(translated.contains("変更されています"))
    }
    @Test func mismatchedTransferHasJapaneseExplanationAndLiteralRecoveryPaths() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("explorer-integrity-ja-\(UUID())").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        for name in ["Source", "Destination"] { try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false) }
        let source = root.appendingPathComponent("Source/日本語 %@ 100%.txt")
        try Data("original".utf8).write(to: source)
        let engine = FileOperationEngine(trashItem: { _ in throw FileOperationError("Unexpected Trash") },
            volumeID: { url in url.path.contains("/Source/") ? 1 : 2 }, afterTransferCommit: { _ in },
            recoveryDirectory: root.appendingPathComponent("Journal"), copyItem: { from, to in
                try FileManager().copyItem(at: from, to: to)
                if to.lastPathComponent.hasPrefix(".explorer-staging-") { try Data("corrupt!".utf8).write(to: to) }
            })
        let report = await engine.perform(.move([source], to: root.appendingPathComponent("Destination")))
        #expect(report.error != nil); #expect(report.completed.isEmpty); #expect(report.consumedSources.isEmpty)
        for language in ["en", "ja"] {
            let alert = FileOperationController.failureAlert(report, title: "Move", bundle: try bundle(language))
            #expect(alert.informativeText.contains(language == "ja" ? "転送したデータがコピー元と一致しません" : "does not match the source"))
            #expect(alert.informativeText.contains(source.path))
            #expect(alert.informativeText.contains(root.appendingPathComponent("Journal").path))
            #expect(alert.informativeText.contains(language == "ja" ? "未公開のコピー" : "Unpublished copy"))
        }
        #expect(try Data(contentsOf: source) == Data("original".utf8))
    }

}
