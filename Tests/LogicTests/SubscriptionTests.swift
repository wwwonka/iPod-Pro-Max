import Foundation
import LibraryKit
import SubscriptionKit
import XCTest
@testable import AppLogic
@testable import PluginKit

/// Subscriptions from the outside, against a service that lives in memory.
@MainActor
final class SubscriptionTests: XCTestCase {
    private var test: TestLibrary!
    private var service: FakeService!
    private var services: FakeServices!
    private var subscriptions: SubscriptionController!
    private var preferences: UserDefaults!
    private let suite = "subscription-tests"

    override func setUp() async throws {
        test = try TestLibrary()
        try test.open(["Hyperballad", "Jóga"])
        let downloads = test.base.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try test.store.updateCurrentHost { $0.downloadFolder = downloads.path }
        preferences = UserDefaults(suiteName: suite)
        preferences.removePersistentDomain(forName: suite)
        service = FakeService()
        services = FakeServices(service)
        subscriptions = await opened()
    }

    override func tearDown() async throws {
        await subscriptions.finish()
        test.remove()
        preferences.removePersistentDomain(forName: suite)
    }

    private func opened() async -> SubscriptionController {
        let controller = SubscriptionController(session: test.session, services: services, preferences: preferences)
        await controller.open(test.store)
        test.session.subscriptions = controller
        return controller
    }

    /// Subscribes to the service's playlist and waits until nothing happens to it.
    private func subscribe() async throws -> String {
        try await subscriptions.subscribe(to: "example.com/mix", with: services.plugin)
        let id = try XCTUnwrap(subscriptions.playlists.all.first).playlistID.uuidString
        try await settle(id)
        return id
    }

