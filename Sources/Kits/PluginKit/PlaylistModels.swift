import Foundation

/// Where an entry of a service comes from. A plug-in that can tell says so (`playlistFeatures`);
/// nil means unknown and counts as official.
public enum TrackAuthenticity: String, Codable, Sendable, Equatable, Hashable {
    case officialAudio
    case officialVideo
    /// Someone's upload or re-upload, not released by the artist or their label.
    case unofficial
}

public struct TrackRef: Codable, Sendable, Equatable, Hashable {
    public var source: String
    public var sourceID: String
    public var title: String
    public var artists: [String]
    public var album: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var durationMs: Int?
    public var isrc: String?
    public var releaseDate: String?
    public var artworkURL: URL?
    public var explicit: Bool?
    /// Optional provider-native item identifier (e.g. Spotify playlist item UID) for remote reordering.
    public var remoteItemUID: String?
    /// True when the upstream entry is a video version rather than a studio album audio track (`MUSIC_VIDEO_TYPE_OMV`/`UGC`).
    public var isVideo: Bool?
    public var authenticity: TrackAuthenticity?

    public init(
        source: String,
        sourceID: String,
        title: String,
        artists: [String],
        album: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        durationMs: Int? = nil,
        isrc: String? = nil,
        releaseDate: String? = nil,
        artworkURL: URL? = nil,
        explicit: Bool? = nil,
        remoteItemUID: String? = nil,
        isVideo: Bool? = nil,
        authenticity: TrackAuthenticity? = nil
    ) {
        self.source = source
        self.sourceID = sourceID
        self.title = title
        self.artists = artists
        self.album = album
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.durationMs = durationMs
        self.isrc = isrc
        self.releaseDate = releaseDate
        self.artworkURL = artworkURL
        self.explicit = explicit
        self.remoteItemUID = remoteItemUID
        self.isVideo = isVideo
        self.authenticity = authenticity
    }
}

public struct Playlist: Codable, Sendable, Equatable, Hashable {
    public var source: String
    public var sourceID: String
    public var title: String
    public var owner: String?
    public var artworkURL: URL?
    public var revision: String
    /// The playlist's description as the service shows it, in plain text (nil when it has none).
    public var description: String?
    /// The owner's profile page on the service, when known.
    public var ownerURL: URL?

    public init(
        source: String,
        sourceID: String,
        title: String,
        owner: String? = nil,
        artworkURL: URL? = nil,
        revision: String,
        description: String? = nil,
        ownerURL: URL? = nil
    ) {
        self.source = source
        self.sourceID = sourceID
        self.title = title
        self.owner = owner
        self.artworkURL = artworkURL
        self.revision = revision
        self.description = description
        self.ownerURL = ownerURL
    }
}

/// Request to resolve local tracks against a remote `PlaylistEditable` source and append them.
public struct PlaylistAddTrackInput: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var artist: String
    public var album: String?
    public var durationMs: Int?
    public var isrc: String?

    public init(
        title: String,
        artist: String,
        album: String? = nil,
        durationMs: Int? = nil,
        isrc: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.isrc = isrc
    }
}

public struct PlaylistAddTracksRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var tracks: [PlaylistAddTrackInput]

    public init(playlistID: String, tracks: [PlaylistAddTrackInput]) {
        self.playlistID = playlistID
        self.tracks = tracks
    }
}

public struct PlaylistAddedTrackResult: Codable, Sendable, Equatable {
    public var index: Int
    public var matchedTrack: TrackRef

    public init(index: Int, matchedTrack: TrackRef) {
        self.index = index
        self.matchedTrack = matchedTrack
    }
}

public struct PlaylistAddTracksResult: Codable, Sendable, Equatable {
    public var added: [PlaylistAddedTrackResult]
    public var notFoundTitles: [String]

    public init(added: [PlaylistAddedTrackResult], notFoundTitles: [String] = []) {
        self.added = added
        self.notFoundTitles = notFoundTitles
    }
}

public struct PlaylistRenameRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var name: String

    public init(playlistID: String, name: String) {
        self.playlistID = playlistID
        self.name = name
    }
}

/// Replaces a playlist's description upstream; an empty text clears it.
public struct PlaylistDescriptionRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var description: String

    public init(playlistID: String, description: String) {
        self.playlistID = playlistID
        self.description = description
    }
}

public struct PlaylistRemoveTracksRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var trackIDs: [String]
    public var itemUIDs: [String]

    public init(playlistID: String, trackIDs: [String], itemUIDs: [String] = []) {
        self.playlistID = playlistID
        self.trackIDs = trackIDs
        self.itemUIDs = itemUIDs
    }
}

public struct PlaylistCreateRequest: Codable, Sendable, Equatable {
    public var name: String
    public var description: String?

    public init(name: String, description: String? = nil) {
        self.name = name
        self.description = description
    }
}

public struct PlaylistCreateResult: Codable, Sendable, Equatable {
    public var playlist: Playlist
    public var url: URL

    public init(playlist: Playlist, url: URL) {
        self.playlist = playlist
        self.url = url
    }
}

public struct PlaylistArtworkRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var jpegData: Data?

    public init(playlistID: String, jpegData: Data?) {
        self.playlistID = playlistID
        self.jpegData = jpegData
    }
}

public struct PlaylistFetchResult: Codable, Sendable, Equatable {
    public var playlist: Playlist
    public var tracks: [TrackRef]

    public init(playlist: Playlist, tracks: [TrackRef]) {
        self.playlist = playlist
        self.tracks = tracks
    }
}

/// Summary metadata for a playlist discovered in a user's remote account (`source/listUserPlaylists`).
public struct RemotePlaylistSummary: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var owner: String?
    public var trackCount: Int?
    public var artworkURL: URL?
    public var url: URL
    public var isLikedSongs: Bool
    public var isOwned: Bool?

    public init(
        id: String,
        title: String,
        owner: String? = nil,
        trackCount: Int? = nil,
        artworkURL: URL? = nil,
        url: URL,
        isLikedSongs: Bool = false,
        isOwned: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.trackCount = trackCount
        self.artworkURL = artworkURL
        self.url = url
        self.isLikedSongs = isLikedSongs
        self.isOwned = isOwned
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount)
        artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        url = try c.decode(URL.self, forKey: .url)
        isLikedSongs = try c.decodeIfPresent(Bool.self, forKey: .isLikedSongs) ?? false
        isOwned = try c.decodeIfPresent(Bool.self, forKey: .isOwned)
    }

    /// Stable ordering: Liked Songs first, then user-created playlists (`isOwned == true`), then remaining playlists.
    public static func sortedForDisplay(_ items: [RemotePlaylistSummary]) -> [RemotePlaylistSummary] {
        items.enumerated()
            .sorted { lhs, rhs in
                let lt = sortTier(for: lhs.element)
                let rt = sortTier(for: rhs.element)
                if lt != rt { return lt < rt }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func sortTier(for item: RemotePlaylistSummary) -> Int {
        if item.isLikedSongs { return 0 }
        if item.isOwned == true { return 1 }
        return 2
    }
}

public struct SourceListPlaylistsResult: Codable, Sendable, Equatable {
    public var playlists: [RemotePlaylistSummary]

    public init(playlists: [RemotePlaylistSummary]) {
        self.playlists = playlists
    }
}

/// Request sent to `source/reorder` when the user drags items inside a subscribed playlist.
public struct PlaylistReorderRequest: Codable, Sendable, Equatable {
    public var playlistID: String
    public var movedItemUIDs: [String]
    public var beforeItemUID: String?
    public var afterItemUID: String?
    public var atStart: Bool
    public var atEnd: Bool
    public var rangeStart: Int
    public var rangeLength: Int
    public var insertBefore: Int

    public init(
        playlistID: String,
        movedItemUIDs: [String],
        beforeItemUID: String? = nil,
        afterItemUID: String? = nil,
        atStart: Bool = false,
        atEnd: Bool = false,
        rangeStart: Int,
        rangeLength: Int,
        insertBefore: Int
    ) {
        self.playlistID = playlistID
        self.movedItemUIDs = movedItemUIDs
        self.beforeItemUID = beforeItemUID
        self.afterItemUID = afterItemUID
        self.atStart = atStart
        self.atEnd = atEnd
        self.rangeStart = rangeStart
        self.rangeLength = rangeLength
        self.insertBefore = insertBefore
    }
}
