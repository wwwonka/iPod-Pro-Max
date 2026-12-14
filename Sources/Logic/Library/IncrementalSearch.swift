import Foundation

/// A search that follows the typing: the words of each item are folded once, and a longer query only
/// looks through what the shorter one found. The same array comes back while nothing changes, so a
/// list doesn't reload.
public struct IncrementalSearch<Item> {
    private let words: (Item) -> String
    private(set) var items: [Item] = []
    private var keys: [String]?
    private var needle = ""
    private var foundIndices: [Int] = []
    private var found: [Item] = []

    init(words: @escaping (Item) -> String) { self.words = words }

    public mutating func filter(_ items: [Item], query: String) -> [Item] {
        if !items.sameStorage(as: self.items) {
            self.items = items
            keys = nil
            forget()
        }
        guard !query.isEmpty else {
            forget()
            return items
        }
        let next = FastSearch.fold(query)
        if next == needle { return found }
        let keys = keys ?? items.map(words)
        self.keys = keys
        let candidates = !needle.isEmpty && next.hasPrefix(needle) ? foundIndices : Array(items.indices)
        foundIndices = candidates.filter { FastSearch.containsUTF8(keys[$0], needle: next) }
        found = foundIndices.map { items[$0] }
        needle = next
        return found
    }

    /// Words folded beforehand, away from the main actor.
    mutating func prepare(_ keys: [String], for items: [Item]) {
        if self.keys == nil, items.sameStorage(as: self.items) { self.keys = keys }
    }

    private mutating func forget() {
        needle = ""
        foundIndices = []
        found = []
    }
}

extension IncrementalSearch<AlbumInfo> {
    /// By title and artist.
    public static var albums: Self { Self(words: FastSearch.albumKey) }
}

/// Keeps the songs found in each album, and the albums that have some.
public struct AlbumSongSearch {
    private var albums: [AlbumInfo] = []
    private var keys: [[String]] = []

    public init() {}

    public mutating func filter(_ albums: [AlbumInfo], query: String) -> [AlbumInfo] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return albums }
        if !albums.sameStorage(as: self.albums) {
            keys = albums.map { $0.rows.map(FastSearch.rowKey) }
            self.albums = albums
        }
        let needle = FastSearch.fold(query)
        return zip(albums, keys).compactMap { album, keys in
            var kept = album
            kept.rows = zip(album.rows, keys).compactMap { FastSearch.containsUTF8($1, needle: needle) ? $0 : nil }
            return kept.rows.isEmpty ? nil : kept
        }
    }
}
