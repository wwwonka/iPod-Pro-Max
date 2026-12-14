import LibraryKit
import MetadataKit
import PluginKit
import XCTest
@testable import AppLogic

/// What the metadata editor shows and saves, for one song and for several at once. Pictures are plain names here.
final class MetadataDraftTests: XCTestCase {
    private typealias Draft = MetadataDraft<String>

    private func song(_ title: String, artist: String? = "Björk", album: String? = "Post", key: String? = nil, _ more: (inout LibraryTrack) -> Void = { _ in }) -> LibraryTrack {
        var song = LibraryTrack(path: "/\(title).mp3", title: title, artist: artist, album: album, durationMs: 200_000, fileExtension: "mp3", artworkKey: key)
        more(&song)
        return song
    }

    // MARK: Several songs

    func testOnlyWhatIsTypedChangesInEverySong() {
        var draft = Draft([song("Hyperballad"), song("Jóga", album: "Homogenic") { $0.year = 1997 }])
        XCTAssertNil(draft.text(.title), "They differ")
        XCTAssertEqual(draft.text(.artist), "Björk")
        draft.set(.genre, to: "Pop")
        draft.set(.year, to: "2001")
        let saved = draft.songsToSave()
        XCTAssertEqual(saved.map(\.title), ["Hyperballad", "Jóga"])
        XCTAssertEqual(saved.map(\.album), ["Post", "Homogenic"])
        XCTAssertEqual(saved.map(\.genre), ["Pop", "Pop"])
        XCTAssertEqual(saved.map(\.year), [2001, 2001])
    }

    /// Going through the fields with Tab ends the editing of each, with the empty text it shows.
    func testLeavingAMixedFieldEmptyKeepsEachValue() {
        var draft = Draft([song("A", artist: "One") { $0.year = 1 }, song("B", artist: "Two") { $0.year = 2 }])
        let before = draft
        for text in Draft.Text.allCases { draft.set(text, to: draft.text(text) ?? "") }
        draft.setStart(draft.startText)
        draft.setStop(draft.stopText)
        XCTAssertEqual(draft, before)
        draft.set(.artist, to: "T")
        draft.set(.artist, to: "")
        XCTAssertEqual(draft.songs.map(\.artist), [nil, nil], "Typed, then erased")
    }

    func testChoosingAnOptionLeavesTheOthersAlone() {
        var draft = Draft([song("A") { $0.kind = .podcast; $0.eqPreset = "Jazz" }, song("B") { $0.compilation = true }])
        XCTAssertNil(draft.kind)
        XCTAssertNil(draft.equalizer)
        XCTAssertNil(draft.isOn(.compilation))
        draft.turn(.skipShuffling, on: true)
        draft.volume = 20
        XCTAssertEqual(draft.songs.map(\.mediaKind), [.podcast, .song])
        XCTAssertEqual(draft.songs.map(\.eqPreset), ["Jazz", nil])
        XCTAssertEqual(draft.songs.map(\.compilation), [false, true])
        XCTAssertEqual(draft.songs.map(\.skipWhenShuffling), [true, true])
        XCTAssertEqual(draft.volumeText, "+20%")
    }

    func testStopTimeFollowsEachSongsLength() {
        var draft = Draft([song("A"), song("B") { $0.durationMs = 60_000 }])
        draft.turn(.stopTime, on: true)
        XCTAssertEqual(draft.songs.map(\.stopTimeMs), [200_000, 60_000])
        XCTAssertEqual(draft.stopText, "")
        draft.setStop("1:30")
        XCTAssertEqual(draft.songs.map(\.stopTimeMs), [90_000, 60_000])
    }

    // MARK: One song

    func testTimesStayInsideTheSongAndComeBack() {
        var draft = Draft([song("A") { $0.startTimeMs = 1_500 }])
        draft.setStart(draft.startText)
        XCTAssertEqual(draft.songs[0].startTimeMs, 1_500, "Shown as 0:01, kept to the thousandth")
        XCTAssertEqual(draft.stopText, "3:20.000")
        draft.turn(.stopTime, on: true)
        draft.setStop("0:30")
        draft.setStart("1:00")
        XCTAssertEqual(draft.songs[0].stopTimeMs, 60_000, "Never stops before it starts")
        draft.setStart("9:00")
        XCTAssertEqual(draft.songs[0].startTimeMs, 200_000)
        draft.turn(.startTime, on: false)
        XCTAssertNil(draft.songs[0].startTimeMs)
        draft.turn(.startTime, on: true)
        XCTAssertEqual(draft.songs[0].startTimeMs, 200_000)
        draft.setStart("nonsense")
        XCTAssertEqual(draft.songs[0].startTimeMs, 200_000)
    }

    func testTurningLyricsOffAsksOnlyWhenSomeWouldBeLost() {
        var draft = Draft([song("A")])
        XCTAssertNil(draft.lyricsRemoval)
        draft.turn(.customLyrics, on: true)
        draft.set(.lyrics, to: "All is full of love")
        XCTAssertEqual(draft.songsToSave()[0].hasLyrics, true)
        XCTAssertEqual(draft.lyricsRemoval?.action, "Remove Custom Lyrics")
        draft.turn(.customLyrics, on: false)
        let saved = draft.songsToSave()[0]
        XCTAssertNil(saved.lyrics)
        XCTAssertFalse(saved.hasLyrics)
    }

