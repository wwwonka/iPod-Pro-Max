import Foundation
import PlaybackKit
import XCTest
@testable import AppLogic

@MainActor
final class PlaybackControllerTests: XCTestCase {
    private let engine = SilentEngine(), session = SimulatedMediaSession()
    private lazy var playback = PlaybackController(engine: engine, session: session)
    private let a = song("a"), b = song("b"), c = song("c")

    private static func song(_ id: String) -> TrackRow {
        TrackRow(id: id, title: id.uppercased(), artist: "Artist", album: "Album", number: "", year: "", duration: "1:00",
                 path: "/missing-" + id, artworkKey: "cover-" + id)
    }
    private func song(_ id: String) -> TrackRow { Self.song(id) }
    private var queue: [String] { playback.queueRows.map(\.id) }

    // MARK: Playing

    func testPlaysTheSongsAsShown() {
        playback.start(b, in: [b, a], covers: nil)
        XCTAssertEqual(engine.loaded?.path, "/missing-b")
        XCTAssertTrue(playback.playing)
        playback.next()
        XCTAssertEqual(playback.track?.id, "a")
    }

    func testClickingWhatIsPlayingPausesIt() {
        XCTAssertFalse(playback.toggle(ifCurrentIn: [a, b]))
        playback.start(b, in: [a, b], covers: nil)
        XCTAssertTrue(playback.isPlaying(oneOf: [a, b]))
        XCTAssertFalse(playback.isPlaying(oneOf: [a]))
        XCTAssertFalse(playback.toggle(ifCurrentIn: [a]), "another song: the list starts it")
        XCTAssertTrue(playback.toggle(ifCurrentIn: [a, b]))
        XCTAssertFalse(playback.isPlaying(oneOf: [a, b]))
        XCTAssertTrue(playback.isCurrent(b))
    }

    func testPlayAndShuffleSkipTheSongsWithoutAFile() {
        var missing = song("missing")
        missing.path = nil
        XCTAssertEqual(playback.first(of: [missing, a], shuffled: true)?.id, "a")
        XCTAssertTrue(playback.shuffled)
        XCTAssertEqual(playback.first(of: [missing, b, a], shuffled: false)?.id, "b")
        XCTAssertFalse(playback.shuffled)
        XCTAssertNil(playback.first(of: [missing], shuffled: true))
        XCTAssertFalse(playback.shuffled)
    }

    func testPreviousRestartsASongPlayedAWhile() {
        playback.start(b, in: [a, b], covers: nil)
        engine.onProgress?(4, 60)
        playback.previous()
        XCTAssertEqual(engine.seekPosition, 0)
        XCTAssertEqual(playback.track?.id, "b")
        playback.previous()
        XCTAssertEqual(playback.track?.id, "a")
    }

    func testRepeatOnePlaysTheSongAgainUntilTheUserMovesOn() {
        playback.start(b, in: [a, b], covers: nil)
        playback.setRepeat(.one)
        engine.onEnd?()
        XCTAssertEqual(playback.track?.id, "b")
        XCTAssertTrue(playback.playing)
        playback.next()
        XCTAssertFalse(playback.playing)
    }

    func testVolumeStaysInRangeAndComesBackAfterMute() {
        playback.setVolume(0.37)
        playback.toggleMute()
        XCTAssertEqual(playback.volume, 0)
        playback.toggleMute()
        XCTAssertEqual(playback.volume, 0.37)
        playback.setVolume(2)
        XCTAssertEqual(playback.volume, 1)
        playback.setVolume(-1)
        XCTAssertEqual(playback.volume, 0)
    }

    func testAnErrorStopsAndPlayTriesAgain() {
        playback.start(a, in: [a], covers: nil)
        engine.onError?("Missing file")
        XCTAssertEqual(playback.error, "Missing file")
        XCTAssertFalse(playback.playing)
        session.send(.play)
        XCTAssertTrue(playback.playing)
        XCTAssertEqual(playback.error, "")
    }

    func testSpeedBelongsToSpokenContent() {
        var episode = a
        episode.playbackKind = .podcast
        playback.start(episode, in: [episode], covers: nil)
        playback.setRate(1.5)
        playback.start(b, in: [b], covers: nil)
        XCTAssertEqual(playback.rate, 1)
        playback.start(episode, in: [episode], covers: nil)
        XCTAssertEqual(playback.rate, 1.5)
    }

