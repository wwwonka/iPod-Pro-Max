import XCTest
import iPodKit
import LibraryKit
@testable import MediaKit

final class OnDeviceMusicTests: XCTestCase {
    func testOnDeviceMusicReadsArtworkFiltersMissingAndImportsWithoutWritingDeviceDB() async throws {
        TestFFmpeg.prepare()

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-ondevice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ipod = root.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod, modelNumber: "xA002", name: "Jukebox Test")
        let device = try XCTUnwrap(IPodDevice.detect(volume: ipod, simulated: true))

        // Prepare source music files for Host A (in this library) and Host B (foreign/missing track).
        let hostAMusic = root.appendingPathComponent("MusicA")
        let hostBMusic = root.appendingPathComponent("MusicB")
        let deviceArtCache = root.appendingPathComponent("DeviceArtCache")
        try FileManager.default.createDirectory(at: hostAMusic, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hostBMusic, withIntermediateDirectories: true)

        let songAURL = hostAMusic.appendingPathComponent("in-library.mp3")
        let songBURL = hostBMusic.appendingPathComponent("foreign-song.mp3")
        try AudioFixtures.threeSecondMP3.write(to: songAURL)
        try AudioFixtures.twoSecondMP3.write(to: songBURL)

        let storeA = PortableLibraryStore(root: ipod, hostID: "host-a")
        _ = try storeA.register(name: "Mac A", musicFolder: hostAMusic)
        let storeB = PortableLibraryStore(root: ipod, hostID: "host-b")
        _ = try storeB.register(name: "Mac B", musicFolder: hostBMusic)

        // Generate a real solid-color 120x120 JPEG cover stored once on ArtworkStore.
        let artworkDirHostA = storeA.artwork
        try FileManager.default.createDirectory(at: artworkDirHostA, withIntermediateDirectories: true)
        let solidPixels = [UInt8](repeating: 200, count: 120 * 120 * 4)
        let coverJPEG = try XCTUnwrap(ImageLoading.jpegData(from: PixelBuffer(width: 120, height: 120, bytes: solidPixels)))
        let artStoreA = ArtworkStore(directory: artworkDirHostA)
        let coverKeyA = try XCTUnwrap(artStoreA.key(for: coverJPEG))

        var trackA = LibraryTrack(
            path: songAURL.path,
            title: "Already Owned Song",
            artist: "Local Artist",
            album: "Local Album",
            trackNumber: 1,
            durationMs: 3000,
            fileSize: Int64(AudioFixtures.threeSecondMP3.count),
            fileExtension: "mp3",
            artworkKey: coverKeyA,
            audioFingerprint: try AudioFingerprint.read(songAURL),
            fileFingerprint: try FileFingerprint.read(songAURL)
        )
        let trackB = LibraryTrack(
            path: songBURL.path,
            title: "Foreign Track On iPod",
            artist: "Guest Artist",
            album: "Guest Soundtrack",
            albumArtist: "Guest Artist",
            genre: "Soundtrack",
            trackNumber: 3,
            durationMs: 2000,
            fileSize: Int64(AudioFixtures.twoSecondMP3.count),
            fileExtension: "mp3",
            audioFingerprint: try AudioFingerprint.read(songBURL),
            fileFingerprint: try FileFingerprint.read(songBURL),
            section: .soundtrack
        )
        if FFmpeg.binaryPath() != nil {
            try await TagWriter.writeTags(for: trackA)
            trackA.fileFingerprint = try FileFingerprint.read(songAURL)
            // Write tags onto foreign file too so iPod import extracts clean tags.
            try await TagWriter.writeTags(for: trackB)
        }

        // Host B syncs trackB (missing from Host A), then Host A syncs trackA (with cover art).
        let prepB = try await PortableMusicTransfer.prepare(tracks: [trackB], device: device, store: storeB)
        let resB = try await SyncEngine(request: prepB.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepB.manifest, result: resB, device: device, hostID: storeB.hostID)

