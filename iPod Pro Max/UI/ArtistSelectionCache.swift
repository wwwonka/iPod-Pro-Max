import Foundation
import SwiftCrossUI

/// Stable album buffers across status/progress redraws keep the native song selection intact.
final class ArtistSelectionCache: SwiftCrossUI.ObservableObject {
    struct Group {
        var artist: NamedGroup
        var albums: [AlbumInfo]
        var photoArtist: String?
    }
    private var selected: Set<String> = []
    private var rows: [TrackRow] = []
    private var artists: [NamedGroup] = []
    private var result: Group?

    func group(_ library: Library, selected: Set<String>) -> Group? {
        group(library, index: library.artistBrowse, selected: selected)
    }

    /// The Browse view's selection: one group, or several merged under "N Artists".
    func group(_ library: Library, index: BrowseIndex, selected: Set<String>) -> Group? {
        if self.selected == selected, rows.sameStorage(as: library.allRows), artists.sameStorage(as: index.groups) { return result }
        let names = index.groups.filter { selected.contains($0.id) }
        let changedAlbums = self.selected != selected || !rows.sameStorage(as: library.allRows) || !artists.sameStorage(as: index.groups)
        self.selected = selected
        rows = library.allRows
        artists = index.groups
        guard !names.isEmpty else { result = nil; return nil }
        let albums = changedAlbums || result == nil ? names.flatMap { index.albumsByGroup[$0.id] ?? [] } : result!.albums
        let artist = names.count == 1 ? names[0] : NamedGroup(id: "\(names.count) Artists", count: names.reduce(0) { $0 + $1.count }, albumCount: albums.count)
        result = Group(artist: artist, albums: albums, photoArtist: names.count == 1 ? names[0].id : nil)
        return result
    }
}
