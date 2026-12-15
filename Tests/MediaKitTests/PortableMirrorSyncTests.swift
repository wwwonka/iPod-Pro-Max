import XCTest
import iPodKit
import LibraryKit
@testable import MediaKit

final class PortableMirrorSyncTests: XCTestCase {
    func testMirrorSyncRemovesDeselectedTrackPreservesOtherHostAndUpdatesMetadataWithoutReCopyingAudio() async throws {
        TestFFmpeg.prepare()

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-mirror-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ipod = root.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let device = try XCTUnwrap(IPodDevice.detect(volume: ipod, simulated: true))

        let hostAMusic = root.appendingPathComponent("MusicA")
        let hostBMusic = root.appendingPathComponent("MusicB")
        try FileManager.default.createDirectory(at: hostAMusic, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hostBMusic, withIntermediateDirectories: true)

        let songA1URL = hostAMusic.appendingPathComponent("a1.mp3")
        let songA2URL = hostAMusic.appendingPathComponent("a2.mp3")
        let songBURL = hostBMusic.appendingPathComponent("b1.mp3")
        try AudioFixtures.threeSecondMP3.write(to: songA1URL)
        try AudioFixtures.twoSecondMP3.write(to: songA2URL)
        try Data([9, 8, 7, 6, 5]).write(to: songBURL)

        let storeA = PortableLibraryStore(root: ipod, hostID: "host-a")
        _ = try storeA.register(name: "Mac A", musicFolder: hostAMusic)
        let storeB = PortableLibraryStore(root: ipod, hostID: "host-b")
        _ = try storeB.register(name: "Mac B", musicFolder: hostBMusic)

        var trackA1 = LibraryTrack(
            path: songA1URL.path,
            title: "Original A1",
            artist: "Artist A",
            album: "Album A",
            fileSize: Int64(AudioFixtures.threeSecondMP3.count),
            fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(songA1URL),
            fileFingerprint: try FileFingerprint.read(songA1URL)
        )
        let trackA2 = LibraryTrack(
            path: songA2URL.path,
            title: "Original A2",
            artist: "Artist A",
            album: "Album A",
            fileSize: Int64(AudioFixtures.twoSecondMP3.count),
            fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(songA2URL),
            fileFingerprint: try FileFingerprint.read(songA2URL)
        )
        let trackB = LibraryTrack(
            path: songBURL.path,
            title: "Host B Song",
            artist: "Artist B",
            album: "Album B",
            fileSize: 5,
            fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(songBURL),
            fileFingerprint: try FileFingerprint.read(songBURL)
        )

        // 1. Host B puts a track onto the iPod first.
        let prepB = try await PortableMusicTransfer.prepare(tracks: [trackB], device: device, store: storeB)
        let resB = try await SyncEngine(request: prepB.request) { _ in }.run()
        XCTAssertEqual(resB.added, 1)
        let dbidB = try XCTUnwrap(resB.record.trackDBIDs[trackB.id])

        // 2. Host A runs mirror sync with all tracks checked by default.
        let playlist = LibraryPlaylist(name: "Favorites A", trackIDs: [trackA1.id, trackA2.id])
        var selectionDoc = SyncSelectionDocument()
        var manualSelection = false

        let prepA1 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackA1, trackA2],
            playlists: [playlist],
            device: device,
            store: storeA,
            syncSelection: selectionDoc,
            manualSyncSelection: manualSelection
        )
        let resA1 = try await SyncEngine(request: prepA1.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA1.manifest, result: resA1, device: device, hostID: storeA.hostID)
        XCTAssertEqual(resA1.added, 2)
        let dbidA1 = try XCTUnwrap(resA1.record.trackDBIDs[trackA1.id])

        var db = try device.readDatabase()
        XCTAssertEqual(Set(db.tracks.map(\.title)), ["Host B Song", "Original A1", "Original A2"])

        // 3. User edits A1's metadata on Mac A (tags modified -> whole-file fingerprint changes,
        // audioFingerprint stays identical) AND unchecks A2 (flips automatic -> manual).
        if FFmpeg.binaryPath() != nil {
            trackA1.title = "Retitled A1"
            trackA1.artist = "Updated Artist A"
            trackA1.album = "Updated Album A"
            try await TagWriter.writeTags(for: trackA1)
            trackA1.fileFingerprint = try FileFingerprint.read(songA1URL)
        } else {
            trackA1.title = "Retitled A1"
            trackA1.artist = "Updated Artist A"
            trackA1.album = "Updated Album A"
            trackA1.fileFingerprint = "sha256:edited-tags-only"
        }

        let targetA1 = SyncSelectionTarget(
            trackID: trackA1.id,
            audioFingerprint: trackA1.audioFingerprint,
            fileFingerprint: trackA1.fileFingerprint,
            title: trackA1.title,
            artist: trackA1.artist,
            relativePath: "a1.mp3"
        )
        let targetA2 = SyncSelectionTarget(
            trackID: trackA2.id,
            audioFingerprint: trackA2.audioFingerprint,
            fileFingerprint: trackA2.fileFingerprint,
            title: trackA2.title,
            artist: trackA2.artist,
            relativePath: "a2.mp3"
        )
        SyncSelectionRules.setIncluded(
            false,
            for: [targetA2],
            allLibraryTracks: [targetA1, targetA2],
            document: &selectionDoc,
            manual: &manualSelection
        )
        XCTAssertTrue(manualSelection)

        // Mirror sync removes A2, preserves Host B's track, updates A1's metadata in iTunesDB
        // WITHOUT re-copying audio (resA2.added == 0, same dbidA1).
        let prepA2 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackA1, trackA2],
            playlists: [playlist],
            device: device,
            store: storeA,
            syncSelection: selectionDoc,
            manualSyncSelection: manualSelection,
            removeUnknownTracks: false
        )
        let resA2 = try await SyncEngine(request: prepA2.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA2.manifest, result: resA2, device: device, hostID: storeA.hostID)
        XCTAssertEqual(resA2.added, 0, "Metadata edit with unchanged audio must not re-copy audio file")
        XCTAssertEqual(resA2.removed, 1)
        XCTAssertEqual(resA2.record.trackDBIDs[trackA1.id], dbidA1)

        db = try device.readDatabase()
        XCTAssertEqual(db.tracks.count, 2)
        XCTAssertEqual(db.track(dbid: dbidA1)?.title, "Retitled A1")
        XCTAssertEqual(db.track(dbid: dbidA1)?.artist, "Updated Artist A")
        XCTAssertEqual(db.track(dbid: dbidA1)?.album, "Updated Album A")
        XCTAssertNotNil(db.track(dbid: dbidB), "Host B track must remain when removeUnknownTracks is off")

        // 4. Mirror sync with removeUnknownTracks = true removes Host B's track.
        let prepA3 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackA1, trackA2],
            playlists: [playlist],
            device: device,
            store: storeA,
            syncSelection: selectionDoc,
            manualSyncSelection: manualSelection,
            removeUnknownTracks: true
        )
        let resA3 = try await SyncEngine(request: prepA3.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA3.manifest, result: resA3, device: device, hostID: storeA.hostID)
        db = try device.readDatabase()
        XCTAssertNil(db.track(dbid: dbidB))
        XCTAssertEqual(db.tracks.map(\.dbid), [dbidA1])
    }

    func testCancelledMirrorSyncDoesNotStripHostReferencesBeforeDatabaseCommits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-mirror-cancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ipod = root.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let device = try XCTUnwrap(IPodDevice.detect(volume: ipod, simulated: true))

        let hostAMusic = root.appendingPathComponent("MusicA")
        let hostBMusic = root.appendingPathComponent("MusicB")
        try FileManager.default.createDirectory(at: hostAMusic, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hostBMusic, withIntermediateDirectories: true)

        let songAURL = hostAMusic.appendingPathComponent("shared.mp3")
        let songBURL = hostBMusic.appendingPathComponent("shared.mp3")
        try AudioFixtures.twoSecondMP3.write(to: songAURL)
        try AudioFixtures.twoSecondMP3.write(to: songBURL)

        let storeA = PortableLibraryStore(root: ipod, hostID: "host-a")
        _ = try storeA.register(name: "Mac A", musicFolder: hostAMusic)
        let storeB = PortableLibraryStore(root: ipod, hostID: "host-b")
        _ = try storeB.register(name: "Mac B", musicFolder: hostBMusic)

        let fileFP = try FileFingerprint.read(songAURL)
        let audioFP = try AudioFingerprint.read(songAURL)
        let trackA = LibraryTrack(path: songAURL.path, title: "Shared", fileSize: Int64(AudioFixtures.twoSecondMP3.count), fileExtension: "mp3", audioFingerprint: audioFP, fileFingerprint: fileFP)
        let trackB = LibraryTrack(path: songBURL.path, title: "Shared", fileSize: Int64(AudioFixtures.twoSecondMP3.count), fileExtension: "mp3", audioFingerprint: audioFP, fileFingerprint: fileFP)

        // Host A syncs the shared track first, then Host B references it too.
        let prepA1 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackA], playlists: [], device: device, store: storeA,
            syncSelection: SyncSelectionDocument(), manualSyncSelection: false
        )
        let resA1 = try await SyncEngine(request: prepA1.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA1.manifest, result: resA1, device: device, hostID: storeA.hostID)

        let prepB1 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackB], playlists: [], device: device, store: storeB,
            syncSelection: SyncSelectionDocument(), manualSyncSelection: false
        )
        let resB1 = try await SyncEngine(request: prepB1.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepB1.manifest, result: resB1, device: device, hostID: storeB.hostID)

        // Host A now deselects the shared track, but we only prepare (and cancel before committing).
        var selectionA = SyncSelectionDocument()
        var manualA = false
        let targetA = SyncSelectionTarget(trackID: trackA.id, audioFingerprint: audioFP, fileFingerprint: fileFP, title: trackA.title, artist: trackA.artist, relativePath: "shared.mp3")
        SyncSelectionRules.setIncluded(false, for: [targetA], allLibraryTracks: [targetA], document: &selectionA, manual: &manualA)

        let prepA2 = try await PortableMusicTransfer.prepareMirror(
            allTracks: [trackA], playlists: [], device: device, store: storeA,
            syncSelection: selectionA, manualSyncSelection: manualA
        )

        // Before commitManifest / SyncEngine commit, manifest.json on disk must STILL belong to host-a and list host-a's reference.
        let manifestOnDisk = try XCTUnwrap(DeviceDataFolder(mountPoint: ipod).read(TransferManifest.self, from: "manifest.json"))
        let entry = try XCTUnwrap(manifestOnDisk.tracks.first)
        XCTAssertEqual(entry.owner, "host-a")
        XCTAssertTrue(entry.references.contains { $0.hasPrefix("host-a:") })

        // Once SyncEngine + commitManifest actually run, ownership hands off to host-b.
        let resA2 = try await SyncEngine(request: prepA2.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA2.manifest, result: resA2, device: device, hostID: storeA.hostID)
        let committedManifest = try XCTUnwrap(DeviceDataFolder(mountPoint: ipod).read(TransferManifest.self, from: "manifest.json"))
        let committedEntry = try XCTUnwrap(committedManifest.tracks.first)
        XCTAssertEqual(committedEntry.owner, "host-b")
        XCTAssertFalse(committedEntry.references.contains { $0.hasPrefix("host-a:") })
    }
}
