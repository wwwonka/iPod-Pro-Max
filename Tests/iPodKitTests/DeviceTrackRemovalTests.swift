import XCTest
@testable import iPodKit
import LibraryKit

final class DeviceTrackRemovalTests: XCTestCase {
    func testRemovesFilesDatabaseEntriesPlaylistsPlayCountsAndManifest() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("removal-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try IPodDevice.createSimulatedIPod(at: root)
        let device = try XCTUnwrap(IPodDevice.detect(volume: root, simulated: true))

        var db = try device.readDatabase()
        var tracks: [IPodTrack] = []
        for (i, name) in ["a", "b", "c"].enumerated() {
            var t = IPodTrack(dbid: UInt64(100 + i))
            t.title = name
            t.ipodPath = ":iPod_Control:Music:F00:\(name).mp3"
            t.mediaType = IPodMediaType.audio
            try Data([UInt8(i)]).write(to: try XCTUnwrap(t.fileURL(mountPoint: root)))
            tracks.append(t)
        }
        db.tracks = tracks
        if db.playlists.isEmpty { var master = IPodPlaylist(name: "iPod"); master.isMaster = true; db.playlists = [master] }
        db.playlists[0].memberDBIDs = tracks.map(\.dbid)
        try FileOps.writeReplacing(try ITunesDBWriter(database: db, checksum: device.checksumType, firewireID: device.firewireIDBytes).write().data, to: device.iTunesDBURL)

        // Play Counts: header 0x60, entries of 0x10 with play counts 1, 2, 3.
        var counts = Data(count: 0x60)
        counts.replaceSubrange(0..<4, with: Data("mhdp".utf8))
        for (offset, value) in [(4, UInt32(0x60)), (8, UInt32(0x10)), (12, UInt32(3))] {
            withUnsafeBytes(of: value.littleEndian) { counts.replaceSubrange(offset..<offset + 4, with: $0) }
        }
        for n in 1...3 { var e = Data(count: 0x10); withUnsafeBytes(of: UInt32(n).littleEndian) { e.replaceSubrange(0..<4, with: $0) }; counts.append(e) }
        try counts.write(to: device.playCountsURL)

        var manifest = TransferManifest()
        manifest.tracks = tracks.map { TransferManifest.Entry(dbid: $0.dbid, owner: "mac", sourceID: UUID(), fingerprint: "x", references: []) }
        try DeviceDataFolder(mountPoint: root).write(manifest, to: "manifest.json")

        let removedFile = try XCTUnwrap(tracks[1].fileURL(mountPoint: root))
        XCTAssertEqual(try DeviceTrackRemoval.remove(dbids: [101], from: device), 1)

        let after = try device.readDatabase()
        XCTAssertEqual(after.tracks.map(\.dbid), [100, 102])
        XCTAssertEqual(after.playlists[0].memberDBIDs, [100, 102])
        XCTAssertFalse(FileManager.default.fileExists(atPath: removedFile.path))
        let entries = try PlayCountsFile.parse(try Data(contentsOf: device.playCountsURL), tzOffset: 0)
        XCTAssertEqual(entries.map(\.playCount), [1, 3])
        XCTAssertEqual(DeviceDataFolder(mountPoint: root).read(TransferManifest.self, from: "manifest.json")?.tracks.map(\.dbid), [100, 102])
    }
}
