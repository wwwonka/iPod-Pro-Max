import Foundation
import LibraryKit

/// A song as `library.json` stores it, with only what the lists need; unknown keys are ignored.
public struct Track: Decodable {
    public var id: String
    public var title: String
    public var path: String? = nil
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var year: Int?
    public var trackNumber: Int?
    public var trackCount: Int?
    public var discNumber: Int?
    public var discCount: Int?
    public var durationMs: Int?
    public var genre: String?
    public var artworkKey: String?
    public var lyrics: String? = nil
    public var hasLyrics: Bool? = nil
    public var dateAdded: Date? = nil
    public var rating: Int? = nil
    public var isFavorite: Bool? = nil
    public var section: MusicSection? = nil
    public var audioFingerprint: String? = nil
    /// `LibraryTrack.isVideoSound`.
    var isVideoSound: Bool? = nil
    var composer: String? = nil
    var comment: String? = nil
    var grouping: String? = nil
    var bpm: Int? = nil
    var bitrate: Int? = nil
    var fileSize: Int64? = nil
    var fileExtension: String? = nil
    var isLossless: Bool? = nil
    var dateModified: Date? = nil
    var compilation: Bool? = nil

    init(id: String, title: String, path: String? = nil, artist: String? = nil, album: String? = nil,
                albumArtist: String? = nil, year: Int? = nil, trackNumber: Int? = nil, trackCount: Int? = nil,
                discNumber: Int? = nil, discCount: Int? = nil,
                durationMs: Int? = nil, genre: String? = nil, artworkKey: String? = nil, lyrics: String? = nil,
                hasLyrics: Bool? = nil, dateAdded: Date? = nil, rating: Int? = nil, isFavorite: Bool? = nil,
                section: MusicSection? = nil, audioFingerprint: String? = nil, isVideoSound: Bool? = nil,
                composer: String? = nil, comment: String? = nil, grouping: String? = nil, bpm: Int? = nil,
                bitrate: Int? = nil, fileSize: Int64? = nil, fileExtension: String? = nil,
                isLossless: Bool? = nil, dateModified: Date? = nil, compilation: Bool? = nil) {
        self.isVideoSound = isVideoSound
        self.composer = composer
        self.comment = comment
        self.grouping = grouping
        self.bpm = bpm
        self.bitrate = bitrate
        self.fileSize = fileSize
        self.fileExtension = fileExtension
        self.isLossless = isLossless
        self.dateModified = dateModified
        self.id = id
        self.title = title
        self.path = path
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.year = year
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.durationMs = durationMs
        self.genre = genre
        self.artworkKey = artworkKey
        self.lyrics = lyrics
        self.hasLyrics = hasLyrics
        self.dateAdded = dateAdded
        self.rating = rating
        self.isFavorite = isFavorite
        self.section = section
        self.audioFingerprint = audioFingerprint
    }
}

public struct PlaylistInfo: Decodable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var trackIDs: [String]
    public var isFolder: Bool = false
    public var parentID: String? = nil
    public var subscriptionID: String? = nil

    public init(id: String, name: String, trackIDs: [String], isFolder: Bool = false, parentID: String? = nil,
                subscriptionID: String? = nil) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.isFolder = isFolder
        self.parentID = parentID
        self.subscriptionID = subscriptionID
    }
}

extension PlaylistInfo: PlaylistTreeNode {
    public var isSubscribed: Bool { subscriptionID != nil }
}

public enum PlaybackContentKind: String, Sendable { case music, podcast, audiobook }

