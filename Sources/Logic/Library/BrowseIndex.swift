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

    /// Same groups with fresh artist photos.
    public func withPhotos(_ photo: (NamedGroup) -> URL?) -> BrowseIndex {
        var copy = self
        copy.groups = groups.map { var g = $0; g.photo = photo(g); return g }
        return copy
    }
}
