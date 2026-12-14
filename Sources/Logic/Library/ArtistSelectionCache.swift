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
    private var groups: [NamedGroup] = []
    private var result: Group?
    /// The albums of each group merged in `result`.
    private var merged: [(id: String, albums: [AlbumInfo])] = []

    public init() {}

    public func group(_ library: Library, selected: Set<String>) -> Group? {
        group(library, index: library.artistBrowse, selected: selected)
    }

    /// The Browse view's selection: "All Artists", one group, or several merged under "N Artists".
    /// The same album array comes back until the albums themselves change: an artist's new photo doesn't count.
    public func group(_ library: Library, index: BrowseIndex, selected: Set<String>) -> Group? {
        if self.selected == selected, rows.sameStorage(as: library.allRows), groups.sameStorage(as: index.groups) { return result }
        self.selected = selected
        rows = library.allRows
        groups = index.groups
        let all = selected.contains(NamedGroup.allArtistsID) && !groups.isEmpty
        let picked = all ? groups : groups.filter { selected.contains($0.id) }
        guard !picked.isEmpty else { result = nil; merged = []; return nil }

        let parts = picked.map { (id: $0.id, albums: index.albumsByGroup[$0.id] ?? []) }
        let same = result != nil && parts.count == merged.count
            && zip(parts, merged).allSatisfy { $0.id == $1.id && $0.albums.sameStorage(as: $1.albums) }
        let albums = same ? result!.albums : parts.flatMap { part in
            part.albums.map { var album = $0; if album.artist.isEmpty { album.artist = part.id }; return album }
        }
        merged = parts
        let count = picked.reduce(0) { $0 + $1.count }
        let artist = all ? NamedGroup(id: "All Artists", count: count, albumCount: albums.count, displayName: "All Artists", isAllEntry: true)
            : picked.count == 1 ? picked[0] : NamedGroup(id: "\(picked.count) Artists", count: count, albumCount: albums.count)
        result = Group(artist: artist, albums: albums, photoArtist: !all && picked.count == 1 ? picked[0].id : nil)
        return result
    }
}
