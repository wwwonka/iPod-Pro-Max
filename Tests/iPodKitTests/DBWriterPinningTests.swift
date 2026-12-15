import Foundation
import XCTest
@testable import iPodKit
import LibraryKit
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Pins exact output bytes (SHA-1 and SHA-256) of `ITunesDBWriter`, `ArtworkDBWriter`,
/// `IThumbWriter`, and `ExistingArtwork` across playlists, folder flags, podcasts, artwork,
/// and non-ASCII text before refactoring `iPodKit`.
final class DBWriterPinningTests: XCTestCase {
    private static func sha1Hex(_ data: Data) -> String {
        SHA1.hash([UInt8](data)).map { String(format: "%02x", $0) }.joined()
    }

    #if canImport(CryptoKit)
    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    #endif

    private static func richDatabase() -> ITunesDatabase {
        let baseDate = Date(timeIntervalSince1970: 1_710_000_000)
        var db = ITunesDatabase()
        db.databaseID = 0x2233_4455_6677_8899
        db.libraryPersistentID = 0xAABB_CCDD_EEFF_0011
        db.id0x24 = 0x0123_4567_89AB_CDEF
        db.tzOffset = 3600

        var t1 = IPodTrack(dbid: 0x2001)
        let mp3Info = IPodFileType.info(forExtension: "mp3")
        t1.title = "Café d’Automne — №1"
        t1.artist = "Les Rita Mitsouko"
        t1.album = "Marcia Baïla"
        t1.albumArtist = "Les Rita Mitsouko"
        t1.genre = "Électro"
        t1.composer = "Chopin, Frédéric"
        t1.comment = "Remaster 2024 ★"
        t1.grouping = "Work & Study"
        t1.section = .pop
        t1.ipodPath = ":iPod_Control:Music:F00:ABCD.mp3"
        t1.filetypeDescription = mp3Info.description
        t1.filetypeMarker = mp3Info.marker
        t1.type2 = mp3Info.type2
        t1.unk144 = mp3Info.unk144
        t1.unk126 = mp3Info.unk126
        t1.sortArtist = "Rita Mitsouko, Les"
        t1.trackNumber = 1
        t1.trackCount = 10
        t1.discNumber = 1
        t1.discCount = 2
        t1.year = 1984
        t1.durationMs = 245_000
        t1.fileSize = 6_200_001
        t1.bitrate = 320
        t1.sampleRate = 44100
        t1.rating = 100
        t1.timeAdded = baseDate
        t1.timeModified = baseDate
        t1.hasArtwork = 0x01
        t1.artworkCount = 1
        t1.artworkSize = 4096
        t1.mhiiLink = 100

        var t2 = IPodTrack(dbid: 0x2002)
        let m4aInfo = IPodFileType.info(forExtension: "m4a")
        t2.title = "夜に駆ける — Été"
        t2.artist = "YOASOBI"
        t2.album = "THE BOOK"
        t2.albumArtist = "YOASOBI"
        t2.genre = "J-Pop"
        t2.composer = "Ayase"
        t2.section = .classical
        t2.compilation = 1
        t2.ipodPath = ":iPod_Control:Music:F01:EFGH.m4a"
        t2.filetypeDescription = m4aInfo.description
        t2.filetypeMarker = m4aInfo.marker
        t2.type2 = m4aInfo.type2
        t2.unk144 = m4aInfo.unk144
        t2.unk126 = m4aInfo.unk126
        t2.trackNumber = 2
        t2.trackCount = 9
        t2.year = 2021
        t2.durationMs = 261_000
        t2.fileSize = 8_100_002
        t2.bitrate = 256
        t2.sampleRate = 44100
        t2.timeAdded = baseDate
        t2.timeModified = baseDate
        t2.hasArtwork = 0x01
        t2.artworkCount = 1
        t2.artworkSize = 4096
        t2.mhiiLink = 101

        var t3 = IPodTrack(dbid: 0x2003)
        let m4bInfo = IPodFileType.info(forExtension: "m4b")
        t3.title = "Les Misérables — Tome I"
        t3.artist = "Victor Hugo"
        t3.album = "Les Misérables"
        t3.albumArtist = "Victor Hugo"
        t3.genre = "Audiobook"
        t3.ipodPath = ":iPod_Control:Music:F02:IJKL.m4b"
        t3.filetypeDescription = m4bInfo.description
        t3.filetypeMarker = m4bInfo.marker
        t3.type2 = m4bInfo.type2
        t3.unk144 = m4bInfo.unk144
        t3.unk126 = m4bInfo.unk126
        t3.mediaType = IPodMediaType.audiobook
        t3.rememberPlaybackPosition = 1
        t3.skipWhenShuffling = 1
        t3.flag4 = 0x01
        t3.bookmarkTimeMs = 123_456
        t3.durationMs = 3_600_000
        t3.fileSize = 42_000_003
        t3.bitrate = 96
        t3.sampleRate = 22050
        t3.timeAdded = baseDate
        t3.timeModified = baseDate

        var p1 = IPodTrack(dbid: 0x2004)
        p1.title = "Épisode 1 — L’éthique"
        p1.artist = "France Culture"
        p1.album = "Café Philo"
        p1.genre = "Podcast"
        p1.subtitle = "Saison 2"
        p1.description = "Discussion avec accents: àéèù & emojis 🎙️"
        p1.podcastURL = "https://example.com/feed/ep1.mp3"
        p1.podcastRSS = "https://example.com/feed.xml"
        p1.ipodPath = ":iPod_Control:Music:F03:MNOP.mp3"
        p1.filetypeDescription = mp3Info.description
        p1.filetypeMarker = mp3Info.marker
        p1.type2 = mp3Info.type2
        p1.unk144 = mp3Info.unk144
        p1.unk126 = mp3Info.unk126
        p1.mediaType = IPodMediaType.podcast
        p1.seasonNumber = 2
        p1.episodeNumber = 7
        p1.markUnplayed = 0x02
        p1.rememberPlaybackPosition = 1
        p1.skipWhenShuffling = 1
        p1.flag4 = 0x01
        p1.durationMs = 1_800_000
        p1.fileSize = 20_000_004
        p1.bitrate = 128
        p1.sampleRate = 44100
        p1.timeAdded = baseDate
        p1.timeModified = baseDate
        p1.timeReleased = baseDate

        var p2 = IPodTrack(dbid: 0x2005)
        p2.title = "Savoir & Pouvoir"
        p2.artist = "RFI"
        p2.album = "Les Nuits de France"
        p2.genre = "Podcast"
        p2.podcastURL = "https://example.com/feed/ep2.m4a"
        p2.podcastRSS = "https://example.com/feed2.xml"
        p2.ipodPath = ":iPod_Control:Music:F04:QRST.m4a"
        p2.filetypeDescription = m4aInfo.description
        p2.filetypeMarker = m4aInfo.marker
        p2.type2 = m4aInfo.type2
        p2.unk144 = m4aInfo.unk144
        p2.unk126 = m4aInfo.unk126
        p2.mediaType = IPodMediaType.podcast
        p2.durationMs = 900_000
        p2.fileSize = 11_000_005
        p2.bitrate = 128
        p2.sampleRate = 44100
        p2.timeAdded = baseDate
        p2.timeModified = baseDate
        p2.timeReleased = baseDate.addingTimeInterval(3600)
        p2.hasArtwork = 0x01
        p2.artworkCount = 1
        p2.artworkSize = 2048
        p2.mhiiLink = 102

        db.tracks = [t1, t2, t3, p1, p2]

        var mpl = IPodPlaylist(id: 0xAAAA_0001, name: "Julien’s iPod — 🎧")
        mpl.isMaster = true
        mpl.timestamp = baseDate
        mpl.memberDBIDs = [t1.dbid, t2.dbid, t3.dbid]

        var regular = IPodPlaylist(id: 0xAAAA_0002, name: "Favoris d’Été")
        regular.timestamp = baseDate
        regular.memberDBIDs = [t2.dbid, t1.dbid]

        var folder = IPodPlaylist(id: 0xAAAA_0003, name: "Dossier Classique 📁")
        folder.timestamp = baseDate
        folder.flag1 = 0
        folder.flag2 = 0
        folder.flag3 = 1
        folder.memberDBIDs = [t2.dbid, t3.dbid]

        var smartPrefs = ByteWriter()
        smartPrefs.header("mhod"); smartPrefs.u32(24); smartPrefs.u32(24); smartPrefs.u32(MHODType.smartPlaylistPrefs); smartPrefs.u32(0); smartPrefs.u32(0)
        var smart = IPodPlaylist(id: 0xAAAA_0004, name: "Mieux Notés ★")
        smart.timestamp = baseDate
        smart.isSmart = true
        smart.smartMetadata = [smartPrefs.data]
        smart.memberDBIDs = [t1.dbid]

        var podcasts = IPodPlaylist(id: 0xAAAA_0005, name: "Podcasts")
        podcasts.timestamp = baseDate
        podcasts.isPodcasts = true
        podcasts.sortOrder = 1
        podcasts.memberDBIDs = [p1.dbid, p2.dbid]

        db.playlists = [mpl, regular, folder, smart, podcasts]
        return db
    }

