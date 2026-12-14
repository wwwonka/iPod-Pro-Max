import Foundation
import iPodKit
import LibraryKit
import XCTest
@testable import AppLogic

/// Songs really copied to a simulated iPod.
@MainActor
final class MusicTransferTests: XCTestCase {
    private var library: TestLibrary!
    private var device: IPodDevice!
    private var devices: ConnectedDevices!
    private var transfer: MusicTransfer { devices.transfer }
    private var songs: [LibraryTrack] = []
    private var said: [String] = [], activity: [Set<String>] = [], changed = 0

    override func setUp() async throws {
        library = try TestLibrary()
        songs = try library.open(["A", "B"], playable: true)
        device = try library.iPod("Jukebox")
        devices = library.devices(activity: PlayerActivityController())
        devices.update([device])
        _ = await devices.cache.load(device)
        transfer.onStatus = { [unowned self] in said.append($0) }
        transfer.onActivityChanged = { [unowned self] in activity.append($0) }
        transfer.onDeviceFinished = { [unowned self] _ in changed += 1 }
    }
    override func tearDown() async throws {
        devices.update([])
        library.remove()
    }

    private var titles: [String] { get throws { try device.readDatabase().tracks.compactMap(\.title).sorted() } }

    func testDroppedSongsAreCopiedOnce() async throws {
        var flushed = 0
        transfer.beforeTransfer = { _ in flushed += 1 }
        XCTAssertTrue(devices.send(songs.map(\.id.uuidString), to: device.id))
        XCTAssertTrue(transfer.isRunning(device))
        XCTAssertFalse(transfer.beginEject(device), "An iPod being written can't be ejected")
        await transfer.finishActiveTransfers()
        XCTAssertEqual(try titles, ["A", "B"])
        XCTAssertEqual(flushed, 1)

        devices.send(songs.map(\.id.uuidString), to: device.id)
        await transfer.finishActiveTransfers()
        XCTAssertEqual(try titles, ["A", "B"])
        XCTAssertEqual(said.last, "2 already on iPod")
        XCTAssertEqual(activity, [[device.id], [], [device.id], []])
        XCTAssertEqual(changed, 1, "Nothing was copied the second time: the page is not read again")
    }

    func testNothingStartsWhileTheIPodIsLeaving() throws {
        XCTAssertTrue(transfer.beginEject(device))
        devices.send(songs.map(\.id.uuidString), to: device.id)
        XCTAssertFalse(transfer.isRunning(device))
        XCTAssertEqual(said, ["This iPod is being ejected."])
        transfer.endEject(device)
    }

    func testDropsWaitForAnEditToEnd() async throws {
        XCTAssertTrue(transfer.beginEdit(device))
        devices.send([songs[0].id.uuidString], to: device.id)
        XCTAssertFalse(transfer.isRunning(device))
        transfer.endEdit(device)
        XCTAssertTrue(transfer.isRunning(device))
        await transfer.finishActiveTransfers()
        XCTAssertEqual(try titles, ["A"])
    }

    func testUnknownIPodsAndSongsAreRefused() {
        XCTAssertFalse(devices.send([songs[0].id.uuidString], to: "another iPod"))
        XCTAssertTrue(devices.send(["not a song"], to: device.id))
        XCTAssertFalse(transfer.isRunning(device))
    }

    // MARK: What is read of an iPod

    func testAnIPodIsReadOnceUntilItChanges() async throws {
        let reads = devices.cache.readCount
        for _ in 0..<20 { _ = await devices.cache.load(device) }
        XCTAssertEqual(devices.cache.readCount, reads)
        devices.cache.invalidate(device)
        XCTAssertNotNil(devices.cache.cached(for: device), "The page keeps what it showed while the iPod is read again")
        _ = await devices.cache.load(device)
        XCTAssertEqual(devices.cache.readCount, reads + 1)
    }

    func testChoicesAreKeptUntilWritten() async throws {
        var options = DeviceOptions()
        options.syncPodcasts.toggle()
        devices.cache.stage(options, for: device)
        devices.cache.invalidate(device)
        let shown = await devices.cache.load(device)?.options
        XCTAssertEqual(shown, options)
        try await devices.cache.flushAll()
        XCTAssertEqual(DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName), options)
    }
}
