import XCTest
import iPodKit
import LibraryKit
import MediaKit
import PluginKit
@testable import MetadataKit

final class BatchLyricsTests: XCTestCase {
    private struct StubLyrics: LyricsLookupProvider {
        let name = "Stub"
        func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? {
            LyricsMatch(source: name, plainLyrics: "First line\nSecond line",
                        syncedLyrics: "[00:01.00]First line\n[00:04.00]Second line", instrumental: false)
        }
    }

    func testCancellationDrainsStartedWritesWithoutStartingTheRest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tracks = try (0...ProcessInfo.processInfo.activeProcessorCount).map { index in
            let file = root.appendingPathComponent("Song \(index).mp3")
            try AudioFixtures.twoSecondMP3.write(to: file)
            return LibraryTrack(path: file.path, title: "Song \(index)", album: "Album", fileExtension: "mp3")
        }
        let proposals = await BatchMetadataCoordinator.fetchProposals(
            for: tracks, includeMetadata: false, lyricsResolver: LyricsResolver(providers: [StubLyrics()]))
        let result = await Task {
            await BatchMetadataCoordinator.apply(proposals: proposals) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value

        let tagged = try tracks.filter { try PortableTagReader.read(URL(fileURLWithPath: $0.path)).hasLyrics }
        XCTAssertFalse(tagged.isEmpty)
        XCTAssertLessThan(tagged.count, tracks.count)
        XCTAssertEqual(Set(result.updatedTracks.map(\.id)), Set(tagged.map(\.id)))
        XCTAssertEqual(result.lyricsUpdated, tagged.count)
        XCTAssertTrue(result.failed.isEmpty)
    }

    func testBatchCountsOnlySidecarsWrittenAfterSuccessfulTagWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-sidecars-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ipod = root.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let store = PortableLibraryStore(root: ipod, hostID: "mac")
        let hostFolder = store.hostFolder.url
        try FileManager.default.createDirectory(at: hostFolder, withIntermediateDirectories: true)
        let lyricsDirectory = LyricsStorage.lyricsDirectory(hostFolder: hostFolder)
        try Data().write(to: lyricsDirectory) // A regular file blocks creation of the Lyrics directory.

        let audio = root.appendingPathComponent("track.mp3")
        try AudioFixtures.threeSecondMP3.write(to: audio)
        let fingerprint = try AudioFingerprint.read(audio)
        let track = LibraryTrack(path: audio.path, title: "Track", fileExtension: "mp3", audioFingerprint: fingerprint)
        let service = MetadataFinderService(providers: [])
        let proposals = await BatchMetadataCoordinator.fetchProposals(
            for: [track], includeMetadata: false, metadataService: service,
            lyricsResolver: LyricsResolver(providers: [StubLyrics()], rateLimiter: ProviderRateLimiter())
        )

        let blocked = await BatchMetadataCoordinator.apply(proposals: proposals, store: store, metadataService: service)
        XCTAssertEqual(blocked.lyricsUpdated, 1)
        XCTAssertEqual(blocked.lrcSaved, 0)
        XCTAssertNil(LyricsStorage.readLRC(fingerprint: fingerprint, hostFolder: hostFolder))

        try FileManager.default.removeItem(at: lyricsDirectory)
        try FileManager.default.removeItem(at: audio)
        let missing = await BatchMetadataCoordinator.apply(proposals: proposals, store: store, metadataService: service)
        XCTAssertEqual(missing.failed.count, 1)
        XCTAssertEqual(missing.lrcSaved, 0)
        XCTAssertNil(LyricsStorage.readLRC(fingerprint: fingerprint, hostFolder: hostFolder))

