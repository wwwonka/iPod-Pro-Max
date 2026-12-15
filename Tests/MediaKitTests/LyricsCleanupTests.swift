import XCTest
import iPodKit
import LibraryKit
@testable import MediaKit

final class LyricsCleanupTests: XCTestCase {
    /// An ID3v2.4 MP3 tag holding a title and one USLT frame with `lyrics`, then fake audio.
    private func mp3(lyrics: String) -> Data {
        func frame(_ id: String, _ payload: Data) -> Data {
            var f = Data(id.utf8); let n = payload.count
            f.append(contentsOf: [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F), 0, 0])
            return f + payload
        }
        let body = frame("TIT2", Data([3]) + Data("Song".utf8)) + frame("USLT", Data([3]) + Data("eng".utf8) + Data([0]) + Data(lyrics.utf8))
        let n = body.count
        var tag = Data("ID3".utf8) + Data([4, 0, 0])
        tag.append(contentsOf: [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)])
        return tag + body + Data(repeating: 0xFF, count: 64)
    }

    private func dir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID())")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testBlankLyricsAreNotLyrics() {
        XCTAssertFalse(LyricsText.isReal(nil))
        XCTAssertFalse(LyricsText.isReal(" \n\0 "))
        XCTAssertTrue(LyricsText.isReal("la la"))
    }

    func testSyncCopyDropsLyricsFrameButKeepsTheRest() throws {
        let d = try dir(); defer { try? FileManager.default.removeItem(at: d) }
        let src = d.appendingPathComponent("a.mp3"), dst = d.appendingPathComponent("out/a.mp3")
        try mp3(lyrics: " ").write(to: src)
        XCTAssertEqual(try LyricsTagFixup.withoutLyrics(for: src, destination: dst), dst)
        let md = try? PortableTagReader.read(dst)
        XCTAssertEqual(md?.title, "Song")
        XCTAssertEqual(md?.hasLyrics, false)
        let out = try Data(contentsOf: dst)
        XCTAssertNil(out.range(of: Data("USLT".utf8)))
        XCTAssertEqual(out.suffix(64), Data(repeating: 0xFF, count: 64))
        // Real lyrics are never removed, even when the library flag says there are none.
        let real = d.appendingPathComponent("real.mp3")
        try mp3(lyrics: "Real words").write(to: real)
        XCTAssertNil(try LyricsTagFixup.withoutLyrics(for: real, destination: d.appendingPathComponent("real-out.mp3")))
        // Nothing to remove: no copy.
        XCTAssertNil(try LyricsTagFixup.withoutLyrics(for: dst, destination: d.appendingPathComponent("again.mp3")))
    }

    func testEditingKeepsRealLyricsAndDropsBlankOnes() async throws {
        let d = try dir(); defer { try? FileManager.default.removeItem(at: d) }
        for (lyrics, expected) in [("Real words", true), ("  ", false)] {
            let url = d.appendingPathComponent("\(UUID()).mp3")
            try mp3(lyrics: lyrics).write(to: url)
            var track = LibraryTrack(path: url.path, title: "Edited", fileExtension: "mp3")
            track.hasLyrics = expected
            try await TagWriter.writeTags(for: track)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(data.range(of: Data("USLT".utf8)) != nil, expected, lyrics)
            XCTAssertEqual((try? PortableTagReader.read(url))?.title, "Edited")
        }
    }

    func testTypedEmptyLyricsRemoveTheTag() {
        var track = LibraryTrack(path: "/x.m4a", title: "T", fileExtension: "m4a")
        track.customLyrics = true; track.lyrics = "   "
        XCTAssertEqual(MP4Writer.metadataPairs(for: track, fileExtension: "m4a").first { $0.0 == "lyrics" }?.1, "")
        // Not typed: the file decides, whatever the (possibly stale) library flag says.
        track.customLyrics = nil; track.hasLyrics = false
        XCTAssertEqual(MP4Writer.metadataPairs(for: track, fileExtension: "m4a", fileHasLyrics: false).first { $0.0 == "lyrics" }?.1, "")
        XCTAssertNil(MP4Writer.metadataPairs(for: track, fileExtension: "m4a", fileHasLyrics: true).first { $0.0 == "lyrics" })
    }

    func testSyncConvertsTimestampedUSLTToPlainID3v23() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-sync-lrc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("song.mp3")
        let dst = dir.appendingPathComponent("out.mp3")
        try AudioFixtures.threeSecondMP3.write(to: src)

        let track = LibraryTrack(
            path: src.path, title: "Song", fileExtension: "mp3",
            lyrics: "[00:01.50]Hello\n[00:03.00]World", customLyrics: true
        )
        // Simulate a third-party file carrying LRC tags in USLT v2.4.
        func frame(_ id: String, _ payload: Data) -> Data {
            var f = Data(id.utf8); let n = payload.count
            f.append(contentsOf: [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F), 0, 0])
            return f + payload
        }
        let body = frame("USLT", Data([3]) + Data("eng".utf8) + Data([0]) + Data((track.lyrics ?? "").utf8))
        var raw = Data("ID3".utf8) + Data([4, 0, 0])
        let bn = body.count
        raw.append(contentsOf: [UInt8((bn >> 21) & 0x7F), UInt8((bn >> 14) & 0x7F), UInt8((bn >> 7) & 0x7F), UInt8(bn & 0x7F)])
        raw.append(body)
        raw.append(AudioFixtures.threeSecondMP3)
        try raw.write(to: src)

        let fixed = try LyricsTagFixup.ensureID3v23(for: src, destination: dst)
        XCTAssertEqual(fixed, dst)
        XCTAssertEqual(LyricsTagFixup.id3Version(of: dst), 3)
        let outData = try Data(contentsOf: dst)
        XCTAssertNil(outData.range(of: Data("[00:01.50]".utf8)))
        XCTAssertNotNil(outData.range(of: "Hello\nWorld".data(using: .utf16LittleEndian)!))
    }
}