        let prepA = try await PortableMusicTransfer.prepare(tracks: [trackA], device: device, store: storeA)
        let resA = try await SyncEngine(request: prepA.request) { _ in }.run()
        try PortableMusicTransfer.commitManifest(preparedManifest: prepA.manifest, result: resA, device: device, hostID: storeA.hostID)

        // Capture iTunesDB & ArtworkDB bytes before read-only browsing/filtering/importing.
        let iTunesDBBefore = try Data(contentsOf: device.iTunesDBURL)
        let artworkDBBefore = try Data(contentsOf: device.artworkDBURL)

        let artworkRecords = try ArtworkDBReader.parse(artworkDBBefore)
        XCTAssertEqual(artworkRecords.count, 1)
        let firstRecord = try XCTUnwrap(artworkRecords.first)
        let unpacked = ArtworkDBReader.readPixelBuffer(
            for: firstRecord,
            artworkDir: device.artworkDir,
            formats: device.coverArtFormats
        )
        XCTAssertNotNil(unpacked)

        // Load On This iPod snapshot against Host A's library ([trackA]).
        let snapshot = try OnDeviceMusicService.loadSnapshot(
            device: device,
            libraryTracks: [trackA],
            artworkCacheRoot: deviceArtCache
        )
        XCTAssertEqual(snapshot.tracks.count, 2)

        let onDeviceA = try XCTUnwrap(snapshot.tracks.first { $0.title == "Already Owned Song" })
        let onDeviceB = try XCTUnwrap(snapshot.tracks.first { $0.title == "Foreign Track On iPod" })
        XCTAssertTrue(onDeviceA.inLibrary)
        XCTAssertFalse(onDeviceB.inLibrary)

        // Artwork decoded to cached folder with JPEG present on disk.
        let cachedArtKey = try XCTUnwrap(onDeviceA.artworkKey)
        let cachedArtFolder = try XCTUnwrap(snapshot.artworkFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedArtFolder.appendingPathComponent("\(cachedArtKey).jpg").path))

        // Filter "Only songs not in this library" leaves strictly trackB.
        let onlyMissing = snapshot.tracks.filter { !$0.inLibrary }
        XCTAssertEqual(onlyMissing.map(\.title), ["Foreign Track On iPod"])

        // Import selected missing song into Host A's Music folder with organized folders enabled.
        let importResult = await OnDeviceMusicService.importTracks(
            onlyMissing,
            musicRoot: hostAMusic,
            keepOrganized: true,
            existingTracks: [trackA],
            artworkDir: artworkDirHostA
        )
        XCTAssertEqual(importResult.imported.count, 1)
        XCTAssertEqual(importResult.skippedExisting, 0)
        XCTAssertEqual(importResult.failedCount, 0)
        let importedTrack = try XCTUnwrap(importResult.imported.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedTrack.path))
        XCTAssertNotNil(importedTrack.audioFingerprint)
        XCTAssertNotNil(importedTrack.fileFingerprint)
        if FFmpeg.binaryPath() != nil {
            XCTAssertTrue(importedTrack.path.contains("/Soundtracks/Guest Soundtrack/"))
        }

        // Recompute inLibrary in memory after adding importedTrack to libraryTracks: both are now present.
        let updatedTracks = OnDeviceMusicService.recomputingMembership(
            snapshot.tracks,
            device: device,
            libraryTracks: [trackA, importedTrack]
        )
        XCTAssertTrue(updatedTracks.allSatisfy(\.inLibrary))

        // Strictly zero writes to iPod's iTunesDB, ArtworkDB, or Play Counts.
        XCTAssertEqual(try Data(contentsOf: device.iTunesDBURL), iTunesDBBefore)
        XCTAssertEqual(try Data(contentsOf: device.artworkDBURL), artworkDBBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.playCountsURL.path))
    }
}
