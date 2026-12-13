/// Stable album buffers across status/progress redraws keep the native song selection intact.
public final class ArtistSelectionCache {
    public struct Group {
        public var artist: NamedGroup
        public var albums: [AlbumInfo]
        public var photoArtist: String?

        public init(artist: NamedGroup, albums: [AlbumInfo], photoArtist: String? = nil) {
            self.artist = artist
            self.albums = albums
            self.photoArtist = photoArtist
        }
    }
    private var selected: Set<String> = []
    private var rows: [TrackRow] = []
    private var artists: [NamedGroup] = []
    private var result: Group?

    public init() {}

    public func group(_ library: Library, selected: Set<String>) -> Group? {
        group(library, index: library.artistBrowse, selected: selected)
    }

    /// The Browse view's selection: "All Artists", one group, or several merged under "N Artists".
    public func group(_ library: Library, index: BrowseIndex, selected: Set<String>) -> Group? {
        if self.selected == selected, rows.sameStorage(as: library.allRows), artists.sameStorage(as: index.groups) { return result }
        let changedAlbums = self.selected != selected || !rows.sameStorage(as: library.allRows) || !artists.sameStorage(as: index.groups)
        self.selected = selected
        rows = library.allRows
        artists = index.groups
        if selected.contains(NamedGroup.allArtistsID), !index.groups.isEmpty {
            let albums: [AlbumInfo] = changedAlbums || result == nil
                ? index.groups.flatMap { group in
                    (index.albumsByGroup[group.id] ?? []).map { var a = $0; if a.artist.isEmpty { a.artist = group.id }; return a }
                }
                : result!.albums
            let artist = NamedGroup(id: "All Artists", count: index.groups.reduce(0) { $0 + $1.count },
                                    albumCount: albums.count, displayName: "All Artists", isAllEntry: true)
            result = Group(artist: artist, albums: albums, photoArtist: nil)
            return result
        }
        let names = index.groups.filter { selected.contains($0.id) }
        guard !names.isEmpty else { result = nil; return nil }
        let albums: [AlbumInfo] = changedAlbums || result == nil
            ? names.flatMap { group in
                (index.albumsByGroup[group.id] ?? []).map { var a = $0; if a.artist.isEmpty { a.artist = group.id }; return a }
            }
            : result!.albums
        let artist = names.count == 1 ? names[0] : NamedGroup(id: "\(names.count) Artists", count: names.reduce(0) { $0 + $1.count }, albumCount: albums.count)
        result = Group(artist: artist, albums: albums, photoArtist: names.count == 1 ? names[0].id : nil)
        return result
    }
}
