import Foundation

/// What a section's `Filter` needs to know of a song beyond its row, worked out while indexing.
public struct FilterEntry: Equatable, Sendable {
    /// Title, artist, album, album artist, genre and composer, folded like the search.
    let words: String
    let durationMs: Int
}

extension Library {
    /// Whether a song has the text of a section's filter; nil when there is nothing to look for.
    public func filterMatch(_ query: String) -> ((TrackRow) -> Bool)? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let needle = FastSearch.fold(query), index = filterIndex
        return { FastSearch.containsUTF8(index[$0.id]?.words ?? FastSearch.rowKey($0), needle: needle) }
    }

    /// The albums with songs that match, holding only those: what they show is what they play.
    public func filtering(_ albums: [AlbumInfo], matching: (TrackRow) -> Bool) -> [AlbumInfo] {
        albums.compactMap { album -> AlbumInfo? in
            let kept = album.rows.filter(matching)
            guard kept.count < album.rows.count else { return album }
            guard !kept.isEmpty else { return nil }
            var album = album
            album.rows = kept
            album.durationMs = kept.reduce(0) { $0 + (filterIndex[$1.id]?.durationMs ?? 0) }
            return album
        }
    }

    /// A Browse view narrowed to what matches: the groups with such songs, and only those songs.
    /// Each song is matched once; its albums follow from what was kept.
    func filtering(_ index: BrowseIndex, matching: (TrackRow) -> Bool) -> BrowseIndex {
        var result = BrowseIndex(groups: [], albumsByGroup: [:], rowsByGroup: [:])
        result.groups = index.groups.compactMap { group -> NamedGroup? in
            let rows = (index.rowsByGroup[group.id] ?? []).filter(matching)
            guard !rows.isEmpty else { return nil }
            let kept = Set(rows.map(\.id))
            let albums = filtering(index.albumsByGroup[group.id] ?? []) { kept.contains($0.id) }
            result.rowsByGroup[group.id] = rows
            result.albumsByGroup[group.id] = albums
            var group = group
            group.count = rows.count
            group.albumCount = albums.count
            return group
        }
        return result
    }
}
