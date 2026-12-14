import Foundation

/// The artist's albums as one list: search, row identity and song selection share this index.
public struct ArtistSongs {
    public enum Entry {
        case album(AlbumInfo)
        case song(TrackRow)
        case spacer(Double)
    }
    public struct Section {
        public let album: AlbumInfo
        public let headerRow: Int
        public let spacerRow: Int
    }

    public private(set) var entries: [Entry] = []
    public private(set) var sections: [Section] = []
    /// Playback and menus reuse this buffer instead of flattening albums on every click.
    public private(set) var tracks: [TrackRow] = []
    private var albumIndices: [Int] = []
    private var songIndices: [Int] = []
    private var search = AlbumSongSearch()

    public init() {}

    /// The renderer supplies spacing; the list owns its search cache and row indexes.
    public mutating func rebuild(_ albums: [AlbumInfo], query: String, spacerHeight: (Int) -> Double) {
        entries = []
        sections = []
        tracks = []
        albumIndices = []
        songIndices = []
        for (index, album) in search.filter(albums, query: query).enumerated() {
            let header = entries.count
            entries.append(.album(album))
            albumIndices.append(index)
            songIndices.append(-1)
            for (songIndex, song) in album.rows.enumerated() {
                entries.append(.song(song))
                albumIndices.append(index)
                songIndices.append(songIndex)
            }
            sections.append(Section(album: album, headerRow: header, spacerRow: entries.count))
            entries.append(.spacer(spacerHeight(album.rows.count)))
            albumIndices.append(index)
            songIndices.append(-1)
            tracks.append(contentsOf: album.rows)
        }
    }

    public mutating func updateSpacing(minimumChange: Double, _ height: (Int) -> Double) -> IndexSet {
        var changed = IndexSet()
        for section in sections {
            let next = height(section.album.rows.count)
            if entries.indices.contains(section.spacerRow),
               case .spacer(let current) = entries[section.spacerRow],
               abs(current - next) >= minimumChange {
                entries[section.spacerRow] = .spacer(next)
                changed.insert(section.spacerRow)
            }
        }
        return changed
    }

    public func albumIndex(at row: Int) -> Int { albumIndices.indices.contains(row) ? albumIndices[row] : -1 }
    public func songIndex(at row: Int) -> Int { songIndices.indices.contains(row) ? max(0, songIndices[row]) : row }
    public func song(at row: Int) -> TrackRow? {
        guard entries.indices.contains(row), case .song(let song) = entries[row] else { return nil }
        return song
    }
    public func selected(_ rows: IndexSet) -> [TrackRow] { rows.compactMap(song(at:)) }
    public func targets(at row: Int, selected rows: IndexSet) -> [TrackRow] {
        selected(rows.contains(row) ? rows : IndexSet(integer: row))
    }
    public func favoriteChange(at row: Int, selected: IndexSet, isFavorite: (TrackRow) -> Bool) -> (ids: [String], value: Bool)? {
        guard song(at: row) != nil else { return nil }
        let songs = targets(at: row, selected: selected)
        return (songs.map(\.id), songs.contains { !isFavorite($0) })
    }
    public func reselect(_ ids: Set<String>) -> IndexSet {
        IndexSet(entries.indices.filter { song(at: $0).map { ids.contains($0.id) } ?? false })
    }

    public var summary: String {
        "\(sections.count) ALBUM\(sections.count == 1 ? "" : "S"), \(songCount(tracks.count).uppercased())"
    }
    public static func albumSummary(_ count: Int, durationMs: Int) -> String {
        let songs = songCount(count).uppercased()
        guard let time = formattedAlbumDuration(durationMs: durationMs, fullUnits: false)?.uppercased() else { return songs }
        return "\(songs), \(time)"
    }
    public static func dragIDs(_ rows: [TrackRow]) -> [String] {
        let available = rows.compactMap { $0.path != nil ? $0.id : nil }
        return available.isEmpty ? rows.map(\.id) : available
    }

    public enum MenuItem {
        case play, next, append, playlists([PlaylistInfo]), reveal

        public var title: String {
            switch self {
            case .play: "Play"
            case .next: "Play Next"
            case .append: "Add to Queue"
            case .playlists: "Add to Playlist"
            case .reveal: "Reveal in Finder"
            }
        }
    }
    public static let moreHelp = "More"

    public static func menu(for songs: [TrackRow], playlists: [PlaylistInfo]) -> [MenuItem] {
        var items: [MenuItem] = []
        if songs.count == 1, songs[0].path != nil { items.append(.play) }
        items += [.next, .append]
        let choices = playlists.filter { !$0.isFolder }
        if !choices.isEmpty { items.append(.playlists(choices)) }
        if songs.contains(where: { $0.path != nil }) { items.append(.reveal) }
        return items
    }
}
