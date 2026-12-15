import XCTest
import PluginKit
@testable import MetadataKit

final class MetadataFinderTests: XCTestCase {
    func testProviderScoresPreferOriginalToRemix() {
        let query = MetadataQuery(title: "Café", artist: "Björk", album: "Album", durationMs: 180_000)
        let iTunes = MetadataScoring.ITunesQuery(query: query, isAlbumSearch: false)
        XCTAssertEqual(iTunes.score(title: "Cafe", artist: "Bjork", album: "Album", durationMs: 180_000),
                       0.99, accuracy: 0.001)
        XCTAssertEqual(iTunes.score(title: "Café (Remix)", artist: "Björk", album: "Album", durationMs: 180_000),
                       0.72, accuracy: 0.001)
        XCTAssertEqual(MetadataScoring.musicBrainz(providerScore: 100, title: "Café", query: query),
                       0.84, accuracy: 0.001)
        XCTAssertEqual(MetadataScoring.musicBrainz(providerScore: 100, title: "Café (Remix)", query: query),
                       0.59, accuracy: 0.001)
    }

    func testMetadataFinderOrchestratesAndRanksByScore() async {
        struct MockProvider: MetadataLookupProvider {
            let name: String
            let matches: [MetadataMatch]
            func search(query: MetadataQuery) async throws -> [MetadataMatch] { matches }
        }

        let low = MetadataMatch(
            id: "1", source: "Low", score: 0.5, title: "Low", artist: "A", album: nil,
            albumArtist: nil, year: nil, trackNumber: nil, trackCount: nil, discNumber: nil,
            discCount: nil, genre: nil, musicBrainzReleaseID: nil, artworkURL: nil
        )
        let high = MetadataMatch(
            id: "2", source: "High", score: 0.95, title: "High", artist: "B", album: "Alb",
            albumArtist: nil, year: 2020, trackNumber: 1, trackCount: 10, discNumber: 1,
            discCount: 1, genre: "Rock", musicBrainzReleaseID: nil, artworkURL: nil
        )

        let service = MetadataFinderService(providers: [
            MockProvider(name: "Low", matches: [low]),
            MockProvider(name: "High", matches: [high]),
        ])
        let results = await service.search(query: MetadataQuery(title: "Test"))
        XCTAssertEqual(results.map(\.id), ["2", "1"])
    }

    func testLyricsServiceFallsBackAcrossProviders() async {
        struct EmptyLyrics: LyricsLookupProvider {
            let name = "Empty"
            func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? { nil }
        }
        struct HitLyrics: LyricsLookupProvider {
            let name = "Hit"
            func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? {
                LyricsMatch(source: name, plainLyrics: "Hello world", syncedLyrics: nil, instrumental: false)
            }
        }

        let service = LyricsService(providers: [EmptyLyrics(), HitLyrics()])
        let match = await service.fetchLyrics(query: LyricsQuery(title: "Song", artist: "Artist"))
        XCTAssertEqual(match?.source, "Hit")
        XCTAssertEqual(match?.bestText, "Hello world")
    }
}
