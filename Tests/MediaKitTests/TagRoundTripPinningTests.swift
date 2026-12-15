import Hashing
import LibraryKit
import XCTest
@testable import MediaKit

final class TagRoundTripPinningTests: XCTestCase {
    // MARK: - Binary Fixture Builders

    private func makeTempDir() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-tags-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func be32(_ v: Int) -> [UInt8] {
        let u = UInt32(truncatingIfNeeded: v)
        return [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }

    private func be16(_ v: Int) -> [UInt8] {
        let u = UInt16(truncatingIfNeeded: v)
        return [UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }

    private func le32(_ v: Int) -> [UInt8] {
        let u = UInt32(truncatingIfNeeded: v)
        return [UInt8(u & 0xFF), UInt8((u >> 8) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 24) & 0xFF)]
    }

    private func synchsafe(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    private func id3Frame(version: UInt8, id: String, payload: Data, unsync: Bool = false) -> Data {
        var f = Data(id.utf8)
        if version == 2 {
            let n = payload.count
            f.append(contentsOf: [UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        } else {
            f.append(contentsOf: version >= 4 ? synchsafe(payload.count) : be32(payload.count))
            f.append(contentsOf: [0x00, unsync ? 0x02 : 0x00])
        }
        f.append(payload)
        return f
    }

    private func id3Tag(version: UInt8, flags: UInt8 = 0, frames: Data) -> Data {
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [version, 0x00, flags])
        tag.append(contentsOf: synchsafe(frames.count))
        tag.append(frames)
        return tag
    }

    private func utf16LEWithBOM(_ text: String) -> Data {
        var d = Data([0xFF, 0xFE])
        for u in text.utf16 {
            d.append(UInt8(u & 0xFF))
            d.append(UInt8((u >> 8) & 0xFF))
        }
        return d
    }

    private func makeVorbisBlock(vendor: String, comments: [(String, String)]) -> Data {
        var out = Data()
        let v = Data(vendor.utf8)
        out.append(contentsOf: le32(v.count))
        out.append(v)
        out.append(contentsOf: le32(comments.count))
        for (k, val) in comments {
            let e = Data("\(k)=\(val)".utf8)
            out.append(contentsOf: le32(e.count))
            out.append(e)
        }
        return out
    }

    private func makeFLACPicture(mime: String, image: Data) -> Data {
        var out = Data()
        out.append(contentsOf: be32(3))
        out.append(contentsOf: be32(mime.utf8.count))
        out.append(Data(mime.utf8))
        out.append(contentsOf: be32(0)) // desc
        out.append(contentsOf: be32(10)) // w
        out.append(contentsOf: be32(10)) // h
        out.append(contentsOf: be32(24)) // depth
        out.append(contentsOf: be32(0)) // colors
        out.append(contentsOf: be32(image.count))
        out.append(image)
        return out
    }

    private func box(_ type: String, _ payload: Data) -> Data {
        var d = Data(be32(8 + payload.count))
        d.append(contentsOf: type.unicodeScalars.map { UInt8($0.value) })
        d.append(payload)
        return d
    }

    // MARK: - Pinning Tests: Writer Output (SHA-256) + Reader Values

    func testMP3TagWritePinsExactSHA256AndReadsBackValues() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("pinned.mp3")

        let existingJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
        let oldComment = Data([0x01]) + Data("eng".utf8) + utf16LEWithBOM("iTunNORM") + Data([0x00, 0x00]) + utf16LEWithBOM(" 00000123")
        let oldUSLT = Data([0x03]) + Data("eng".utf8) + Data([0x00]) + Data("Old real lyrics\nSecond line".utf8)
        let oldSection = Data([0x03]) + Data(MusicSection.tagKey.utf8) + Data([0x00]) + Data("classical".utf8)
        let oldRG = Data([0x03]) + Data("REPLAYGAIN_TRACK_GAIN".utf8) + Data([0x00]) + Data("-6.50 dB".utf8)
        let oldRVA2 = Data("track".utf8) + Data([0x00, 0x01, 0xFE, 0x00, 0x08, 0x80])
        let oldAPIC = Data([0x00]) + Data("image/jpeg".utf8) + Data([0x00, 0x03, 0x00]) + existingJPEG
        let v23Frames = id3Frame(version: 3, id: "TIT2", payload: Data([0x00]) + Data("Legacy".utf8))
            + id3Frame(version: 3, id: "COMM", payload: oldComment)
            + id3Frame(version: 3, id: "USLT", payload: oldUSLT)
            + id3Frame(version: 3, id: "TXXX", payload: oldSection)
            + id3Frame(version: 3, id: "TXXX", payload: oldRG)
            + id3Frame(version: 3, id: "RVA2", payload: oldRVA2)
            + id3Frame(version: 3, id: "APIC", payload: oldAPIC)

        var mp3 = id3Tag(version: 3, frames: v23Frames)
        let dummyAudio = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(repeating: 0xAA, count: 413)
        mp3.append(dummyAudio)
        try mp3.write(to: url)

        let longComment = String(repeating: "Symphony movement — café & naïve №9 ", count: 10)
        var track = LibraryTrack(
            path: url.path,
            title: "Sinfonie Nr. 9 — „Freude“ 🎵",
            artist: "Antonín Dvořák",
            album: "Sinfonien № 1–9",
            albumArtist: "Philharmonie Zürich",
            genre: "Classical",
            composer: "Ludwig van Beethoven",
            comment: longComment,
            grouping: String(repeating: "Cycle ", count: 40),
            year: 2024,
            trackNumber: 3,
            trackCount: 12,
            discNumber: 1,
            discCount: 2,
            fileExtension: "mp3",
            compilation: true,
            bpm: 132
        )
        track.sortTitle = "Sinfonie 09"
        track.sortAlbum = "Sinfonien"
        track.sortArtist = "Dvorak, Antonin"
        track.sortAlbumArtist = "Philharmonie Zurich"
        track.sortComposer = "Beethoven, Ludwig van"

        try await TagWriter.writeTags(for: track, customArtworkData: nil, additionalArtworkData: nil, isrc: "USXYZ2400001")
        let pass1 = try Data(contentsOf: url)
        let hash1 = SHA256.hex(pass1)
        XCTAssertTrue(pass1.suffix(dummyAudio.count) == dummyAudio)

        let md1 = try PortableTagReader.read(url)
        XCTAssertEqual(md1.title, track.title)
        XCTAssertEqual(md1.artist, track.artist)
        XCTAssertEqual(md1.album, track.album)
        XCTAssertEqual(md1.albumArtist, track.albumArtist)
        XCTAssertEqual(md1.composer, track.composer)
        XCTAssertEqual(md1.comment, longComment.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(md1.grouping, track.grouping?.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(md1.year, 2024)
        XCTAssertEqual(md1.trackNumber, 3)
        XCTAssertEqual(md1.trackCount, 12)
        XCTAssertEqual(md1.discNumber, 1)
        XCTAssertEqual(md1.discCount, 2)
        XCTAssertEqual(md1.bpm, 132)
        XCTAssertTrue(md1.compilation)
        XCTAssertTrue(md1.hasLyrics)
        XCTAssertEqual(md1.section, .classical)
        XCTAssertEqual(md1.artworkData, existingJPEG)
        XCTAssertNotNil(pass1.range(of: Data("RVA2".utf8)))
        XCTAssertNotNil(pass1.range(of: Data("REPLAYGAIN_TRACK_GAIN".utf8)))

        // Pass 2: replace artwork (PNG primary + JPEG secondary) and replace lyrics/section.
        let pngArt = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])
        let jpgArt = Data([0xFF, 0xD8, 0xFF, 0xE0, 9, 8, 7, 6])
        track.customLyrics = true
        track.lyrics = "O Freunde,\nnicht diese Töne!"
        track.section = .soundtrack
        try await TagWriter.writeTags(for: track, customArtworkData: pngArt, additionalArtworkData: [jpgArt], isrc: "USXYZ2400001")
        let pass2 = try Data(contentsOf: url)
        let hash2 = SHA256.hex(pass2)

        XCTAssertEqual(PortableTagReader.readArtworks(url), [pngArt, jpgArt])
        XCTAssertEqual(try PortableTagReader.read(url).section, .soundtrack)
        XCTAssertNotEqual(hash1, hash2)
        XCTAssertEqual(hash1, "7fb247c6a6ed836cc3cac997a3ce7337a202db08d969b0a3ee32c08a7425e467")
        XCTAssertEqual(hash2, "7d6247254234668f9ea317abcad25022092ffc39c8eb88a7dc8dd74ef1f41f51")
    }

    func testFLACTagWritePinsExactSHA256AndReadsBackValues() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("pinned.flac")

        // Leading ID3v2 tag + STREAMINFO + SEEKTABLE + existing VORBIS_COMMENT + PADDING + audio.
        let legacyID3 = id3Tag(version: 3, frames: id3Frame(version: 3, id: "TIT2", payload: Data([0x00]) + Data("LegacyID3".utf8)))
        var streamInfo = Data(count: 34)
        streamInfo[10] = 0x0A; streamInfo[11] = 0xC4; streamInfo[12] = 0x42
        streamInfo[16] = 0x01; streamInfo[17] = 0x58 // sample count

        let seekTable = Data(count: 18) // one seek point (unusual block preserved across writes)
        let oldVorbis = makeVorbisBlock(vendor: "custom-vendor 1.0", comments: [
            ("ENCODER", "Lavf61.1"),
            ("REPLAYGAIN_TRACK_GAIN", "-5.2 dB"),
            (MusicSection.tagKey, "classical"),
            ("TITLE", "Old Title"),
        ])
        let audio = Data([0xFF, 0xF8, 0xCC, 0x1C, 0x11, 0x22, 0x33, 0x44])

        func metaBlock(_ type: UInt8, last: Bool, _ payload: Data) -> Data {
            let len = payload.count
            var d = Data([(last ? 0x80 : 0x00) | (type & 0x7F), UInt8((len >> 16) & 0xFF), UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)])
            d.append(payload)
            return d
        }

        var raw = legacyID3
        raw.append(Data("fLaC".utf8))
        raw.append(metaBlock(0, last: false, streamInfo))
        raw.append(metaBlock(3, last: false, seekTable))
        raw.append(metaBlock(4, last: false, oldVorbis))
        raw.append(metaBlock(1, last: true, Data(count: 16)))
        raw.append(audio)
        try raw.write(to: url)

        let pngArt = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])
        let jpgArt = Data([0xFF, 0xD8, 0xFF, 0xE0, 5, 6, 7, 8])
        let longComment = String(repeating: "FLAC Note — Ångström & 日本語 ", count: 14)

        var track = LibraryTrack(
            path: url.path,
            title: "Café de Flore — 東京",
            artist: "Björk Guðmundsdóttir",
            album: "Homogenic — Deluxe Edition",
            albumArtist: "Björk",
            genre: "Electronic",
            composer: "Mark Bell",
            comment: longComment,
            grouping: "Studio",
            year: 1997,
            trackNumber: 2,
            trackCount: 10,
            discNumber: 1,
            discCount: 1,
            fileExtension: "flac",
            compilation: true,
            bpm: 110,
            lyrics: "State of emergency\nCómo me siento",
            customLyrics: true
        )
        track.sortTitle = "Cafe de Flore"

        try await TagWriter.writeTags(for: track, customArtworkData: pngArt, additionalArtworkData: [jpgArt], isrc: "FRZ992400002")
        let pass1 = try Data(contentsOf: url)
        let hash1 = SHA256.hex(pass1)

        XCTAssertTrue(pass1.starts(with: Data("fLaC".utf8)))
        XCTAssertTrue(pass1.suffix(audio.count) == audio)
        XCTAssertNotNil(pass1.range(of: Data("custom-vendor 1.0".utf8)))
        XCTAssertNotNil(pass1.range(of: Data("ENCODER=Lavf61.1".utf8)))
        XCTAssertNotNil(pass1.range(of: Data("REPLAYGAIN_TRACK_GAIN=-5.2 dB".utf8)))

        let md1 = try PortableTagReader.read(url)
        XCTAssertEqual(md1.title, track.title)
        XCTAssertEqual(md1.artist, track.artist)
        XCTAssertEqual(md1.comment, longComment.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(md1.section, .classical)
        XCTAssertTrue(md1.hasLyrics)
        XCTAssertEqual(PortableTagReader.readArtworks(url), [pngArt, jpgArt])

        // Pass 2: strip existing non-technical tags while keeping ReplayGain, existing pictures, and section=nil cleared.
        track.section = nil
        try await TagWriter.writeTags(for: track, customArtworkData: nil, additionalArtworkData: nil, stripExistingNonTechnical: true)
        let pass2 = try Data(contentsOf: url)
        let hash2 = SHA256.hex(pass2)

        XCTAssertNil(pass2.range(of: Data("ENCODER=Lavf61.1".utf8)))
        XCTAssertNotNil(pass2.range(of: Data("REPLAYGAIN_TRACK_GAIN=-5.2 dB".utf8)))
        XCTAssertEqual(PortableTagReader.readArtworks(url), [pngArt, jpgArt])

        XCTAssertEqual(hash1, "f4c448c7b3156e9d8308fb63e78db19beb67878a285b488f3c64e9c124df3506")
        XCTAssertEqual(hash2, "01c4b5cfcf8b638d4e4fa950e97abb32606a2a7d91251f2913b855a19b142752")
    }

    func testAIFFTagWritePinsExactSHA256AndReadsBackValues() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("pinned.aiff")

        // Build COMM (44100 Hz 80-bit extended: 0x40 0x0E 0xAC 0x44 00..00), SSND, legacy lowercase "id3 ", and unpadded odd-length ANNO.
        var comm = Data(be16(2))
        comm.append(contentsOf: be32(44100))
        comm.append(contentsOf: be16(16))
        comm.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0])

        let ssnd = Data(repeating: 0x00, count: 8) + Data([0x12, 0x34, 0x56, 0x78])
        let oldArt = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])
        let oldID3 = id3Tag(version: 4, frames:
            id3Frame(version: 4, id: "TXXX", payload: Data([0x03]) + Data(MusicSection.tagKey.utf8) + Data([0x00]) + Data("classical".utf8))
            + id3Frame(version: 4, id: "APIC", payload: Data([0x00]) + Data("image/jpeg".utf8) + Data([0x00, 0x03, 0x00]) + oldArt)
        )
        let oddAnno = Data("Odd!".utf8) + Data([0x21]) // 5 bytes

        func chunk(_ id: String, _ payload: Data, pad: Bool = true) -> Data {
            var d = Data(id.utf8)
            d.append(contentsOf: be32(payload.count))
            d.append(payload)
            if pad && payload.count % 2 == 1 { d.append(0) }
            return d
        }

        let body = Data("AIFF".utf8)
            + chunk("COMM", comm)
            + chunk("SSND", ssnd)
            + chunk("id3 ", oldID3)
            + chunk("ANNO", oddAnno, pad: false) // intentionally unpadded at EOF
        var form = Data("FORM".utf8)
        form.append(contentsOf: be32(body.count))
        form.append(body)
        try form.write(to: url)

        var track = LibraryTrack(
            path: url.path,
            title: "Nocturne Op. 9 № 2",
            artist: "Frédéric Chopin",
            album: "Complete Nocturnes",
            comment: String(repeating: "AIFF extended comment — éàù ", count: 9),
            year: 2023,
            trackNumber: 2,
            trackCount: 21,
            fileExtension: "aiff",
            bpm: 64
        )
        try await TagWriter.writeTags(for: track, isrc: "PLABC2300003")
        let written = try Data(contentsOf: url)
        let hash = SHA256.hex(written)

        let md = try PortableTagReader.read(url)
        XCTAssertEqual(md.title, track.title)
        XCTAssertEqual(md.artist, track.artist)
        XCTAssertEqual(md.sampleRate, 44100)
        XCTAssertEqual(md.durationMs, 1000)
        XCTAssertEqual(md.section, .classical)
        XCTAssertEqual(md.artworkData, oldArt)
        XCTAssertEqual(md.comment, track.comment?.trimmingCharacters(in: .whitespaces))
        XCTAssertNotNil(written.range(of: oddAnno + Data([0x00])))

        XCTAssertEqual(hash, "86024553174e92cd2906dff42212536dac38d710021220841758335f9a6bc4e8")
    }

    func testMP4FreeformUpsertPinsExactSHA256AndM4ARoundTripReadsBackValues() async throws {
        // Synthetic MP4 container with stco/mvhd/trak(hdlr:soun/stsd)/udta/meta/ilst + mdat so we can pin exact bytes.
        let mdatPayload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04])
        let mdatBox = box("mdat", mdatPayload)

        var mvhdPayload = Data(count: 100)
        mvhdPayload[12] = 0x00; mvhdPayload[13] = 0x00; mvhdPayload[14] = 0xAC; mvhdPayload[15] = 0x44 // timescale 44100
        mvhdPayload[16] = 0x00; mvhdPayload[17] = 0x01; mvhdPayload[18] = 0x58; mvhdPayload[19] = 0x88 // duration 88200 (2s)

        var hdlrPayload = Data(count: 24)
        hdlrPayload.replaceSubrange(8..<12, with: Data("soun".utf8))
        var stsdPayload = Data(count: 44)
        stsdPayload.replaceSubrange(12..<16, with: Data("alac".utf8))
        stsdPayload[40] = 0xAC; stsdPayload[41] = 0x44 // sampleRate 44100 << 16

        let existingNam = box("\u{A9}nam", box("data", Data([0, 0, 0, 1, 0, 0, 0, 0]) + Data("Klavierstück — № 1".utf8)))
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 7, 8])
        let covrBox = box("covr", box("data", Data([0, 0, 0, 14, 0, 0, 0, 0]) + pngBytes))
        let ilstBox = box("ilst", existingNam + covrBox)
        let metaBox = box("meta", Data([0, 0, 0, 0]) + ilstBox)
        let udtaBox = box("udta", metaBox)

        // Initial stco points to offset after ftyp + moov (computed cleanly so threshold triggers).
        let placeholderStco = box("stco", Data([0, 0, 0, 0]) + Data(be32(1)) + Data(be32(10_000)))
        let trakBox = box("trak", box("mdia", box("hdlr", hdlrPayload) + box("minf", box("stbl", box("stsd", stsdPayload) + placeholderStco))))
        let moovBox = box("moov", box("mvhd", mvhdPayload) + trakBox + udtaBox)
        let ftypBox = box("ftyp", Data("M4A ".utf8) + Data([0, 0, 0, 0]) + Data("M4A isom".utf8))
        let initialMP4 = ftypBox + moovBox + mdatBox

        let inserted = try XCTUnwrap(MP4FreeformTag.upsert(in: initialMP4, mean: "com.apple.iTunes", name: MusicSection.tagKey, value: MusicSection.soundtrack.tagValue))
        let updated = try XCTUnwrap(MP4FreeformTag.upsert(in: inserted, mean: "com.apple.iTunes", name: MusicSection.tagKey, value: MusicSection.classical.tagValue))
        let deleted = try XCTUnwrap(MP4FreeformTag.upsert(in: updated, mean: "com.apple.iTunes", name: MusicSection.tagKey, value: nil))

        let hashInsert = SHA256.hex(inserted)
        let hashUpdate = SHA256.hex(updated)
        let hashDelete = SHA256.hex(deleted)
        XCTAssertEqual(hashInsert, "32ac9f6d5c49c9077e7e946967543581744fd0396d984362eeec0b3a991e0c50")
        XCTAssertEqual(hashUpdate, "4d87688aa0f236e75d841c3866d76507b94a78ec6efa8babffc436f503823986")
        XCTAssertEqual(hashDelete, "eddf49d30fb2dd3bfec82d41ec1744ec1f824b0030fbb9f58ba9566a94ce8882")

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mp4URL = dir.appendingPathComponent("synthetic.m4a")
        try updated.write(to: mp4URL)
        let md = try PortableTagReader.read(mp4URL)
        XCTAssertEqual(md.title, "Klavierstück — № 1")
        XCTAssertEqual(md.sampleRate, 44100)
        XCTAssertEqual(md.durationMs, 2000)
        XCTAssertTrue(md.isLossless)
        XCTAssertEqual(md.section, .classical)
        XCTAssertEqual(md.artworkData, pngBytes)

        // If bundled ffmpeg exists, also round-trip a real M4A with non-ASCII, long value, artwork & section.
        TestFFmpeg.prepare()
        if let ffmpeg = FFmpeg.binaryPath() {
            let src = dir.appendingPathComponent("src.mp3")
            let m4a = dir.appendingPathComponent("real.m4a")
            try AudioFixtures.threeSecondMP3.write(to: src)
            try await FFmpeg.run(ffmpeg, ["-v", "error", "-i", src.path, "-c:a", "aac", m4a.path])

            let longComment = String(repeating: "M4A comment — crème brûlée ", count: 12)
            let art = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
            let track = LibraryTrack(
                path: m4a.path,
                title: "Été indiens — 2024",
                artist: "Sigur Rós",
                album: "Ágætis byrjun",
                albumArtist: "Sigur Rós",
                genre: "Post-Rock",
                comment: longComment,
                year: 1999,
                trackNumber: 1,
                trackCount: 10,
                fileExtension: "m4a",
                lyrics: "Lyrics line 1\nLyrics line 2",
                customLyrics: true,
                section: .soundtrack
            )
            try await TagWriter.writeTags(for: track, customArtworkData: art)
            let readBack = try PortableTagReader.read(m4a)
            XCTAssertEqual(readBack.title, track.title)
            XCTAssertEqual(readBack.artist, track.artist)
            XCTAssertEqual(readBack.comment, longComment.trimmingCharacters(in: .whitespaces))
            XCTAssertEqual(readBack.section, .soundtrack)
            XCTAssertTrue(readBack.hasLyrics)
            XCTAssertEqual(readBack.artworkData, art)
            // FFmpeg writes its own version into the container. The byte pin uses the bundled 8.1 muxer.
            let version = await FFmpeg.probe(ffmpeg, ["-i", m4a.path])
            if version.hasPrefix("ffmpeg version 8.1 ") {
                XCTAssertEqual(SHA256.hex(try Data(contentsOf: m4a)), "af6ec94e2d8489d188ab9bd9ea5302525a5ef51f5e864b596cef5c5a0f4dac0f")
            }
        }
    }

    func testPortableTagReaderCoversID3VariantsOggOpusWAVAndVBR() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. ID3v2.2 with 3-char frame IDs and PIC.
        do {
            let url = dir.appendingPathComponent("v22.mp3")
            let pic = Data([0x00]) + Data("PNG".utf8) + Data([0x03, 0x00]) + Data([0x89, 0x50, 0x4E, 0x47, 1, 2])
            let frames = id3Frame(version: 2, id: "TT2", payload: Data([0x00]) + Data("V22 Title".utf8))
                + id3Frame(version: 2, id: "TP1", payload: Data([0x00]) + Data("V22 Artist".utf8))
                + id3Frame(version: 2, id: "TCO", payload: Data([0x00]) + Data("(17)".utf8))
                + id3Frame(version: 2, id: "TYE", payload: Data([0x00]) + Data("1999".utf8))
                + id3Frame(version: 2, id: "TRK", payload: Data([0x00]) + Data("4/9".utf8))
                + id3Frame(version: 2, id: "PIC", payload: pic)
            try (id3Tag(version: 2, frames: frames) + Data([0xFF, 0xFB, 0x90, 0x00]) + Data(repeating: 0, count: 413)).write(to: url)
            let md = try PortableTagReader.read(url)
            XCTAssertEqual(md.title, "V22 Title")
            XCTAssertEqual(md.artist, "V22 Artist")
            XCTAssertEqual(md.genre, "Rock")
            XCTAssertEqual(md.year, 1999)
            XCTAssertEqual(md.trackNumber, 4)
            XCTAssertEqual(md.trackCount, 9)
            XCTAssertEqual(md.artworkData, Data([0x89, 0x50, 0x4E, 0x47, 1, 2]))
        }

        // 2. ID3v2.3 tag-level unsynchronization + UTF-16LE + TORY original year + ID3v1 album fallback.
        do {
            let url = dir.appendingPathComponent("v23unsync.mp3")
            let frames = id3Frame(version: 3, id: "TIT2", payload: Data([0x01]) + utf16LEWithBOM("Unsync №2"))
                + id3Frame(version: 3, id: "TORY", payload: Data([0x00]) + Data("1985".utf8))
            var unsyncedBody = Data()
            for byte in frames {
                unsyncedBody.append(byte)
                if byte == 0xFF { unsyncedBody.append(0x00) }
            }
            var rawTag = Data("ID3".utf8) + Data([3, 0, 0x80]) + Data(synchsafe(unsyncedBody.count)) + unsyncedBody
            // ID3v1 tail for album & genre when v2 lacks them
            var v1 = Data("TAG".utf8)
            v1.append(Data(repeating: 0, count: 30)) // title
            v1.append(Data(repeating: 0, count: 30)) // artist
            v1.append(Data("V1 Album".utf8) + Data(repeating: 0, count: 22))
            v1.append(Data("2001".utf8))
            v1.append(Data(repeating: 0, count: 28))
            v1.append(contentsOf: [0x00, 0x07, 13]) // track 7, genre 13 (Pop)
            rawTag.append(Data(repeating: 0, count: 64))
            rawTag.append(v1)
            try rawTag.write(to: url)

            let md = try PortableTagReader.read(url)
            XCTAssertEqual(md.title, "Unsync №2")
            XCTAssertEqual(md.album, "V1 Album")
            XCTAssertEqual(md.year, 1985)
            XCTAssertEqual(md.trackNumber, 7)
            XCTAssertEqual(md.genre, "Pop")
        }

        // 3. Ogg Opus with OpusHead/OpusTags + METADATA_BLOCK_PICTURE + last-page granule duration.
        do {
            let url = dir.appendingPathComponent("test.opus")
            let art = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4])
            let picB64 = makeFLACPicture(mime: "image/png", image: art).base64EncodedString()
            var ident = Data("OpusHead".utf8)
            ident.append(contentsOf: [1, 2, 0x38, 0x01]) // ver=1, ch=2, preSkip=312 (0x0138 LE)
            ident.append(contentsOf: le32(48000))
            ident.append(Data(repeating: 0, count: 3))
            let tags = Data("OpusTags".utf8) + makeVorbisBlock(vendor: "libopus", comments: [
                ("TITLE", "Opus Track"),
                ("ALBUM_ARTIST", "Opus Ensemble"),
                ("METADATA_BLOCK_PICTURE", picB64),
            ])
            func oggPage(granule: UInt64, packet: Data) -> Data {
                var page = Data("OggS".utf8)
                page.append(contentsOf: [0, 0]) // version, headerType
                for i in 0..<8 { page.append(UInt8((granule >> (i * 8)) & 0xFF)) }
                page.append(contentsOf: le32(1)) // serial
                page.append(contentsOf: le32(0)) // seq
                page.append(contentsOf: le32(0)) // crc
                var rem = packet.count
                var segs: [UInt8] = []
                while rem >= 255 { segs.append(255); rem -= 255 }
                segs.append(UInt8(rem))
                page.append(UInt8(segs.count))
                page.append(contentsOf: segs)
                page.append(packet)
                return page
            }
            let ogg = oggPage(granule: 0, packet: ident)
                + oggPage(granule: 0, packet: tags)
                + oggPage(granule: 48312, packet: Data([0xAA, 0xBB]))
            try ogg.write(to: url)

            let md = try PortableTagReader.read(url)
            XCTAssertEqual(md.title, "Opus Track")
            XCTAssertEqual(md.albumArtist, "Opus Ensemble")
            XCTAssertEqual(md.sampleRate, 48000)
            XCTAssertEqual(md.durationMs, 1000)
            XCTAssertEqual(md.artworkData, art)
        }

        // 4. WAV with fmt + data + LIST/INFO + id3 chunk.
        do {
            let url = dir.appendingPathComponent("test.wav")
            var fmt = Data()
            fmt.append(contentsOf: [0x01, 0x00, 0x02, 0x00]) // PCM stereo
            fmt.append(contentsOf: le32(44100))
            fmt.append(contentsOf: le32(176400)) // byteRate
            fmt.append(contentsOf: [0x04, 0x00, 0x10, 0x00])
            func leChunk(_ id: String, _ payload: Data) -> Data {
                var d = Data(id.utf8)
                d.append(contentsOf: le32(payload.count))
                d.append(payload)
                if payload.count % 2 == 1 { d.append(0) }
                return d
            }
            let info = Data("INFO".utf8)
                + leChunk("INAM", Data("WAV Name\0".utf8))
                + leChunk("ITRK", Data("5/11\0".utf8))
            let id3 = id3Tag(version: 4, frames: id3Frame(version: 4, id: "TPE1", payload: Data([0x03]) + Data("WAV Artist".utf8)))
            let dataChunk = leChunk("data", Data(repeating: 0, count: 176400))
            let body = Data("WAVE".utf8) + leChunk("fmt ", fmt) + dataChunk + leChunk("LIST", info) + leChunk("id3 ", id3)
            let riff = Data("RIFF".utf8) + Data(le32(body.count)) + body
            try riff.write(to: url)

            let md = try PortableTagReader.read(url)
            XCTAssertEqual(md.title, "WAV Name")
            XCTAssertEqual(md.artist, "WAV Artist")
            XCTAssertEqual(md.trackNumber, 5)
            XCTAssertEqual(md.sampleRate, 44100)
            XCTAssertEqual(md.durationMs, 1000)
            XCTAssertTrue(md.isLossless)
        }
    }
}

