import Foundation

public struct ColumnSetting: Codable, Equatable, Sendable {
    public var id: String
    public var width: Double
    public var visible: Bool
    public init(id: String, width: Double, visible: Bool = true) { self.id = id; self.width = width; self.visible = visible }
    public static let defaults = [ColumnSetting(id: "name", width: 385), ColumnSetting(id: "modified", width: 185),
        ColumnSetting(id: "kind", width: 140), ColumnSetting(id: "size", width: 85),
        ColumnSetting(id: "location", width: 180), ColumnSetting(id: "created", width: 185, visible: false)]
    public static func sanitize(_ values: [Self]) -> [Self] {
        var seen: Set<String> = []
        var result = values.prefix(32).compactMap { value -> Self? in
            guard defaults.contains(where: { $0.id == value.id }), seen.insert(value.id).inserted else { return nil }
            let fallback = defaults.first { $0.id == value.id }!
            return Self(id: value.id, width: value.width.isFinite ? min(1600, max(value.id == "name" ? 160 : 60, value.width)) : fallback.width,
                        visible: value.id == "name" ? true : value.visible)
        }
        result += defaults.filter { !seen.contains($0.id) }
        return result
    }
}

public struct SidebarExpansion: Codable, Hashable, Sendable {
    public var branch: String
    public var path: String
    public init(branch: String, path: String = "") { self.branch = branch; self.path = path }
    var valid: Bool {
        let sections = ["section:favorites", "overview", "section:network"]
        return branch.count <= 256 && !branch.contains("\0") && path.count <= 4096 && !path.contains("\0") &&
            (path.isEmpty ? sections.contains(branch) : path.hasPrefix("/"))
    }
}
public struct SidebarSession: Codable, Equatable, Sendable {
    public var expanded: [SidebarExpansion]
    public var selected: SidebarExpansion?
    public var selectedPath: String?
    public init(expanded: [SidebarExpansion], selected: SidebarExpansion? = nil, selectedPath: String? = nil) {
        self.expanded = Array(Set(expanded.prefix(256).filter(\.valid))).sorted { ($0.branch, $0.path) < ($1.branch, $1.path) }
        self.selected = selected?.valid == true ? selected : nil
        self.selectedPath = selectedPath.flatMap { $0.count <= 4096 && !$0.contains("\0") && BrowserLocation.restored($0) != nil ? $0 : nil }
    }
    public var sanitized: Self { Self(expanded: expanded, selected: selected, selectedPath: selectedPath) }
}
