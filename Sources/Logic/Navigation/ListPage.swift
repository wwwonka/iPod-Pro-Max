/// A snapshot of the list's identity and commands. Targets are captured when the page is
/// described so that a delayed command cannot reorder a different playlist.
@MainActor
public struct ListPage {
    public let pane: DetailPane
    /// On a host with a dedicated collection view the ordinary list stays mounted underneath.
    public var standardTableActive: Bool { collection == nil && pane.tableActive }
    public let kind: TrackListKind
    public let viewKey: String
    public let sortScope: String
    public let playlists: [PlaylistInfo]
    public let currentPlaylistID: String?
    public let subscriptionPlaylistID: String?
    public let collection: PlaylistInfo?
    public let add: ([String], String) -> Void
    public let remove: ([String], String) -> Void
    public let reorder: (([String], Int) -> Void)?
    public let toggleFavorite: (([String], Bool) -> Void)?
    public let select: ([String]) -> Void

    init(shown: ShownPage, pane: DetailPane, library: Library, session: LibrarySession, navigation: AppNavigation) {
        self.pane = pane
        kind = pane.listKind
        viewKey = shown.tableViewKey
        sortScope = shown.tableSortScope
        currentPlaylistID = shown.currentPlaylistID
        subscriptionPlaylistID = shown.subscriptionPlaylistID
        collection = navigation.playlistID.flatMap { id in library.playlists.first { $0.id == id } }
        if shown.usesVideoPlaylists {
            playlists = library.videoPlaylists
            add = session.addVideos
            remove = session.removeVideos
        } else {
            playlists = library.playlists
            add = session.addTracks
            remove = session.removeTracks
        }
        if let id = navigation.playlistID, navigation.canReorderPlaylist(id), collection?.isFolder == false {
            reorder = { ids, target in
                // A drag may have started before search, filtering or a page change.
                guard navigation.canReorderPlaylist(id) else { return }
                session.reorderTracks(ids, to: target, inPlaylist: id)
            }
        } else {
            reorder = nil
        }
        toggleFavorite = shown.listsSongs ? { session.setFavorite($1, ids: $0) } : nil
        select = { [page = navigation.page] ids in
            if page.remembersPickedSongs && navigation.page == page { navigation.select(songs: ids) }
        }
    }
}

extension TrackListKind {
    public var supportsSyncSelection: Bool {
        switch self {
        case .allSongs, .recentMusic, .favorites, .playlist, .album: true
        case .podcasts, .recentPodcasts, .audiobooks, .videos, .tvShows, .ipod: false
        }
    }
}
