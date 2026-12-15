import Foundation
import XCTest
@testable import SubscriptionKit
import LibraryKit
import PluginKit

/// Pins `SubscriptionEngine` and `SubscriptionDownloads` edge behaviors (single-track retry,
/// stopped tracks, missing resolvers -> `.noDownloadSource`, and urgent/stop stream lifecycle)
/// before splitting `SubscriptionEngine.swift`.
final class SubscriptionEnginePinningTests: XCTestCase {
    func testSingleTrackRetrySkipsFetchRespectsTargetAndClearsStoppedFlag() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sub-pin-retry-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dlDir = root.appendingPathComponent("Downloads", isDirectory: true)
        let artDir = root.appendingPathComponent("Artwork", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)

        let ref1 = TrackRef(source: "spotify", sourceID: "t1", title: "Stopped Track", artists: ["Artist"], durationMs: 3_000)
        let ref2 = TrackRef(source: "spotify", sourceID: "t2", title: "Other Pending", artists: ["Artist"], durationMs: 3_000)

        var item1 = SubscribedTrackEntry(key: "spotify:t1", trackRef: ref1, position: 0)
        item1.status = .failed
        item1.lastFailureReason = "timeout"
        item1.lastFailureAt = Date() // within 24h cooldown
        item1.isStopped = true

        var item2 = SubscribedTrackEntry(key: "spotify:t2", trackRef: ref2, position: 1)
        item2.status = .pending

        let entry = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/p1",
            sourcePlaylistID: "p1",
            title: "Pinned",
            revision: "rev-kept",
            tracks: [item1, item2]
        )

        let host = PinningPluginHost(
            fetchResult: .failure(PluginError(code: .network, message: "should not fetch")),
            resolvers: ["soulseek"],
            tempDir: root.appendingPathComponent("tmp", isDirectory: true)
        )
        let engine = SubscriptionEngine(host: host)

        // An explicit retry overrides the stopped flag and cooldown for this item only.
        let skippedResult = await engine.sync(
            subscription: SubscriptionEntry(
                sourcePluginID: "spotify", sourceName: "Spotify", sourceURL: "https://open.spotify.com/playlist/p1",
                sourcePlaylistID: "p1", title: "Pinned", revision: "rev-kept", tracks: [item1, item2]
            ),
            existingTracks: [],
            downloadFolder: dlDir,
            artworkDir: artDir,
            qualityPolicy: QualityPolicy(),
            singleTrackKey: "spotify:t1"
        )

        XCTAssertEqual(host.fetchCount, 0, "singleTrackKey must skip remote playlist fetch")
        XCTAssertEqual(skippedResult.updatedEntry.revision, "rev-kept")
        XCTAssertEqual(skippedResult.updatedEntry.tracks[0].status, .available)
        XCTAssertNil(skippedResult.updatedEntry.tracks[0].isStopped)
        XCTAssertEqual(skippedResult.updatedEntry.tracks[1].status, .pending)
        XCTAssertEqual(skippedResult.newlyImportedTracks.count, 1)
        XCTAssertEqual(host.searchedTrackIDs, ["t1"])

        // When no resolver exists for non-stopped pending tracks, liveStates marks `.noDownloadSource`.
        let noResolverHost = PinningPluginHost(fetchResult: .failure(PluginError(code: .network, message: "n/a")), resolvers: [], tempDir: root)
        let noSourceResult = await SubscriptionEngine(host: noResolverHost).sync(
            subscription: entry,
            existingTracks: [],
            downloadFolder: dlDir,
            artworkDir: artDir,
            qualityPolicy: QualityPolicy(),
            singleTrackKey: "spotify:t2"
        )
        XCTAssertEqual(noSourceResult.liveStates["spotify:t2"], .noDownloadSource)
        XCTAssertTrue(noSourceResult.newlyImportedTracks.isEmpty)
    }

    func testFetchFailureReturnsEarlyWithFriendlyErrorAndPreservesEntries() async {
        let item = SubscribedTrackEntry(
            key: "spotify:t1",
            trackRef: TrackRef(source: "spotify", sourceID: "t1", title: "Song", artists: ["A"], durationMs: 3_000),
            position: 0
        )
        let sub = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/p1",
            title: "My List",
            tracks: [item]
        )
        let host = PinningPluginHost(
            fetchResult: .failure(PluginError(code: .unauthorized, message: "auth")),
            resolvers: ["soulseek"],
            tempDir: FileManager.default.temporaryDirectory
        )
        let result = await SubscriptionEngine(host: host).sync(
            subscription: sub,
            existingTracks: [],
            downloadFolder: FileManager.default.temporaryDirectory,
            artworkDir: FileManager.default.temporaryDirectory,
            qualityPolicy: QualityPolicy()
        )
        XCTAssertFalse(result.skippedDueToUnchangedRevision)
        XCTAssertEqual(result.errorBanner, result.updatedEntry.lastError)
        XCTAssertNotNil(result.errorBanner)
        XCTAssertEqual(result.updatedEntry.tracks.count, 1)
    }

    func testRemoteOrderDropsRemovedTracksAndKeepsSeparateDuplicateEntries() async {
        let duplicate = TrackRef(source: "spotify", sourceID: "song", title: "Remote title", artists: ["Artist"])
        let first = SubscribedTrackEntry(key: "spotify:song", trackRef: duplicate, position: 2)
        var second = SubscribedTrackEntry(key: "spotify:song#1", trackRef: duplicate, position: 0)
        second.isStopped = true
        let removed = SubscribedTrackEntry(key: "old", trackRef: duplicate, position: 1)
        let entry = SubscriptionEntry(sourcePluginID: "spotify", sourceName: "Spotify", sourceURL: "https://example.com/playlist",
                                      title: "Old title", revision: "old", tracks: [second, removed, first])
        let fetched = PlaylistFetchResult(
            playlist: Playlist(source: "spotify", sourceID: "list", title: "New title", revision: "new"),
            tracks: [duplicate, duplicate]
        )
        let scratch = FileManager.default.temporaryDirectory
        let host = PinningPluginHost(fetchResult: .success(fetched), resolvers: [], tempDir: scratch)

        let result = await SubscriptionEngine(host: host).sync(subscription: entry, existingTracks: [],
            downloadFolder: scratch, artworkDir: scratch, qualityPolicy: QualityPolicy())

        XCTAssertEqual(result.updatedEntry.title, "New title")
        XCTAssertEqual(result.updatedEntry.revision, "new")
        XCTAssertEqual(result.updatedEntry.tracks.map(\.key), [first.key, second.key])
        XCTAssertEqual(result.updatedEntry.tracks.map(\.position), [0, 1])
        XCTAssertEqual(result.updatedEntry.tracks.last?.isStopped, true)
        XCTAssertEqual(result.liveStates[first.key], .noDownloadSource)
    }

    func testFinishingOneSyncKeepsAnotherSyncsInFlightFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sub-concurrent-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloadFolder = root.appendingPathComponent("Downloads", isDirectory: true)
        let artworkDir = root.appendingPathComponent("Artwork", isDirectory: true)

        let (resume, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let downloadStarted = expectation(description: "first download staged its file")
        let host = PinningPluginHost(
            fetchResult: .failure(PluginError(code: .unsupported, message: "unused for manual retries")),
            resolvers: ["soulseek"], tempDir: root,
            beforeDownloadReturns: {
                downloadStarted.fulfill()
                for await _ in resume {}
            }
        )
        let engine = SubscriptionEngine(host: host)
        let ref = TrackRef(source: "spotify", sourceID: "held", title: "Held Track", artists: [], durationMs: 3_000)
        let item = SubscribedTrackEntry(key: "spotify:held", trackRef: ref, position: 0)
        let active = SubscriptionEntry(sourcePluginID: "spotify", sourceName: "Spotify",
                                        sourceURL: "https://example.com/active", title: "Active", tracks: [item])
        let empty = SubscriptionEntry(sourcePluginID: "spotify", sourceName: "Spotify",
                                       sourceURL: "https://example.com/empty", title: "Empty", tracks: [])

        let first = Task {
            await engine.sync(subscription: active, existingTracks: [], downloadFolder: downloadFolder, artworkDir: artworkDir,
                              qualityPolicy: QualityPolicy(), singleTrackKey: item.key)
        }
        await fulfillment(of: [downloadStarted], timeout: 5)
        _ = await engine.sync(subscription: empty, existingTracks: [], downloadFolder: downloadFolder, artworkDir: artworkDir,
                              qualityPolicy: QualityPolicy(), singleTrackKey: "unused")
        release.finish()
        let result = await first.value

        XCTAssertEqual(result.updatedEntry.tracks.first?.status, .available)
        let track = try XCTUnwrap(result.newlyImportedTracks.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: track.path))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: downloadFolder.path).contains {
            $0.hasPrefix(".ippm-parts")
        })
    }

    func testSubscriptionDownloadsPrepareOpenUrgentAndStopAll() async {
        let downloads = SubscriptionDownloads()
        XCTAssertFalse(downloads.stopAll(), "stopAll must return false while preparing")
        XCTAssertTrue(downloads.request("late-ask"))
        XCTAssertTrue(downloads.isAsked("late-ask"))

        let stream = downloads.open(["first"])
        XCTAssertTrue(downloads.stopAll())
        XCTAssertTrue(downloads.isStopped)

        var seen: [String] = []
        for await req in stream {
            seen.append(req.key)
            await downloads.run(req.key) {}
        }
        XCTAssertEqual(seen, ["first", "late-ask"])
        XCTAssertFalse(downloads.request("after-close"))
    }
}

