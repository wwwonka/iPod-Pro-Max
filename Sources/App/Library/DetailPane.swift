import Foundation
import iPodKit

/// What the detail pane shows for a sidebar page, platform-neutral and without UI: the song rows
/// (before search), whether the song table is live, and the empty state that covers it. Every
/// backend draws the same decision; `ContentView` only gathers the inputs.
@MainActor struct DetailPane {
    var selection: SidebarItem
    var mode: MusicMode?
    var library: Library
    var selectedAlbumID: String?
    /// The albums of the current cover-grid page (all of them, or one shelf's).
    var albums: [AlbumInfo]
    var addingPodcast = false
    var noPodcasts = true
    var podcastRows: () -> [TrackRow] = { [] }
    var recentPodcastRows: () -> [TrackRow] = { [] }
    var audiobookRows: [TrackRow] = []
    var scanning = false
    /// By Artist: an artist is selected.
    var artistSelected = false
    var favoriteIcon = "heart"
    var subscribedRows: (Playlist) -> [TrackRow] = { _ in [] }
    var isSubscribed: (String) -> Bool = { _ in false }
    var subscriptionIsEmpty: (String) -> Bool = { _ in false }

    /// Which list kind's column configuration applies to the active table.
    var listKind: TrackListKind {
        switch selection {
        case .music: return .allSongs
        case .recentMusic: return .recentMusic
        case .favorites: return .favorites
        case .playlist: return .playlist
        case .albums: return .album
        case .podcasts: return .podcasts
        case .recentPodcasts: return .recentPodcasts
        case .audiobooks: return .audiobooks
        case .tvShows, .videoPlaylist: return .tvShows
        case .videos, .movies, .webVideos, .musicVideos: return .videos
        case .device: return .ipod
        default: return .allSongs
        }
    }

    /// Keeping native rows for reuse must never keep an obscured table interactive.
    var tableActive: Bool {
        switch selection {
        case .music: return mode != .byArtist && !library.allRows.isEmpty
        case .favorites: return !library.favoriteRows.isEmpty
        case .podcasts, .recentPodcasts: return !addingPodcast && !noPodcasts
        case .audiobooks: return !audiobookRows.isEmpty
        case .recentMusic: return !library.recentRows.isEmpty
        case .albums: return selectedAlbumID != nil
        case .playlist: return cover == nil
        case .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist: return cover == nil
        default: return false
        }
    }

    /// The rows the table shows, before search; nil for sections without a table, which keeps the last rows so
    /// the table underneath doesn't reload for nothing.
    var rows: [TrackRow]? {
        switch selection {
        case .music where mode == .byArtist:
            return nil
        case .music:
            return library.allRows
        case .favorites:
            return library.favoriteRows
        case .recentMusic:
            // Newest first, as indexed; the table keeps that order until a header is clicked.
            return library.recentRows
        case .soundtracks, .classical:
            return nil
        case .albums:
            return selectedAlbumID.flatMap { id in albums.first { $0.id == id } }.map { $0.rows }
        case .playlist(let id):
            if let playlist = library.playlists.first(where: { $0.id == id }) {
                if playlist.isFolder {
                    var rows = library.playlists
                        .filter { $0.parentID == id }
                        .flatMap { p in
                            p.subscriptionID != nil
                                ? subscribedRows(p)
                                : (library.rowsByPlaylist[p.id] ?? [])
                        }
                    for i in rows.indices { rows[i].number = "\(i + 1)" }
                    return rows
                }
                if playlist.subscriptionID != nil {
                    return subscribedRows(playlist)
                }
            }
            return library.rowsByPlaylist[id] ?? []
        case .videos:
            return library.videoRows
        case .movies:
            return library.videoRowsByCategory[.movie] ?? []
        case .tvShows:
            return library.videoRowsByCategory[.tvShow] ?? []
        case .webVideos:
            return library.videoRowsByCategory[.webVideo] ?? []
        case .musicVideos:
            return library.videoRowsByCategory[.musicVideo] ?? []
        case .videoPlaylist(let id):
            return library.rowsByVideoPlaylist[id] ?? []
        case .podcasts where addingPodcast, .recentPodcasts where addingPodcast:
            return nil
        case .podcasts:
            return podcastRows()
        case .recentPodcasts:
            return recentPodcastRows()
        case .audiobooks:
            return audiobookRows
        default:
            return nil
        }
    }