        try AudioFixtures.threeSecondMP3.write(to: audio)
        let unscanned = LibraryTrack(path: audio.path, title: "Track", fileExtension: "mp3")
        let unscannedProposals = await BatchMetadataCoordinator.fetchProposals(
            for: [unscanned], includeMetadata: false, metadataService: service,
            lyricsResolver: LyricsResolver(providers: [StubLyrics()], rateLimiter: ProviderRateLimiter())
        )
        let saved = await BatchMetadataCoordinator.apply(proposals: unscannedProposals, store: store, metadataService: service)
        XCTAssertEqual(saved.lrcSaved, 1)
        XCTAssertEqual(saved.updatedTracks.first?.audioFingerprint, fingerprint)
        XCTAssertEqual(LyricsStorage.readLRC(fingerprint: fingerprint, hostFolder: hostFolder),
                       "[00:01.00]First line\n[00:04.00]Second line")
    }

    func testCJKScriptFilterBlocksMismatchedScripts() {
        let englishQuery = LyricsQuery(title: "Home", artist: "Caribou", album: "Swim", durationSeconds: 180)
        let chineseMismatch = "夜空中最亮的星\n能否听清\n那仰望的人\n心底的孤独和叹息"
        XCTAssertFalse(LyricsFilter.passesScriptFilter(query: englishQuery, lyrics: chineseMismatch))

        let validEnglish = "Looking out across the river\nWaiting for the morning sun"
        XCTAssertTrue(LyricsFilter.passesScriptFilter(query: englishQuery, lyrics: validEnglish))

        let japaneseQuery = LyricsQuery(title: "夜に駆ける", artist: "YOASOBI", album: nil, durationSeconds: 260)
        let romanizedOnly = "Shizumu you ni tokete yuku you ni\nFutaridake no sora ga hirogaru yoru ni"
        XCTAssertFalse(LyricsFilter.passesScriptFilter(query: japaneseQuery, lyrics: romanizedOnly, rejectNonCJKForCJKQuery: true))
        XCTAssertTrue(LyricsFilter.passesScriptFilter(query: japaneseQuery, lyrics: romanizedOnly, rejectNonCJKForCJKQuery: false))

        let japaneseLyrics = "沈むように溶けてゆくように\n二人だけの空が広がる夜に"
        XCTAssertTrue(LyricsFilter.passesScriptFilter(query: japaneseQuery, lyrics: japaneseLyrics, rejectNonCJKForCJKQuery: true))
    }

    func testValidationStripsLRCHeadersTimestampsAndRejectsInstrumentals() {
        let query = LyricsQuery(title: "Song", artist: "Artist", album: "Album", durationSeconds: 120)
        let lrc = """
        [ti:Song]
        [ar:Artist]
        [00:05.10]First line <00:06.00>karaoke
        [00:12.00]Second line
        [00:20.00]Third line
        """
        let match = LyricsMatch(source: "LRCLIB", plainLyrics: nil, syncedLyrics: lrc, instrumental: false)
        let validated = LyricsFilter.validate(match, query: query)
        XCTAssertEqual(
            validated,
            .lyrics(
                plainText: "First line karaoke\nSecond line\nThird line",
                syncedLRC: lrc.trimmingCharacters(in: .whitespacesAndNewlines),
                source: "LRCLIB"
            )
        )

        // Timestamps far past duration are rejected from synced LRC while keeping valid plain text.
        let badTiming = "[05:00.00]Too late line 1\n[05:10.00]Too late line 2"
        let fallbackMatch = LyricsMatch(source: "LRCLIB", plainLyrics: "Clean line 1\nClean line 2", syncedLyrics: badTiming, instrumental: false)
        XCTAssertEqual(
            LyricsFilter.validate(fallbackMatch, query: query),
            .lyrics(plainText: "Clean line 1\nClean line 2", syncedLRC: nil, source: "LRCLIB")
        )

        // Instrumental notice or flag -> .instrumental (never written as lyrics tag).
        let instText = LyricsMatch(source: "LRCLIB", plainLyrics: "[Instrumental]", syncedLyrics: nil, instrumental: false)
        XCTAssertEqual(LyricsFilter.validate(instText, query: query), .instrumental(source: "LRCLIB"))
        let instFlag = LyricsMatch(source: "Spotify", plainLyrics: "ignored", syncedLyrics: nil, instrumental: true)
        XCTAssertEqual(LyricsFilter.validate(instFlag, query: query), .instrumental(source: "Spotify"))
    }

    func testProviderChainOrderAndRateLimitBackoff() async {
        struct MockProvider: LyricsLookupProvider {
            let name: String
            let behavior: @Sendable (LyricsQuery) async throws -> LyricsMatch?
            func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? { try await behavior(query) }
        }

        let ordered = LyricsResolver.defaultChain(externalProviders: [
            MockProvider(name: "YouTube Music") { _ in LyricsMatch(source: "YT", plainLyrics: "YT line 1\nYT line 2", syncedLyrics: nil, instrumental: false) },
            MockProvider(name: "Spotify") { _ in LyricsMatch(source: "Spotify", plainLyrics: "Spotify 1\nSpotify 2", syncedLyrics: "[00:01.00]Spotify 1\n[00:03.00]Spotify 2", instrumental: false) },
        ])
        XCTAssertEqual(ordered.prefix(2).map(\.name), ["Spotify", "Musixmatch"])
        XCTAssertTrue(ordered.contains { $0.name == "LRCLIB" })
        XCTAssertEqual(ordered.last?.name, "YouTube Music")

        let limiter = ProviderRateLimiter()
        let rateLimited = MockProvider(name: "Spotify") { _ in
            throw PluginError(code: .rateLimited, message: "429", retryAfterSeconds: 60)
        }
        let fallback = MockProvider(name: "LRCLIB") { _ in
            LyricsMatch(source: "LRCLIB", plainLyrics: "Fallback 1\nFallback 2", syncedLyrics: nil, instrumental: false)
        }
        let resolver = LyricsResolver(providers: [rateLimited, fallback], rateLimiter: limiter)
        let res = await resolver.resolve(query: LyricsQuery(title: "T", artist: "A"))
        XCTAssertEqual(res, .matched(.lyrics(plainText: "Fallback 1\nFallback 2", syncedLRC: nil, source: "LRCLIB")))
        let isCooling = await limiter.isCoolingDown(provider: "Spotify")
        XCTAssertTrue(isCooling)
    }

    func testBatchMetadataFillsEmptyOnlySurfacesConflictsWritesPlainLyricsAndGroupsMoves() async throws {
        struct MockMeta: MetadataLookupProvider {
            let name = "MusicBrainz"
            func search(query: MetadataQuery) async throws -> [MetadataMatch] {
                [MetadataMatch(
                    id: "mb1", source: "MusicBrainz", score: 0.99,
                    title: query.title, artist: "Matched Artist", album: "Existing Album Differing",
                    albumArtist: "Album Artist", year: 2021, trackNumber: 2, trackCount: 10,
                    discNumber: 1, discCount: 1, genre: "Baroque",
                    musicBrainzReleaseID: "rel1", artworkURL: nil
                )]
            }
        }
        struct MockLyrics: LyricsLookupProvider {
            let name = "LRCLIB"
            func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? {
                if query.title.contains("Instrumental") {
                    return LyricsMatch(source: "LRCLIB", plainLyrics: nil, syncedLyrics: nil, instrumental: true)
                }
                return LyricsMatch(
                    source: "LRCLIB",
                    plainLyrics: nil,
                    syncedLyrics: "[00:01.00]Plain line one\n[00:04.00]Plain line two",
                    instrumental: false
                )
            }
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ipod = dir.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let store = PortableLibraryStore(root: ipod, hostID: "mac")

        let mp3Vocal = dir.appendingPathComponent("01 Vocal.mp3")
        let mp3Inst = dir.appendingPathComponent("02 Instrumental.mp3")
        try AudioFixtures.threeSecondMP3.write(to: mp3Vocal)
        try AudioFixtures.twoSecondMP3.write(to: mp3Inst)

        let track1 = LibraryTrack(
            path: mp3Vocal.path, title: "01 Vocal", artist: nil, album: "My Album",
            genre: nil, year: 0, trackNumber: 0, fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(mp3Vocal), section: .classical
        )
        let track2 = LibraryTrack(
            path: mp3Inst.path, title: "02 Instrumental", artist: "Artist 2", album: "My Album",
            genre: "Baroque", year: 2021, trackNumber: 2, fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(mp3Inst), section: .classical
        )

        let metaService = MetadataFinderService(providers: [MockMeta()])
        let lyricsResolver = LyricsResolver(providers: [MockLyrics()], rateLimiter: ProviderRateLimiter())

        let proposals = await BatchMetadataCoordinator.fetchProposals(
            for: [track1, track2],
            metadataService: metaService,
            lyricsResolver: lyricsResolver,
            hostFolder: store.hostFolder.url
        )

        XCTAssertEqual(proposals.count, 1, "Both tracks belong to the same album group")
        let vocalProp = try XCTUnwrap(proposals[0].trackProposals.first { $0.track.id == track1.id })
        let artistFill = try XCTUnwrap(vocalProp.changes.first { $0.field == .artist })
        XCTAssertFalse(artistFill.isConflict)
        XCTAssertTrue(artistFill.isAccepted)

        let albumConflict = try XCTUnwrap(vocalProp.changes.first { $0.field == .album })
        XCTAssertTrue(albumConflict.isConflict)
        XCTAssertFalse(albumConflict.isAccepted, "Conflicting existing field must wait for Review matches")

        let instProp = try XCTUnwrap(proposals[0].trackProposals.first { $0.track.id == track2.id })
        XCTAssertEqual(instProp.lyricsOutcome, .instrumental(source: "LRCLIB"))
        XCTAssertFalse(instProp.applyLyrics)

        let applyRes = await BatchMetadataCoordinator.apply(
            proposals: proposals,
            store: store,
            musicRoots: [dir],
            organizeFolders: true,
            metadataService: metaService
        )
        XCTAssertEqual(applyRes.updatedTracks.count, 2)
        let updated1 = try XCTUnwrap(applyRes.updatedTracks.first { $0.id == track1.id })
        let updated2 = try XCTUnwrap(applyRes.updatedTracks.first { $0.id == track2.id })
        XCTAssertEqual(updated1.artist, "Matched Artist")
        XCTAssertEqual(updated1.album, "My Album", "Conflict was not accepted so My Album stayed")
        XCTAssertEqual(updated1.section, .classical, "Section must never be overwritten by batch lookup")
        XCTAssertEqual(updated1.lyrics, "Plain line one\nPlain line two")
        XCTAssertEqual(updated2.trackCount, 10, "Empty trackCount filled on track2")
        XCTAssertFalse(updated2.hasLyrics, "Instrumental track2 must receive no lyrics tag")
        XCTAssertFalse(applyRes.plannedMoves.isEmpty, "Organized moves accumulated cleanly in batch")

        // Verify .lrc sidecar kept separate from plain-text file tag & negative cache saved.
        let savedLRC = LyricsStorage.readLRC(fingerprint: updated1.audioFingerprint!, hostFolder: store.hostFolder.url)
        XCTAssertTrue(savedLRC?.contains("[00:01.00]") == true)

        let rawTagData = try Data(contentsOf: mp3Vocal)
        XCTAssertNil(rawTagData.range(of: Data("[00:01.00]".utf8)), "Audio file USLT tag must contain plain text only")

        let negCache = LyricsNegativeCache.load(hostFolder: store.hostFolder.url)
        let instKey = LyricsNegativeCache.cacheKey(fingerprint: track2.audioFingerprint!, title: track2.title, artist: track2.artist, album: track2.album)
        XCTAssertEqual(negCache.entries[instKey]?.status, .instrumental)
    }
}
