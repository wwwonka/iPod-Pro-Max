#if !os(Windows)
import PluginKit
import XCTest
@testable import AppLogic

/// The two ways to subscribe, with a real plug-in: picking one's own playlists, and pasting an address.
@MainActor
final class PlaylistImportTests: XCTestCase {
    private var library: TestLibrary!
    private var model: AppModel!
    private let id = "import-test-service"
    private var form: PlaylistImport!

    override func setUp() async throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { throw XCTSkip("python3 not available") }
        model = AppModel()
        library = try TestLibrary(in: model)
        try library.open([])
        let downloads = library.base.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try library.store.updateCurrentHost { $0.downloadFolder = downloads.path }
        try TestPlugin.write(id, in: library.plugins.appendingPathComponent(id))
        model.plugins.open(library.store)
        await model.subscriptions.open(library.store)
        try await until { self.model.plugins.plugin(self.id) != nil }
        form = model.playlistImport()
    }

    override func tearDown() async throws {
        await model?.subscriptions.finish()
        await model?.plugins.shutdown()
        library?.remove()
        TestPlugin.removeCaches(of: [id])
    }

    private func until(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), "\(form.map { "\($0.page)" } ?? "")", line: line)
    }

    private var plugin: DiscoveredPlugin { model.plugins.plugin(id)! }
    private var rows: [PlaylistImport.Row]? { if case .playlists(let rows) = form.page { return rows } else { return nil } }
    private var asksToSignIn: Bool { if case .signIn = form.page { return true } else { return false } }

    private func signIn() {
        model.plugins.accounts.setField("user", to: "Björk", of: id)
        model.plugins.accounts.signIn(id)
    }

    func testListsThePlaylistsAsSoonAsTheServiceIsOnAndSignedIn() async throws {
        form.open()
        guard case .disabled = form.page else { return XCTFail("\(form.page)") }
        XCTAssertFalse(form.canRefresh)
        model.plugins.enable(plugin)
        try await until { self.asksToSignIn }
        signIn()
        try await until { self.rows != nil }
        XCTAssertEqual(rows?.map(\.title).sorted(), ["Broken", "Liked", "Mix"])
        XCTAssertEqual(rows?.first { $0.id == "liked" }?.detail, "Liked Songs • 1 song")
        // Opening it again shows them at once.
        let again = model.playlistImport()
        again.open()
        guard case .playlists = again.page else { return XCTFail("\(again.page)") }
        XCTAssertFalse(again.isLoading)
    }

    func testImportsWhatIsChosenAndSaysWhatFailed() async throws {
        model.plugins.enable(plugin)
        signIn()
        form.open()
        try await until { self.rows?.count == 3 && !self.form.isLoading }

        form.search = "mix"
        XCTAssertEqual(rows?.map(\.id), ["mix"])
        XCTAssertEqual(form.isAllSelected, false)
        form.toggleAll()
        form.search = "nothing like it"
        XCTAssertNil(rows)
        XCTAssertNil(form.isAllSelected)
        XCTAssertEqual(form.selectedCount, 1, "Still chosen while hidden")
        XCTAssertFalse(form.offersFavorites)
        form.search = ""
        form.toggle("broken")

        let done = await form.start()
        XCTAssertFalse(done)
        XCTAssertEqual(form.problem, "Imported 1 playlist(s). Could not import: Broken (Gone.).")
        try await until { self.rows?.first { $0.id == "mix" }?.isSubscribed == true }
        XCTAssertEqual(form.selectedCount, 0)
        form.toggle("liked")
        XCTAssertTrue(form.offersFavorites)
        let second = await form.start()
        XCTAssertTrue(second)
        XCTAssertNil(form.notice, "The plug-in also finds songs")
        await model.plugins.disable(id)
        XCTAssertEqual(form.notice?.hasPrefix("Playlists Imported"), true)
    }

    func testPastingAnAddressAsksBeforeTurningThePluginOn() async throws {
        let new = model.newSubscription(at: "")
        guard case .waiting = new.status else { return XCTFail() }
        new.address = "https://elsewhere.example/mix"
        guard case .unsupported = new.status else { return XCTFail() }
        XCTAssertFalse(new.canSubscribe)

        new.address = "https://test.example/mix"
        guard case .found(_, "Will enable Test Service and subscribe") = new.status else { return XCTFail("\(new.status)") }
        let first = await new.subscribe()
        XCTAssertFalse(first)
        XCTAssertNotNil(new.question)
        new.goBack()
        XCTAssertNil(new.question)
        XCTAssertFalse(model.plugins.isEnabled(id))

        _ = await new.subscribe()
        let done = await new.confirm()
        XCTAssertTrue(done, new.problem ?? "")
        XCTAssertEqual(model.subscriptions.playlists.all.map(\.title), ["Mix"])
    }
}
#endif
