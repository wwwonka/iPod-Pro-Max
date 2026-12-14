import LibraryKit
import iPodKit
import XCTest
@testable import AppLogic

@MainActor
final class DevicePageTests: XCTestCase {
    private var library: TestLibrary!
    private var device: IPodDevice!
    private var devices: ConnectedDevices!
    private var page: DevicePage!
    private let transfer = MusicTransfer()
    private let activity = PlayerActivityController()

    override func setUp() async throws {
        library = try TestLibrary()
        device = try library.iPod("Jukebox")
        devices = ConnectedDevices(
            session: library.session, navigation: AppNavigation(session: library.session, preferences: PortablePreferences()), transfer: transfer,
            imports: DeviceSongImport(session: library.session, settings: SettingsController(), activity: activity), activity: activity, launchRoot: nil)
        devices.update([device])
        page = devices.page(for: device)
    }
    override func tearDown() async throws {
        devices.update([])
        library.remove()
    }

    private func read() async { _ = await DevicePageCache.shared.load(device) }

    private func row(_ id: String) -> PageRow? {
        page.summary.blocks.lazy.compactMap { if case let .card(_, _, rows, _) = $0 { rows.first { $0.id == id } } else { nil } }.first
    }
    private func button(_ id: String) -> PageButton? {
        page.summary.blocks.lazy.compactMap { block -> PageButton? in
            switch block {
            case let .status(_, _, _, button) where button.id == id: button
            case let .buttons(_, leading, trailing): (leading + trailing).first { $0.id == id }
            default: nil
            }
        }.first
    }
    private func isOn(_ id: String) -> Bool? { if case let .toggle(_, _, on, _, _)? = row(id) { on } else { nil } }
    private func isOffered(_ id: String) -> Bool? { if case let .toggle(_, _, _, enabled, _)? = row(id) { enabled } else { nil } }

    func testNothingCanBeChosenBeforeTheIPodIsRead() async throws {
        XCTAssertEqual(button("sync")?.enabled, false)
        page.handle(.toggled("syncVideos", false))
        await read()
        XCTAssertEqual(button("sync")?.enabled, true)
        XCTAssertEqual(isOn("syncVideos"), true)
    }

    func testAChoiceShowsAtOnceAndReachesTheIPod() async throws {
        await read()
        page.handle(.toggled("syncVideos", false))
        page.handle(.toggled("playlist:b", true))
        page.handle(.toggled("playlist:a", true))
        page.handle(.chose("music", 1))
        XCTAssertEqual(isOn("syncVideos"), false)
        try await DevicePageCache.shared.flushAll()
        let saved = try XCTUnwrap(DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName))
        XCTAssertFalse(saved.syncVideos)
        XCTAssertFalse(saved.syncAllMusic)
        XCTAssertEqual(saved.selectedPlaylistIDs, ["a", "b"])
    }

    func testAFirmwareBringsItsOwnRules() async throws {
        await read()
        let apple = try XCTUnwrap(DeviceTagRules.Firmware.allCases.firstIndex(of: .apple))
        page.handle(.chose("firmware", apple))
        XCTAssertEqual(page.options?.tagRules, .apple)
        XCTAssertEqual(isOffered("rule:classicalPerformerInAlbum"), false)
        let reprise = try XCTUnwrap(DeviceTagRules.Firmware.allCases.firstIndex(of: .repriseOS))
        page.handle(.chose("firmware", reprise))
        XCTAssertEqual(isOffered("rule:classicalPerformerInAlbum"), true)
    }

    func testGoesBackToAutomaticOnlyWhenAccepted() async {
        await read()
        page.change { $0.manualSyncSelection = true }
        XCTAssertNotNil(button("automatic"))
        var asked: [String] = []
        devices.confirm = { asked.append($0.title); return false }
        page.handle(.pressed("automatic"))
        XCTAssertTrue(page.isManual)
        devices.confirm = { _ in true }
        page.handle(.pressed("automatic"))
        XCTAssertFalse(page.isManual)
        XCTAssertNil(button("automatic"))
        XCTAssertEqual(asked, ["Switch to Automatic Sync Selection?"])
    }

    func testSyncsWithAChoiceMadeJustBefore() async throws {
        try library.open([])
        await read()
        var started: DeviceOptions?
        let finished = expectation(description: "synced")
        transfer.beforeTransfer = { device in
            started = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)
        }
        transfer.onActivityChanged = { if $0.isEmpty { finished.fulfill() } }
        page.handle(.toggled("syncVideos", false))
        page.handle(.pressed("sync"))
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertEqual(started?.syncVideos, false)
    }

    func testRenamesTheIPod() async throws {
        await read()
        page.handle(.renamed(" Walkman "))
        XCTAssertEqual(page.nameEdit.shown, "Walkman")
        XCTAssertTrue(page.nameEdit.isSaving)
        for _ in 0..<500 where page.nameEdit.isSaving { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(page.nameEdit.isSaving)
        XCTAssertFalse(page.nameEdit.isEditing)
        XCTAssertEqual(page.nameEdit.name, "Walkman")
        XCTAssertEqual(DeviceContentsSummary.read(from: device).name, "Walkman")
    }

    func testImportOpensTheMusicTabFirst() async {
        page.handle(.pressed("import"))
        XCTAssertEqual(page.tab, .music)
        XCTAssertEqual(activity.list.items.last?.title, "Select songs in Music on this iPod to import.")
        page.importSongs()
        XCTAssertEqual(activity.list.items.last?.title, "Select songs in the list to import.")
    }

    func testEachTabReadsItsOwnList() async throws {
        page.tab = .podcasts
        XCTAssertNil(page.rows, "Still reading")
        for _ in 0..<500 where page.rows == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(page.rows?.count, 0)
        XCTAssertEqual(page.rowCount, "0 episodes on this iPod")
        page.tab = .videos
        XCTAssertNil(page.rows, "Never the previous tab's list")
        page.tab = .summary
        XCTAssertNil(page.rows)
    }

    func testThePageLastsAsLongAsTheConnection() {
        page.tab = .music
        devices.update([device])
        XCTAssertTrue(devices.page(for: device) === page)
        devices.update([])
        devices.update([device])
        XCTAssertFalse(devices.page(for: device) === page)
    }
}
