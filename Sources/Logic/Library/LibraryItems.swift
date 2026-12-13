import Foundation
import iPodKit
import MediaKit

/// The subset of the real app's `LibraryTrack` the prototype needs. Unknown keys in
/// `library.json` are ignored, so the real file decodes as is.
struct Track: Decodable {
    var id: String
    var title: String
    var path: String? = nil
    var artist: String?
    var album: String?
    var albumArtist: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var durationMs: Int?
    var genre: String?
    var artworkKey: String?
    var lyrics: String? = nil
    var hasLyrics: Bool? = nil
    var dateAdded: Date? = nil
    var isFavorite: Bool? = nil
    var section: MusicSection? = nil
    var audioFingerprint: String? = nil
}

struct Playlist: Decodable, Identifiable, Equatable {
    var id: String
    var name: String
    var trackIDs: [String]
    var isFolder: Bool = false
    var parentID: String? = nil
    var subscriptionID: String? = nil
}

extension Playlist: PlaylistTreeNode {
    var isSubscribed: Bool { subscriptionID != nil }
}

/// Preformatted row for `Table`, whose columns only take `String` key paths.
enum PlaybackContentKind: String, Sendable { case music, podcast, audiobook }

struct TrackRow: Equatable {
    var id: String = ""
    var title: String
    var artist: String
    var album: String
    var number: String
    var year: String
    var duration: String
    var path: String? = nil
    var lyrics: String? = nil
    var playbackTitle: String? = nil
    var playbackSubtitle: String? = nil
    var playbackKind: PlaybackContentKind = .music
    var hasLyrics = false
    var artworkKey: String? = nil
    var dateAdded: Date? = nil
    var isFavorite = false
    /// Non-nil only for rows belonging to a subscribed playlist (`SUB-6`).
    var subscriptionKey: String? = nil
    var audioFingerprint: String? = nil
}

struct NamedGroup: Identifiable {
    static let allArtistsID = "__all_artists__"

    var id: String
    var count: Int
    var albumCount = 0
    /// Optional presentation for other native list clients (podcast subscriptions).
    var displayName: String?
    var subtitle: String?
    var artworkKey: String?
    /// The first album's cover, when there is one.
    var cover: URL?
    /// What the lists and the page show: the artist's Deezer photo, else the cover.
    var photo: URL?
    /// Synthetic "All Artists" entry prepended at the top of the Artists list.
    var isAllEntry = false
}

/// One album of an artist, with its songs in disc and track order.
/// Album shelves shown under Albums in the sidebar, picked from the album's genre tag.
enum AlbumShelf: CaseIterable {
    case soundtracks, classical

    static func of(section: MusicSection?, genre: String?) -> AlbumShelf? {
        if let section {
            switch section {
            case .soundtrack: return .soundtracks
            case .classical: return .classical
            case .pop: return nil
            }
        }
        return of(genre: genre)
    }

    static func of(genre: String?) -> AlbumShelf? {
        guard let genre = genre?.lowercased(), !genre.isEmpty else { return nil }
        let soundtrack = ["soundtrack", "score", "bande originale", "bande-originale", "ost", "film", "movie", "musical", "video game"]
        let classical = ["classical", "classique", "opera", "opéra", "baroque", "symphon", "orchestral", "chamber", "concerto"]
        if soundtrack.contains(where: { genre.contains($0) }) { return .soundtracks }
        if classical.contains(where: { genre.contains($0) }) { return .classical }
        return nil
    }
}

struct AlbumInfo: Identifiable {
    var id: String
    var title: String
    /// "" when unknown.
    var year: String
    var genre: String?
    var section: MusicSection? = nil
    var artworkKey: String?
    var rows: [TrackRow]
    var durationMs: Int
    var artist: String = ""
    /// A service playlist's plug-in, whose symbol leads the details line.
    var sourcePluginID: String? = nil
    /// A playlist's description, under the details.
    var notes: String? = nil
    /// Where the details line leads on click (a service playlist's page on the web).
    var link: URL? = nil
    /// A service playlist's owner, and their profile on the web.
    var ownerName: String? = nil
    var ownerLink: URL? = nil
    /// The symbol drawn on the cover when there is no artwork: nil for an album's note,
    /// `PlaylistArtwork.symbol(isFolder:)` for playlists and folders.
    var placeholderSymbol: String? = nil
}

/// What a playlist or a folder without a cover shows, everywhere it appears (page, grid).
enum PlaylistArtwork {
    static func symbol(isFolder: Bool) -> String { isFolder ? "folder" : "music.note.list" }
}
