import Foundation

/// What a section's `Filter` needs to know of a song beyond its row, worked out while indexing.
public struct FilterEntry: Equatable, Sendable {
    /// Title, artist, album, album artist, genre and composer, folded like the search.
    let words: String
    let durationMs: Int
    var rating: Int = 0
}

/// What a section's filter keeps, following the typing like the window's search: while the source stays,
/// a query that grows only looks through what the last one kept, and the same query costs nothing.
struct SectionNarrowing<Value> {
    private var last: (source: Value, revision: Int, needle: String, result: Value)?

    mutating func filter(_ source: Value, revision: Int, query: String, same: (Value, Value) -> Bool,
                         keeping: (Value) -> Value) -> Value {
        guard !query.isEmpty else {
            last = nil
            return source
        }
        let needle = FastSearch.fold(query)
        var candidates = source
        if let last, last.revision == revision, same(last.source, source) {
            if needle == last.needle { return last.result }
            if needle.utf8.starts(with: last.needle.utf8) { candidates = last.result }
        }
        let result = keeping(candidates)
        last = (source, revision, needle, result)
        return result
    }
}

extension Array {
    /// `filter`, without a copy when everything is kept: a first letter often keeps whole albums.
    fileprivate func keeping(_ isIncluded: (Element) -> Bool) -> [Element] {
        guard let miss = firstIndex(where: { !isIncluded($0) }) else { return self }
        var kept = Array(self[..<miss])
        for element in self[(miss + 1)...] where isIncluded(element) { kept.append(element) }
        return kept
    }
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
            let kept = album.rows.keeping(matching)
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
            let all = index.rowsByGroup[group.id] ?? []
            let rows = all.keeping(matching)
            guard !rows.isEmpty else { return nil }
            var albums = index.albumsByGroup[group.id] ?? []
            if rows.count < all.count {
                let kept = Set(rows.map(\.id))
                albums = filtering(albums) { kept.contains($0.id) }
            }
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
