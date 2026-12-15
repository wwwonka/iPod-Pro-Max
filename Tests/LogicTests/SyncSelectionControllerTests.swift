import XCTest
import LibraryKit
import iPodKit
@testable import AppLogic

final class SyncSelectionControllerTests: XCTestCase {
    @MainActor
    func testManualDropOnBThenReconnectAndChangeRootLeavesAIntact() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func device(_ name: String) throws -> IPodDevice {
            let url = root.appendingPathComponent(name)
            try IPodDevice.createSimulatedIPod(at: url)
            var options = DeviceOptions()
            options.manualSyncSelection = true
            try DeviceDataFolder(mountPoint: url).write(options, to: DeviceOptions.fileName)
            return try XCTUnwrap(IPodDevice.detect(volume: url, simulated: true))
        }
        let a = try device("A"), b = try device("B")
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
    }
}
