import Foundation

/// Payloads shared by the plug-in server and host-side RPC callers.
struct SourceFetchParams: Codable {
    var url: String
}

struct ResolverSearchParams: Codable {
    var track: TrackRef
    var policy: QualityPolicy?
}

struct ResolverSearchResult: Codable {
    var candidates: [Candidate]
}

struct ResolverCandidatesNotification: Codable {
    var requestID: String
    var candidates: [Candidate]
}

struct DownloaderDownloadParams: Codable {
    var candidate: Candidate
    var destinationDir: String
}

struct DownloaderDownloadResult: Codable {
    var path: String
}

struct ShareSetIndexParams: Codable {
    var part: Int
    var lastPart: Bool
    var entries: [ShareIndexEntry]
    var uploadSlots: Int
}

struct MetadataSearchResult: Codable {
    var matches: [MetadataMatch]
}

struct LyricsFetchResult: Codable {
    var match: LyricsMatch?
}

struct AccountLoginParams: Codable {
    var key: String
    var fields: [String: String]
}