    func testRichITunesDBBytesArePinned() throws {
        let unsigned = try ITunesDBWriter(database: Self.richDatabase(), checksum: .none, artistAlbumsByYear: true).write().data
        let guid = try XCTUnwrap(Hash58.firewireBytes(from: "000A27001A5D2ABC"))
        let signed = try ITunesDBWriter(database: Self.richDatabase(), checksum: .hash58, firewireID: guid, artistAlbumsByYear: false).write().data

        // Round-trip sanity on playlists, folders, podcasts, artwork and non-ASCII names.
        let parsed = try ITunesDBReader(data: unsigned).parse()
        XCTAssertEqual(parsed.tracks.count, 5)
        XCTAssertEqual(parsed.playlists.count, 5)
        XCTAssertEqual(parsed.tracks.first?.title, "Café d’Automne — №1")
        XCTAssertEqual(parsed.tracks.first?.section, .pop)
        XCTAssertEqual(parsed.tracks.last?.isPodcast, true)
        XCTAssertEqual(parsed.playlists[2].flag3, 1)
        XCTAssertTrue(parsed.playlists[3].isSmart)
        XCTAssertTrue(parsed.playlists[4].isPodcasts)

        XCTAssertEqual(unsigned.count, 22231)
        XCTAssertEqual(Self.sha1Hex(unsigned), "f6d277671907596d53dca759ffb5b4de56aa639e")
        XCTAssertEqual(Self.sha1Hex(signed), "3314946f4ed108bbf735103e204d994c22dbcc7a")
        #if canImport(CryptoKit)
        XCTAssertEqual(Self.sha256Hex(unsigned), "71260b77301b4fecbfefa4634aebf65d7518ab5ae3bfc388b15d3c0934967c81")
        XCTAssertEqual(Self.sha256Hex(signed), "944f43be6adc6c411fc865b77db06953b71fd3ca3a11e3b8dbc550ee6bdd2c86")
        #endif
    }

