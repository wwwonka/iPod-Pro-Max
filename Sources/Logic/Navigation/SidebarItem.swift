/// The connected iPods' names, by device id: what `SidebarItem.title` answers for an iPod.
@MainActor
public enum ConnectedDeviceTitles {
    public static var names: [String: String] = [:]
}

/// A page of the app: every place the rail and the sidebar lead to.
public enum SidebarItem: Hashable, Sendable {
    case device(String)
    /// Every playlist and folder at the top level, as a cover grid (Apple Music's "All Playlists").
    case allPlaylists
    case music, recentMusic, artists, albums, soundtracks, classical, favorites, podcasts, recentPodcasts, audiobooks, videos, movies, tvShows, webVideos, musicVideos, photos
    /// Sections kept out of the rail, behind its "…" menu.
    case games, contacts, calendars, notes, files, firmware
    case playlist(String)
    case videoPlaylist(String)

    /// Library rows, in the order the SwiftUI app shows them by default.
    public static let library: [SidebarItem] = [.music, .podcasts, .audiobooks, .photos, .videos]
    /// Sections kept out of the rail, reached from its "…" menu.
    public static let otherSections: [SidebarItem] = [.games, .contacts, .calendars, .notes, .files, .firmware]

    /// The album shelf this page shows, for Soundtracks and Classical.
    public var albumShelf: AlbumShelf? {
        switch self {
        case .soundtracks: .soundtracks
        case .classical: .classical
        default: nil
        }
    }
    /// Pages drawn as an album cover grid (Soundtracks and Classical are Browse views).
    public var isAlbumGrid: Bool { self == .albums }
    /// Its rows are songs that can be favorites.
    public var listsSongs: Bool {
        switch self {
        case .music, .artists, .favorites, .recentMusic, .albums, .soundtracks, .classical, .playlist: true
        default: false
        }
    }
    /// The songs picked in its table are those the app acts on.
    public var remembersPickedSongs: Bool {
        switch self {
        case .music, .favorites, .recentMusic, .playlist: true
        default: false
        }
    }
    /// The iPod this page is about.
    public var deviceID: String? { if case .device(let id) = self { id } else { nil } }

    /// The page's name in settings.json (an iPod's page isn't remembered).
    public var persistentName: String? {
        switch self {
        case .device: nil
        case .music: "music"
        case .recentMusic: "recentMusic"
        case .artists: "artists"
        case .albums: "albums"
        case .soundtracks: "soundtracks"
        case .classical: "classical"
        case .favorites: "favorites"
        case .allPlaylists: "allPlaylists"
        case .podcasts: "podcasts"
        case .recentPodcasts: "recentPodcasts"
        case .audiobooks: "audiobooks"
        case .videos: "videos"
        case .movies: "movies"
        case .tvShows: "tvShows"
        case .webVideos: "webVideos"
        case .musicVideos: "musicVideos"
        case .photos: "photos"
        case .games: "games"
        case .contacts: "contacts"
        case .calendars: "calendars"
        case .notes: "notes"
        case .files: "files"
        case .firmware: "firmware"
        case .playlist(let id): "playlist:" + id
        case .videoPlaylist(let id): "videoPlaylist:" + id
        }
    }
    public init?(persistentName name: String) {
        if name.hasPrefix("playlist:") { self = .playlist(String(name.dropFirst("playlist:".count))); return }
        if name.hasPrefix("videoPlaylist:") { self = .videoPlaylist(String(name.dropFirst("videoPlaylist:".count))); return }
        let all: [SidebarItem] = [.allPlaylists, .music, .recentMusic, .artists, .albums, .soundtracks, .classical, .favorites, .podcasts, .recentPodcasts, .audiobooks, .videos, .photos,
                                  .movies, .tvShows, .webVideos, .musicVideos, .games, .contacts, .calendars, .notes, .files, .firmware]
        guard let item = all.first(where: { $0.persistentName == name }) else { return nil }
        self = item
    }

    /// The library section this page belongs to (the rail's button); nil for an iPod's page.
    public var media: SidebarItem? {
        switch self {
        case .music, .recentMusic, .artists, .albums, .soundtracks, .classical, .favorites, .playlist, .allPlaylists: .music
        case .videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist: .videos
        case .recentPodcasts: .podcasts
        case .podcasts, .audiobooks, .photos, .games, .contacts, .calendars, .notes, .files, .firmware: self
        case .device: nil
        }
    }

    /// The section's name in the rail's labels and in the saved order.
    public var railName: String {
        switch self {
        case .music: "Music"
        case .podcasts, .recentPodcasts: "Podcasts"
        case .audiobooks: "Audiobooks"
        case .videos: "Videos"
        case .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist: "Videos"
        case .photos: "Photos"
        case .games: "Games"
        case .contacts: "Contacts"
        case .calendars: "Calendars"
        case .notes: "Notes"
        case .files: "Files"
        case .firmware: "Firmware"
        default: "Section"
        }
    }

    /// Title of a library row; devices and playlists are titled by their name.
    @MainActor public var title: String {
        switch self {
        case .device(let id): ConnectedDeviceTitles.names[id] ?? "iPod"
        case .music: "Songs"
        case .recentMusic: "Recently Added"
        case .artists: "Artists"
        case .albums: "Albums"
        case .soundtracks: "Soundtracks"
        case .classical: "Classical"
        case .favorites: "Favorites"
        case .allPlaylists: "All Playlists"
        case .podcasts: "Podcasts"
        case .recentPodcasts: "Recently Updated"
        case .audiobooks: "Audiobooks"
        case .videos: "Videos"
        case .movies: "Movies"
        case .tvShows: "TV Shows"
        case .webVideos: "Web Videos"
        case .musicVideos: "Music Videos"
        case .photos: "Photos"
        case .games: "Games"
        case .contacts: "Contacts"
        case .calendars: "Calendars"
        case .notes: "Notes"
        case .files: "Files"
        case .firmware: "Firmware"
        case .playlist: "Playlist"
        case .videoPlaylist: "Video Playlist"
        }
    }

    public var icon: String {
        switch self {
        case .device: "ipod"
        case .music: "apple-music"
        case .recentMusic: "clock"
        case .artists: "microphone.dynamic.on.stand"
        case .albums: "square.stack"
        case .soundtracks: "film"
        case .classical: "music.quarternote.3"
        case .favorites: "star"
        case .allPlaylists: "square.grid.3x3"
        case .podcasts: "podcasts"
        case .recentPodcasts: "clock"
        case .audiobooks: "book"
        case .videos: "film.stack"
        case .movies: "film"
        case .tvShows: "tv"
        case .webVideos: "play.tv"
        case .musicVideos: "music.note.tv"
        case .photos: "photo.on.rectangle.angled"
        case .games: "gamecontroller"
        case .contacts: "person"
        case .calendars: "calendar"
        case .notes: "long.text.page.and.pencil"
        case .files: "folder"
        case .firmware: "cpu"
        case .playlist: "music.note.list"
        case .videoPlaylist: "film.stack"
        }
    }
}
