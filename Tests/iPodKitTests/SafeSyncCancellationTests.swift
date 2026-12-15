import Foundation
import XCTest
@testable import iPodKit
import LibraryKit

/// Verifies that whatever the moment a full sync is cancelled or encounters a write failure,
/// every file listed by `iTunesDB` on the iPod exists on disk (and `Play Counts` / `ArtworkDB`
/// are not destroyed before a replacement `iTunesDB` commits).
final class SafeSyncCancellationTests: XCTestCase {
    private struct SeededFixture {
        let base: URL
        let device: IPodDevice
        let artDir: URL
        let transcodeDir: URL
        let photoDir: URL
        let keptTrack: LibraryTrack
        let newTracks: [LibraryTrack]
        let removedDBIDs: [UInt64]
        let initialRecord: DeviceSyncRecord
        let initialDBData: Data
        let initialArtworkDBData: Data
        let initialPlayCountsData: Data
    }

    private func makeSeededFixture() async throws -> SeededFixture {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("safe-sync-cancel-\(UUID())", isDirectory: true)
        let mount = base.appendingPathComponent("mount", isDirectory: true)
        try IPodDevice.createSimulatedIPod(at: mount)
        let device = try XCTUnwrap(IPodDevice.detect(volume: mount, simulated: true))
        let artDir = base.appendingPathComponent("art", isDirectory: true)
        let transcodeDir = base.appendingPathComponent("transcodes", isDirectory: true)
        let photoDir = base.appendingPathComponent("photos", isDirectory: true)
        try fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        try Data([0xAA, 0xBB]).write(to: artDir.appendingPathComponent("cover-keep.jpg"))
        try Data([0xCC, 0xDD]).write(to: artDir.appendingPathComponent("cover-old.jpg"))
        try Data([0xEE, 0xFF]).write(to: artDir.appendingPathComponent("cover-new.jpg"))

        let keepSrc = base.appendingPathComponent("keep.mp3")
        let old1Src = base.appendingPathComponent("old1.mp3")
        let old2Src = base.appendingPathComponent("old2.mp3")
        let new1Src = base.appendingPathComponent("new1.mp3")
        let new2Src = base.appendingPathComponent("new2.mp3")
        for (url, byte) in [(keepSrc, UInt8(1)), (old1Src, 2), (old2Src, 3), (new1Src, 4), (new2Src, 5)] {
            try Data([byte, byte, byte]).write(to: url)
        }

        var keepTrack = LibraryTrack(path: keepSrc.path, title: "Keep Me", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        keepTrack.artworkKey = "cover-keep"
        var old1Track = LibraryTrack(path: old1Src.path, title: "Old One", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        old1Track.artworkKey = "cover-old"
        var old2Track = LibraryTrack(path: old2Src.path, title: "Old Two", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        old2Track.artworkKey = "cover-old"

        var seedOptions = SyncOptions()
        seedOptions.additiveOnly = false
        seedOptions.writeArtwork = true
        seedOptions.syncPhotos = false
        seedOptions.syncPodcasts = false

        let seedRequest = SyncRequest(
            device: device,
            record: DeviceSyncRecord(deviceID: device.id, deviceName: "Test iPod"),
            tracks: [keepTrack, old1Track, old2Track],
            playlists: [LibraryPlaylist(name: "Seed Mix", trackIDs: [keepTrack.id, old1Track.id])],
            shows: [],
            artworkDir: artDir,
            transcodeDir: transcodeDir,
            photoCacheDir: photoDir,
            photoSelection: PhotoSelection(),
            options: seedOptions,
            media: SafeCancelMedia()
        )
        let seedResult = try await SyncEngine(request: seedRequest) { _ in }.run()
        try makePlayCountsFile(entryCount: 3).write(to: device.playCountsURL)

        var new1 = LibraryTrack(path: new1Src.path, title: "New One", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        new1.artworkKey = "cover-new"
        var new2 = LibraryTrack(path: new2Src.path, title: "New Two", artist: "Artist", fileSize: 3, fileExtension: "mp3")
        new2.artworkKey = "cover-new"

        return SeededFixture(
            base: base,
            device: device,
            artDir: artDir,
            transcodeDir: transcodeDir,
            photoDir: photoDir,
            keptTrack: keepTrack,
            newTracks: [new1, new2],
            removedDBIDs: [
                try XCTUnwrap(seedResult.record.trackDBIDs[old1Track.id]),
                try XCTUnwrap(seedResult.record.trackDBIDs[old2Track.id]),
            ],
            initialRecord: seedResult.record,
            initialDBData: try Data(contentsOf: device.iTunesDBURL),
            initialArtworkDBData: try Data(contentsOf: device.artworkDBURL),
            initialPlayCountsData: try Data(contentsOf: device.playCountsURL)
        )
    }

    private func makeRequest(_ f: SeededFixture) -> SyncRequest {
        var options = SyncOptions()
        options.additiveOnly = false
        options.writeArtwork = true
        options.syncPhotos = false
        options.syncPodcasts = false
        return SyncRequest(
            device: f.device,
            record: f.initialRecord,
            tracks: [f.keptTrack] + f.newTracks,
            playlists: [LibraryPlaylist(name: "Updated Mix", trackIDs: [f.keptTrack.id] + f.newTracks.map(\.id))],
            shows: [],
            artworkDir: f.artDir,
            transcodeDir: f.transcodeDir,
            photoCacheDir: f.photoDir,
            photoSelection: PhotoSelection(),
            options: options,
            media: SafeCancelMedia()
        )
    }

    private func assertAllListedFilesExist(on device: IPodDevice, context: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let db = try device.readDatabase()
        for track in db.tracks {
            let url = try XCTUnwrap(track.fileURL(mountPoint: device.mountPoint), "\(context): missing path for \(track.title ?? "")", file: file, line: line)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: url.path),
                "\(context): iTunesDB lists \(track.title ?? "") at \(url.lastPathComponent), but file was deleted",
                file: file,
                line: line
            )
        }
    }

    private func assertConsistentAfterAbortedSync(
        _ f: SeededFixture,
        context: String,
        allowArtworkRebuildInProgress: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try assertAllListedFilesExist(on: f.device, context: context, file: file, line: line)
        let currentDB = try Data(contentsOf: f.device.iTunesDBURL)
        if currentDB == f.initialDBData {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: f.device.playCountsURL.path),
                "\(context): Play Counts was deleted even though iTunesDB did not commit",
                file: file,
                line: line
            )
            if !allowArtworkRebuildInProgress {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: f.device.artworkDBURL.path),
                    "\(context): ArtworkDB was deleted even though iTunesDB did not commit",
                    file: file,
                    line: line
                )
            }
        }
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
            w.u32(2)
            w.u32(0)
            w.u32(0)
            w.u32(80)
            w.padTo(length: 28, from: s)
        }
        return w.data
    }

    // MARK: - Cancel at each step

    func testCancelAtReadingAndPlanningHoldsInvariant() async throws {
        for phase in ["Reading iPod", "Planning"] {
            let f = try await makeSeededFixture()
            defer { try? FileManager.default.removeItem(at: f.base) }
            let req = makeRequest(f)
            let task = Task.detached {
                try await SyncEngine(request: req) { prog in
                    if prog.phase == phase {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }.run()
            }
            do {
                _ = try await task.value
                XCTFail("Expected cancellation at \(phase)")
            } catch SyncError.cancelled {}
            try assertConsistentAfterAbortedSync(f, context: "cancel at \(phase)")
        }
    }

    func testCancelAtRemovingHoldsInvariant() async throws {
        for targetFraction in [0.0, 0.5] {
            let f = try await makeSeededFixture()
            defer { try? FileManager.default.removeItem(at: f.base) }
            let req = makeRequest(f)
            let task = Task.detached {
                try await SyncEngine(request: req) { prog in
                    if prog.phase == "Removing" && prog.fraction == targetFraction {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }.run()
            }
            do {
                _ = try await task.value
            } catch SyncError.cancelled {}
            try assertConsistentAfterAbortedSync(f, context: "cancel at Removing (\(targetFraction))")
        }
    }

    func testCancelAtCopyingHoldsInvariant() async throws {
        for item in [1, 2] {
            let f = try await makeSeededFixture()
            defer { try? FileManager.default.removeItem(at: f.base) }
            let req = makeRequest(f)
            let task = Task.detached {
                try await SyncEngine(request: req) { prog in
                    if prog.phase == "Copying" && prog.item == item {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }.run()
            }
            do {
                _ = try await task.value
                XCTFail("Expected cancellation at Copying item \(item)")
            } catch SyncError.cancelled {}
            try assertConsistentAfterAbortedSync(f, context: "cancel at Copying item \(item)")
        }
    }

    func testCancelAtPlaylistsAndArtworkHoldsInvariant() async throws {
        let triggers: [(String, @Sendable (SyncProgress) -> Bool)] = [
            ("Playlists", { $0.phase == "Playlists" }),
            ("Artwork start", { $0.phase == "Artwork" && $0.fraction == 0 }),
            ("Artwork progress", { $0.phase == "Artwork" && $0.detail.hasSuffix("covers") }),
        ]
        for (label, shouldCancel) in triggers {
            let f = try await makeSeededFixture()
            defer { try? FileManager.default.removeItem(at: f.base) }
            let req = makeRequest(f)
            let task = Task.detached {
                try await SyncEngine(request: req) { prog in
                    if shouldCancel(prog) {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }.run()
            }
            do {
                _ = try await task.value
                XCTFail("Expected cancellation at \(label)")
            } catch SyncError.cancelled {}
            try assertConsistentAfterAbortedSync(
                f,
                context: "cancel at \(label)",
                allowArtworkRebuildInProgress: label == "Artwork progress"
            )
        }
    }

    // MARK: - Fail a write at each step

    func testFailWriteDuringCopyingHoldsInvariant() async throws {
        let f = try await makeSeededFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        var req = makeRequest(f)
        // Force a SyncError.writeFailed during Copying via a failing AAC transcode.
        req.tracks = req.tracks.map { t in
            var copy = t
            if copy.title.hasPrefix("New") { copy.fileExtension = "flac" }
            return copy
        }
        req.media = FailingCopyMedia()
        do {
            _ = try await SyncEngine(request: req) { _ in }.run()
            XCTFail("Expected SyncError.writeFailed during Copying")
        } catch SyncError.writeFailed {}
        try assertConsistentAfterAbortedSync(f, context: "fail write during Copying")
    }

    func testFailWriteDuringArtworkHoldsInvariant() async throws {
        let f = try await makeSeededFixture()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.device.artworkDir.path)
            try? FileManager.default.removeItem(at: f.base)
        }
        let artworkDir = f.device.artworkDir
        let req = makeRequest(f)
        do {
            _ = try await SyncEngine(request: req) { prog in
                if prog.phase == "Playlists" {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: artworkDir.path)
                }
            }.run()
            XCTFail("Expected artwork write failure")
        } catch {}
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: artworkDir.path)
        try assertConsistentAfterAbortedSync(f, context: "fail write during Artwork")
    }

    func testFailWriteDuringCommitDatabaseHoldsInvariant() async throws {
        let f = try await makeSeededFixture()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.device.iTunesDir.path)
            try? FileManager.default.removeItem(at: f.base)
        }
        let iTunesDir = f.device.iTunesDir
        let req = makeRequest(f)
        do {
            _ = try await SyncEngine(request: req) { prog in
                if prog.phase == "Finishing" {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: iTunesDir.path)
                }
            }.run()
            XCTFail("Expected iTunesDB commit failure")
        } catch {}
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: iTunesDir.path)
        try assertConsistentAfterAbortedSync(f, context: "fail write during Finishing")
    }

    func testCancelDuringCopyingCleansUpNewFilesButKeepsFilesTheAppDidNotCopy() async throws {
        let f = try await makeSeededFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        // A file no database lists: it may be the user's, so no sync may delete it.
        let unknown = f.device.musicDir.appendingPathComponent("F00/ORPH.mp3")
        try Data([9, 9, 9]).write(to: unknown)

        let req = makeRequest(f)
        let task = Task.detached {
            try await SyncEngine(request: req) { prog in
                if prog.phase == "Copying" && prog.item == 2 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }.run()
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation at Copying item 2")
        } catch SyncError.cancelled {}

        // The kept song and the unknown file remain; the new song already copied is rolled back.
        let fm = FileManager.default
        let files = (fm.enumerator(at: f.device.musicDir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { !$0.hasDirectoryPath && !$0.lastPathComponent.hasPrefix(".") }
        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: unknown.path))

        _ = try await SyncEngine(request: req) { _ in }.run()
        XCTAssertTrue(fm.fileExists(atPath: unknown.path), "a complete sync keeps it too")
    }

    func testPlayCountsCrashWindowDoesNotDoubleApplyOrMisassign() async throws {
        let f = try await makeSeededFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }

        // 1. Run a sync that merges Play Counts (+2 plays for all 3 tracks) and removes Old One & Old Two.
        let playCountsData = f.initialPlayCountsData
        var req = makeRequest(f)
        req.options.writeArtwork = false
        let res1 = try await SyncEngine(request: req) { _ in }.run()
        let keptDBID = try XCTUnwrap(res1.record.trackDBIDs[f.keptTrack.id])
        let dbAfterFirst = try f.device.readDatabase()
        XCTAssertEqual(dbAfterFirst.track(dbid: keptDBID)?.playCount, 2)

        // 2. Simulate stopping right after iTunesDB commit and before removing Play Counts:
        //    the stale Play Counts + PlayCountsPending receipt matching the committed iTunesDB remain on disk.
        let committedDBData = try Data(contentsOf: f.device.iTunesDBURL)
        try playCountsData.write(to: f.device.playCountsURL)
        let pending = SyncDeviceWriter.PlayCountsPending(
            playCountsSHA1: SyncDeviceWriter.sha1Hex(playCountsData),
            expectedDBSHA1: SyncDeviceWriter.sha1Hex(committedDBData)
        )
        try JSONEncoder().encode(pending).write(to: f.device.playCountsPendingURL)

        var nextReq = makeRequest(f)
        nextReq.record = res1.record
        nextReq.options.writeArtwork = false
        let res2 = try await SyncEngine(request: nextReq) { _ in }.run()
        XCTAssertTrue(res2.trackStats.isEmpty)
        let dbAfterSecond = try f.device.readDatabase()
        XCTAssertEqual(dbAfterSecond.track(dbid: keptDBID)?.playCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.device.playCountsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.device.playCountsPendingURL.path))
    }

    func testTightSpacePlanStillCountsFreedBytesFromRemovals() throws {
        var oldTrack = IPodTrack(dbid: 0x5001)
        oldTrack.fileSize = 80 * 1024 * 1024
        let newTrack = LibraryTrack(path: "/tmp/new.mp3", title: "New", fileSize: 60 * 1024 * 1024, fileExtension: "mp3")
        let plan = SyncPlanner.build(
            tracks: [.init(track: newTrack, sourceExists: true, onDevice: nil, needsLyricsFix: false)],
            episodes: [],
            deviceTracks: [oldTrack],
            record: DeviceSyncRecord(deviceID: "dev", deviceName: "Test"),
            options: SyncOptions(),
            photoBytes: nil
        )
        // 40 MB free < 60 MB + 48 MB margin, but 40 MB + 80 MB freed >= 108 MB.
        XCTAssertNoThrow(try plan.checkSpace(.init(total: 500 * 1024 * 1024, free: 40 * 1024 * 1024)))
    }
}

private struct SafeCancelMedia: SyncMediaServices {
    func decodeImage(at url: URL) -> PixelBuffer? { ReferenceTests.referenceImage(width: 8, height: 8) }
    func cachedAAC(for track: LibraryTrack, cacheDir: URL) async throws -> URL { URL(fileURLWithPath: track.path) }
    func cachedIPodVideo(for track: LibraryTrack, cacheDir: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { URL(fileURLWithPath: track.path) }
    func mergeAudiobook(chapters: [AudiobookChapter], to destination: URL) async throws {}
}

private struct FailingCopyMedia: SyncMediaServices {
    func decodeImage(at url: URL) -> PixelBuffer? { nil }
    func cachedAAC(for track: LibraryTrack, cacheDir: URL) async throws -> URL {
        throw SyncError.writeFailed("simulated disk write failure")
    }
    func cachedIPodVideo(for track: LibraryTrack, cacheDir: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { URL(fileURLWithPath: track.path) }
    func mergeAudiobook(chapters: [AudiobookChapter], to destination: URL) async throws {}
}
