import AppKit
import ExplorerCore

/// Sources for the root entries. Tests use only owned fixtures and a private notification center.
@MainActor
struct SidebarSources {
    var favorites: () -> [Favorite]
    var locations: () -> [StorageLocation]
    var refresh: () -> Void
    var showsStartupDisk: Bool
    static var system: Self {
        Self(favorites: { FavoriteStore.shared.favorites.items }, locations: { StorageStore.shared.locations },
             refresh: { StorageStore.shared.refreshIfNeeded() }, showsStartupDisk: !DemoData.active)
    }
}
