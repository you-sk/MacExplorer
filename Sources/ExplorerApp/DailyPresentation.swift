import Foundation
import ExplorerCore

/// Display strings only; file names, paths, sort keys and group IDs stay unchanged.
struct DailyPresentation {
    let bundle: Bundle
    init(bundle: Bundle = L10n.bundle) { self.bundle = bundle }
    func text(_ key: String) -> String { bundle.localizedString(forKey: key, value: key, table: nil) }
    func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }
    enum Count { case items, results, selected, locations, unreadableFolders, unreadable }
    func count(_ value: Int, _ kind: Count) -> String {
        let keys: (String, String)
        switch kind {
        case .items: keys = ("%@ item", "%@ items")
        case .results: keys = ("%@ result", "%@ results")
        case .selected: keys = ("%@ selected", "%@ selected")
        case .locations: keys = ("%@ location", "%@ locations")
        case .unreadableFolders: keys = ("%@ folder unreadable", "%@ folders unreadable")
        case .unreadable: keys = ("%@ unreadable", "%@ unreadable")
        }
        return format(value == 1 ? keys.0 : keys.1, value.formatted())
    }
    func kind(_ item: FileItem) -> String {
        if item.isNavigable { return text("Folder") }
        if item.url.pathExtension.lowercased() == "app" { return text("Application") }
        if item.isPackage { return text("Package") }
        return item.url.pathExtension.isEmpty ? text("File") : format("%@ file", item.url.pathExtension.uppercased())
    }
    func groupTitle(_ group: FileGroup) -> String {
        if group.id.hasPrefix("kind:"), let item = group.items.first { return kind(item) }
        return text(group.title)
    }
    func storageDetail(_ location: StorageLocation) -> String {
        location.detailLocalizationKey.map(text) ?? location.detail
    }
    func storageOverview(_ locations: [StorageLocation], query: String) -> [StorageLocation] {
        StorageDiscovery.overview(locations).filter {
            query.isEmpty || ($0.title + " " + $0.detail + " " + storageDetail($0)).localizedStandardContains(query)
        }
    }
    func newFolderName(existing: [String]) -> String {
        let base = text("New folder"), names = Set(existing.map { $0.lowercased() })
        var name = base, index = 2
        while names.contains(name.lowercased()) { name = "\(base) (\(index))"; index += 1 }
        return name
    }
}
