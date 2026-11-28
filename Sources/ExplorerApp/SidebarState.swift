import Foundation

/// An occurrence in a branch, rather than a row number or transient FolderNode.
/// The same URL in Favorites and in a volume has independent expansion state.
struct SidebarNodeID: Hashable, Sendable {
    let branch: String
    let path: String
    init(branch: String, path: String = "") { self.branch = branch; self.path = path }
    init(branch: String, url: URL) { self.branch = branch; path = Self.path(url) }
    static func path(_ url: URL) -> String { url.isFileURL ? url.standardizedFileURL.path : url.absoluteString }
    static let favorites = Self(branch: "section:favorites")
    static let overview = Self(branch: "overview")
    static let network = Self(branch: "section:network")
}

struct SidebarState {
    var expanded: Set<SidebarNodeID> = [.favorites, .overview, .network]
    var selectedURL: URL?
    var selectedNode: SidebarNodeID?
}