    private func settle(_ id: String) async throws {
        try await Task.sleep(nanoseconds: 50_000_000)
        for _ in 0..<100 where subscriptions.playlists.isSyncing(id) { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(subscriptions.playlists.isSyncing(id))
    }

    private func titles(_ id: String) throws -> [String] {
        let library = try XCTUnwrap(test.session.library), playlist = try XCTUnwrap(library.playlists.first { $0.id == id })
        return subscriptions.playlists.rows(for: playlist, library: library).map(\.title)
    }

    // MARK: Subscribing

    func testSubscribingShowsThePlaylistWithTheSongsAlreadyHere() async throws {
        var shown: [String] = []
        subscriptions.onSubscribed = { shown.append($0) }
        let id = try await subscribe()
        XCTAssertEqual(shown, [id])

        let saved = try await test.saved()
        let playlist = try XCTUnwrap(saved.playlists.first)
        XCTAssertEqual(playlist.name, "Mix")
        XCTAssertEqual(playlist.trackIDs, [saved.tracks.first { $0.title == "Hyperballad" }?.id])
        XCTAssertEqual(try titles(id), ["Hyperballad", "Not here"])
        XCTAssertEqual(subscriptions.subscribedIDs(at: "example"), ["mix"])
    }

    /// The table reloads, and forgets what is picked, whenever it is given another array.
    func testTheSameRowsComeBackUntilSomethingChanges() async throws {
        let id = try await subscribe()
        let library = try XCTUnwrap(test.session.library), playlist = try XCTUnwrap(library.playlists.first { $0.id == id })
        let rows = { self.subscriptions.playlists.rows(for: playlist, library: library) }
        XCTAssertTrue(rows().sameStorage(as: rows()))
        let before = rows()
        subscriptions.playlists.announce()
        XCTAssertFalse(rows().sameStorage(as: before))
    }

    func testSubscriptionsComeBackAtTheNextLaunch() async throws {
        let id = try await subscribe()
        await subscriptions.finish()
        let next = await opened()
        XCTAssertEqual(next.playlists[id]?.title, "Mix")
        XCTAssertEqual(next.playlists.songStates(of: id).count, 2)
        // The icon doesn't wait for the list to be read.
        let early = SubscriptionController(session: test.session, services: services, preferences: preferences)
        XCTAssertEqual(early.playlists.sidebarInfo(for: PlaylistInfo(id: id, name: "Mix", trackIDs: [], isFolder: false)).sourcePluginID, "example")
    }

    func testSaysWhyAServiceCantBeUsed() async {
        func failure() async -> String? {
            do { try await subscriptions.subscribe(to: "example.com/mix", with: services.plugin) } catch { return error.localizedDescription }
            return nil
        }
        services.isReady = false
        let noLibrary = await failure()
        XCTAssertEqual(noLibrary, "Open or configure a library first.")
        services.isReady = true
        services.enabled = false
        let disabled = await failure()
        XCTAssertEqual(disabled, "Example is currently disabled.")
        services.enabled = true
        services.running = false
        let stopped = await failure()
        XCTAssertEqual(stopped, "Could not start Example plug-in.")
    }

    func testImportSkipsPlaylistsAlreadyHereAndKeepsGoingAfterAFailure() async throws {
        _ = try await subscribe()
        let url = URL(string: "https://example.com/mix")!
        let chosen = ["mix", "broken", "other"].map {
            RemotePlaylistSummary(id: $0, title: $0, url: $0 == "broken" ? URL(string: "https://example.com/broken")! : url)
        }
        let result = try await subscriptions.importPlaylists(chosen, from: services.plugin, likedAsFavorites: false)
        XCTAssertEqual(result.importedCount, 1)
        XCTAssertEqual(result.failed.map(\.title), ["broken"])
        XCTAssertEqual(result.failed.map(\.error), ["No such playlist"])
    }

    func testImportedLikedSongsBecomeFavorites() async throws {
        let liked = RemotePlaylistSummary(id: "liked", title: "Liked", url: URL(string: "https://example.com/mix")!, isLikedSongs: true)
        _ = try await subscriptions.importPlaylists([liked], from: services.plugin, likedAsFavorites: true)
        let saved = try await test.saved()
        XCTAssertEqual(saved.tracks.filter { $0.isFavorite == true }.map(\.title), ["Hyperballad"])
    }

    // MARK: Signing in

    func testAsksAgainOnceTheSignInIsRenewed() async throws {
        await service.refuse(.unauthorized, times: 1)
        services.canRenew = true
        let found = try await subscriptions.loadAccountPlaylists(at: "example")
        XCTAssertEqual(found.map(\.id), ["mix"])
        XCTAssertEqual(subscriptions.accountPlaylists["example"]?.count, 1)
        subscriptions.forgetAccountPlaylists(at: "example")
        XCTAssertNil(subscriptions.accountPlaylists["example"])
    }

    func testAsksToSignInWhenItCantBeRenewed() async throws {
        await service.refuse(.unauthorized, times: 1)
        do {
            _ = try await subscriptions.loadAccountPlaylists(at: "example")
            XCTFail("expected to be signed out")
        } catch SubscribeError.unauthorized(let name) {
            XCTAssertEqual(name, "Example")
        }
        XCTAssertEqual(services.renewals, 1)
    }

    // MARK: Editing

    func testRenamingReachesTheLibraryAndTheService() async throws {
        let id = try await subscribe()
        test.session.renamePlaylist(id, to: " Night ")
        XCTAssertEqual(subscriptions.playlists[id]?.title, "Night")
        XCTAssertTrue(subscriptions.playlists.isSyncing(id))
        try await settle(id)
        let calls = await service.calls
        XCTAssertTrue(calls.contains("rename Night"))
        // The service still answers "Mix": the new title holds.
        XCTAssertEqual(subscriptions.playlists[id]?.title, "Night")
        let saved = try await test.saved()
        XCTAssertEqual(saved.playlists.first?.name, "Night")
    }

    func testARefusedEditStaysHereAndSaysWhy() async throws {
        let id = try await subscribe()
        await service.refuse(.unsupported, times: 1)
        test.session.renamePlaylist(id, to: "Night")
        try await settle(id)
        XCTAssertEqual(subscriptions.playlists[id]?.title, "Night")
        XCTAssertEqual(subscriptions.playlists[id]?.lastError, "Renamed locally — Refused")
        subscriptions.playlists.dismissError(of: id)
        XCTAssertNil(subscriptions.playlists[id]?.lastError)
    }

    func testReorderingAndRemovingSongs() async throws {
        let id = try await subscribe()
        let key = try XCTUnwrap(subscriptions.playlists[id]?.tracks.last?.key)
        test.session.reorderTracks([key], to: 0, inPlaylist: id)
        XCTAssertEqual(try titles(id), ["Not here", "Hyperballad"])
        try await settle(id)
        test.session.removeTracks([key], fromPlaylist: id)
        XCTAssertEqual(try titles(id), ["Hyperballad"])
        try await settle(id)
        let calls = await service.calls
        XCTAssertTrue(calls.contains("reorder"))
        XCTAssertTrue(calls.contains("remove no"))
    }

    func testAddingSongsTheServiceFinds() async throws {
        let id = try await subscribe()
        let song = try XCTUnwrap(test.session.loaded?.cache.tracks.first { $0.title == "Jóga" })
        test.session.addTracks([song.id.uuidString], toPlaylist: id)
        XCTAssertEqual(try titles(id).count, 2)
        try await settle(id)
        XCTAssertEqual(try titles(id), ["Hyperballad", "Not here", "Jóga"])
        let saved = try await test.saved()
        XCTAssertEqual(saved.playlists.first?.trackIDs.last, song.id)
    }

    func testACoverTheServiceRefusesUntilVerificationIsPutBack() async throws {
        let id = try await subscribe()
        let image = test.base.appendingPathComponent("cover.png")
        try Self.png.write(to: image)
        subscriptions.edits.setCover(image, of: id)
        try await settle(id)
        let accepted = try XCTUnwrap(subscriptions.playlists.coverURL(of: id))
        XCTAssertNil(subscriptions.edits.coverRefusal)

        await service.refuse(.unsupported, times: 1, saying: "verify your phone")
        subscriptions.edits.setCover(image, of: id)
        try await settle(id)
        XCTAssertEqual(subscriptions.edits.coverRefusal?.alertMessage, "Verify first")
        XCTAssertEqual(subscriptions.playlists[id]?.lastError, "Needs a phone")
        XCTAssertEqual(subscriptions.playlists[id]?.artworkKey, accepted.deletingPathExtension().lastPathComponent)
        subscriptions.edits.dismissCoverRefusal()
        XCTAssertNil(subscriptions.edits.coverRefusal)
    }

    // MARK: Leaving

    func testLeavingKeepsThePlaylistOrRemovesIt() async throws {
        let kept = try await subscribe()
        subscriptions.unsubscribeKeepingMusic(kept)
        var saved = try await test.saved()
        XCTAssertNil(subscriptions.playlists[kept])
        XCTAssertNil(try XCTUnwrap(saved.playlists.first).subscriptionID)

        _ = try await subscriptions.subscribe(to: "example.com/mix", with: services.plugin)
        let left = try XCTUnwrap(subscriptions.playlists.all.first).playlistID.uuidString
        subscriptions.unsubscribeRemovingMusic(left)
        saved = try await test.saved()
        XCTAssertEqual(saved.playlists.map(\.id.uuidString), [kept])
        // These songs weren't downloaded by the subscription: they stay.
        XCTAssertEqual(saved.tracks.count, 2)
    }

    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
}

@MainActor
private final class FakeServices: OnlineServices {
    let plugin: DiscoveredPlugin
    private let fake: FakeService
    var isReady = true, enabled = true, running = true, canRenew = false
    private(set) var renewals = 0
    var downloadQuality: QualityPolicy { QualityPolicy() }

