import Foundation

/// Field an Albums grid is sorted by.
public enum AlbumSortKey: String, CaseIterable, Sendable {
    case title, artist, genre, year, rating

    public var menuTitle: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .genre: "Genre"
        case .year: "Year"
        case .rating: "Album Rating"
        }
    }
}

/// Direction of the Albums grid sort.
public enum AlbumSortDirection: String, Sendable {
    case ascending, descending

    public var menuTitle: String {
        self == .ascending ? "Ascending" : "Descending"
    }
}

/// Filter, primary/secondary sort and direction for the Albums grid, shared across all OSes.
public struct AlbumBrowserOptions: Equatable, Sendable {
    public var favoritesOnly = false
    public var primary: AlbumSortKey = .title
    public var secondary: AlbumSortKey? = .artist
    public var direction: AlbumSortDirection = .ascending

    public init(
        favoritesOnly: Bool = false,
        primary: AlbumSortKey = .title,
        secondary: AlbumSortKey? = .artist,
        direction: AlbumSortDirection = .ascending
    ) {
        self.favoritesOnly = favoritesOnly
        self.primary = primary
        self.secondary = secondary == primary ? nil : secondary
        self.direction = direction
    }

    /// An album counts as favorite when at least one of its songs is a favorite.
    public func isFavoriteAlbum(_ album: AlbumInfo) -> Bool {
        album.rows.contains(where: \.isFavorite)
    }

    /// Filters and stably sorts `albums` according to the current options.
    public func arranging(_ albums: [AlbumInfo]) -> [AlbumInfo] {
        let filtered = favoritesOnly ? albums.filter(isFavoriteAlbum) : albums
        return filtered.enumerated().sorted { a, b in
            if let decision = orderedBefore(a.element, b.element, by: primary) {
                return decision
            }
            if let secondary, secondary != primary,
               let decision = orderedBefore(a.element, b.element, by: secondary) {
                return decision
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    private func orderedBefore(_ a: AlbumInfo, _ b: AlbumInfo, by key: AlbumSortKey) -> Bool? {
        let aMissing = isMissing(a, key: key)
        let bMissing = isMissing(b, key: key)
        if aMissing != bMissing {
            // Albums without year, genre, artist or rating always fall last regardless of direction.
            return !aMissing
        }
        let order = compare(a, b, by: key)
        guard order != .orderedSame else { return nil }
        return direction == .ascending ? order == .orderedAscending : order == .orderedDescending
    }

    private func isMissing(_ album: AlbumInfo, key: AlbumSortKey) -> Bool {
        switch key {
        case .title: false
        case .artist: album.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .genre: (album.genre ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .year: Int(album.year) == nil
        case .rating: album.rating <= 0
        }
    }

    private func compare(_ a: AlbumInfo, _ b: AlbumInfo, by key: AlbumSortKey) -> ComparisonResult {
        switch key {
        case .title:
            return a.title.localizedStandardCompare(b.title)
        case .artist:
            return a.artist.localizedStandardCompare(b.artist)
        case .genre:
            return (a.genre ?? "").localizedStandardCompare(b.genre ?? "")
        case .year:
            let la = Int(a.year) ?? 0
            let lb = Int(b.year) ?? 0
            return la == lb ? .orderedSame : (la < lb ? .orderedAscending : .orderedDescending)
        case .rating:
            return a.rating == b.rating ? .orderedSame : (a.rating < b.rating ? .orderedAscending : .orderedDescending)
        }
    }
}