    func testOnlyVideoFilesCanBeVideos() {
        XCTAssertEqual(Draft([song("A")]).kinds, [.song, .podcast, .audiobook])
        XCTAssertEqual(Draft([song("A") { $0.path = "/a.mp4"; $0.kind = .video }]).kinds.last, .video)
    }

    // MARK: Pictures

    func testANewCoverKeepsTheOldOneAmongTheOthers() {
        var draft = Draft([song("A", key: "old")], pictures: [.init(data: nil, image: "old")])
        draft.insertCover(.init(data: Data([2]), image: "new")) { $0 == "old" ? Data([1]) : nil }
        XCTAssertEqual(draft.pictures.map(\.image), ["new", "old"])
        let saved = draft.artworkToSave { _ in nil }
        XCTAssertEqual(saved.cover, Data([2]))
        XCTAssertEqual(saved.additional, [Data([1])])
        draft.show([.init(data: nil, image: "read late")])
        XCTAssertEqual(draft.cover?.image, "new", "Pictures read from the file don't replace a choice")
    }

    func testRemovingTheLastPictureRemovesTheCoverOfEverySong() {
        for songs in [[song("A", key: "k")], [song("A", key: "k"), song("B", key: "k")]] {
            var draft = Draft(songs, pictures: [.init(data: nil, image: "cover")])
            draft.removeCover()
            XCTAssertEqual(draft.artworkToSave { _ in Data([1]) }.cover, Data(), "Empty means removed")
            XCTAssertTrue(draft.songs.allSatisfy { $0.artworkKey == nil })
        }
    }

    func testSameCoverNeedsNoAnimation() {
        let a = Draft([song("A", key: "k")], pictures: [.init(data: nil, image: "")])
        XCTAssertTrue(a.hasSameCover(as: Draft([song("B", key: "k")], pictures: [.init(data: Data([1]), image: "")])))
        XCTAssertFalse(a.hasSameCover(as: Draft([song("B", key: "other")], pictures: [.init(data: nil, image: "")])))
        XCTAssertFalse(a.hasSameCover(as: Draft([song("B", key: "k")])))
        XCTAssertTrue(Draft().hasSameCover(as: Draft([song("B")])))
    }

    // MARK: Looking up online

    private func match(_ title: String, album: String? = nil, cover: String? = nil) -> MetadataMatch {
        MetadataMatch(id: title, source: "test", score: 1, title: title, artist: "", album: album, albumArtist: nil, year: 1995, trackNumber: 0,
                      trackCount: nil, discNumber: nil, discCount: nil, genre: nil, musicBrainzReleaseID: nil, artworkURL: cover.flatMap(URL.init(string:)))
    }

    func testEachSongGetsItsMatchAndASharedCoverIsDownloadedOnce() async {
        let downloads = Counter()
        var lookup = MetadataLookup()
        let answers = ["a": [match("A", album: "Post", cover: "x:1"), match("Other", album: "post", cover: "x:2"), match("No", cover: "x:3")],
                       "b": [match("B", album: "Post", cover: "x:1")]]
        lookup.search = { query, _ in answers[query.title] ?? [] }
        lookup.download = { places in await downloads.add(); return Data(places.map(\.absoluteString).joined().utf8) }
        var draft = Draft([song("a"), song("b"), song("c")])
        let found = await lookup.find(draft.songs)
        let count = await downloads.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(draft.fill(from: found) { _ in "cover" }, "Auto-filled 2 of 3 tracks.")
        XCTAssertEqual(draft.songs.map(\.title), ["A", "B", "c"])
        XCTAssertEqual(draft.songs.map(\.artist), ["Björk", "Björk", "Björk"], "An empty answer erases nothing")
        XCTAssertEqual(draft.artworkToSave { _ in nil }.byTrack?.count, 2)
        XCTAssertEqual(draft.fill(from: [:]) { _ in "" }, "No metadata matches found.")
    }

    func testLyricsFoundOnline() async {
        var lookup = MetadataLookup()
        lookup.findLyrics = { query in
            switch query.title {
            case "sung": return .matched(.lyrics(plainText: "La la la", syncedLRC: nil, source: "test"))
            case "played": return .matched(.instrumental(source: "test"))
            default: return .notFound(providersChecked: [])
            }
        }
        var draft = Draft([song("sung"), song("played") { $0.lyrics = "wrong" }, song("none") { $0.lyrics = "mine" }])
        let lyrics = await lookup.lyrics(for: draft.songs)
        XCTAssertEqual(draft.fill(from: lyrics), "Fetched lyrics for 1 of 3 tracks.")
        XCTAssertEqual(draft.songs.map(\.lyrics), ["La la la", nil, "mine"])
        var one = Draft([song("sung")])
        let found = await lookup.lyrics(for: one.songs)
        XCTAssertNil(one.fill(from: found), "Nothing to say: they show")
        XCTAssertEqual(one.isOn(.customLyrics), true)
    }

    func testFilePageShowsWhatTheFileTells() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try await TestLibrary.wav(at: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let known = SongFileDetails(song("A") { $0.fileExtension = "wav"; $0.bitrate = 128; $0.volumeAdjustment = -10 })
        XCTAssertEqual([known.kind, known.duration, known.bitRate, known.volume, known.size], ["Waveform audio", "3:20", "128 kbps", "-10%", ""])
        let read = await known.reading(file.path)
        XCTAssertFalse(read.size.isEmpty)
        XCTAssertEqual(read.id3, "")
        #if os(macOS)
        XCTAssertEqual(read.channels, "Mono")
        XCTAssertFalse(read.format.isEmpty)
        #endif
    }
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}
