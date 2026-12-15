import Foundation
import XCTest
@testable import iPodKit
import LibraryKit

/// Pins the exact order of filesystem operations performed by `SyncEngine.run()` on a temporary
/// simulated iPod: Play Counts import & removal, track removals before copies, per-item copies
/// before playlists/ArtworkDB/iTunesDB writes, `iTunesDB.bak`, stale `.ext`/`.cdb` cleanup,
/// cancelled syncs, and failing copies.
final class SyncOrderPinningTests: XCTestCase {
    private func makeFixture() throws -> (base: URL, device: IPodDevice, artDir: URL, transcodeDir: URL, photoDir: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sync-order-\(UUID())", isDirectory: true)
        let mount = base.appendingPathComponent("mount", isDirectory: true)
        try IPodDevice.createSimulatedIPod(at: mount)
        let device = try XCTUnwrap(IPodDevice.detect(volume: mount, simulated: true))
        let artDir = base.appendingPathComponent("art", isDirectory: true)
        let transcodeDir = base.appendingPathComponent("transcodes", isDirectory: true)
        let photoDir = base.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
        try Data([0xAA, 0xBB]).write(to: artDir.appendingPathComponent("cover.jpg"))
        return (base, device, artDir, transcodeDir, photoDir)
    }

    private func makePlayCountsFile(entryCount: Int) -> Data {
        var w = ByteWriter()
        w.header("mhdp")
        w.u32(96)
        w.u32(28)
        w.u32(UInt32(entryCount))
        w.padTo(length: 96, from: 0)
        for _ in 0..<entryCount {
            let s = w.count
            w.u32(3) // playCount
            w.u32(0) // timePlayed
            w.u32(500) // bookmarkTimeMs
            w.u32(80) // rating
            w.padTo(length: 28, from: s)
        }
        return w.data
    }

