import Foundation
import Testing
@testable import iPodKit
import LibraryKit

@Suite struct DeviceTrackFieldsTests {
    private func track(artist: String? = nil, album: String? = "Symphonie n° 9", albumArtist: String? = nil,
                       genre: String? = "Classical", composer: String? = "Beethoven", compilation: Bool = false) -> LibraryTrack {
        var t = LibraryTrack(path: "/x.m4a", title: "Allegro", artist: artist, album: album, albumArtist: albumArtist,
                             genre: genre, composer: composer, fileExtension: "m4a")
        t.compilation = compilation
        return t
    }

    @Test func classicalKeepsPerformerAsArtistAndWritesComposerOnlyForClassical() {
        var c = track(artist: "Karajan", albumArtist: "Berliner Philharmoniker", genre: "Baroque", composer: "Beethoven")
        c.section = .classical
        let f = DeviceTrackFields.make(for: c, groupByAlbumArtist: true)
        #expect(f.artist == "Berliner Philharmoniker")
        #expect(f.albumArtist == "Berliner Philharmoniker")
        #expect(f.album == "Symphonie n° 9")
        #expect(f.genre == "Baroque")
        #expect(f.composer == "Beethoven")
        #expect(f.compilation == false)
    }

    @Test func classicalFallsBackToTrackArtistWithoutPerformerSuffix() {
        let f = DeviceTrackFields.make(for: track(artist: "Karajan"), groupByAlbumArtist: true)
        #expect(f.artist == "Karajan")
        #expect(f.album == "Symphonie n° 9")
        #expect(f.composer == "Beethoven")
    }

    @Test func classicalWithoutComposerIsUnchanged() {
        let f = DeviceTrackFields.make(for: track(artist: "Karajan", composer: "  "), groupByAlbumArtist: true)
        #expect(f.artist == "Karajan")
        #expect(f.album == "Symphonie n° 9")
        #expect(f.composer == nil)
    }

    @Test func nonClassicalOmitsComposerOnDevice() {
        let t = track(artist: "Radiohead", album: "Amnesiac", genre: "Rock", composer: "Thom Yorke")
        let f = DeviceTrackFields.make(for: t, groupByAlbumArtist: true)
        #expect(f == DeviceTrackFields(artist: "Radiohead", album: "Amnesiac", albumArtist: nil, genre: "Rock", composer: nil))
    }

    @Test func compilationKeepsVariousArtistsAndSoundtrackSectionSetsCompilation() {
        let t = track(artist: "Hans Zimmer", album: "Movie Hits", genre: "Soundtrack", composer: "Hans Zimmer", compilation: true)
        let f = DeviceTrackFields.make(for: t, groupByAlbumArtist: true)
        #expect(f.artist == "Various Artists")
        #expect(f.albumArtist == "Various Artists")
        #expect(f.composer == nil)
        #expect(f.compilation == true)

        var ost = track(artist: "Hans Zimmer", album: "Interstellar", albumArtist: "Hans Zimmer", genre: "Film Score", composer: "Hans Zimmer", compilation: false)
        ost.section = .soundtrack
        let fOst = DeviceTrackFields.make(for: ost, groupByAlbumArtist: true)
        #expect(fOst.artist == "Hans Zimmer")
        #expect(fOst.genre == "Film Score")
        #expect(fOst.composer == nil)
        #expect(fOst.compilation == true)
    }

    @Test func idempotentFromLibraryValues() {
        let t = track(artist: "Karajan")
        #expect(DeviceTrackFields.make(for: t, groupByAlbumArtist: true) == DeviceTrackFields.make(for: t, groupByAlbumArtist: true))
    }
}

extension DeviceTrackFieldsTests {
    @Test func classicalCompilationLosesFlag() {
        let f = DeviceTrackFields.make(for: track(artist: "Karajan", compilation: true), groupByAlbumArtist: true)
        #expect(f.compilation == false)
        #expect(f.artist == "Karajan")
        let pop = DeviceTrackFields.make(for: track(artist: "A", genre: "Pop", compilation: true), groupByAlbumArtist: true)
        #expect(pop.compilation == true)
    }

    @Test func doubleSyncDoesNotAlterAlbumOrArtist() {
        let t = track(artist: "Karajan")
        let first = DeviceTrackFields.make(for: t, groupByAlbumArtist: true)
        let second = DeviceTrackFields.make(for: t, groupByAlbumArtist: true)
        #expect(second.album == "Symphonie n° 9")
        #expect(first == second)
    }

    @Test func legacyChronoSortAlbumIsRecognized() {
        #expect(DeviceTrackFields.isLegacyChronoSortAlbum("7998 Amnesiac", album: "Amnesiac"))
        #expect(!DeviceTrackFields.isLegacyChronoSortAlbum("Amnesiac", album: "Amnesiac"))
        #expect(!DeviceTrackFields.isLegacyChronoSortAlbum("1999 Amnesiac", album: "Kid A"))
    }

    /// Track positions listed by each library index (mhod 52) of the written database.
    private func indexOrders(_ db: ITunesDatabase) throws -> [UInt32: [UInt32]] {
        let data = [UInt8](try ITunesDBWriter(database: db).write().data)
        func u32(_ o: Int) -> UInt32 { UInt32(data[o]) | UInt32(data[o+1]) << 8 | UInt32(data[o+2]) << 16 | UInt32(data[o+3]) << 24 }
        var result: [UInt32: [UInt32]] = [:]
        var o = 0
        while o + 72 < data.count {
            if data[o..<o+4].elementsEqual("mhod".utf8), u32(o + 12) == 52 {
                let sort = u32(o + 24), count = Int(u32(o + 28))
                if result[sort] == nil { result[sort] = (0..<count).map { u32(o + 72 + 4 * $0) } }
            }
            o += 1
        }
        return result
    }

    @Test func artistIndexSortsAlbumsNewestFirst() throws {
        var db = ITunesDatabase.empty(named: "Test")
        func t(_ dbid: UInt64, _ artist: String, _ album: String, _ year: UInt32, composer: String) -> IPodTrack {
            var x = IPodTrack(dbid: dbid); x.title = album + " song"; x.artist = artist; x.album = album
            x.year = year; x.composer = composer; x.trackNumber = 1; return x
        }
        db.tracks = [
            t(1, "Radiohead", "Amnesiac", 2001, composer: "B"),
            t(2, "Radiohead", "Kid A", 2000, composer: "C"),
            t(3, "Radiohead", "Unknown Year", 0, composer: "A"),
            t(4, "Radiohead", "OK Computer", 1997, composer: "D"),
            t(5, "Radiohead", "Bends", 2010, composer: "E"),
        ]
        db.tracks[4].year = 1995 // "Bends" has two tracks: the album year is its most common one.
        db.tracks.append(t(6, "Radiohead", "Bends", 1995, composer: "E"))
        db.tracks.append(t(7, "Radiohead", "Bends", 2010, composer: "E"))
        db.playlists[0].memberDBIDs = db.tracks.map(\.dbid)
        let orders = try indexOrders(db)
        // 0x05: Amnesiac 2001, Kid A 2000, OK Computer 1997, Bends 1995 (×3), then the undated album.
        #expect(orders[0x05] == [0, 1, 3, 4, 5, 6, 2])
        // 0x04: alphabetical by album.
        #expect(orders[0x04] == [0, 4, 5, 6, 1, 3, 2])
        // 0x12: alphabetical by composer.
        #expect(orders[0x12] == [2, 0, 1, 3, 4, 5, 6])
    }
}