    func testClosingLeavesNothingBehind() {
        playback.start(a, in: [a, b], covers: nil)
        playback.close()
        XCTAssertNil(playback.track)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(session.publications.last?.status, .stopped)
        engine.onProgress?(12, 60)
        XCTAssertEqual(playback.position, 0, "A late event must not revive the player")
    }

    /// The system's media panel only hears of real changes, not of the time passing.
    func testTimePassingIsNotPublished() {
        playback.start(a, in: [a], covers: nil)
        engine.onProgress?(4, 60)
        let published = session.publications.count
        engine.onProgress?(4.1, 60)
        engine.onProgress?(4.2, 60)
        XCTAssertEqual(session.publications.count, published)
    }

    // MARK: The queue

    func testEveryQueueChangeIsShownAndPublished() {
        playback.start(a, in: [a, b, c], covers: nil)
        func changes(_ expected: [String], line: UInt = #line, _ change: () -> Void) {
            let before = (playback.queueRevision, session.publications.count)
            change()
            XCTAssertEqual(queue, expected, line: line)
            XCTAssertGreaterThan(playback.queueRevision, before.0, line: line)
            XCTAssertGreaterThan(session.publications.count, before.1, line: line)
        }
        changes(["a", "c", "b"]) { playback.moveInQueue("c", to: 0) }
        changes(["a"]) { playback.clearUpcoming() }
        changes(["a", "b"]) { playback.enqueue([b], covers: nil, next: true) }
        changes(["a"]) { playback.removeTracks(ids: ["b"]) }
        playback.next(automatic: true)
        #if os(macOS)
        XCTAssertNil(playback.track, "The end of the queue closes the player")
        #endif
    }

    func testShuffleKeepsTheSongPlaying() {
        playback.start(b, in: [a, b, c], covers: nil)
        playback.toggleShuffle()
        XCTAssertEqual(queue.first, "b")
        XCTAssertEqual(Set(queue), ["a", "b", "c"])
    }

    func testDeletingTheSongPlayingMovesOn() {
        playback.start(a, in: [a, b], covers: nil)
        playback.removeTracks(ids: ["a"])
        XCTAssertEqual(playback.track?.id, "b")
        playback.removeTracks(ids: ["b"])
        XCTAssertNil(playback.track)
    }

    func testAddingToAnEmptyQueuePlays() {
        playback.enqueue([a, b], covers: nil)
        XCTAssertEqual(playback.track?.id, "a")
        XCTAssertEqual(queue, ["a", "b"])
    }

    func testSongsDroppedOnTheQueue() {
        playback.start(a, in: [a], covers: nil)
        playback.host.songs = { ids in (ids.filter { $0 != "gone" }.map(Self.song), URL(fileURLWithPath: "/library")) }
        XCTAssertTrue(playback.enqueue(ids: ["c", "b"], at: 0))
        XCTAssertEqual(queue, ["a", "c", "b"])
        XCTAssertFalse(playback.enqueue(ids: ["gone"], at: 0))
    }

    /// The queue can mix songs of the library and of an iPod.
    func testEachSongKeepsItsOwnCover() {
        playback.start(a, in: [a], covers: URL(fileURLWithPath: "/library"))
        playback.enqueue([b], covers: URL(fileURLWithPath: "/ipod"))
        XCTAssertEqual(playback.cover(of: a)?.path, "/library/cover-a.jpg")
        XCTAssertEqual(playback.cover(of: b)?.path, "/ipod/cover-b.jpg")
        XCTAssertEqual(session.publications.last?.artworkURL?.path, "/library/cover-a.jpg")
        playback.next()
        XCTAssertEqual(session.publications.last?.artworkURL?.path, "/ipod/cover-b.jpg")
        XCTAssertNil(playback.cover(of: c))
    }
}

@MainActor private final class SilentEngine: AudioEngine {
    var onProgress: ((Double, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onError: ((String) -> Void)?
    var loaded: URL?
    var seekPosition = -1.0
    func load(_ url: URL) { loaded = url }
    func play() {}
    func pause() {}
    func seek(_ seconds: Double) { seekPosition = seconds }
    func setVolume(_ volume: Double) {}
    func setVisible(_ visible: Bool) {}
    func stop() {}
}
