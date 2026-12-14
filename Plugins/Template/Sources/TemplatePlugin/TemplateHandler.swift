import Foundation
import PluginKit

/// Minimal offline example implementing `PlaylistSource`, `Resolver`, and `PluginConfigurable`.
///
/// Portability rule: import only `Foundation` and `PluginKit`. Never write logs to `stdout`
/// (it carries JSON-RPC frames); use `context.log` or `stderr` instead.
public actor TemplateHandler: PlaylistSource, Resolver, PluginConfigurable {
    private var context: (any PluginRuntimeContext)?
    private var includeBonusTracks = false

    public init() {}

    // MARK: - PluginConfigurable

    public func initialize(params: PluginInitializeParams, context: any PluginRuntimeContext) async throws {
        self.context = context
        applySettings(params.settings)

        // Ensure the plug-in's persistent data directory exists before writing state there.
        if !params.paths.data.isEmpty {
            try? FileManager.default.createDirectory(
                atPath: params.paths.data,
                withIntermediateDirectories: true
            )
        }

        await context.log(.debug, "Initialized template plug-in (includeBonusTracks=\(includeBonusTracks))")
        await context.reportStatus(.ready, message: nil)
    }

    public func settingsChanged(_ settings: [String: JSONValue]) async {
        applySettings(settings)
        await context?.log(.debug, "Updated settings (includeBonusTracks=\(includeBonusTracks))")
    }

    private func applySettings(_ settings: [String: JSONValue]) {
        includeBonusTracks = settings["includeBonusTracks"]?.boolValue ?? false
    }

    // MARK: - PlaylistSource

    public func fetch(url: URL) async throws -> PlaylistFetchResult {
        try Task.checkCancellation()
        try await pauseIfTestingCancellation()

        let playlistID = try Self.parsePlaylistID(from: url)
        guard let entry = Catalog.playlist(id: playlistID) else {
            throw PluginError(code: .notFound, message: "No sample playlist found for '\(playlistID)'.")
        }

        var tracks = entry.tracks
        if includeBonusTracks, let bonus = entry.bonusTrack {
            tracks.append(bonus)
        }

        // SubscriptionKit skips re-syncing when `revision` is unchanged, so derive it
        // deterministically from the playlist title and ordered track IDs.
        let revision = Self.computeRevision(title: entry.title, trackIDs: tracks.map(\.sourceID))
        let playlist = Playlist(
            source: "template",
            sourceID: entry.id,
            title: entry.title,
            owner: entry.owner,
            revision: revision
        )
        return PlaylistFetchResult(playlist: playlist, tracks: tracks)
    }

    // MARK: - Resolver

    public func search(
        track: TrackRef,
        policy: QualityPolicy,
        onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        try Task.checkCancellation()
        try await pauseIfTestingCancellation()

        let normalizedTitle = Self.normalize(track.title)
        guard !normalizedTitle.isEmpty else {
            throw PluginError(code: .notFound, message: "Track title must not be empty.")
        }

        let normalizedArtist = Self.normalize(track.artists.first ?? "")
        let matches = Catalog.candidates(
            normalizedTitle: normalizedTitle,
            normalizedArtist: normalizedArtist,
            minimumBitrateKbps: policy.minimumBitrateKbps
        )

        // Emit partial results as soon as a batch is found so the host can rank incrementally.
        if !matches.isEmpty {
            try Task.checkCancellation()
            await onPartialCandidates(matches)
        }
        return matches
    }

    // MARK: - Helpers

    /// `ipodpromax plugin test` launches cancellation checks with `IPPM_PLUGIN_TEST_CANCEL=1`
    /// and cancels after 20 ms; an instant in-memory handler must pause briefly so cancellation
    /// arrives while the task is still running.
    private func pauseIfTestingCancellation() async throws {
        if ProcessInfo.processInfo.environment["IPPM_PLUGIN_TEST_CANCEL"] == "1" {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            try Task.checkCancellation()
        }
    }

    /// Extracts `<id>` from `template://playlist/<id>` or `https://example.com/playlists/<id>`.
    static func parsePlaylistID(from url: URL) throws -> String {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        let segments = url.pathComponents.filter { $0 != "/" }

        if scheme == "template", host == "playlist", segments.count == 1, !segments[0].isEmpty {
            return segments[0].lowercased()
        }

        if (scheme == "http" || scheme == "https"),
           host == "example.com",
           segments.count == 2,
           segments[0].lowercased() == "playlists",
           !segments[1].isEmpty {
            return segments[1].lowercased()
        }

        throw PluginError(code: .unsupported, message: "Unsupported URL '\(url.absoluteString)'.")
    }

    /// Deterministic SHA-256 hex digest over `<title>\n<trackID1>\n<trackID2>…` using `PluginKit.SHA256`.
    static func computeRevision(title: String, trackIDs: [String]) -> String {
        let canonical = ([title] + trackIDs).joined(separator: "\n")
        return SHA256.hex(Data(canonical.utf8))
    }

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - Bundled Sample Catalog (No Network)

private enum Catalog {
    struct PlaylistEntry {
        var id: String
        var title: String
        var owner: String
        var tracks: [TrackRef]
        var bonusTrack: TrackRef?
    }

    private static let track1 = TrackRef(
        source: "template",
        sourceID: "trk-1",
        title: "Paper Lanterns",
        artists: ["Northbound Quartet"],
        album: "Quiet Hours",
        albumArtist: "Northbound Quartet",
        trackNumber: 1,
        discNumber: 1,
        durationMs: 212_000,
        releaseDate: "2024-03-15",
        explicit: false
    )

    private static let track2 = TrackRef(
        source: "template",
        sourceID: "trk-2",
        title: "Cedar Rain",
        artists: ["Maren Sol"],
        album: "Still Water",
        albumArtist: "Maren Sol",
        trackNumber: 4,
        discNumber: 1,
        durationMs: 185_000,
        releaseDate: "2023-11-02",
        explicit: false
    )

    private static let track3 = TrackRef(
        source: "template",
        sourceID: "trk-3",
        title: "Night Train Sketch",
        artists: ["Lumen Trio"],
        album: "Late Departures",
        albumArtist: "Lumen Trio",
        trackNumber: 7,
        discNumber: 1,
        durationMs: 244_000,
        releaseDate: "2025-01-20",
        explicit: false
    )

    private static let track4 = TrackRef(
        source: "template",
        sourceID: "trk-4",
        title: "Harbor Bells",
        artists: ["Cove Ensemble"],
        album: "Tide Charts",
        albumArtist: "Cove Ensemble",
        trackNumber: 2,
        discNumber: 1,
        durationMs: 198_000,
        releaseDate: "2024-09-08",
        explicit: false
    )

    private static let playlists: [String: PlaylistEntry] = [
        "morning-focus": PlaylistEntry(
            id: "morning-focus",
            title: "Morning Focus",
            owner: "Template",
            tracks: [track1, track2],
            bonusTrack: track3
        ),
        "evening-walk": PlaylistEntry(
            id: "evening-walk",
            title: "Evening Walk",
            owner: "Template",
            tracks: [track3, track4],
            bonusTrack: track1
        ),
    ]

    private static let resolverItems: [(track: TrackRef, candidates: [Candidate])] = [
        (
            track1,
            [
                Candidate(
                    resolver: "template",
                    token: "catalog:trk-1:flac",
                    displayName: "Northbound Quartet - Paper Lanterns.flac",
                    title: track1.title,
                    artist: track1.artists.first,
                    album: track1.album,
                    durationMs: track1.durationMs,
                    container: "flac",
                    codec: "flac",
                    bitrateKbps: 920,
                    sampleRateHz: 44_100,
                    bitDepth: 16,
                    availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 1_048_576),
                    hint: 0.95
                ),
                Candidate(
                    resolver: "template",
                    token: "catalog:trk-1:mp3",
                    displayName: "Northbound Quartet - Paper Lanterns.mp3",
                    title: track1.title,
                    artist: track1.artists.first,
                    album: track1.album,
                    durationMs: track1.durationMs,
                    container: "mp3",
                    codec: "mp3",
                    bitrateKbps: 320,
                    sampleRateHz: 44_100,
                    availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 1_048_576),
                    hint: 0.80
                ),
            ]
        ),
        (
            track2,
            [
                Candidate(
                    resolver: "template",
                    token: "catalog:trk-2:flac",
                    displayName: "Maren Sol - Cedar Rain.flac",
                    title: track2.title,
                    artist: track2.artists.first,
                    album: track2.album,
                    durationMs: track2.durationMs,
                    container: "flac",
                    codec: "flac",
                    bitrateKbps: 880,
                    sampleRateHz: 44_100,
                    bitDepth: 16,
                    availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 1_048_576),
                    hint: 0.92
                ),
            ]
        ),
        (
            track3,
            [
                Candidate(
                    resolver: "template",
                    token: "catalog:trk-3:m4a",
                    displayName: "Lumen Trio - Night Train Sketch.m4a",
                    title: track3.title,
                    artist: track3.artists.first,
                    album: track3.album,
                    durationMs: track3.durationMs,
                    container: "m4a",
                    codec: "alac",
                    bitrateKbps: 960,
                    sampleRateHz: 48_000,
                    bitDepth: 24,
                    availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 1_048_576),
                    hint: 0.94
                ),
            ]
        ),
        (
            track4,
            [
                Candidate(
                    resolver: "template",
                    token: "catalog:trk-4:m4a",
                    displayName: "Cove Ensemble - Harbor Bells.m4a",
                    title: track4.title,
                    artist: track4.artists.first,
                    album: track4.album,
                    durationMs: track4.durationMs,
                    container: "m4a",
                    codec: "aac",
                    bitrateKbps: 256,
                    sampleRateHz: 44_100,
                    availability: Availability(freeSlot: true, queueLength: 0, speedBytesPerSec: 1_048_576),
                    hint: 0.85
                ),
            ]
        ),
    ]

    static func playlist(id: String) -> PlaylistEntry? {
        playlists[id]
    }

    static func candidates(
        normalizedTitle: String,
        normalizedArtist: String,
        minimumBitrateKbps: Int
    ) -> [Candidate] {
        var matched: [Candidate] = []
        for item in resolverItems {
            guard TemplateHandler.normalize(item.track.title) == normalizedTitle else { continue }
            if !normalizedArtist.isEmpty {
                let itemArtist = TemplateHandler.normalize(item.track.artists.first ?? "")
                guard itemArtist == normalizedArtist else { continue }
            }
            for candidate in item.candidates {
                if let kbps = candidate.bitrateKbps, kbps < minimumBitrateKbps {
                    continue
                }
                matched.append(candidate)
            }
        }
        return matched
    }
}
