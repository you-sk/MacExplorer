import Foundation
import ExplorerCore

/// Presentation only: operation identifiers and literal paths never depend on language.
struct OperationPresentation {
    let bundle: Bundle
    init(bundle: Bundle = L10n.bundle) { self.bundle = bundle }
    func text(_ key: String) -> String { bundle.localizedString(forKey: key, value: key, table: nil) }
    func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }
    func title(_ identifier: String) -> String {
        if identifier.hasPrefix("Undo ") { return format("Undo %@", title(String(identifier.dropFirst(5)))) }
        switch identifier {
        case "Undo": return text("Undo operation")
        case "Trash": return text("Trash operation")
        case "Rename": return text("Rename operation")
        default: return text(identifier)
        }
    }
    func failure(_ detail: OperationFailure) -> String {
        ([detail.arguments.isEmpty ? text(detail.key) : String(format: text(detail.key), locale: .current, arguments: detail.arguments)]
         + detail.causes.map { failure($0) }
         + detail.locations.map { "\(text($0.label)): \($0.path)" }).joined(separator: "\n")
    }
    func error(_ error: Error) -> String { failure(.capture(error)) }
    func status(_ report: OperationReport, title identifier: String) -> String {
        let title = title(identifier)
        let outcome: String
        if report.error != nil { outcome = format("%@ failed", title) }
        else if report.cancelled { outcome = format("%@ cancelled", title) }
        else if report.completed.isEmpty && report.skipped > 0 { outcome = format("%@: no items changed", title) }
        else { outcome = format("%@ complete", title) }
        var parts = [outcome]
        if (report.error != nil || report.cancelled), !report.completed.isEmpty {
            parts.append(format("%ld completed before stopping", report.completed.count))
        }
        if report.skipped > 0 { parts.append(format("%ld skipped", report.skipped)) }
        return parts.joined(separator: " · ")
    }
}