/// A song as the lists show it: preformatted text, ready to draw.
public struct TrackRow: Equatable {
    public var id: String = ""
    public var title: String
    public var artist: String
    public var album: String
    public var number: String
    public var year: String
    public var duration: String
    public var path: String? = nil
    public var lyrics: String? = nil
    public var playbackTitle: String? = nil
    public var playbackSubtitle: String? = nil
    public var playbackKind: PlaybackContentKind = .music
    public var hasLyrics = false
    public var artworkKey: String? = nil
    public var dateAdded: Date? = nil
    public var isFavorite = false
    /// Non-nil only for rows belonging to a subscribed playlist (`SUB-6`).
    public var subscriptionKey: String? = nil
    public var audioFingerprint: String? = nil
    /// "" when unknown.
    public var albumArtist = ""
    public var genre = ""
    public var composer = ""
    /// 0 when unknown.
    public var discNumber = 0
    /// 1 to 5 stars, 0 when not rated.
    public var rating = 0
    /// "" when unknown.
    public var comment = ""
    public var grouping = ""
    /// Beats per minute; 0 when unknown.
    public var bpm = 0
    /// kbit/s; 0 when unknown.
    public var bitrate = 0
    /// Bytes; 0 when unknown.
    public var fileSize: Int64 = 0
    /// Lowercase extension; "" when unknown.
    public var fileExtension = ""
    public var isLossless = false
    public var dateModified: Date? = nil
    public var trackCount = 0
    public var discCount = 0
    public var compilation = false
    public var lyricsPresent = false
    public var section = ""

    public init(id: String = "", title: String, artist: String, album: String, number: String, year: String,
                duration: String, path: String? = nil, lyrics: String? = nil, playbackTitle: String? = nil,
                playbackSubtitle: String? = nil, playbackKind: PlaybackContentKind = .music,
                hasLyrics: Bool = false, artworkKey: String? = nil, dateAdded: Date? = nil,
                isFavorite: Bool = false, subscriptionKey: String? = nil, audioFingerprint: String? = nil,
                albumArtist: String = "", genre: String = "", composer: String = "", discNumber: Int = 0, rating: Int = 0,
                comment: String = "", grouping: String = "", bpm: Int = 0, bitrate: Int = 0,
                fileSize: Int64 = 0, fileExtension: String = "", isLossless: Bool = false,
                dateModified: Date? = nil, trackCount: Int = 0, discCount: Int = 0,
                compilation: Bool = false, lyricsPresent: Bool = false, section: String = "") {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.number = number
        self.year = year
        self.duration = duration
        self.path = path
        self.lyrics = lyrics
        self.playbackTitle = playbackTitle
        self.playbackSubtitle = playbackSubtitle
        self.playbackKind = playbackKind
        self.hasLyrics = hasLyrics
        self.artworkKey = artworkKey
        self.dateAdded = dateAdded
        self.isFavorite = isFavorite
        self.subscriptionKey = subscriptionKey
        self.albumArtist = albumArtist
        self.genre = genre
        self.composer = composer
        self.discNumber = discNumber
        self.rating = rating
        self.comment = comment
        self.grouping = grouping
        self.bpm = bpm
        self.bitrate = bitrate
        self.fileSize = fileSize
        self.fileExtension = fileExtension
        self.isLossless = isLossless
        self.dateModified = dateModified
        self.trackCount = trackCount
        self.discCount = discCount
        self.compilation = compilation
        self.lyricsPresent = lyricsPresent
        self.section = section
        self.audioFingerprint = audioFingerprint
    }
}

public struct NamedGroup: Identifiable {
    public static let allArtistsID = "__all_artists__"

    public var id: String
    public var count: Int
    public var albumCount = 0
    /// Optional presentation for other native list clients (podcast subscriptions).
    public var displayName: String?
    public var subtitle: String?
    public var artworkKey: String?
    /// The first album's cover, when there is one.
    public var cover: URL?
    /// A custom or remote photo. Music rows without one use the section symbol.
    public var photo: URL?
    /// Synthetic "All Artists" entry prepended at the top of the Artists list.
    public var isAllEntry = false
    public var isFavoriteArtist = false

