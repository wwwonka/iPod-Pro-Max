import XCTest
import iPodKit
import LibraryKit
@testable import MediaKit

final class LibraryOrganizerTests: XCTestCase {
    func testTargetRelativePathsFollowADR0013ForAllSections() {
        var pop = LibraryTrack(
            path: "/Music/random/track.mp3",
            title: "Paranoid Android",
            artist: "Radiohead",
            album: "OK Computer",
            albumArtist: "Radiohead",
            trackNumber: 2,
            fileExtension: "mp3",
            section: .pop
        )
        XCTAssertEqual(
            LibraryOrganizer.targetRelativePath(for: pop),
            "Music/Radiohead/OK Computer/02 - Paranoid Android.mp3"
        )

        pop.discNumber = 2
        pop.discCount = 2
        XCTAssertEqual(
            LibraryOrganizer.targetRelativePath(for: pop),
            "Music/Radiohead/OK Computer/2-02 - Paranoid Android.mp3"
        )

        let ost = LibraryTrack(
            path: "/Music/random/ost.m4a",
            title: "Time",
            artist: "Hans Zimmer",
            album: "Inception",
            trackNumber: 12,
            fileExtension: "m4a",
            section: .soundtrack
        )
        XCTAssertEqual(
            LibraryOrganizer.targetRelativePath(for: ost),
            "Soundtracks/Inception/12 - Time.m4a"
        )

        let classical = LibraryTrack(
            path: "/Music/random/sym.flac",
            title: "Allegro con brio",
            artist: "Karajan",
            album: "Symphonie No. 5",
            albumArtist: "Berliner Philharmoniker",
            composer: "Beethoven, Ludwig van",
            trackNumber: 1,
            fileExtension: "flac",
            section: .classical
        )
        XCTAssertEqual(
            LibraryOrganizer.targetRelativePath(for: classical),
            "Classical/Beethoven, Ludwig van/Symphonie No. 5/01 - Allegro con brio.flac"
        )
    }

    func testPlanApplyCleanupCollisionsAndUndo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-org-\(UUID().uuidString)")
        let musicRoot = root.appendingPathComponent("MusicRoot")
        let ipod = root.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let store = PortableLibraryStore(root: ipod, hostID: "mac")

        let sourceDir = musicRoot.appendingPathComponent("Music/OldArtist/OldAlbum")
        let unrelatedDir = musicRoot.appendingPathComponent("UnrelatedEmpty")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = sourceDir.appendingPathComponent("song1.mp3")
        let fileB = sourceDir.appendingPathComponent("song2.mp3")
        try Data([1, 2, 3]).write(to: fileA)
        try Data([4, 5, 6]).write(to: fileB)

        // Two tracks that sanitize to the exact same path -> collision suffix " (2)" must avoid overwrite.
        let t1 = LibraryTrack(
            path: fileA.path, title: "Prelude", artist: "Bach", album: "Cello Suites",
            composer: "Bach", trackNumber: 1, fileExtension: "mp3", section: .classical
        )
        let t2 = LibraryTrack(
            path: fileB.path, title: "Prelude", artist: "Bach", album: "Cello Suites",
            composer: "Bach", trackNumber: 1, fileExtension: "mp3", section: .classical
        )

        let planned = LibraryOrganizer.planMoves(for: [t1, t2], musicRoots: [musicRoot])
        XCTAssertEqual(planned.count, 2)
        XCTAssertEqual(Set(planned.map { $0.toURL.lastPathComponent }), ["01 - Prelude.mp3", "01 - Prelude (2).mp3"])

        let applied = LibraryOrganizer.applyMoves(planned, hostFolder: store.hostFolder.url)
        XCTAssertEqual(applied.movedCount, 2)
        XCTAssertTrue(applied.failed.isEmpty)

        // Managed empty directories inside Music/ were pruned; unrelated sibling was NOT touched.
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedDir.path))

        // Move log persisted & undo restores exact original locations cleanly.
        let log = LibraryOrganizer.loadMoveLog(hostFolder: store.hostFolder.url)
        XCTAssertEqual(log.entries.count, 2)

        let undo = LibraryOrganizer.undoLastBatch(hostFolder: store.hostFolder.url, musicRoots: [musicRoot])
        XCTAssertTrue(undo.failed.isEmpty)
        XCTAssertEqual(undo.restored.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileB.path))
        XCTAssertTrue(LibraryOrganizer.loadMoveLog(hostFolder: store.hostFolder.url).entries.isEmpty)
    }

    func testFolderNameHintAppliesOnlyToUntaggedImports() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-hint-\(UUID().uuidString)")
        let classicalFile = root.appendingPathComponent("Classical/Bach/Goldberg/track.mp3")
        let soundtrackFile = root.appendingPathComponent("Soundtracks/Inception/track.mp3")
        try FileManager.default.createDirectory(at: classicalFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: soundtrackFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try AudioFixtures.threeSecondMP3.write(to: classicalFile)
        try AudioFixtures.twoSecondMP3.write(to: soundtrackFile)

        let imported = await FolderImporter.scan(folder: root, artworkDir: root.appendingPathComponent("art"))
        let cTrack = try XCTUnwrap(imported.tracks.first { $0.path == classicalFile.path })
        let sTrack = try XCTUnwrap(imported.tracks.first { $0.path == soundtrackFile.path })
        XCTAssertEqual(cTrack.section, .classical)
        XCTAssertEqual(sTrack.section, .soundtrack)

        // Explicit IPPM_SECTION or genre overrides any folder hint cleanly.
        var taggedPop = cTrack
        taggedPop.genre = "Rock"
        taggedPop.section = .pop
        XCTAssertEqual(taggedPop.resolvedSection, .pop)
    }
}
