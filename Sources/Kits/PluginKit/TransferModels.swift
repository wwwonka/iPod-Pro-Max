import Foundation

public struct Availability: Codable, Sendable, Equatable, Hashable {
    public var freeSlot: Bool
    public var queueLength: Int
    public var speedBytesPerSec: Int

    public init(freeSlot: Bool, queueLength: Int, speedBytesPerSec: Int) {
        self.freeSlot = freeSlot
        self.queueLength = queueLength
        self.speedBytesPerSec = speedBytesPerSec
    }
}

public struct Candidate: Codable, Sendable, Equatable, Hashable {
    public var resolver: String
    public var token: String
    public var displayName: String
    public var title: String?
    public var artist: String?
    public var album: String?
    public var durationMs: Int?
    public var container: String
    public var codec: String?
    public var bitrateKbps: Int?
    public var sampleRateHz: Int?
    public var bitDepth: Int?
    public var sizeBytes: Int64?
    public var availability: Availability?
    public var hint: Double? {
        didSet { hint = Self.clampHint(hint) }
    }

    public init(
        resolver: String,
        token: String,
        displayName: String,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        durationMs: Int? = nil,
        container: String,
        codec: String? = nil,
        bitrateKbps: Int? = nil,
        sampleRateHz: Int? = nil,
        bitDepth: Int? = nil,
        sizeBytes: Int64? = nil,
        availability: Availability? = nil,
        hint: Double? = nil
    ) {
        self.resolver = resolver
        self.token = token
        self.displayName = displayName
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.container = container
        self.codec = codec
        self.bitrateKbps = bitrateKbps
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.sizeBytes = sizeBytes
        self.availability = availability
        self.hint = Self.clampHint(hint)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resolver = try c.decode(String.self, forKey: .resolver)
        token = try c.decode(String.self, forKey: .token)
        displayName = try c.decode(String.self, forKey: .displayName)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        container = try c.decode(String.self, forKey: .container)
        codec = try c.decodeIfPresent(String.self, forKey: .codec)
        bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps)
        sampleRateHz = try c.decodeIfPresent(Int.self, forKey: .sampleRateHz)
        bitDepth = try c.decodeIfPresent(Int.self, forKey: .bitDepth)
        sizeBytes = try c.decodeIfPresent(Int64.self, forKey: .sizeBytes)
        availability = try c.decodeIfPresent(Availability.self, forKey: .availability)
        hint = Self.clampHint(try c.decodeIfPresent(Double.self, forKey: .hint))
    }

    public static func clampHint(_ value: Double?) -> Double? {
        guard let value else { return nil }
        if value.isNaN { return 0 }
        return min(max(value, 0), 1)
    }
}

public struct QualityPolicy: Codable, Sendable, Equatable {
    public static let defaultPreferredFormats = [
        "flac", "alac", "mp3-320", "aac-256", "mp3-v0", "other"
    ]

    public var preferredFormats: [String]
    public var minimumBitrateKbps: Int
    public var acceptYouTubeFallback: Bool

    public init(
        preferredFormats: [String] = QualityPolicy.defaultPreferredFormats,
        minimumBitrateKbps: Int = 192,
        acceptYouTubeFallback: Bool = true
    ) {
        self.preferredFormats = preferredFormats
        self.minimumBitrateKbps = minimumBitrateKbps
        self.acceptYouTubeFallback = acceptYouTubeFallback
    }
}

public struct ShareIndexEntry: Codable, Sendable, Equatable, Hashable {
    public var virtualPath: String
    public var realPath: String
    public var size: Int64
    public var bitrateKbps: Int?
    public var durationMs: Int?

    public init(
        virtualPath: String,
        realPath: String,
        size: Int64,
        bitrateKbps: Int? = nil,
        durationMs: Int? = nil
    ) {
        self.virtualPath = virtualPath
        self.realPath = realPath
        self.size = size
        self.bitrateKbps = bitrateKbps
        self.durationMs = durationMs
    }
}
