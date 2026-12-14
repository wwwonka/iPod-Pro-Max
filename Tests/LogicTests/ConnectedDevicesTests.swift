import iPodKit
import XCTest
@testable import AppLogic

@MainActor
final class ConnectedDevicesTests: XCTestCase {
    private var library: TestLibrary!
    private let activity = PlayerActivityController()
    private lazy var navigation = AppNavigation(session: library.session, preferences: PortablePreferences())
    private lazy var devices = following(launchRoot: nil)

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws {
        devices.update([])
        library.remove()
    }

    private func following(launchRoot: URL?) -> ConnectedDevices {
        ConnectedDevices(session: library.session, navigation: navigation, transfer: MusicTransfer(), activity: activity, launchRoot: launchRoot)
    }

    private func device(_ name: String) throws -> IPodDevice {
        let volume = library.base.appendingPathComponent(name)
        try IPodDevice.createSimulatedIPod(at: volume, modelNumber: "xA002", name: name)
        return try XCTUnwrap(IPodDevice.detect(volume: volume, simulated: true))
    }

    func testAnIPodOpensItsPageAndLeavesMusicBehind() throws {
        let jukebox = try device("Jukebox")
        devices.update([])
        navigation.go(to: .albums)
        devices.update([jukebox])
        XCTAssertEqual(navigation.page, .device(jukebox.id))
        XCTAssertEqual(devices.shown, jukebox)
        devices.update([])
        XCTAssertEqual(navigation.page, .music)
        XCTAssertNil(devices.shown)
    }

    func testAnIPodThatLeavesDoesNotCloseAnotherPage() throws {
        devices.update([try device("Jukebox")])
        navigation.go(to: .albums)
        devices.update([])
        XCTAssertEqual(navigation.page, .albums)
    }

    func testOpensOnTheIPodTheAppWasStartedFrom() throws {
        let first = try device("A"), home = try device("B")
        devices = following(launchRoot: home.mountPoint)
        var launches: [IPodDevice?] = []
        devices.onLaunch = { launches.append($0) }
        devices.update([first, home])
        XCTAssertEqual(navigation.page, .device(home.id))
        XCTAssertTrue(devices.openedOnDevice)
        devices.update([first])
        XCTAssertEqual(launches, [home], "Only the first look is the launch")
    }

    func testOpensWithoutAnIPod() {
        var launches: [IPodDevice?] = []
        devices.onLaunch = { launches.append($0) }
        devices.update([])
        XCTAssertEqual(launches, [nil])
        XCTAssertFalse(devices.openedOnDevice)
        XCTAssertEqual(navigation.page, .music)
    }

    func testEjectsOnceEverythingIsSaved() async throws {
        let jukebox = try device("Jukebox")
        devices.update([jukebox])
        var steps: [String] = []
        let ejected = expectation(description: "ejected")
        devices.flush = { steps.append("saved") }
        devices.ejector = { steps.append("ejected \($0.id)"); ejected.fulfill() }
        devices.eject(jukebox.id)
        await fulfillment(of: [ejected], timeout: 5)
        XCTAssertEqual(steps, ["saved", "ejected \(jukebox.id)"])
    }

    func testKeepsTheIPodWhenSavingFails() async throws {
        let jukebox = try device("Jukebox")
        devices.update([jukebox])
        let told = expectation(description: "told")
        var problem = ""
        devices.flush = { throw CocoaError(.fileWriteOutOfSpace) }
        devices.ejector = { _ in XCTFail("Nothing saved, nothing ejected") }
        devices.onProblem = { problem = $0; told.fulfill() }
        devices.eject(jukebox.id)
        await fulfillment(of: [told], timeout: 5)
        XCTAssertTrue(problem.hasPrefix("Couldn't eject \(jukebox.id): "), problem)
    }

    func testDoesNotEjectTwiceAtOnce() async throws {
        let jukebox = try device("Jukebox")
        devices.update([jukebox])
        var said: [String] = []
        let ejected = expectation(description: "ejected")
        devices.say = { said.append($0) }
        devices.ejector = { _ in ejected.fulfill() }
        devices.eject(jukebox.id)
        devices.eject(jukebox.id)
        await fulfillment(of: [ejected], timeout: 5)
        XCTAssertEqual(said, ["Cancel or finish the transfer before ejecting."])
    }

    func testNeedsALibraryToSyncOrSend() throws {
        let jukebox = try device("Jukebox")
        devices.update([jukebox])
        devices.sync(jukebox)
        XCTAssertEqual(activity.list.items.last?.title, "Open a music library before syncing.")
        XCTAssertFalse(devices.send([UUID().uuidString], to: jukebox.id))
    }
}
