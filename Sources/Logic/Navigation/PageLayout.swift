import Foundation

/// How a page arranges its content, decided in Logic so UI shells only assemble views.
public enum PageLayout: Equatable, Sendable {
    public enum GridKind: Equatable, Sendable {
        case albums
        case playlists
        case games

        /// Key under which this grid saves its cover size and sort (same as `GridSection.key`).
        public var settingsKey: String {
            switch self {
            case .albums: "albums"
            case .playlists: "playlists"
            case .games: "games"
            }
        }

        /// Games only select on a single click. The album transition belongs to the native grid.
        public func activate(_ id: String, onSelect: (String) -> Void, openAlbum: () -> Void) {
            switch self {
            case .albums: openAlbum()
            case .playlists: onSelect(id)
            case .games: break
            }
        }
    }

    public struct BrowseOptions: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            case libraryGroups
            case podcasts
        }

        public let source: Source
        /// Title of the synthetic top row that selects every group (e.g. "All Artists"), or nil when omitted.
        public let allEntryTitle: String?
        public let allowsGroupPhoto: Bool
        /// Saved column width key in `PortablePreferences.listWidths` (must stay identical on disk).
        public let widthKey: String
        public let defaultWidth: Double

        public init(source: Source, allEntryTitle: String? = nil, allowsGroupPhoto: Bool = false,
                    widthKey: String, defaultWidth: Double) {
            self.source = source
            self.allEntryTitle = allEntryTitle
            self.allowsGroupPhoto = allowsGroupPhoto
            self.widthKey = widthKey
            self.defaultWidth = defaultWidth
        }
    }

    /// Plain track table (and unimplemented sections covered by `DetailPane.cover`).
    case list
    case grid(GridKind)
    case browse(BrowseOptions)
    /// Single playlist collection (`PlaylistPage` on Mac, header + track table elsewhere).
    case collection
    case photos
    case device
}

/// Toolbar controls a page asks for before the search field; the view renders each action.
public enum PageToolbarAction: Equatable, Hashable, Sendable {
    case addMusic
    case refreshLibrary
    case albumFilter
    case addAudiobooks
    case addPodcast
    case refreshPodcasts
    case backToAll(title: String)
    case renameVideoPlaylist(String)
    case deleteVideoPlaylist(String)
}

extension SidebarItem {
    /// Layout used by this page. Exhaustive switch: adding a section forces choosing its layout here.
    public var layout: PageLayout {
        switch self {
        case .music, .recentMusic, .favorites, .recentPodcasts, .audiobooks,
             .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist,
             .contacts, .calendars, .notes, .files, .firmware:
            return .list
        case .albums:
            return .grid(.albums)
        case .allPlaylists:
            return .grid(.playlists)
        case .games:
            return .grid(.games)
        case .artists:
            return .browse(.init(source: .libraryGroups, allEntryTitle: "All Artists",
                                 allowsGroupPhoto: true, widthKey: "artists", defaultWidth: 250))
        case .soundtracks:
            return .browse(.init(source: .libraryGroups, widthKey: "soundtracks", defaultWidth: 250))
        case .classical:
            return .browse(.init(source: .libraryGroups, widthKey: "classical", defaultWidth: 250))
        case .podcasts:
            return .browse(.init(source: .podcasts, widthKey: "podcasts", defaultWidth: 260))
        case .playlist:
            return .collection
        case .photos:
            return .photos
        case .device:
            return .device
        }
    }

    /// Toolbar controls in `DetailHeader` before the search field.
    public func toolbarActions(albumOpen: Bool = false, playlistFolderOpen: Bool = false) -> [PageToolbarAction] {
        switch self {
        case .music, .artists, .recentMusic, .favorites, .soundtracks, .classical:
            return [.addMusic, .refreshLibrary]
        case .albums:
            return albumOpen
                ? [.addMusic, .refreshLibrary, .backToAll(title: "All Albums")]
                : [.addMusic, .refreshLibrary, .albumFilter]
        case .allPlaylists:
            return playlistFolderOpen ? [.backToAll(title: "All Playlists")] : []
        case .podcasts, .recentPodcasts:
            return [.addPodcast, .refreshPodcasts]
        case .audiobooks:
            return [.addAudiobooks, .refreshLibrary]
        case .videoPlaylist(let id):
            return [.renameVideoPlaylist(id), .deleteVideoPlaylist(id)]
        case .videos, .movies, .tvShows, .webVideos, .musicVideos,
             .playlist, .photos, .games,
             .contacts, .calendars, .notes, .files, .firmware,
             // Device pages draw inside the unified titlebar without `DetailHeader`.
             .device:
            return []
        }
    }

    /// Key under which `TrackTable` saves column layout and sort order on disk.
    public var tableViewKey: String {
        switch self {
        // Artists overlays the Songs table underneath, keeping its saved column state and scroll position.
        case .artists:
            return "\(SidebarItem.music)"
        case .device, .allPlaylists, .music, .recentMusic, .albums, .soundtracks, .classical,
             .favorites, .podcasts, .recentPodcasts, .audiobooks, .videos, .movies, .tvShows,
             .webVideos, .musicVideos, .photos, .games, .contacts, .calendars, .notes,
             .files, .firmware, .playlist, .videoPlaylist:
            return "\(self)"
        }
    }

    /// Sort scope passed to `TrackTable` ("recent" isolates Recently Added's default sort order).
    public var tableSortScope: String {
        switch self {
        case .recentMusic:
            return "recent"
        case .device, .allPlaylists, .music, .artists, .albums, .soundtracks, .classical,
             .favorites, .podcasts, .recentPodcasts, .audiobooks, .videos, .movies, .tvShows,
             .webVideos, .musicVideos, .photos, .games, .contacts, .calendars, .notes,
             .files, .firmware, .playlist, .videoPlaylist:
            return ""
        }
    }

    /// Whether the page's track table acts on video playlists and video items rather than songs.
    public var usesVideoPlaylists: Bool {
        switch self {
        case .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist:
            return true
        case .device, .allPlaylists, .music, .recentMusic, .artists, .albums, .soundtracks, .classical,
             .favorites, .podcasts, .recentPodcasts, .audiobooks, .photos, .games,
             .contacts, .calendars, .notes, .files, .firmware, .playlist:
            return false
        }
    }
}
