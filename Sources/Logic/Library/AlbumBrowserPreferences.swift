import Foundation
import LibraryKit

/// Persisted filter, sort and direction of each cover grid.
@MainActor
public final class AlbumBrowserPreferences {
    public let didChange = ChangeSignal()
    /// The Albums grid.
    public private(set) var options = AlbumBrowserOptions()
    /// The other grids, by `GridKind.settingsKey`; absent until chosen.
    private var others: [String: AlbumBrowserOptions] = [:]

    private var store: PortableLibraryStore?
    private var loadedStore: URL?

    public init() {}

    public func options(for kind: PageLayout.GridKind) -> AlbumBrowserOptions {
        kind == .albums ? options : others[kind.settingsKey] ?? .standard(for: kind)
    }

    func load(_ settings: PortableSettings?, store: PortableLibraryStore) {
        self.store = store
        guard loadedStore != store.data.url else { return }
        loadedStore = store.data.url
        let loaded = Self.options(
            for: .albums, primary: settings?.albumSortPrimary ?? "",
            secondary: settings?.albumSortSecondary ?? "artist",
            ascending: settings?.albumSortAscending ?? true,
            favoritesOnly: settings?.albumFavoritesOnly ?? false)
        var loadedOthers: [String: AlbumBrowserOptions] = [:]
        for kind in [PageLayout.GridKind.playlists, .games] {
            guard let saved = settings?.gridSorts[kind.settingsKey] else { continue }
            loadedOthers[kind.settingsKey] = Self.options(
                for: kind, primary: saved.primary, secondary: saved.secondary, ascending: saved.ascending)
        }
        guard loaded != options || loadedOthers != others else { return }
        options = loaded
        others = loadedOthers
        didChange.send()
    }

    /// A saved choice, keeping only the keys this kind of grid offers.
    private static func options(for kind: PageLayout.GridKind, primary: String, secondary: String,
                                ascending: Bool, favoritesOnly: Bool = false) -> AlbumBrowserOptions {
        let keys = AlbumSortKey.keys(for: kind)
        let offered = { (raw: String) in AlbumSortKey(rawValue: raw).flatMap { keys.contains($0) ? $0 : nil } }
        return AlbumBrowserOptions(
            favoritesOnly: favoritesOnly,
            primary: offered(primary) ?? AlbumBrowserOptions.standard(for: kind).primary,
            secondary: offered(secondary),
            direction: ascending ? .ascending : .descending)
    }

    public func set(_ newOptions: AlbumBrowserOptions, for kind: PageLayout.GridKind = .albums) {
        var cleaned = newOptions
        if cleaned.secondary == cleaned.primary { cleaned.secondary = nil }
        let normalized = cleaned
        guard normalized != options(for: kind) else { return }
        if kind == .albums { options = normalized } else { others[kind.settingsKey] = normalized }
        if let store {
            PortablePreferences.shared.change(in: store) {
                if kind == .albums {
                    $0.albumFavoritesOnly = normalized.favoritesOnly
                    $0.albumSortPrimary = normalized.primary.rawValue
                    $0.albumSortSecondary = normalized.secondary?.rawValue ?? ""
                    $0.albumSortAscending = normalized.direction == .ascending
                } else {
                    $0.gridSorts[kind.settingsKey] = GridSortSetting(
                        primary: normalized.primary.rawValue,
                        secondary: normalized.secondary?.rawValue ?? "",
                        ascending: normalized.direction == .ascending)
                }
            }
        }
        didChange.send()
    }
}
