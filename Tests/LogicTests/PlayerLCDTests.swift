import XCTest
@testable import AppLogic
import MediaKit
import LibraryKit

final class PlayerLCDTests: XCTestCase {





    func testModesKeepLyricsPreferenceButSkipUnavailableLyrics() {
        XCTAssertEqual(PlayerLCDMode.waveform.next(hasLyrics: false), .title)
        XCTAssertEqual(PlayerLCDMode.waveform.next(hasLyrics: true), .lyrics)
        XCTAssertEqual(PlayerLCDMode.lyrics.resolved(hasLyrics: false), .title)
        XCTAssertEqual(PlayerLCDMode.lyrics.resolved(hasLyrics: true), .lyrics)
    }
    func testLyricsBoundariesAndInvalidSources() {
        let lines = SynchronizedLyrics.parse("[00:02.50]First\n[00:04.00]\n[00:08.1]Next")
        XCTAssertNil(SynchronizedLyrics.index(at: 0, in: lines))
        XCTAssertEqual(SynchronizedLyrics.index(at: 2.5, in: lines), 0)
        XCTAssertEqual(SynchronizedLyrics.index(at: 6, in: lines), 1)
        XCTAssertEqual(SynchronizedLyrics.index(at: 99, in: lines), 2)
        XCTAssertEqual(lines[1].text, "")
        for source in ["Plain words", "[00:70]Wrong", "[00:04]Later\n[00:02]Earlier", "[00:nan]Invalid"] {
            XCTAssertTrue(SynchronizedLyrics.parse(source).isEmpty)
        }
    }
    func testScrubSnapsClampsCancelsAndRejectsChangedTrack() {
        var scrub = PlayerScrub()
        scrub.begin(trackID: "a", position: 10)
        scrub.update(fraction: 0.495, duration: 100, width: 300, chapters: [.init(time: 50, title: "Chapter")])
        XCTAssertEqual(scrub.proposed, 50)
        XCTAssertNil(scrub.finish(currentTrackID: "b"))
        scrub.begin(trackID: "a", position: 0)
        scrub.update(fraction: 2, duration: 100, width: 300, chapters: [])
        XCTAssertEqual(scrub.finish(currentTrackID: "a"), 100)
        scrub.begin(trackID: "a", position: 20); scrub.cancel()
        XCTAssertNil(scrub.finish(currentTrackID: "a"))
    }
    func testActivitySelectionDoesNotStealOnProgressAndFailuresSurviveNewWork() {
        var list = PlayerActivityList()
        let first = PlayerActivity(id: "first", kind: .sync, title: "Sync")
        list.update(first)
        XCTAssertEqual(list.selectedID, "first")
        list.cycle(-1); XCTAssertNil(list.selectedID)
        list.update(first); XCTAssertNil(list.selectedID)
        var failed = first; failed.state = .failed; list.update(failed)
        list.update(.init(id: "second", kind: .download, title: "Download"))
        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(list.items.first?.state, .failed)
        list.remove("second"); XCTAssertNil(list.selectedID)
        XCTAssertEqual(list.items.first?.id, "first")
    }

    func testPortablePreferencesBackwardCompatibleAndRoundTrip() throws {
        let old = try JSONDecoder().decode(PortableSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.playerLCDMode, "title"); XCTAssertTrue(old.playerShowsRemaining)
        var settings = old; settings.playerLCDMode = "lyrics"; settings.playerShowsRemaining = false
        let restored = try JSONDecoder().decode(PortableSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored.playerLCDMode, "lyrics"); XCTAssertFalse(restored.playerShowsRemaining)
    }
}
