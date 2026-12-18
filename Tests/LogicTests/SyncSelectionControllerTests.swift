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

extension SyncSelectionControllerTests {
    @MainActor
    func testConnectedEditSupersedesFailedOfflineReplayAfterRestart() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let ids = try library.open(["One", "Two"]).map { $0.id.uuidString }
        let loaded = try XCTUnwrap(library.session.loaded)
        let device = try manualDevice(at: library.base.appendingPathComponent("Device"))
        let controller = SyncSelectionController(options: DevicePageCache())
        controller.updateLibrary(loaded)
        controller.setIncluded(true, trackIDs: ids)
        try await controller.flush()

        let moved = library.base.appendingPathComponent("unavailable")
        try FileManager.default.moveItem(at: device.controlDir, to: moved)
        controller.setConnectedDevices([device])
        do {
            try await controller.flush()
            XCTFail("The device cannot accept the offline choices")
        } catch is LibraryStorageError {}
        try FileManager.default.moveItem(at: moved, to: device.controlDir)
        controller.setIncluded(false, trackIDs: [ids[0]])
        try await controller.flush(for: device)
        let restored = SyncSelectionController(options: DevicePageCache())
        restored.updateLibrary(loaded)
        restored.setConnectedDevices([device])
        try await restored.flush()
        _ = await restored.preparation?.value
        XCTAssertFalse(restored.isIncluded(trackID: ids[0]))
        XCTAssertTrue(restored.isIncluded(trackID: ids[1]))
    }

    @MainActor
    func testSwitchingToAutomaticDropsChoicesStillWaitingToBeReplayed() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let id = try library.open(["One"])[0].id.uuidString
        let loaded = try XCTUnwrap(library.session.loaded)
        let device = try manualDevice(at: library.base.appendingPathComponent("Device"))
        let options = DevicePageCache()
        let controller = SyncSelectionController(options: options)
        controller.updateLibrary(loaded)
        controller.setIncluded(false, trackIDs: [id])
        try await controller.flush()
        let moved = library.base.appendingPathComponent("unavailable")
        try FileManager.default.moveItem(at: device.controlDir, to: moved)
        controller.setConnectedDevices([device])
        do {
            try await controller.flush()
            XCTFail("The device cannot accept the offline choices")
        } catch is LibraryStorageError {}
        try FileManager.default.moveItem(at: moved, to: device.controlDir)

        controller.resetToAutomatic(for: device)
        try await controller.flush()
        try await options.flush(device)
        let restored = SyncSelectionController(options: DevicePageCache())
        restored.updateLibrary(loaded)
        restored.setConnectedDevices([device])
        try await restored.flush()
        _ = await restored.preparation?.value
        XCTAssertFalse(restored.isManual)
        XCTAssertTrue(restored.isIncluded(trackID: id))
    }

    @MainActor
    func testOfflineSaveFailureIsReportedAndRetryable() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let id = try library.open(["One"])[0].id.uuidString
        let loaded = try XCTUnwrap(library.session.loaded)
        let controller = SyncSelectionController(options: DevicePageCache())
        controller.updateLibrary(loaded)
        controller.setIncluded(false, trackIDs: [id])
        let control = library.base.appendingPathComponent("iPod/iPod_Control")
        let moved = library.base.appendingPathComponent("unavailable")
        try FileManager.default.moveItem(at: control, to: moved)
        do {
            try await controller.flush()
            XCTFail("The library is unavailable")
        } catch is LibraryStorageError {}
        try FileManager.default.moveItem(at: moved, to: control)
        try await controller.flush()
        let restored = SyncSelectionController(options: DevicePageCache())
        restored.updateLibrary(loaded)
        try await restored.flush()
        XCTAssertFalse(restored.isIncluded(trackID: id))
    }

    @MainActor
    func testOfflineChoicesSurviveRestartAndMergeOnlyOnce() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let tracks = try library.open(["One", "Two", "Three"])
        let ids = tracks.map { $0.id.uuidString }
        let loaded = try XCTUnwrap(library.session.loaded)
        let first = SyncSelectionController(options: DevicePageCache())
        first.updateLibrary(loaded)
        first.setIncluded(false, trackIDs: [ids[0], ids[1]])
        first.setIncluded(true, trackIDs: [ids[1]])
        try await first.flush()
        XCTAssertFalse(first.isIncluded(trackID: ids[0]))
        XCTAssertTrue(first.isIncluded(trackID: ids[1]))

        let restored = SyncSelectionController(options: DevicePageCache())
        restored.updateLibrary(loaded)
        try await restored.flush()
        XCTAssertFalse(restored.isIncluded(trackID: ids[0]))
        let a = try manualDevice(at: library.base.appendingPathComponent("A"))
        let b = try manualDevice(at: library.base.appendingPathComponent("B"))
        restored.setConnectedDevices([a, b])
        try await restored.flush()
        XCTAssertFalse(restored.isIncluded(trackID: ids[0]))
        XCTAssertTrue(restored.isIncluded(trackID: ids[1]))
        XCTAssertFalse(restored.isIncluded(trackID: ids[2]), "Preserve the iPod's other manual choices")
        restored.setConnectedDevices([])
        try await restored.flush()
        XCTAssertFalse(restored.isIncluded(trackID: ids[2]))
        restored.setConnectedDevices([b])
        try await restored.flush()
        XCTAssertFalse(restored.isIncluded(trackID: ids[1]))
        XCTAssertTrue(try SyncSelectionStore.read(from: b.mountPoint).entries.isEmpty)
    }

    @MainActor
    func testOfflineExclusionBeforeLibraryLoadsOnAutomaticDevice() async throws {
        let library = try TestLibrary()
        defer { library.remove() }
        let tracks = try library.open(["One", "Two"])
        let loaded = try XCTUnwrap(library.session.loaded)
        let first = SyncSelectionController(options: DevicePageCache())
        first.updateLibrary(loaded)
        first.setIncluded(false, trackIDs: [tracks[0].id.uuidString])
        try await first.flush()
        let url = library.base.appendingPathComponent("Automatic")
        try IPodDevice.createSimulatedIPod(at: url)
        let device = try XCTUnwrap(IPodDevice.detect(volume: url, simulated: true))
        let controller = SyncSelectionController(options: DevicePageCache())
        controller.setConnectedDevices([device])
        controller.updateLibrary(loaded)
        try await controller.flush()
        XCTAssertTrue(controller.isManual)
        XCTAssertFalse(controller.isIncluded(trackID: tracks[0].id.uuidString))
        XCTAssertTrue(controller.isIncluded(trackID: tracks[1].id.uuidString))
        let reopened = SyncSelectionController(options: DevicePageCache())
        reopened.updateLibrary(loaded)
        reopened.setConnectedDevices([device])
        try await reopened.flush()
        _ = await reopened.preparation?.value
        XCTAssertTrue(reopened.isManual)
        XCTAssertFalse(reopened.isIncluded(trackID: tracks[0].id.uuidString))
    }
}
