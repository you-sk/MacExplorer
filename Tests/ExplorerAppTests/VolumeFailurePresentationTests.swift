import AppKit
import Testing
import ExplorerCore
@testable import ExplorerApp

@MainActor
struct VolumeFailurePresentationTests {
    @Test func actualVolumeReportsKeepJapaneseFailureAndUnconsumedCutItems() throws {
        guard let path = ProcessInfo.processInfo.environment["EXPLORER_VOLUME_FAILURE_ROOT"] else { return }
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        #expect(root.lastPathComponent.hasPrefix("explorer-p0-volume."))
        let data = try Data(contentsOf: root.appendingPathComponent("ui-reports.json"))
        let records = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        func failure(_ value: [String: Any]) throws -> OperationFailure {
            let key = try #require(value["key"] as? String)
            return OperationFailure(key, arguments: value["arguments"] as? [String] ?? [],
                causes: try (value["causes"] as? [[String: Any]] ?? []).map(failure),
                locations: (value["locations"] as? [[String: String]] ?? []).map { .init($0["label"] ?? "", $0["path"] ?? "") })
        }
        _ = NSApplication.shared
        for kind in ["partial", "os-refusal"] {
            let entry = try #require(records.first { $0["kind"] as? String == kind })
            let title = try #require(entry["operation"] as? String)
            let inputs = (entry["inputs"] as? [String] ?? []).compactMap(URL.init(string:))
            var report = OperationReport()
            report.error = entry["error"] as? String
            report.completed = (entry["completed"] as? [String] ?? []).compactMap(URL.init(string:))
            report.consumedSources = (entry["consumedSources"] as? [String] ?? []).compactMap(URL.init(string:))
            let detail = try #require(entry["failure"] as? [String: Any])
            report.failure = try failure(detail)
            let remaining = FileOperationController.remainingCutURLs(inputs, after: report)
            #expect(remaining == (kind == "partial" ? Array(inputs.dropFirst()) : inputs))
            for language in ["ja", "en"] {
                let url = try #require(L10n.bundle.url(forResource: language, withExtension: "lproj"))
                let bundle = try #require(Bundle(url: url))
                let status = OperationPresentation(bundle: bundle).status(report, title: title)
                #expect(status.contains(language == "ja" ? "失敗しました" : "failed"))
                let alert = FileOperationController.failureAlert(report, title: title, bundle: bundle)
                #expect(alert.informativeText.contains(language == "ja" ? "保全先" : "Recovery files"))
                if kind == "os-refusal" {
                    #expect(alert.informativeText.contains(language == "ja" ? "ゴミ箱へ移動できませんでした" : "could not be sent to Trash"))
                    // Fixture is already removed: retain canonical paths captured while it existed.
                    let paths = try #require(entry["canonicalInputs"] as? [String])
                    let originalPath = try #require(paths.first)
                    #expect(alert.informativeText.contains(originalPath))
                    #expect(URL(fileURLWithPath: originalPath).lastPathComponent == inputs.first?.lastPathComponent)
                } else { #expect(status.contains(language == "ja" ? "1件が完了" : "1 completed")) }
                print("ACTUAL_VOLUME_PRESENTATION kind=\(kind) language=\(language) remainingCut=\(remaining.count) status=\(status)\n\(alert.informativeText)")
            }
        }
    }
}
