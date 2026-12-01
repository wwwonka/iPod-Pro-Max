import Foundation
import Testing
@testable import iPodKit

@Suite struct DeviceTagRulesTests {
    private func classical(compilation: Bool = false) -> LibraryTrack {
        var t = LibraryTrack(path: "/x.m4a", title: "Allegro", artist: "Karajan", album: "Symphonie n° 9", albumArtist: nil,
                             genre: "Classical", composer: "Beethoven", fileExtension: "m4a")
        t.compilation = compilation
        return t
    }

    @Test func appleFirmwareKeepsLibraryTags() {
        let f = DeviceTrackFields.make(for: classical(), groupByAlbumArtist: true, rules: .apple)
        #expect(f.artist == "Karajan")
        #expect(f.album == "Symphonie n° 9")
        #expect(f.composer == "Beethoven")
    }

    @Test func composerWithoutPerformerInAlbum() {
        var rules = DeviceTagRules.repriseOS
        rules.classicalPerformerInAlbum = false
        let f = DeviceTrackFields.make(for: classical(), groupByAlbumArtist: true, rules: rules)
        #expect(f.artist == "Beethoven")
        #expect(f.album == "Symphonie n° 9")
    }

    @Test func compilationsOffClearsFlag() {
        var rules = DeviceTagRules.repriseOS
        rules.compilationsInSoundtracks = false
        var t = classical(compilation: true); t.genre = "Soundtrack"
        #expect(DeviceTrackFields.make(for: t, groupByAlbumArtist: true, rules: rules).compilation == false)
        #expect(DeviceTrackFields.make(for: t, groupByAlbumArtist: true, rules: .repriseOS).compilation == true)
    }

    @Test func performerOptionNeedsComposerAsArtist() {
        #expect(!DeviceTagRules.Option.classicalPerformerInAlbum.isEnabled(in: .apple))
        #expect(DeviceTagRules.Option.classicalPerformerInAlbum.isEnabled(in: .repriseOS))
    }

    @Test func missingKeysReadAsPreset() throws {
        let apple = try JSONDecoder().decode(DeviceTagRules.self, from: Data(#"{"firmware":"apple"}"#.utf8))
        #expect(apple == .apple)
        let partial = try JSONDecoder().decode(DeviceTagRules.self, from: Data(#"{"artistAlbumsByYear":false}"#.utf8))
        #expect(partial.firmware == .repriseOS && !partial.artistAlbumsByYear && partial.classicalComposerAsArtist)
    }

    @Test func storedRulesDefaultToRepriseOSAndReadDeviceFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(DeviceTagRules.stored(atMountPoint: root) == .repriseOS)
        let folder = DeviceDataFolder(mountPoint: root).url
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"syncPodcasts":true,"tagRules":{"firmware":"apple"}}"#.utf8).write(to: folder.appendingPathComponent("device.json"))
        #expect(DeviceTagRules.stored(atMountPoint: root) == .apple)
    }

    @Test func artistIndexAlphabeticalWhenYearSortOff() throws {
        var db = ITunesDatabase.empty(named: "Test")
        func t(_ dbid: UInt64, _ album: String, _ year: UInt32) -> IPodTrack {
            var x = IPodTrack(dbid: dbid); x.title = album; x.artist = "Radiohead"; x.album = album; x.year = year; return x
        }
        db.tracks = [t(1, "Amnesiac", 2001), t(2, "Kid A", 2000), t(3, "Bends", 1995)]
        db.playlists[0].memberDBIDs = db.tracks.map(\.dbid)
        let data = [UInt8](try ITunesDBWriter(database: db, artistAlbumsByYear: false).write().data)
        func u32(_ o: Int) -> UInt32 { UInt32(data[o]) | UInt32(data[o+1]) << 8 | UInt32(data[o+2]) << 16 | UInt32(data[o+3]) << 24 }
        var order: [UInt32]?
        var o = 0
        while o + 72 < data.count, order == nil {
            if data[o..<o+4].elementsEqual("mhod".utf8), u32(o + 12) == 52, u32(o + 24) == 0x05 {
                order = (0..<Int(u32(o + 28))).map { u32(o + 72 + 4 * $0) }
            }
            o += 1
        }
        #expect(order == [0, 2, 1]) // Amnesiac, Bends, Kid A
    }
}
