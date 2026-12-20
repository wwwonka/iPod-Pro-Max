@testable import AppLogic
import LibraryKit
import XCTest

@MainActor
final class GlobalSearchTests: XCTestCase {
    func testMusicAndOtherSectionsProjectStableOpenableDestinations() {
        let song = LibraryTrack(path: "/one.m4a", title: "Blue Monday", artist: "New Order",
                                album: "Brotherhood", fileExtension: "m4a")
        let cache = PortableLibraryCache(tracks: [song])
        let library = Library.portable(cache, source: "test")
        let show = PodcastShow(feedURL: URL(string: "https://example.com/feed")!,
                               title: "Blue Note", author: "Jazz FM",
                               episodes: [
                                PodcastEpisode(guid: "e1", title: "Blue Stories",
                                               enclosureURL: URL(string: "https://example.com/e1.mp3")!)
                               ])
        let chapter = LibraryTrack(path: "/book/ch1.m4a", kind: .audiobook, title: "Blue Chapter",
                                   artist: "An Author", album: "Blue Book", fileExtension: "m4a")
        let book = AudiobookEntry(id: chapter.id.uuidString, title: "Blue Book",
                                  author: "An Author", chapters: [chapter])

        let index = GlobalSearchIndex.make(library: library, podcasts: [show], audiobooks: [book])
        let results = index.search("blue", limit: 20)

        XCTAssertEqual(results.first?.title, "Blue Monday")
        XCTAssertEqual(results.first?.type, .song)
        XCTAssertEqual(results.first?.destination, .musicTrack(id: song.id.uuidString))
        XCTAssertTrue(results.contains { $0.type == GlobalSearchResultType.podcastShow })
        XCTAssertTrue(results.contains { $0.type == GlobalSearchResultType.podcastEpisode })
        XCTAssertTrue(results.contains { $0.type == GlobalSearchResultType.audiobook })
        XCTAssertTrue(results.contains { $0.type == GlobalSearchResultType.audiobookChapter })
    }

    func testSearchIsFoldedLimitedAndHasNoEmptyQueryResults() {
        let tracks = (1...30).map {
            LibraryTrack(path: "/\($0).m4a", title: "Étoile \($0)", artist: "Artist",
                         album: "Album", fileExtension: "m4a")
        }
        let library = Library.portable(PortableLibraryCache(tracks: tracks), source: "test")
        let index = GlobalSearchIndex.make(library: library, podcasts: [], audiobooks: [])

        XCTAssertTrue(index.search("", limit: 20).isEmpty)
        XCTAssertTrue(index.search("   ", limit: 20).isEmpty)
        XCTAssertEqual(index.search("etoile", limit: 5).count, 5)
        XCTAssertEqual(index.search("etoile", limit: 200).count, 30)
    }

    func testControllerCanBeUpdatedAndCancelsStaleSearches() async {
        let song = LibraryTrack(path: "/one.m4a", title: "Alpha", artist: "Artist",
                                album: "Album", fileExtension: "m4a")
        let library = Library.portable(PortableLibraryCache(tracks: [song]), source: "test")
        let controller = GlobalSearchController()
        controller.update(library: library, podcasts: [], audiobooks: [])

        controller.cancel()
        let fresh = await controller.search("alpha", limit: 10)
        XCTAssertEqual(fresh.map(\.title), ["Alpha"])
    }
}
