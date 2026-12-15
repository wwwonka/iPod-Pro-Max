import XCTest
import LibraryKit
import iPodKit
@testable import AppLogic

final class SyncSelectionControllerTests: XCTestCase {
    private func manualDevice(at url: URL) throws -> IPodDevice {
        try IPodDevice.createSimulatedIPod(at: url)
        var options = DeviceOptions()
        options.manualSyncSelection = true
        try DeviceDataFolder(mountPoint: url).write(options, to: DeviceOptions.fileName)
        return try XCTUnwrap(IPodDevice.detect(volume: url, simulated: true))
    }

    @MainActor
    func testManualDropOnBThenReconnectAndChangeRootLeavesAIntact() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try manualDevice(at: root.appendingPathComponent("A"))
        let b = try manualDevice(at: root.appendingPathComponent("B"))
        let store = PortableLibraryStore(root: a.mountPoint, hostID: "host")
        let music = root.appendingPathComponent("Music")
        _ = try store.register(name: "Mac", musicFolder: music)
        var song = LibraryTrack(path: music.path + "/album/song.mp3", title: "Song", fileSize: 1,
                                fileExtension: "mp3", audioFingerprint: "audio:one")
        var other = song
        other.id = UUID()
        other.audioFingerprint = nil
        other.path = music.path + "/second/song.mp3"
        let controller = SyncSelectionController(options: DevicePageCache())
        func refresh() {
            controller.updateLibrary(LoadedPortableLibrary(store: store,
                cache: PortableLibraryCache(tracks: [song, other]), configured: true))
        }
        refresh()
        controller.setConnectedDevices([a, b])
        controller.setIncluded(true, trackIDs: [other.id.uuidString])
        controller.markIncludedFromDrop(trackIDs: [song.id], for: b)
        try await controller.flush()
        let original = try SyncSelectionStore.read(from: a.mountPoint)
        XCTAssertEqual(original.entries.map(\.audioFingerprint), ["rel:second/song.mp3"])
        let saved = try SyncSelectionStore.read(from: b.mountPoint)
        XCTAssertEqual(saved.entries.map(\.relativePath), ["album/song.mp3"])
        XCTAssertEqual(saved.entries.map(\.audioFingerprint), ["audio:one"])

        controller.setConnectedDevices([a])
        let moved = root.appendingPathComponent("Moved")
        _ = try store.register(name: "Mac", musicFolder: moved)
        song.path = moved.path + "/renamed.mp3"
        song.title = "Retagged"
        other.path = moved.path + "/second/song.mp3"
        refresh()
        XCTAssertTrue(controller.isIncluded(trackID: other.id.uuidString), "Keep the published check while reindexing")
        controller.setConnectedDevices([b])
        try await controller.flush()
        let preparation = try XCTUnwrap(controller.preparation)
        let (catalog, index) = try await controller.selectionState(for: b, preparation: preparation)
        XCTAssertTrue(controller.isIncluded(trackID: song.id.uuidString))
        XCTAssertFalse(controller.isIncluded(trackID: other.id.uuidString))
        XCTAssertTrue(catalog.isIncluded(song.id, in: index))
        XCTAssertFalse(catalog.isIncluded(other.id, in: index))
        XCTAssertEqual(catalog.location(for: song.id).relativePath, "renamed.mp3")
        XCTAssertEqual(try SyncSelectionStore.read(from: a.mountPoint), original)

        let anotherHost = PortableLibraryStore(root: a.mountPoint, hostID: "another")
        controller.updateLibrary(LoadedPortableLibrary(store: anotherHost,
            cache: PortableLibraryCache(tracks: []), configured: true))
        XCTAssertFalse(controller.isIncluded(trackID: song.id.uuidString), "Never show the previous host's checks")
    }

    @MainActor
    func testFailedSaveOnADoesNotBlockBAndRemainsRetryable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try manualDevice(at: root.appendingPathComponent("A"))
        let b = try manualDevice(at: root.appendingPathComponent("B"))
        let store = PortableLibraryStore(root: b.mountPoint, hostID: "test")
        let track = LibraryTrack(path: "/song.mp3", title: "Song", fileSize: 1,
                                 fileExtension: "mp3", audioFingerprint: "audio:one")
        let controller = SyncSelectionController(options: DevicePageCache())
        controller.updateLibrary(LoadedPortableLibrary(store: store,
            cache: PortableLibraryCache(tracks: [track]), configured: true))
        controller.setConnectedDevices([a, b])
        let unavailable = root.appendingPathComponent("unavailable")
        try FileManager.default.moveItem(at: a.controlDir, to: unavailable)
        controller.markIncludedFromDrop(trackIDs: [track.id], for: a)
        controller.markIncludedFromDrop(trackIDs: [track.id], for: b)
        do {
            try await controller.flush()
            XCTFail("Global save must report A's unavailable storage")
        } catch is LibraryStorageError {}
        XCTAssertEqual(try SyncSelectionStore.read(from: b.mountPoint).entries.first?.included, true)
        controller.setConnectedDevices([a, b], preferredDeviceID: b.id)
        controller.setIncluded(false, trackIDs: [track.id.uuidString])
        try await controller.flush(for: b)
        XCTAssertEqual(try SyncSelectionStore.read(from: b.mountPoint).entries.first?.included, false)
        try FileManager.default.moveItem(at: unavailable, to: a.controlDir)
        try await controller.flush(for: a)
        XCTAssertEqual(try SyncSelectionStore.read(from: a.mountPoint).entries.first?.included, true)
    }

    @MainActor
    func testFlushDrainsEditEnqueuedByChangeObserver() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let device = try manualDevice(at: root)
        let store = PortableLibraryStore(root: root, hostID: "host")
        let track = LibraryTrack(path: "/song.mp3", title: "Song", fileSize: 1,
                                 fileExtension: "mp3", audioFingerprint: "audio:one")
        let controller = SyncSelectionController(options: DevicePageCache())
        let cache = PortableLibraryCache(tracks: [track])
        controller.updateLibrary(LoadedPortableLibrary(store: store, cache: cache, configured: true))
        controller.setConnectedDevices([device])
        try await controller.flush()
        _ = await controller.preparation?.value
        let id = track.id.uuidString
        let observation = controller.didChange.observe {
            if controller.isIncluded(trackID: id) { controller.setIncluded(false, trackIDs: [id]) }
        }
        defer { observation.cancel() }
        controller.setIncluded(true, trackIDs: [id])
        try await controller.flush()
        XCTAssertEqual(try SyncSelectionStore.read(from: root).entries.first?.included, false)
    }
}
