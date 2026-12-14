import XCTest
import iPodKit
import LibraryKit
@testable import MediaKit

final class AudioFingerprintTests: XCTestCase {
    func testMP3AudioFingerprintSurvivesTagAndCoverEdits() async throws {
        TestFFmpeg.prepare()
        guard FFmpeg.binaryPath() != nil else {
            throw XCTSkip("FFmpeg binary not available")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-audiofp-mp3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mp3 = dir.appendingPathComponent("song.mp3")
        try AudioFixtures.threeSecondMP3.write(to: mp3)

        let audioFP1 = try AudioFingerprint.read(mp3)
        let fileFP1 = try FileFingerprint.read(mp3)
        XCTAssertTrue(audioFP1.hasPrefix("audio:sha256:"))

        var track = LibraryTrack(
            path: mp3.path,
            title: "Tagged Title",
            artist: "Tagged Artist",
            album: "Tagged Album",
            composer: "Tagged Composer",
            fileExtension: "mp3",
            lyrics: "Verse one\nChorus two",
            customLyrics: true
        )
        try await TagWriter.writeTags(for: track, customArtworkData: tinyPNGData())

        let audioFP2 = try AudioFingerprint.read(mp3)
        let fileFP2 = try FileFingerprint.read(mp3)
        XCTAssertEqual(audioFP1, audioFP2, "Audio fingerprint must ignore ID3 tag/lyrics/cover rewrites")
        XCTAssertNotEqual(fileFP1, fileFP2, "Whole-file fingerprint must change when tags are written")

        track.title = "Second Edit"
        track.artist = "Another Artist"
        try await TagWriter.writeTags(for: track, customArtworkData: nil)
        let audioFP3 = try AudioFingerprint.read(mp3)
        XCTAssertEqual(audioFP1, audioFP3)
    }

    func testContainerFormatsIgnoreTagRewritesAndRemainStable() async throws {
        TestFFmpeg.prepare()
        guard let ffmpeg = FFmpeg.binaryPath() else {
            throw XCTSkip("FFmpeg binary not available")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-audiofp-containers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mp3 = dir.appendingPathComponent("src.mp3")
        try AudioFixtures.threeSecondMP3.write(to: mp3)

        let cases: [(ext: String, codec: [String], ready: Data?)] = [
            ("m4a", ["-c:a", "aac", "-b:a", "96k"], nil),
            ("flac", [], AudioFixtures.oneSecondFLAC)
        ]

        for item in cases {
            let url = dir.appendingPathComponent("track.\(item.ext)")
            if let ready = item.ready { try ready.write(to: url) }
            else { try runFFmpegSync(ffmpeg, args: ["-y", "-i", mp3.path, "-vn"] + item.codec + [url.path]) }
            let before = try AudioFingerprint.read(url)
            let beforeFile = try FileFingerprint.read(url)

            var track = LibraryTrack(
                path: url.path,
                title: "Edited \(item.ext.uppercased()) Title",
                artist: "Edited Artist",
                album: "Edited Album",
                fileExtension: item.ext,
                lyrics: "Line 1\nLine 2",
                customLyrics: true
            )
            try await TagWriter.writeTags(for: track, customArtworkData: nil)
            let after = try AudioFingerprint.read(url)
            let afterFile = try FileFingerprint.read(url)

            XCTAssertEqual(before, after, "Audio fingerprint must be stable across tag edits for .\(item.ext)")
            XCTAssertNotEqual(beforeFile, afterFile, "Whole-file fingerprint must change for .\(item.ext)")

            track.title = "Edited Again"
            try await TagWriter.writeTags(for: track, customArtworkData: nil)
            XCTAssertEqual(before, try AudioFingerprint.read(url))
        }
    }

    func testAFileWhoseTagsCannotBeWrittenIsLeftAlone() async throws {
        for ext in ["ogg", "wav"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-\(UUID().uuidString).\(ext)")
            defer { try? FileManager.default.removeItem(at: url) }
            let content = Data("not touched".utf8)
            try content.write(to: url)
            do {
                try await TagWriter.writeTags(for: LibraryTrack(path: url.path, title: "T", artist: "A", album: "B", fileExtension: ext), customArtworkData: nil)
                XCTFail("The tags of .\(ext) files are written now: test them above.")
            } catch {}
            XCTAssertEqual(try Data(contentsOf: url), content)
        }
    }

    func testDistinctAudioProducesDistinctFingerprints() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-audiofp-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("a.mp3")
        let b = dir.appendingPathComponent("b.mp3")
        try AudioFixtures.threeSecondMP3.write(to: a)
        try AudioFixtures.twoSecondMP3.write(to: b)

        XCTAssertNotEqual(try AudioFingerprint.read(a), try AudioFingerprint.read(b))

        // Appending ID3v1 + APEv2 footer or prepending ID3v2 header preserves MP3 audio fingerprint.
        let baseData = AudioFixtures.threeSecondMP3
        var withExtraTags = baseData
        var id3v1 = Data("TAG".utf8)
        id3v1.append(Data(repeating: 0x20, count: 125))
        withExtraTags.append(id3v1)
        let bTagged = dir.appendingPathComponent("tagged.mp3")
        try withExtraTags.write(to: bTagged)
        XCTAssertEqual(try AudioFingerprint.read(a), try AudioFingerprint.read(bTagged))
        XCTAssertNotEqual(try FileFingerprint.read(a), try FileFingerprint.read(bTagged))
    }

    private func runFFmpegSync(_ ffmpeg: String, args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpeg)
        proc.arguments = args
        let err = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTFail("ffmpeg failed: \(msg)")
        }
    }

    private func tinyPNGData() -> Data {
        // 1x1 red PNG
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
    }
}
