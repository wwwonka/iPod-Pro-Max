import Foundation

public struct MetadataQuery: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var durationMs: Int?
    public var filePath: String?

    public init(title: String, artist: String? = nil, album: String? = nil, durationMs: Int? = nil, filePath: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.filePath = filePath
    }
}

public struct MetadataMatch: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let source: String
    public let score: Double
    public let title: String
    public let artist: String?
    public let album: String?
    public let albumArtist: String?
    public let year: Int?
    public let trackNumber: Int?
    public let trackCount: Int?
    public let discNumber: Int?
    public let discCount: Int?
    public let genre: String?
    public let musicBrainzReleaseID: String?
    public let artworkURL: URL?

    public init(
        id: String,
        source: String,
        score: Double,
        title: String,
        artist: String?,
        album: String?,
        albumArtist: String?,
        year: Int?,
        trackNumber: Int?,
        trackCount: Int?,
        discNumber: Int?,
        discCount: Int?,
        genre: String?,
        musicBrainzReleaseID: String?,
        artworkURL: URL?
    ) {
        self.id = id
        self.source = source
        self.score = score
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.year = year
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.genre = genre
        self.musicBrainzReleaseID = musicBrainzReleaseID
        self.artworkURL = artworkURL
    }

    public var summaryLabel: String {
        var parts = [title]
        if let artist, !artist.isEmpty { parts.append(artist) }
        if let album, !album.isEmpty { parts.append(album) }
        if let year, year > 0 { parts.append("(\(year))") }
        return "[\(source)] " + parts.joined(separator: " — ")
    }
}

public struct LyricsQuery: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var durationSeconds: Int?

    public init(title: String, artist: String? = nil, album: String? = nil, durationSeconds: Int? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
    }
}

public struct LyricsMatch: Codable, Equatable, Sendable {
    public let source: String
    public let plainLyrics: String?
    public let syncedLyrics: String?
    public let instrumental: Bool

    public init(source: String, plainLyrics: String?, syncedLyrics: String?, instrumental: Bool) {
        self.source = source
        self.plainLyrics = plainLyrics
        self.syncedLyrics = syncedLyrics
        self.instrumental = instrumental
    }

    public var bestText: String? {
        if let plain = plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
            return plain
        }
        if let synced = syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !synced.isEmpty {
            return synced
        }
        return nil
    }
}
