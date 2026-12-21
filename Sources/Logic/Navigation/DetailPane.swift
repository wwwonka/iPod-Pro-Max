import Foundation

/// What a page shows, decided in one place for every OS: the song rows (before search), whether the
/// song table is live, and the empty state that covers it. `ContentView` gathers the inputs, the
/// pages draw the answers. Building one is free: each answer is worked out when asked.
@MainActor public struct DetailPane {
    private let page: SidebarItem
    private let library: Library
    private let openAlbum: AlbumInfo?
    /// The albums of the current cover-grid page (all of them, or one shelf's).
    private let albums: [AlbumInfo]
    private let addingPodcast: Bool
    private let noPodcasts: Bool
    private let podcastRows: () -> [TrackRow]
    private let recentPodcastRows: () -> [TrackRow]
    private let audiobookRows: [TrackRow]
    private let scanning: Bool
    /// In a Browse view: an artist is picked.
    private let artistSelected: Bool
    private let favoriteIcon: String
    private let folderRows: ((String) -> [TrackRow])?
    private let subscribedRows: (PlaylistInfo) -> [TrackRow]
    private let isSubscribed: (String) -> Bool
    private let subscriptionIsEmpty: (String) -> Bool

    public init(page: SidebarItem, library: Library, selectedAlbumID: String? = nil,
                openAlbum: AlbumInfo? = nil, albums: [AlbumInfo], addingPodcast: Bool = false, noPodcasts: Bool = true,
                podcastRows: @escaping () -> [TrackRow] = { [] },
                recentPodcastRows: @escaping () -> [TrackRow] = { [] }, audiobookRows: [TrackRow] = [],
                scanning: Bool = false, artistSelected: Bool = false, favoriteIcon: String = "heart",
                folderRows: ((String) -> [TrackRow])? = nil,
                subscribedRows: @escaping (PlaylistInfo) -> [TrackRow] = { _ in [] },
                isSubscribed: @escaping (String) -> Bool = { _ in false },
                subscriptionIsEmpty: @escaping (String) -> Bool = { _ in false }) {
        self.page = page
        self.library = library
        self.openAlbum = openAlbum ?? (page == .albums ? selectedAlbumID.flatMap { id in albums.first { $0.id == id } } : nil)
        self.albums = albums
        self.addingPodcast = addingPodcast
        self.noPodcasts = noPodcasts
        self.podcastRows = podcastRows
        self.recentPodcastRows = recentPodcastRows
        self.audiobookRows = audiobookRows
        self.scanning = scanning
        self.artistSelected = artistSelected
        self.favoriteIcon = favoriteIcon
        self.folderRows = folderRows
        self.subscribedRows = subscribedRows
        self.isSubscribed = isSubscribed
        self.subscriptionIsEmpty = subscriptionIsEmpty
    }