    init(_ fake: FakeService) {
        self.fake = fake
        let notice = PluginServiceNotice(matchingErrorKeywords: ["verify"], message: "Needs a phone", alertMessage: "Verify first", actionLabel: "Verify…", url: "https://example.com")
        let manifest = PluginManifest(id: "example", name: "Example", version: "1", description: "", roles: ["playlistSource"], executable: [:],
                                      playlistFeatures: .init(canCreate: true, canEditDescription: true, artworkVerificationNotice: notice))
        plugin = DiscoveredPlugin(id: "example", name: "Example", version: "1", isUnpacked: false, rootURL: URL(fileURLWithPath: "/"), manifest: manifest, warnings: [], availability: .available)
    }

    func plugin(_ id: String) -> DiscoveredPlugin? { id == plugin.id ? plugin : nil }
    func plugin(forPlaylistAt address: String) -> DiscoveredPlugin? { address.contains("example.com") ? plugin : nil }
    func isEnabled(_ pluginID: String) -> Bool { enabled }
    func serviceName(for pluginID: String) -> String { "Example" }
    func service(_ pluginID: String) -> (any OnlinePlaylistService)? { running ? fake : nil }
    func makeDownloadHost() -> (any SubscriptionPluginHost)? { fake }
    func signInAgain(to pluginID: String, forPlaylist playlistID: String?) async -> Bool {
        renewals += 1
        return canRenew
    }
}

private actor FakeService: OnlinePlaylistService, SubscriptionPluginHost {
    private(set) var calls: [String] = []
    private var refusals: [PluginError] = []
    private var tracks = [FakeService.song("hb", "Hyperballad"), FakeService.song("no", "Not here")]

    static func song(_ id: String, _ title: String) -> TrackRef {
        TrackRef(source: "example", sourceID: id, title: title, artists: ["Björk"], album: "Album", remoteItemUID: "uid-" + id)
    }

    func refuse(_ code: PluginErrorCode, times: Int, saying message: String = "Refused") {
        refusals = Array(repeating: PluginError(code: code, message: message), count: times)
    }

    private func edit(_ name: String) throws {
        if !refusals.isEmpty { throw refusals.removeFirst() }
        calls.append(name)
    }

    func fetch(url: URL) throws -> PlaylistFetchResult {
        if url.lastPathComponent == "broken" { throw PluginError(code: .notFound, message: "No such playlist") }
        return PlaylistFetchResult(playlist: Playlist(source: "example", sourceID: "mix", title: "Mix", revision: "\(tracks.count)"), tracks: tracks)
    }
    func listUserPlaylists() throws -> [RemotePlaylistSummary] {
        try edit("list")
        return [RemotePlaylistSummary(id: "mix", title: "Mix", url: URL(string: "https://example.com/mix")!)]
    }
    func createPlaylist(request: PlaylistCreateRequest) throws -> PlaylistCreateResult {
        PlaylistCreateResult(playlist: Playlist(source: "example", sourceID: "new", title: request.name, revision: "0"), url: URL(string: "https://example.com/new")!)
    }
    func addTracksToPlaylist(request: PlaylistAddTracksRequest) throws -> PlaylistAddTracksResult {
        try edit("add")
        let found = request.tracks.enumerated().map { PlaylistAddedTrackResult(index: $0.offset, matchedTrack: Self.song("new-\($0.offset)", $0.element.title)) }
        tracks += found.map(\.matchedTrack)
        return PlaylistAddTracksResult(added: found)
    }
    func removeTracksFromPlaylist(request: PlaylistRemoveTracksRequest) throws { try edit("remove " + request.trackIDs.joined()) }
    func reorderPlaylist(request: PlaylistReorderRequest) throws { try edit("reorder") }
    func renamePlaylist(request: PlaylistRenameRequest) throws { try edit("rename " + request.name) }
    func setPlaylistDescription(request: PlaylistDescriptionRequest) throws { try edit("describe " + request.description) }
    func setPlaylistArtwork(request: PlaylistArtworkRequest) throws { try edit("cover") }

    func fetchPlaylist(pluginID: String, url: String) throws -> PlaylistFetchResult { try fetch(url: URL(string: url)!) }
    func orderedResolvers(includeYouTubeFallback: Bool) -> [String] { [] }
    func searchCandidates(resolverID: String, track: TrackRef, policy: QualityPolicy, onPartial: @escaping @Sendable ([Candidate]) -> Void) -> [Candidate] { [] }
    func downloadCandidate(resolverID: String, candidate: Candidate, destinationDir: URL, onProgress: @escaping @Sendable (Double) -> Void) throws -> URL {
        throw PluginError(code: .unsupported, message: "")
    }
}
