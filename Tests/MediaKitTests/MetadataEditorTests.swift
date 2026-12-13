import XCTest
import iPodKit
@testable import MediaKit

final class MetadataEditorTests: XCTestCase {
    func testBundledFFmpegWritesM4ALyricsWithoutReencodingAudio() async throws {
        guard let binary = FFmpeg.binaryPath() else { throw XCTSkip("Bundled ffmpeg not built") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-m4a-lyrics-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.mp3")
        let output = dir.appendingPathComponent("song.m4a")
        try AudioFixtures.threeSecondMP3.write(to: source)
        try await FFmpeg.run(binary, ["-v", "error", "-i", source.path, "-c:a", "aac", output.path])
        func audioPayload(_ url: URL) throws -> Data {
            let data = try Data(contentsOf: url)
            var offset = 0
            while offset + 8 <= data.count {
                let length = data[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
                guard length >= 8, offset + length <= data.count else { break }
                if data[(offset + 4)..<(offset + 8)] == Data("mdat".utf8) {
                    return data.subdata(in: (offset + 8)..<(offset + length))
                }
                offset += length
            }
            throw NSError(domain: "M4ATest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing audio payload"])
        }
        let originalAudio = try audioPayload(output)
        let track = LibraryTrack(path: output.path, title: "Lyrics round trip", fileExtension: "m4a",
                                 lyrics: "Première ligne\nDeuxième ligne", customLyrics: true)
        try await TagWriter.writeTags(for: track)
        XCTAssertEqual(try audioPayload(output), originalAudio, "Tag edits must preserve every compressed audio byte")
        let extracted = try await MetadataExtractor.extract(from: output)
        XCTAssertEqual(extracted.title, track.title)
        XCTAssertTrue(extracted.hasLyrics)
        let tags = await FFmpeg.probe(binary, ["-i", output.path])
        XCTAssertTrue(tags.contains("Première ligne"), "The embedded lyrics must survive a real M4A remux")
        XCTAssertTrue(tags.contains("aac"), "The existing AAC audio must remain readable")
    }

    func testTagWriterRoundTripOnMP3() async throws {
        TestFFmpeg.prepare()
        guard FFmpeg.binaryPath() != nil else {
            throw XCTSkip("FFmpeg binary not available")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-tagwriter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mp3URL = dir.appendingPathComponent("sample.mp3")
        try AudioFixtures.threeSecondMP3.write(to: mp3URL)

        var track = LibraryTrack(
            path: mp3URL.path,
            title: "Edited Title",
            artist: "Edited Artist",
            album: "Edited Album",
            albumArtist: "Edited Album Artist",
            genre: "Electronic",
            composer: "Edited Composer",
            comment: "Edited Comment",
            grouping: "Edited Grouping",
            year: 2024,
            trackNumber: 3,
            trackCount: 12,
            discNumber: 1,
            discCount: 2,
            fileExtension: "mp3",
            compilation: true,
            bpm: 128,
            lyrics: "Line one\nLine two",
            customLyrics: true
        )
        track.sortTitle = "Sort Title"

        try await TagWriter.writeTags(for: track, customArtworkData: nil)

        let extracted = try await MetadataExtractor.extract(from: mp3URL)
        XCTAssertEqual(extracted.title, "Edited Title")
        XCTAssertEqual(extracted.artist, "Edited Artist")
        XCTAssertEqual(extracted.album, "Edited Album")
        XCTAssertEqual(extracted.albumArtist, "Edited Album Artist")
        XCTAssertEqual(extracted.genre, "Electronic")
        XCTAssertEqual(extracted.composer, "Edited Composer")
        XCTAssertEqual(extracted.grouping, "Edited Grouping")
        XCTAssertEqual(extracted.year, 2024)
        XCTAssertEqual(extracted.trackNumber, 3)
        XCTAssertEqual(extracted.trackCount, 12)
        XCTAssertEqual(extracted.discNumber, 1)
        XCTAssertEqual(extracted.discCount, 2)
        XCTAssertEqual(extracted.bpm, 128)
        XCTAssertTrue(extracted.compilation)
        XCTAssertTrue(extracted.hasLyrics)
    }

    func testTagWriterMissingFileThrows() async {
        let missing = LibraryTrack(path: "/nonexistent/path/song.mp3", title: "Missing", fileExtension: "mp3")
        do {
            try await TagWriter.writeTags(for: missing)
            XCTFail("Expected missing file error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("File not found"))
        }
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

    func testIPPMSectionTagRoundTripAcrossReadersAndContainers() async throws {
        TestFFmpeg.prepare()
        guard let ffmpeg = FFmpeg.binaryPath() else {
            throw XCTSkip("FFmpeg binary not available")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-section-tags-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcMP3 = dir.appendingPathComponent("src.mp3")
        try AudioFixtures.threeSecondMP3.write(to: srcMP3)

        let cases: [(ext: String, codec: [String], section: MusicSection)] = [
            ("mp3", ["-c:a", "copy"], .classical),
            ("m4a", ["-c:a", "aac", "-b:a", "96k"], .soundtrack),
            ("flac", ["-c:a", "flac"], .classical),
            ("ogg", ["-c:a", "libopus", "-b:a", "64k"], .pop),
        ]

        for item in cases {
            let url = dir.appendingPathComponent("sample.\(item.ext)")
            if item.ext == "mp3" {
                try AudioFixtures.threeSecondMP3.write(to: url)
            } else {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: ffmpeg)
                proc.arguments = ["-y", "-i", srcMP3.path, "-vn"] + item.codec + [url.path]
                proc.standardError = FileHandle.nullDevice
                try proc.run()
                proc.waitUntilExit()
                XCTAssertEqual(proc.terminationStatus, 0)
            }

            var track = LibraryTrack(
                path: url.path,
                title: "Title \(item.ext)",
                artist: "Artist",
                album: "Album",
                genre: "Baroque",
                fileExtension: item.ext,
                section: item.section
            )
            try await TagWriter.writeTags(for: track)

            let portable = try PortableTagReader.read(url)
            XCTAssertEqual(portable.title, "Title \(item.ext)")
            XCTAssertEqual(portable.genre, "Baroque")
            XCTAssertEqual(portable.section, item.section, "PortableTagReader must read IPPM_SECTION for .\(item.ext)")

            let extracted = try await MetadataExtractor.extract(from: url)
            XCTAssertEqual(extracted.section, item.section, "MetadataExtractor must read IPPM_SECTION for .\(item.ext)")

            // Updating title alone preserves previously tagged IPPM_SECTION.
            track.title = "Retitled \(item.ext)"
            track.section = nil
            try await TagWriter.writeTags(for: track)
            XCTAssertEqual(try PortableTagReader.read(url).section, item.section)
        }
    }

    func testPureSwiftFLACTagWriterRoundTripWithoutFFmpeg() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-flac-swift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacURL = dir.appendingPathComponent("love-me-do.flac")

        // Construct valid FLAC container: "fLaC" + last STREAMINFO (34 bytes) + dummy audio payload.
        var streamInfo = Data(count: 34)
        // Sample rate 44100 Hz (20 bits) + channels/bps/samples
        streamInfo[10] = 0x0A
        streamInfo[11] = 0xC4
        streamInfo[12] = 0x42
        let audioPayload = Data([0xFF, 0xF8, 0xCC, 0x1C, 0x00, 0xDE, 0xAD, 0xBE, 0xEF])

        var rawFLAC = Data("fLaC".utf8)
        rawFLAC.append(contentsOf: [0x80, 0x00, 0x00, 34]) // isLast=1, STREAMINFO (0), length 34
        rawFLAC.append(streamInfo)
        rawFLAC.append(audioPayload)
        try rawFLAC.write(to: flacURL)

        let frontCover = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])
        let extraCover = Data([0xFF, 0xD8, 0xFF, 0xE0, 5, 6, 7, 8])

        var track = LibraryTrack(
            path: flacURL.path,
            title: "Love Me Do",
            artist: "The Beatles",
            album: "Past Masters 1",
            albumArtist: "The Beatles (Edited)",
            genre: "Rock",
            composer: "Lennon/McCartney",
            comment: "Mono single",
            grouping: "Early Singles",
            year: 1962,
            trackNumber: 1,
            trackCount: 18,
            discNumber: 1,
            discCount: 2,
            fileExtension: "flac",
            compilation: true,
            bpm: 148,
            lyrics: "Love, love me do",
            customLyrics: true,
            section: .soundtrack
        )

        try await TagWriter.writeTags(
            for: track,
            customArtworkData: frontCover,
            additionalArtworkData: [extraCover],
            isrc: "GBAYE0900609"
        )

        let portable = try PortableTagReader.read(flacURL)
        XCTAssertEqual(portable.title, "Love Me Do")
        XCTAssertEqual(portable.artist, "The Beatles")
        XCTAssertEqual(portable.album, "Past Masters 1")
        XCTAssertEqual(portable.albumArtist, "The Beatles (Edited)")
        XCTAssertEqual(portable.composer, "Lennon/McCartney")
        XCTAssertEqual(portable.grouping, "Early Singles")
        XCTAssertEqual(portable.genre, "Rock")
        XCTAssertEqual(portable.year, 1962)
        XCTAssertEqual(portable.trackNumber, 1)
        XCTAssertEqual(portable.trackCount, 18)
        XCTAssertEqual(portable.discNumber, 1)
        XCTAssertEqual(portable.discCount, 2)
        XCTAssertEqual(portable.bpm, 148)
        XCTAssertTrue(portable.compilation)
        XCTAssertTrue(portable.hasLyrics)
        XCTAssertEqual(portable.section, .soundtrack)
        XCTAssertEqual(portable.artworkData, frontCover)
        XCTAssertEqual(PortableTagReader.readArtworks(flacURL), [frontCover, extraCover])

        // Edit Album Artist without touching artwork -> existing PICTURE blocks survive and audio stays verbatim.
        track.albumArtist = "The Beatles Complete"
        try await TagWriter.writeTags(for: track, customArtworkData: nil, additionalArtworkData: nil)
        XCTAssertEqual(try PortableTagReader.read(flacURL).albumArtist, "The Beatles Complete")
        XCTAssertEqual(PortableTagReader.readArtworks(flacURL), [frontCover, extraCover])

        // Verify audio bytes at end of metadata blocks match original audioPayload byte-for-byte.
        let rewritten = try Data(contentsOf: flacURL)
        XCTAssertTrue(rewritten.suffix(audioPayload.count) == audioPayload)
    }
}