    /// Which list kind's column configuration applies to the active table.
    public var listKind: TrackListKind {
        switch page {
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
    public var tableActive: Bool {
        switch page {
        case .music: return !library.allRows.isEmpty
        case .favorites: return !library.favoriteRows.isEmpty
        case .podcasts, .recentPodcasts: return !addingPodcast && !noPodcasts
        case .audiobooks: return !audiobookRows.isEmpty
        case .recentMusic: return !library.recentRows.isEmpty
        case .albums: return openAlbum != nil
        case .playlist: return cover == nil
        case .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist: return cover == nil
        default: return false
        }
    }

    /// The rows the table shows, before search; nil for sections without a table, which keeps the last rows so
    /// the table underneath doesn't reload for nothing.
    public var rows: [TrackRow]? {
        switch page {
        case .music:
            return library.allRows
        case .favorites:
            return library.favoriteRows
        case .recentMusic:
            // Newest first, as indexed; the table keeps that order until a header is clicked.
            return library.recentRows
        case .artists, .soundtracks, .classical:
            return nil
        case .albums:
            return openAlbum?.rows
        case .playlist(let id):
            if let playlist = library.playlists.first(where: { $0.id == id }) {
                if playlist.isFolder {
                    return folderRows?(id) ?? Self.folderRows(id, library: library, subscribedRows: subscribedRows)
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

    static func folderRows(_ id: String, library: Library, subscribedRows: (PlaylistInfo) -> [TrackRow]) -> [TrackRow] {
        var rows = library.playlists.filter { $0.parentID == id }.flatMap { child in
            child.subscriptionID != nil ? subscribedRows(child) : (library.rowsByPlaylist[child.id] ?? [])
        }
        for index in rows.indices { rows[index].number = "\(index + 1)" }
        return rows
    }

    /// The search, when it is what leaves the page without songs; nil when it isn't. `shown` is the
    /// rows left by the search: the unfiltered ones are only built once nothing is left to show.
    public func search(_ text: String, hiding shown: [TrackRow]?) -> String? {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, shown?.isEmpty != false, rows?.isEmpty == false else { return nil }
        return query
    }

    /// What hides the table: empty states and the sections the prototype doesn't have yet.
    public var cover: EmptyStateContent? {
        switch page {
        case .music where library.allRows.isEmpty, .artists where library.allRows.isEmpty:
            return EmptyStateContent(icon: "music.note", title: "No Music Yet",
                                     message: "Add MP3, AAC, Apple Lossless, WAV or AIFF files, or import your Music app library. FLAC and other formats are converted to AAC when syncing.")
        case .soundtracks where library.shelfAlbums[.soundtracks, default: []].isEmpty,
             .classical where library.shelfAlbums[.classical, default: []].isEmpty:
            return EmptyStateContent(icon: page.icon, title: "No \(page.title) Yet",
                                     message: "Albums whose genre is \(page == .soundtracks ? "Soundtrack or Score" : "Classical, Opera or Baroque") appear here.")
        case .artists where !artistSelected,
             .soundtracks where !artistSelected, .classical where !artistSelected:
            return EmptyStateContent(icon: "music.mic", title: "Select an Artist",
                                     message: "Pick an artist in the list to see their songs.")
        case .podcasts where noPodcasts && !addingPodcast,
             .recentPodcasts where noPodcasts && !addingPodcast:
            return EmptyStateContent(icon: SidebarItem.podcasts.icon, title: "No Podcasts Yet",
                                     message: "Subscribe by searching Apple Podcasts or pasting a feed, OHdio or YouTube link with +. Episodes are downloaded here and copied to the iPod's Podcasts menu when you drag them onto it.")
        case .audiobooks where audiobookRows.isEmpty:
            return EmptyStateContent(icon: "book", title: scanning ? "Scanning…" : "No Audiobooks Yet",
                                     message: "Choose a folder with + . A subfolder with several files becomes a book with chapters, merged into a single file with chapter marks on the iPod; a single file becomes a one-part book. Drag chapters onto an iPod in the sidebar.")
        case .videos where library.videoRows.isEmpty,
             .movies where library.videoRowsByCategory[.movie, default: []].isEmpty,
             .tvShows where library.videoRowsByCategory[.tvShow, default: []].isEmpty,
             .webVideos where library.videoRowsByCategory[.webVideo, default: []].isEmpty,
             .musicVideos where library.videoRowsByCategory[.musicVideo, default: []].isEmpty:
            return EmptyStateContent(icon: page.icon, title: "No \(page.title) Yet",
                                     message: "Videos added to the library will appear here according to their category.")
        case .videoPlaylist(let id) where library.rowsByVideoPlaylist[id, default: []].isEmpty:
            return EmptyStateContent(icon: "film.stack", title: "Empty Video Playlist",
                                     message: "Add videos from Movies, TV Shows, Web Videos or Music Videos.")
        case .playlist(let id) where library.playlists.first(where: { $0.id == id })?.isFolder == true && !library.playlists.contains(where: { $0.parentID == id }):
            return PlaylistKind.folder.emptyState
        case .playlist(let id) where library.playlists.first(where: { $0.id == id })?.isFolder != true && !isSubscribed(id) && library.rowsByPlaylist[id, default: []].isEmpty:
            return PlaylistKind.standard.emptyState
        case .playlist(let id) where subscriptionIsEmpty(id):
            return PlaylistKind.subscribed.emptyState
        case .favorites where library.favoriteRows.isEmpty:
            return EmptyStateContent(icon: favoriteIcon, title: "No Favorites Yet",
                                     message: "Click the \(favoriteIcon) next to a song to keep it here.")
        case .recentMusic where library.recentRows.isEmpty:
            return EmptyStateContent(icon: "clock", title: "Nothing Added Recently",
                                     message: "Songs you add to your library will appear here, newest first.")
        case .albums where library.albums.isEmpty:
            return EmptyStateContent(icon: "square.stack", title: "No Albums Yet",
                                     message: "Music you add to your library will appear here.")
        case .soundtracks where albums.isEmpty:
            return EmptyStateContent(icon: "film", title: "No Soundtracks",
                                     message: "Albums whose genre is Soundtrack appear here.")
        case .classical where albums.isEmpty:
            return EmptyStateContent(icon: "music.quarternote.3", title: "No Classical Music",
                                     message: "Albums whose genre is Classical appear here.")
        // Every page is named, with no `default`: a forgotten one must not compile, rather than
        // cover its content with "Coming Soon".
        case .recentMusic, .artists, .albums, .soundtracks, .classical, .favorites, .allPlaylists:
            return nil
        case .music, .playlist, .podcasts, .recentPodcasts, .audiobooks, .photos, .games, .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist:
            return nil
        case .device:
            // The iPod is gone (its page is drawn before the cover).
            return EmptyStateContent(icon: "ipod", title: "No iPod", message: "This iPod is no longer connected.")
        case .contacts, .calendars, .notes, .files, .firmware:
            return EmptyStateContent(icon: page.icon, title: "Coming Soon",
                                     message: "\(page.title) isn't available yet.")
        }
    }

}
