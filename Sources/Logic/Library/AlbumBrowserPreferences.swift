import Foundation
import LibraryKit

/// Persisted filter, sort and direction preferences for the Albums grid.
@MainActor
public final class AlbumBrowserPreferences {
    public let didChange = ChangeSignal()
    public private(set) var options = AlbumBrowserOptions()

    private var store: PortableLibraryStore?
    private var loadedStore: URL?

    public init() {}

    func load(_ settings: PortableSettings?, store: PortableLibraryStore) {
        self.store = store
        guard loadedStore != store.data.url else { return }
        loadedStore = store.data.url
        let primary = AlbumSortKey(rawValue: settings?.albumSortPrimary ?? "") ?? .title
        let rawSecondary = settings?.albumSortSecondary ?? "artist"
        let secondary = rawSecondary.isEmpty ? nil : AlbumSortKey(rawValue: rawSecondary)
        let loaded = AlbumBrowserOptions(
            favoritesOnly: settings?.albumFavoritesOnly ?? false,
            primary: primary,
            secondary: secondary,
            direction: (settings?.albumSortAscending ?? true) ? .ascending : .descending
        )
        guard loaded != options else { return }
        options = loaded
        didChange.send()
    }

    public func set(_ newOptions: AlbumBrowserOptions) {
        var normalized = newOptions
        if normalized.secondary == normalized.primary { normalized.secondary = nil }
        guard normalized != options else { return }
        options = normalized
        if let store {
            PortablePreferences.shared.change(in: store) {
                $0.albumFavoritesOnly = normalized.favoritesOnly
                $0.albumSortPrimary = normalized.primary.rawValue
                $0.albumSortSecondary = normalized.secondary?.rawValue ?? ""
                $0.albumSortAscending = normalized.direction == .ascending
            }
        }
        didChange.send()
    }
}
