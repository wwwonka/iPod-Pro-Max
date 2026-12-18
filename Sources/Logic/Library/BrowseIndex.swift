import Foundation

/// The Browse view's data: a list of groups (artists, composers…) and, for each, its albums.
/// Built once while indexing; Artists, Soundtracks and Classical all draw it the same way.
public struct BrowseIndex {
    public var groups: [NamedGroup] = []
    public var albumsByGroup: [String: [AlbumInfo]] = [:]
    public var rowsByGroup: [String: [TrackRow]] = [:]

    init(groups: [NamedGroup], albumsByGroup: [String: [AlbumInfo]], rowsByGroup: [String: [TrackRow]]) {
        self.groups = groups
        self.albumsByGroup = albumsByGroup
        self.rowsByGroup = rowsByGroup
    }

    /// Groups `albums` by album artist, keeping the library's artist entries (covers, photos).
    init(albums: [AlbumInfo], artists: [NamedGroup]) {
        albumsByGroup = Dictionary(grouping: albums, by: \.artist)
        rowsByGroup = albumsByGroup.mapValues { $0.flatMap(\.rows) }
        let known = Dictionary(artists.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        groups = albumsByGroup.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
            var group = known[name] ?? NamedGroup(id: name, count: 0)
            group.count = rowsByGroup[name]?.count ?? 0
            group.albumCount = albumsByGroup[name]?.count ?? 0
            return group
        }
    }

    /// Keep punctuation significant (AC/DC and ACDC may be distinct credits).
    public static func artistKey(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    public struct List {
        public let index: BrowseIndex
        public let allTitle: String
        public let displayed: [NamedGroup]
        public let counter: String?
        private let visibleIDs: Set<String>?

        /// `source` already holds only what matches `query`, the section's filter.
        init(_ source: BrowseIndex, allTitle: String, favorites: Set<String>, onlyFavorites: Bool, query: String = "") {
            self.allTitle = allTitle
            var filtered = source
            if !favorites.isEmpty || onlyFavorites {
                filtered.groups = source.groups.compactMap { group in
                    var item = group
                    item.isFavoriteArtist = favorites.contains(artistKey(item.id))
                    return onlyFavorites && !item.isFavoriteArtist ? nil : item
                }
            }
            index = filtered
            visibleIDs = onlyFavorites || !query.isEmpty ? Set(filtered.groups.map(\.id)) : nil
            let total = filtered.groups.reduce(0) { $0 + $1.count }
            let all = NamedGroup(id: NamedGroup.allArtistsID, count: total,
                                 albumCount: filtered.groups.reduce(0) { $0 + $1.albumCount },
                                 displayName: allTitle, isAllEntry: true)
            displayed = [all] + filtered.groups
            counter = SectionCounter.shown(total, .songs, query: query, favoritesOnly: onlyFavorites)
        }

        public func selection(_ requested: Set<String>) -> Set<String> {
            guard let visibleIDs else { return requested }
            let kept = requested.intersection(visibleIDs)
            return kept.isEmpty ? [NamedGroup.allArtistsID] : kept
        }
    }

    /// Same groups with fresh artist photos.
    public func withPhotos(_ photo: (NamedGroup) -> URL?) -> BrowseIndex {
        var copy = self
        copy.groups = groups.map { var g = $0; g.photo = photo(g); return g }
        return copy
    }
}
