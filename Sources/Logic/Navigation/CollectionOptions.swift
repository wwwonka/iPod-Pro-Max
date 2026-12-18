import Foundation

/// The table inside an album or playlist. Original order is always the exact source order.
public struct CollectionOptions: Equatable, Sendable {
    public enum Key: String, Sendable { case order, title = "Title", artist = "Artist", time = "Time", rating = "Rating" }
    public var filterRevision: UInt64 = 0
    public var text = ""
    public var favoritesOnly = false
    public private(set) var key = Key.order
    public private(set) var ascending = true

    public init() {}

    public var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    public func permitsReorder(search: String) -> Bool {
        key == .order && !favoritesOnly && text.isEmpty && search.isEmpty
    }

    public var emptyState: EmptyStateContent? {
        if !query.isEmpty { return .noResults("songs", query) }
        if favoritesOnly {
            return EmptyStateContent(icon: "heart", title: "No Favorite Songs",
                                     message: "Choose All Songs to see every song.")
        }
        return nil
    }

    public mutating func apply(_ choice: AlbumBrowserMenu.Choice) {
        switch choice {
        case .onlyFavorites: favoritesOnly = true
        case .showAll: favoritesOnly = false
        case .collection(let value):
            key = value
            if key == .order { ascending = true }
        case .ascending, .descending: ascending = key == .order || choice == .ascending
        default: break
        }
    }

    public func menu(playlist: Bool) -> [AlbumBrowserMenu.Item] {
        typealias Item = AlbumBrowserMenu.Item
        let keys: [Key] = [.order, .title, .artist, .time, .rating]
        let order = playlist ? "Playlist Order" : "Album Order"
        var items = keys.map {
            Item(title: $0 == .order ? order : $0.rawValue, choice: .collection($0), checked: key == $0)
        }
        items += [.separator,
                  Item(title: "Ascending", choice: .ascending, checked: ascending, enabled: key != .order),
                  Item(title: "Descending", choice: .descending, checked: !ascending, enabled: key != .order)]
        return [Item(title: "All Songs", choice: .showAll, checked: !favoritesOnly),
                Item(title: "Only Favorites", choice: .onlyFavorites, checked: favoritesOnly),
                .separator, Item(title: "Sort Options", children: items)]
    }

    func sorted(_ rows: [TrackRow], index: [String: FilterEntry]) -> [TrackRow] {
        guard key != .order else { return rows }
        // Swift's stable sort keeps equal keys in source order, including duplicate occurrences.
        func number(_ row: TrackRow) -> Int {
            if key == .rating { return index[row.id]?.rating ?? 0 }
            return index[row.id]?.durationMs ?? TrackListSort.seconds(row.duration) * 1000
        }
        return rows.sorted { a, b in
            let (left, right) = ascending ? (a, b) : (b, a)
            switch key {
            case .title: return left.title.localizedStandardCompare(right.title) == .orderedAscending
            case .artist: return left.artist.localizedStandardCompare(right.artist) == .orderedAscending
            case .time, .rating: return number(left) < number(right)
            case .order: return false
            }
        }
    }

    /// The native overlay lives independently of the grid's selection and search.
    public func album(_ source: AlbumInfo, library: Library?) -> AlbumInfo {
        var album = source
        let needle = FastSearch.fold(query)
        let match = library?.filterMatch(query)
        if favoritesOnly || !query.isEmpty {
            album.rows = source.rows.filter { row in
                (!favoritesOnly || row.isFavorite) &&
                (match?(row) ?? (needle.isEmpty || FastSearch.rowKey(row).contains(needle)))
            }
            album.durationMs = album.rows.reduce(0) {
                $0 + (library?.filterIndex[$1.id]?.durationMs ?? TrackListSort.seconds($1.duration) * 1000)
            }
        }
        album.rows = sorted(album.rows, index: library?.filterIndex ?? [:])
        return album
    }
}