private final class PinningPluginHost: SubscriptionPluginHost, @unchecked Sendable {
    private let lock = NSLock()
    let fetchResult: Result<PlaylistFetchResult, Error>
    let resolvers: [String]
    let tempDir: URL
    private let beforeDownloadReturns: @Sendable () async -> Void
    private(set) var fetchCount = 0
    private(set) var searchedTrackIDs: [String] = []

    init(fetchResult: Result<PlaylistFetchResult, Error>, resolvers: [String], tempDir: URL,
         beforeDownloadReturns: @escaping @Sendable () async -> Void = {}) {
        self.fetchResult = fetchResult
        self.resolvers = resolvers
        self.tempDir = tempDir
        self.beforeDownloadReturns = beforeDownloadReturns
    }

    func fetchPlaylist(pluginID: String, url: String) async throws -> PlaylistFetchResult {
        lock.withLock { fetchCount += 1 }
        return try fetchResult.get()
    }

    func orderedResolvers(includeYouTubeFallback: Bool) async -> [String] { resolvers }

    func searchCandidates(resolverID: String, track: TrackRef, policy: QualityPolicy, onPartial: @escaping @Sendable ([Candidate]) -> Void) async throws -> [Candidate] {
        lock.withLock { searchedTrackIDs.append(track.sourceID) }
        return [Candidate(resolver: resolverID, token: track.sourceID, displayName: track.title, title: track.title, artist: track.artists.first ?? "", durationMs: track.durationMs, container: "mp3", codec: "mp3", bitrateKbps: 320)]
    }

    func downloadCandidate(resolverID: String, candidate: Candidate, destinationDir: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let dest = destinationDir.appendingPathComponent("\(candidate.token).mp3")
        try AudioFixtures.threeSecondMP3.write(to: dest)
        onProgress(1.0)
        await beforeDownloadReturns()
        return dest
    }
}