    private func musicFiles(on device: IPodDevice) -> Set<URL> {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: device.musicDir, includingPropertiesForKeys: nil) else { return [] }
        var out = Set<URL>()
        for case let url as URL in e where !url.hasDirectoryPath {
            out.insert(url.standardizedFileURL)
        }
        return out
    }

    func testFullSyncOperationOrderAndCleanup() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let fm = FileManager.default
        let device = f.device

        // Seed iPod with one track to remove, Play Counts, old ArtworkDB + stale iTunesDB.ext/iTunesCDB.
        let removeFile = device.musicDir.appendingPathComponent("F00/REMV.mp3")
        try Data([9, 8, 7]).write(to: removeFile)
        var oldTrack = IPodTrack(dbid: 0x9001)
        oldTrack.title = "To Remove"
        oldTrack.ipodPath = ":iPod_Control:Music:F00:REMV.mp3"
        oldTrack.fileSize = 3
        var seedDB = ITunesDatabase.empty(named: "Test iPod")
        seedDB.tracks = [oldTrack]
        seedDB.playlists[0].memberDBIDs = [oldTrack.dbid]
        let initialDBData = try ITunesDBWriter(database: seedDB).write().data
        try FileOps.writeReplacing(initialDBData, to: device.iTunesDBURL)
        try makePlayCountsFile(entryCount: 1).write(to: device.playCountsURL)
        let oldArtData = Data("old-art".utf8)
        try FileOps.writeReplacing(oldArtData, to: device.artworkDBURL)
        let extURL = device.iTunesDir.appendingPathComponent("iTunesDB.ext")
        let cdbURL = device.iTunesDir.appendingPathComponent("iTunesCDB")
        try Data("stale".utf8).write(to: extURL)
        try Data("stale".utf8).write(to: cdbURL)

        let src1 = f.base.appendingPathComponent("song1.mp3")
        let src2 = f.base.appendingPathComponent("song2.mp3")
        try Data([1, 2, 3, 4]).write(to: src1)
        try Data([5, 6, 7, 8]).write(to: src2)

        var lt1 = LibraryTrack(path: src1.path, title: "Song One", artist: "Artist", fileSize: 4, fileExtension: "mp3")
        lt1.artworkKey = "cover"
        var lt2 = LibraryTrack(path: src2.path, title: "Song Two", artist: "Artist", fileSize: 4, fileExtension: "mp3")
        lt2.artworkKey = "cover"

        var record = DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod")
        record.trackDBIDs = [UUID(): oldTrack.dbid]

        var options = SyncOptions()
        options.additiveOnly = false
        options.syncPhotos = false
        options.syncPodcasts = false

        let request = SyncRequest(
            device: device,
            record: record,
            tracks: [lt1, lt2],
            playlists: [LibraryPlaylist(name: "Mix", trackIDs: [lt1.id, lt2.id])],
            shows: [],
            artworkDir: f.artDir,
            transcodeDir: f.transcodeDir,
            photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(),
            options: options,
            media: OrderTestMedia()
        )

        final class Trace: @unchecked Sendable {
            private let lock = NSLock()
            var phases: [String] = []
            var checks: [String] = []
            var intermediateDBData: Data?
            func appendPhase(_ p: String) { lock.withLock { phases.append(p) } }
            func appendCheck(_ c: String) { lock.withLock { checks.append(c) } }
            func setIntermediateDB(_ data: Data?) { lock.withLock { intermediateDBData = data } }
            func intermediateDB() -> Data? { lock.withLock { intermediateDBData } }
        }
        let trace = Trace()

        let result = try await SyncEngine(request: request) { prog in
            let fm = FileManager.default
            trace.appendPhase(prog.phase)
            switch prog.phase {
            case "Reading iPod":
                // Before read/playCounts removal completes
                XCTAssertTrue(fm.fileExists(atPath: device.playCountsURL.path))
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), initialDBData)
            case "Planning":
                // Play Counts stays on disk until the first iTunesDB commit absorbs it.
                XCTAssertTrue(fm.fileExists(atPath: device.playCountsURL.path))
                XCTAssertTrue(fm.fileExists(atPath: removeFile.path))
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), initialDBData)
                trace.appendCheck("planning-checked")
            case "Removing":
                if prog.fraction == 0 {
                    XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), initialDBData)
                    XCTAssertTrue(fm.fileExists(atPath: removeFile.path))
                } else if prog.fraction == 1.0 {
                    // Intermediate iTunesDB committed and Play Counts removed before file deletion completed.
                    let intermediate = try? Data(contentsOf: device.iTunesDBURL)
                    trace.setIntermediateDB(intermediate)
                    XCTAssertNotEqual(intermediate, initialDBData)
                    XCTAssertFalse(fm.fileExists(atPath: device.playCountsURL.path))
                    XCTAssertFalse(fm.fileExists(atPath: removeFile.path))
                    trace.appendCheck("removed-before-copy")
                }
            case "Copying":
                XCTAssertFalse(fm.fileExists(atPath: removeFile.path))
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), trace.intermediateDB())
                XCTAssertEqual(try? Data(contentsOf: device.artworkDBURL), oldArtData)
                if prog.item == 2 {
                    XCTAssertEqual(self.musicFiles(on: device).count, 1)
                    trace.appendCheck("item1-copied-before-item2")
                }
            case "Playlists":
                XCTAssertEqual(self.musicFiles(on: device).count, 2)
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), trace.intermediateDB())
                XCTAssertEqual(try? Data(contentsOf: device.artworkDBURL), oldArtData)
                trace.appendCheck("copies-done-before-playlists")
            case "Artwork":
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), trace.intermediateDB())
                trace.appendCheck("artwork-before-itdb")
            case "Finishing":
                // ArtworkDB is already committed before final iTunesDB is replaced
                XCTAssertNotEqual(try? Data(contentsOf: device.artworkDBURL), oldArtData)
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), trace.intermediateDB())
                trace.appendCheck("artwork-committed-before-itdb")
            case "Done":
                XCTAssertNotEqual(try? Data(contentsOf: device.iTunesDBURL), trace.intermediateDB())
                XCTAssertFalse(fm.fileExists(atPath: extURL.path))
                XCTAssertFalse(fm.fileExists(atPath: cdbURL.path))
                trace.appendCheck("done-cleaned-stale")
            default:
                break
            }
        }.run()

        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(trace.checks, [
            "planning-checked",
            "removed-before-copy",
            "item1-copied-before-item2",
            "copies-done-before-playlists",
            "artwork-before-itdb",
            "artwork-before-itdb",
            "artwork-committed-before-itdb",
            "done-cleaned-stale",
        ])
        XCTAssertFalse(fm.fileExists(atPath: device.iTunesDir.appendingPathComponent("iTunesDB.ipodpromax.tmp").path))
        XCTAssertFalse(fm.fileExists(atPath: device.iTunesDBURL.appendingPathExtension("bak").path))
        let finalDB = try device.readDatabase()
        XCTAssertEqual(finalDB.tracks.count, 2)
        XCTAssertEqual(finalDB.playlists.first(where: { $0.name == "Mix" })?.memberDBIDs.count, 2)
    }

    func testAdditiveSyncWritesBackupBeforeReplacingITunesDB() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let device = f.device
        let initialDBData = try Data(contentsOf: device.iTunesDBURL)

        let src = f.base.appendingPathComponent("song.mp3")
        try Data([1, 2, 3]).write(to: src)
        let lt = LibraryTrack(path: src.path, title: "Added", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        var options = SyncOptions()
        options.additiveOnly = true
        options.writeArtwork = false
        options.syncPhotos = false
        options.syncPodcasts = false

        let request = SyncRequest(
            device: device,
            record: DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod"),
            tracks: [lt], playlists: [], shows: [],
            artworkDir: f.artDir, transcodeDir: f.transcodeDir, photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(), options: options, media: OrderTestMedia()
        )
        _ = try await SyncEngine(request: request) { _ in }.run()

        let bakURL = device.iTunesDBURL.appendingPathExtension("bak")
        XCTAssertEqual(try Data(contentsOf: bakURL), initialDBData)
        XCTAssertNotEqual(try Data(contentsOf: device.iTunesDBURL), initialDBData)
    }

    func testFailingCopyRecordsFailureAndCommitsRemainingTracks() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let device = f.device

        let src1 = f.base.appendingPathComponent("bad.flac")
        let src2 = f.base.appendingPathComponent("good.mp3")
        let initialDB = try Data(contentsOf: device.iTunesDBURL)
        try Data([1, 2, 3]).write(to: src1)
        try Data([4, 5, 6]).write(to: src2)
        let badTrack = LibraryTrack(path: src1.path, title: "Bad Transcode", artist: "A", fileSize: 3, fileExtension: "flac")
        let goodTrack = LibraryTrack(path: src2.path, title: "Good Track", artist: "B", fileSize: 3, fileExtension: "mp3")
        let missingTrack = LibraryTrack(path: f.base.appendingPathComponent("missing.mp3").path, title: "Gone", artist: "C", fileSize: 3, fileExtension: "mp3")

        var options = SyncOptions()
        options.writeArtwork = false
        options.syncPhotos = false
        options.syncPodcasts = false

        let request = SyncRequest(
            device: device,
            record: DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod"),
            tracks: [missingTrack, badTrack, goodTrack], playlists: [], shows: [],
            artworkDir: f.artDir, transcodeDir: f.transcodeDir, photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(), options: options, media: MissingTranscodeOutput()
        )
        let result = try await SyncEngine(request: request) { progress in
            switch progress.phase {
            case "Copying" where progress.item == 2:
                XCTAssertTrue(self.musicFiles(on: device).isEmpty)
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), initialDB)
            case "Finishing":
                XCTAssertEqual(self.musicFiles(on: device).count, 1)
                XCTAssertEqual(try? Data(contentsOf: device.iTunesDBURL), initialDB)
            case "Done":
                XCTAssertNotEqual(try? Data(contentsOf: device.iTunesDBURL), initialDB)
            default:
                break
            }
        }.run()
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.failed.count, 2)
        XCTAssertTrue(result.failed.contains { $0.hasPrefix("Bad Transcode: ") })
        XCTAssertEqual(try device.readDatabase().tracks.map(\.title), ["Good Track"])
    }

    func testCancellationAtFinishingStillCommitsDatabaseConsistency() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let device = f.device

        let src = f.base.appendingPathComponent("song.mp3")
        try Data([1, 2, 3]).write(to: src)
        let lt = LibraryTrack(path: src.path, title: "Committed", artist: "A", fileSize: 3, fileExtension: "mp3")
        var options = SyncOptions()
        options.additiveOnly = true
        options.writeArtwork = false
        options.syncPhotos = false
        options.syncPodcasts = false

        let request = SyncRequest(
            device: device,
            record: DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod"),
            tracks: [lt], playlists: [], shows: [],
            artworkDir: f.artDir, transcodeDir: f.transcodeDir, photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(), options: options, media: OrderTestMedia()
        )
        let task = Task.detached {
            try await SyncEngine(request: request) { p in
                if p.phase == "Finishing" {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }.run()
        }
        let result = try await task.value
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(try device.readDatabase().tracks.map(\.title), ["Committed"])
    }

    func testCancellationDuringRemovalFinishesDeletingWhatTheDatabaseDropped() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let fm = FileManager.default
        let device = f.device

        var seedDB = ITunesDatabase.empty(named: "Test iPod")
        var oldTracks: [IPodTrack] = []
        for idx in 0..<2 {
            let file = device.musicDir.appendingPathComponent("F00/OLD\(idx).mp3")
            try Data([1, 2, 3]).write(to: file)
            var t = IPodTrack(dbid: UInt64(0x9100 + idx))
            t.title = "Old \(idx)"
            t.ipodPath = ":iPod_Control:Music:F00:OLD\(idx).mp3"
            t.fileSize = 3
            oldTracks.append(t)
        }
        seedDB.tracks = oldTracks
        seedDB.playlists[0].memberDBIDs = oldTracks.map(\.dbid)
        let initialDBData = try ITunesDBWriter(database: seedDB).write().data
        try FileOps.writeReplacing(initialDBData, to: device.iTunesDBURL)

        let src = f.base.appendingPathComponent("new.mp3")
        try Data([4, 5, 6]).write(to: src)
        let newTrack = LibraryTrack(path: src.path, title: "New Track", artist: "A", fileSize: 3, fileExtension: "mp3")

        var options = SyncOptions()
        options.additiveOnly = false
        options.writeArtwork = false
        options.syncPhotos = false
        options.syncPodcasts = false

        let request = SyncRequest(
            device: device,
            record: DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod"),
            tracks: [newTrack], playlists: [], shows: [],
            artworkDir: f.artDir, transcodeDir: f.transcodeDir, photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(), options: options, media: OrderTestMedia()
        )

        let task = Task.detached {
            try await SyncEngine(request: request) { prog in
                if prog.phase == "Removing" && prog.fraction == 0.5 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }.run()
        }
        do {
            _ = try await task.value
            XCTFail("Expected SyncError.cancelled")
        } catch let err as SyncError {
            if case .cancelled = err {} else { XCTFail("Unexpected error: \(err)") }
        }
        XCTAssertNotEqual(try Data(contentsOf: device.iTunesDBURL), initialDBData)
        XCTAssertTrue(try device.readDatabase().tracks.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: device.musicDir.appendingPathComponent("F00/OLD0.mp3").path))
        XCTAssertFalse(fm.fileExists(atPath: device.musicDir.appendingPathComponent("F00/OLD1.mp3").path))
    }
}

private struct OrderTestMedia: SyncMediaServices {
    func decodeImage(at url: URL) -> PixelBuffer? { ReferenceTests.referenceImage(width: 10, height: 10) }
    func cachedAAC(for track: LibraryTrack, cacheDir: URL) async throws -> URL { URL(fileURLWithPath: track.path) }
    func cachedIPodVideo(for track: LibraryTrack, cacheDir: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { URL(fileURLWithPath: track.path) }
    func mergeAudiobook(chapters: [AudiobookChapter], to destination: URL) async throws {}
}

private struct MissingTranscodeOutput: SyncMediaServices {
    func decodeImage(at url: URL) -> PixelBuffer? { nil }
    func cachedAAC(for track: LibraryTrack, cacheDir: URL) async throws -> URL {
        cacheDir.appendingPathComponent("missing-output.m4a")
    }
    func cachedIPodVideo(for track: LibraryTrack, cacheDir: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { URL(fileURLWithPath: track.path) }
    func mergeAudiobook(chapters: [AudiobookChapter], to destination: URL) async throws {}
}
