import Foundation

public struct PlaylistSourceFixture: Codable, Sendable {
    public var url: String
    public var offlineResponse: PlaylistFetchResult?
    public init(url: String, offlineResponse: PlaylistFetchResult? = nil) {
        self.url = url
        self.offlineResponse = offlineResponse
    }
}

public struct ResolverFixture: Codable, Sendable {
    public var track: TrackRef
    public var policy: QualityPolicy?
    public var offlineResponse: [Candidate]?
    public init(track: TrackRef, policy: QualityPolicy? = nil, offlineResponse: [Candidate]? = nil) {
        self.track = track
        self.policy = policy
        self.offlineResponse = offlineResponse
    }
}

public struct DownloaderFixture: Codable, Sendable {
    public var candidate: Candidate
    public init(candidate: Candidate) { self.candidate = candidate }
}

public struct ShareFixture: Codable, Sendable {
    public var entries: [ShareIndexEntry]
    public var uploadSlots: Int?
    public init(entries: [ShareIndexEntry], uploadSlots: Int? = nil) {
        self.entries = entries
        self.uploadSlots = uploadSlots
    }
}

public struct MetadataFixture: Codable, Sendable {
    public var query: MetadataQuery
    public init(query: MetadataQuery) { self.query = query }
}

public struct LyricsFixture: Codable, Sendable {
    public var query: LyricsQuery
    public init(query: LyricsQuery) { self.query = query }
}

public struct PluginTestFixtures: Codable, Sendable {
    public var playlistSource: PlaylistSourceFixture?
    public var resolver: ResolverFixture?
    public var downloader: DownloaderFixture?
    public var share: ShareFixture?
    public var metadataProvider: MetadataFixture?
    public var lyricsProvider: LyricsFixture?

    public init(
        playlistSource: PlaylistSourceFixture? = nil,
        resolver: ResolverFixture? = nil,
        downloader: DownloaderFixture? = nil,
        share: ShareFixture? = nil,
        metadataProvider: MetadataFixture? = nil,
        lyricsProvider: LyricsFixture? = nil
    ) {
        self.playlistSource = playlistSource
        self.resolver = resolver
        self.downloader = downloader
        self.share = share
        self.metadataProvider = metadataProvider
        self.lyricsProvider = lyricsProvider
    }
}