    func testArtworkDBAndIThumbBytesArePinned() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("art-pin-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let formats = [
            ArtworkFormat(id: 1061, width: 56, height: 56),
            ArtworkFormat(id: 1060, width: 320, height: 320),
        ]
        let writer = IThumbWriter(artworkDir: dir, formats: formats)
        let img1 = ReferenceTests.referenceImage(width: 300, height: 200)
        let img2 = ReferenceTests.referenceImage(width: 180, height: 320)

        let thumbs1 = try writer.thumbnails(forKey: "cover-alpha", image: img1)
        let thumbs2 = try writer.thumbnails(forKey: "cover-beta", image: img2)
        let thumbs1Dup = try writer.thumbnails(forKey: "cover-alpha", image: img1)
        XCTAssertEqual(thumbs1, thumbs1Dup)
        XCTAssertEqual(writer.uniqueImageCount, 2)
        writer.finish()

        let entries = [
            ArtworkEntry(imageID: 100, trackDBID: 0x2001, originalImageSize: 4096, thumbnails: thumbs1),
            ArtworkEntry(imageID: 101, trackDBID: 0x2002, originalImageSize: 4096, thumbnails: thumbs2),
            ArtworkEntry(imageID: 102, trackDBID: 0x2005, originalImageSize: 2048, thumbnails: thumbs1Dup),
        ]
        let artData = ArtworkDBWriter.write(entries: entries, formats: formats, tzOffset: 3600)

        let mergedFresh = ArtworkDBWriter.write(
            entries: [ArtworkEntry(imageID: 200, trackDBID: 0x3001, originalImageSize: 1024, thumbnails: thumbs2)],
            formats: formats,
            tzOffset: 3600
        )
        let merged = try ExistingArtwork.merge(artData, into: mergedFresh)

        let parsed = try ArtworkDBReader.parse(merged)
        XCTAssertEqual(parsed.count, 4)

        let ithmb1061 = try Data(contentsOf: dir.appendingPathComponent("F1061_1.ithmb"))
        let ithmb1060 = try Data(contentsOf: dir.appendingPathComponent("F1060_1.ithmb"))

        XCTAssertEqual(artData.count, 2384)
        XCTAssertEqual(Self.sha1Hex(artData), "93f99e91b28c59c837c47cc67f5a6e67ab383080")
        XCTAssertEqual(Self.sha1Hex(merged), "59f2dcc3056efef1aed470d477604a923f2c8e94")
        XCTAssertEqual(Self.sha1Hex(ithmb1061), "922e37c40d1e51d2cbfddc304e241b44fe7aae78")
        XCTAssertEqual(Self.sha1Hex(ithmb1060), "4d8024f1beea8145e2166dfc6714c0ee5febc2ee")
        #if canImport(CryptoKit)
        XCTAssertEqual(Self.sha256Hex(artData), "e354a210b2fd4c436a7dadb7e49053d157b7fc4d4c46fd427dfd0ec6892e4459")
        XCTAssertEqual(Self.sha256Hex(merged), "1bee658c9ade4805339c7788534c87e9831aa136b584d83d2f46fb4df0656954")
        XCTAssertEqual(Self.sha256Hex(ithmb1061), "5b2cdb6e9ddbe664dc292724d787596652d2cde0a325706408d79d1926489279")
        XCTAssertEqual(Self.sha256Hex(ithmb1060), "2df3b45624b00ebc0672d037683e5db30584be6abacddf2dd0f7f215e08bcf9c")
        #endif
    }
}
