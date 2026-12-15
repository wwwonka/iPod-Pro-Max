import XCTest
@testable import LibraryKit

final class SyncSelectionTests: XCTestCase {
    private func target(
        _ name: String,
        artist: String = "Artist",
        fp: String? = nil,
        rel: String? = nil
    ) -> SyncSelectionTarget {
        SyncSelectionTarget(
            trackID: UUID(),
            audioFingerprint: fp ?? "audio:sha256:100:\(name)",
            fileFingerprint: "file:sha256:\(name)",
            title: name,
            artist: artist,
            relativePath: rel ?? "Artist/Album/\(name).mp3"
        )
    }

    func testAutomaticDefaultsAllTracksIncludedAndFirstUncheckEntersManualMode() {
        let t1 = target("01")
        let t2 = target("02")
        let t3 = target("03")
        let all = [t1, t2, t3]

        var doc = SyncSelectionDocument()
        var manual = false

        let autoIndex = SyncSelectionRules.makeIndex(document: doc, manual: manual)
        XCTAssertEqual(autoIndex.state(for: all), .all)

        // First uncheck flips automatic -> manual and materializes t2, t3 as included.
        SyncSelectionRules.setIncluded(false, for: [t1], allLibraryTracks: all, document: &doc, manual: &manual)
        XCTAssertTrue(manual)

        let manualIndex = SyncSelectionRules.makeIndex(document: doc, manual: manual)
        XCTAssertFalse(manualIndex.isIncluded(t1))
        XCTAssertTrue(manualIndex.isIncluded(t2))
        XCTAssertTrue(manualIndex.isIncluded(t3))
        XCTAssertEqual(manualIndex.state(for: all), .partial)

        // Newly added track arrives unchecked in manual mode without altering existing ones.
        let t4 = target("04")
        XCTAssertFalse(manualIndex.isIncluded(t4))

        // Checking remaining -> partial becomes all cleanly.
        SyncSelectionRules.setIncluded(true, for: [t1], allLibraryTracks: all, document: &doc, manual: &manual)
        let afterRecheck = SyncSelectionRules.makeIndex(document: doc, manual: manual)
        XCTAssertEqual(afterRecheck.state(for: all), .all)
        XCTAssertFalse(afterRecheck.isIncluded(t4))

        // Unchecking all -> .none.
        SyncSelectionRules.setIncluded(false, for: all, allLibraryTracks: all, document: &doc, manual: &manual)
        let allOff = SyncSelectionRules.makeIndex(document: doc, manual: manual)
        XCTAssertEqual(allOff.state(for: all), .none)
    }

    func testResetToAutomaticClearsOverridesAndIncludesFutureTracks() {
        let t1 = target("01")
        let t2 = target("02")
        var doc = SyncSelectionDocument()
        var manual = false
        SyncSelectionRules.setIncluded(false, for: [t1], allLibraryTracks: [t1, t2], document: &doc, manual: &manual)
        XCTAssertTrue(manual)
        XCTAssertFalse(doc.entries.isEmpty)

        SyncSelectionRules.resetToAutomatic(document: &doc, manual: &manual)
        XCTAssertFalse(manual)
        XCTAssertTrue(doc.entries.isEmpty)

        let index = SyncSelectionRules.makeIndex(document: doc, manual: manual)
        XCTAssertTrue(index.isIncluded(t1))
        XCTAssertTrue(index.isIncluded(target("brand-new")))
    }

    func testStoreRoundTripAndRelocatedFileFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-syncsel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("iPod_Control"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t1 = target("01", fp: "audio:sha256:42:abc", rel: "Old/01.mp3")
        let t2 = target("02", fp: "audio:sha256:42:def", rel: "Old/02.mp3")
        var doc = SyncSelectionDocument()
        var manual = false
        SyncSelectionRules.setIncluded(false, for: [t1], allLibraryTracks: [t1, t2], document: &doc, manual: &manual)

        try SyncSelectionStore.write(doc, to: dir)
        let loaded = try SyncSelectionStore.read(from: dir)
        XCTAssertEqual(loaded.entries.count, doc.entries.count)

        // Move/rename file on host and rewrite its tags (different fileFingerprint & path), same audioFingerprint -> still excluded.
        var movedWithSameAudio = t1
        movedWithSameAudio.relativePath = "New/Renamed.mp3"
        movedWithSameAudio.fileFingerprint = "file:sha256:retagged"
        let index = SyncSelectionRules.makeIndex(document: loaded, manual: manual)
        XCTAssertFalse(index.isIncluded(movedWithSameAudio))
        XCTAssertTrue(index.isIncluded(t2))
    }
}

extension SyncSelectionTests {
    func testUnfingerprintedNamesakesUseDistinctPathsAndRejectAmbiguousLegacyMetadata() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("iPod_Control"), withIntermediateDirectories: true)
        let store = PortableLibraryStore(root: root, hostID: "host")
        let folder = root.appendingPathComponent("Music")
        _ = try store.register(name: "Mac", musicFolder: root)
        try store.updateCurrentHost { $0.sources.append(KnownSource(path: folder.path)) }
        let a = LibraryTrack(path: folder.path + "/a/song.mp3", title: "Song", artist: "Artist", fileSize: 1, fileExtension: "mp3")
        var b = a
        b.id = UUID()
        b.path = folder.path + "/b/song.mp3"
        let catalog = await SyncSelectionCatalog.prepare(tracks: [a, b], store: store)
        var doc = SyncSelectionDocument(), manual = true
        catalog.setIncluded(true, ids: [a.id], document: &doc, manual: &manual)
        XCTAssertEqual(doc.entries.map(\.audioFingerprint), ["rel:a/song.mp3"])
        let index = SyncSelectionRules.Index(document: doc, manual: manual)
        XCTAssertTrue(catalog.isIncluded(a.id, in: index))
        XCTAssertFalse(catalog.isIncluded(b.id, in: index))

        let legacy = SyncSelectionDocument(entries: [.init(audioFingerprint: "meta:song|artist",
            title: "Song", artist: "Artist", included: true)])
        let old = SyncSelectionRules.Index(document: legacy, manual: true)
        XCTAssertFalse(catalog.isIncluded(a.id, in: old))
        XCTAssertFalse(catalog.isIncluded(b.id, in: old))
        let unique = await SyncSelectionCatalog.prepare(tracks: [a], store: store)
        XCTAssertTrue(unique.isIncluded(a.id, in: old))
    }

    func testNoKnownRootOrFingerprintKeepsNamesakesSeparateByLocalID() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PortableLibraryStore(root: root, hostID: "unknown")
        let a = LibraryTrack(path: "/a/song.mp3", title: "Song", fileSize: 1, fileExtension: "mp3")
        var b = a
        b.id = UUID()
        b.path = "/b/song.mp3"
        let catalog = await SyncSelectionCatalog.prepare(tracks: [a, b], store: store)
        var doc = SyncSelectionDocument(), manual = true
        catalog.setIncluded(true, ids: [a.id], document: &doc, manual: &manual)
        let index = SyncSelectionRules.Index(document: doc, manual: manual)
        XCTAssertTrue(catalog.isIncluded(a.id, in: index))
        XCTAssertFalse(catalog.isIncluded(b.id, in: index))
        XCTAssertNil(doc.entries.first?.relativePath)
    }

    func testFingerprintMismatchNeverInheritsSelectionFromReusedPath() {
        let original = target("Song", fp: "audio:original")
        var replacement = original
        replacement.audioFingerprint = "audio:replacement"
        let doc = SyncSelectionDocument(entries: [.init(audioFingerprint: "audio:original",
            title: original.title, artist: original.artist, relativePath: original.relativePath, included: true)])
        XCTAssertFalse(SyncSelectionRules.Index(document: doc, manual: true).isIncluded(replacement))
    }
}