    public init(id: String, count: Int, albumCount: Int = 0, displayName: String? = nil,
                subtitle: String? = nil, artworkKey: String? = nil, cover: URL? = nil, photo: URL? = nil,
                isAllEntry: Bool = false) {
        self.id = id
        self.count = count
        self.albumCount = albumCount
        self.displayName = displayName
        self.subtitle = subtitle
        self.artworkKey = artworkKey
        self.cover = cover
        self.photo = photo
        self.isAllEntry = isAllEntry
    }
}

/// Album shelves shown under Albums in the sidebar, picked from the album's genre tag.
public enum AlbumShelf: CaseIterable {
    case soundtracks, classical

    public static func of(section: MusicSection?, genre: String?) -> AlbumShelf? {
        if let section {
            switch section {
            case .soundtrack: return .soundtracks
            case .classical: return .classical
            case .pop: return nil
            }
        }
        return of(genre: genre)
    }

    public static func of(genre: String?) -> AlbumShelf? {
        guard let genre = genre?.lowercased(), !genre.isEmpty else { return nil }
        let soundtrack = ["soundtrack", "score", "bande originale", "bande-originale", "ost", "film", "movie", "musical", "video game"]
        let classical = ["classical", "classique", "opera", "opéra", "baroque", "symphon", "orchestral", "chamber", "concerto"]
        if soundtrack.contains(where: { genre.contains($0) }) { return .soundtracks }
        if classical.contains(where: { genre.contains($0) }) { return .classical }
        return nil
    }
}

/// One album of an artist, with its songs in disc and track order.
public struct AlbumInfo: Identifiable {
    /// Whether a grid would draw, search, sort and play `other` exactly like this one.
    func showsSameCell(as other: AlbumInfo) -> Bool {
        id == other.id && title == other.title && artist == other.artist && artworkKey == other.artworkKey
            && sourcePluginID == other.sourcePluginID && placeholderSymbol == other.placeholderSymbol
            && notes == other.notes && rows == other.rows
    }

    /// The group of an artist's videos, which are on no album: shown on their page, not among the albums.
    static let videosID = "\u{1}Videos"

    public var id: String
    public var title: String
    /// "" when unknown.
    public var year: String
    public var genre: String?
    public var section: MusicSection? = nil
    public var artworkKey: String?
    public var rows: [TrackRow]
    public var durationMs: Int
    public var rating: Int = 0
    public var artist: String = ""
    /// A service playlist's plug-in, whose symbol leads the details line.
    public var sourcePluginID: String? = nil
    /// A playlist's description, under the details.
    public var notes: String? = nil
    /// Where the details line leads on click (a service playlist's page on the web).
    public var link: URL? = nil
    /// A service playlist's owner, and their profile on the web.
    public var ownerName: String? = nil
    public var ownerLink: URL? = nil
    /// The symbol drawn on the cover when there is no artwork: nil for an album's note,
    /// `PlaylistArtwork.symbol(isFolder:)` for playlists and folders.
    public var placeholderSymbol: String? = nil

    public init(id: String, title: String, year: String, genre: String? = nil, section: MusicSection? = nil,
                artworkKey: String? = nil, rows: [TrackRow], durationMs: Int, rating: Int = 0, artist: String = "",
                sourcePluginID: String? = nil, notes: String? = nil, link: URL? = nil, ownerName: String? = nil,
                ownerLink: URL? = nil, placeholderSymbol: String? = nil) {
        self.id = id
        self.title = title
        self.year = year
        self.genre = genre
        self.section = section
        self.artworkKey = artworkKey
        self.rows = rows
        self.durationMs = durationMs
        self.rating = rating
        self.artist = artist
        self.sourcePluginID = sourcePluginID
        self.notes = notes
        self.link = link
        self.ownerName = ownerName
        self.ownerLink = ownerLink
        self.placeholderSymbol = placeholderSymbol
    }
}

/// What a playlist or a folder without a cover shows, everywhere it appears (page, grid).
public enum PlaylistArtwork {
    public static func symbol(isFolder: Bool) -> String { isFolder ? "folder" : "music.note.list" }
}