    /// What hides the table: empty states and the sections the prototype doesn't have yet.
    var cover: EmptyState? {
        switch selection {
        case .music where library.allRows.isEmpty:
            return EmptyState(icon: "music.note", title: "No Music Yet",
                              message: "Add MP3, AAC, Apple Lossless, WAV or AIFF files, or import your Music app library. FLAC and other formats are converted to AAC when syncing.")
        case .soundtracks where library.shelfAlbums[.soundtracks, default: []].isEmpty,
             .classical where library.shelfAlbums[.classical, default: []].isEmpty:
            return EmptyState(icon: selection.icon, title: "No \(selection.title) Yet",
                              message: "Albums whose genre is \(selection == .soundtracks ? "Soundtrack or Score" : "Classical, Opera or Baroque") appear here.")
        case .music where mode == .byArtist && !artistSelected,
             .soundtracks where !artistSelected, .classical where !artistSelected:
            return EmptyState(icon: "music.mic", title: "Select an Artist",
                              message: "Pick an artist in the list to see their songs.")
        case .podcasts where noPodcasts && !addingPodcast,
             .recentPodcasts where noPodcasts && !addingPodcast:
            return EmptyState(icon: SidebarItem.podcasts.icon, title: "No Podcasts Yet",
                              message: "Subscribe by searching Apple Podcasts or pasting a feed, OHdio or YouTube link with +. Episodes are downloaded here and copied to the iPod's Podcasts menu when you drag them onto it.")
        case .audiobooks where audiobookRows.isEmpty:
            return EmptyState(icon: "book", title: scanning ? "Scanning…" : "No Audiobooks Yet",
                              message: "Choose a folder with + . A subfolder with several files becomes a book with chapters, merged into a single file with chapter marks on the iPod; a single file becomes a one-part book. Drag chapters onto an iPod in the sidebar.")
        case .videos where library.videoRows.isEmpty,
             .movies where library.videoRowsByCategory[.movie, default: []].isEmpty,
             .tvShows where library.videoRowsByCategory[.tvShow, default: []].isEmpty,
             .webVideos where library.videoRowsByCategory[.webVideo, default: []].isEmpty,
             .musicVideos where library.videoRowsByCategory[.musicVideo, default: []].isEmpty:
            return EmptyState(icon: selection.icon, title: "No \(selection.title) Yet",
                              message: "Videos added to the library will appear here according to their category.")
        case .videoPlaylist(let id) where library.rowsByVideoPlaylist[id, default: []].isEmpty:
            return EmptyState(icon: "film.stack", title: "Empty Video Playlist",
                              message: "Add videos from Movies, TV Shows, Web Videos or Music Videos.")
        case .playlist(let id) where library.playlists.first(where: { $0.id == id })?.isFolder == true && !library.playlists.contains(where: { $0.parentID == id }):
            return EmptyState(icon: "folder", title: "Empty Playlist Folder",
                              message: "Drag playlists onto this folder in the sidebar to organize them.")
        case .playlist(let id) where library.playlists.first(where: { $0.id == id })?.isFolder != true && !isSubscribed(id) && library.rowsByPlaylist[id, default: []].isEmpty:
            return EmptyState(icon: "music.note.list", title: "Empty Playlist",
                              message: "Drag songs onto this playlist or use Add to Playlist to add music.")
        case .playlist(let id) where subscriptionIsEmpty(id):
            return EmptyState(icon: "music.note.list", title: "Empty Subscribed Playlist",
                              message: "This subscribed playlist currently has no tracks.")
        case .favorites where library.favoriteRows.isEmpty:
            return EmptyState(icon: favoriteIcon, title: "No Favorites Yet",
                              message: "Click the \(favoriteIcon) next to a song to keep it here.")
        case .recentMusic where library.recentRows.isEmpty:
            return EmptyState(icon: "clock", title: "Nothing Added Recently",
                              message: "Songs you add to your library will appear here, newest first.")
        case .albums where library.albums.isEmpty:
            return EmptyState(icon: "square.stack", title: "No Albums Yet",
                              message: "Music you add to your library will appear here.")
        case .soundtracks where albums.isEmpty:
            return EmptyState(icon: "film", title: "No Soundtracks",
                              message: "Albums whose genre is Soundtrack appear here.")
        case .classical where albums.isEmpty:
            return EmptyState(icon: "music.quarternote.3", title: "No Classical Music",
                              message: "Albums whose genre is Classical appear here.")
        case .recentMusic, .albums, .soundtracks, .classical, .favorites, .allPlaylists:
            return nil
        case .music, .playlist, .podcasts, .recentPodcasts, .audiobooks, .photos, .games, .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist:
            return nil
        case .device:
            // The iPod is gone (its page is drawn before the cover).
            return EmptyState(icon: "ipod", title: "No iPod", message: "This iPod is no longer connected.")
        default:
            return EmptyState(icon: selection.icon, title: "Coming Soon",
                              message: "\(selection.title) isn't available yet.")
        }
    }
}
