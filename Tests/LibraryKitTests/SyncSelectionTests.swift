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
