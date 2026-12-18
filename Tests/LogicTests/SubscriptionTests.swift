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
        for _ in 0..<200 where subscriptions.playlists.isSyncing(id) { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(subscriptions.playlists.isSyncing(id))
    }

    private func titles(_ id: String) throws -> [String] {
        let library = try XCTUnwrap(test.session.library), playlist = try XCTUnwrap(library.playlists.first { $0.id == id })
        return subscriptions.playlists.rows(for: playlist, library: library).map(\.title)
    }

    // MARK: Subscribing

    func testAGridCellCarriesItsDescriptionForTheFilter() async throws {
        let id = try await subscribe()
        let playlists = subscriptions.playlists
        let entry = try XCTUnwrap(playlists[id])
        let before = playlists.grid(of: nil, in: try XCTUnwrap(test.session.library))
        playlists.update(entry.id, songs: .reset) { $0.description = "Chansons d’été" }
        let cell = try XCTUnwrap(playlists.grid(of: nil, in: try XCTUnwrap(test.session.library)).first)
        XCTAssertEqual(cell.notes, "Chansons d’été")
        XCTAssertFalse(cell.showsSameCell(as: try XCTUnwrap(before.first)), "a new description is a new cell")
        XCTAssertTrue(FastSearch.containsUTF8(FastSearch.playlistKey(cell), needle: FastSearch.fold("ÉTÉ")))
    }

    func testDownloadIndicatorFollowsCompleteAndMissingLibraryMatches() async throws {
        let id = try await subscribe()
        let playlists = subscriptions.playlists
        let entry = try XCTUnwrap(playlists[id])
        XCTAssertEqual(playlists.download(of: [id]), .offered)
        playlists.update(entry.id, songs: .reset) { $0.tracks.removeLast() }
        XCTAssertEqual(try titles(id), ["Hyperballad"])
        playlists.announce()
        try await until("downloaded without cached rows") { playlists.download(of: [id]) == .downloaded }
        let file = test.music.appendingPathComponent("Hyperballad.txt")
        try FileManager.default.removeItem(at: file)
        playlists.announce()
        try await until("missing file despite saved match") { playlists.download(of: [id]) == .offered }
        try Data().write(to: file)
        playlists.announce()
        try await until("file restored") { playlists.download(of: [id]) == .downloaded }
        playlists.update(entry.id, songs: .reset) { $0.tracks[0].libraryTrackID = UUID() }
        playlists.announce()
        XCTAssertEqual(playlists.download(of: [id]), .offered)
    }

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

    // MARK: Unofficial songs

    /// Both songs are here as files a plug-in downloaded, and the service says they are unofficial.
    private func offerUnofficialSongs(_ titles: [String] = ["Hyperballad", "Jóga"]) async throws {
        services = FakeServices(service, identifiesUnofficialTracks: true)
        await subscriptions.finish()
        subscriptions = await opened()
        test.session.write("test") { cache in
            for index in cache.tracks.indices { cache.tracks[index].sourcePluginID = "example" }
        }
        try await test.session.flush()
        await service.mark(.unofficial, titles)
    }

    private func listed() async throws -> [String] {
        try await SubscriptionFinalization.waitForIdle()
        try await test.session.flush()
        return try XCTUnwrap(test.session.library).allRows.map(\.title).sorted()
    }

    func testANewSubscriptionKeepsUnofficialSongsOutOfTheLibraryOnly() async throws {
        try await offerUnofficialSongs()
        let id = try await subscribe()
        XCTAssertEqual(subscriptions.keepsUnofficialOut(id), true)
        let songs = try await listed()
        XCTAssertEqual(songs, ["Jóga"])
        XCTAssertEqual(try titles(id), ["Hyperballad", "Not here"])
        let library = try XCTUnwrap(test.session.library)
        XCTAssertNotNil(subscriptions.playlists.rows(for: try XCTUnwrap(library.playlists.first), library: library)[0].path)
        XCTAssertEqual(library.artists.map(\.count), [1])
        XCTAssertEqual(library.albums.flatMap(\.rows).map(\.title), ["Jóga"])
        XCTAssertEqual(library.recentRows.map(\.title), ["Jóga"])

        // A favorite still shows in Favorites, and only there.
        let hidden = try XCTUnwrap(library.songRows.first { $0.title == "Hyperballad" }).id
        test.session.setFavorite(true, ids: [hidden])
        try await test.session.flush()
        XCTAssertEqual(test.session.library?.favoriteRows.map(\.title), ["Hyperballad"])
        let afterFavorite = try await listed()
        XCTAssertEqual(afterFavorite, ["Jóga"])

        // The files and the saved library keep it: that is what an iPod sync reads.
        let saved = try await test.saved()
        XCTAssertEqual(saved.tracks.count, 2)
        XCTAssertEqual(saved.playlists.first?.trackIDs.map(\.uuidString), [hidden])
        // It is kept out from the next launch on, before the subscriptions are read.
        XCTAssertEqual(Library.portable(saved, source: "").allRows.map(\.title), ["Jóga"])
    }

    func testAnotherPlaylistListsTheSongAndTheOptionCanBeUndone() async throws {
        try await offerUnofficialSongs()
        let id = try await subscribe()
        let hidden = try XCTUnwrap(test.session.library?.songRows.first { $0.title == "Hyperballad" }).id

        let own = test.session.createPlaylist(base: "Mine")
        test.session.addTracks([hidden], toPlaylist: own)
        var songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
        test.session.deletePlaylist(own)
        songs = try await listed()
        XCTAssertEqual(songs, ["Jóga"])

        subscriptions.setKeepsUnofficialOut(false, of: id)
        songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
        subscriptions.setKeepsUnofficialOut(true, of: id)
        songs = try await listed()
        XCTAssertEqual(songs, ["Jóga"])

        subscriptions.unsubscribeKeepingMusic(id)
        songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
    }

    func testTheUsersOwnFilesAreNeverKeptOut() async throws {
        try await offerUnofficialSongs()
        test.session.write("test") { cache in
            for index in cache.tracks.indices { cache.tracks[index].sourcePluginID = nil }
        }
        try await test.session.flush()
        _ = try await subscribe()
        let songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
    }

    func testARefreshCompletesWhatIsKnownOfSongsAlreadyThere() async throws {
        try await offerUnofficialSongs([])
        let id = try await subscribe()
        var songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
        // Same revision: the playlist itself hasn't changed.
        await service.mark(.unofficial, ["Hyperballad"])
        subscriptions.refresh(id)
        try await settle(id)
        songs = try await listed()
        XCTAssertEqual(songs, ["Jóga"])
        XCTAssertEqual(subscriptions.playlists[id]?.tracks.first?.trackRef.authenticity, .unofficial)
    }

    func testOlderSubscriptionsAndOtherServicesShowEverything() async throws {
        let id = try await subscribe()
        XCTAssertNil(subscriptions.playlists[id]?.excludesUnofficialTracks)
        XCTAssertNil(subscriptions.keepsUnofficialOut(id))
        XCTAssertNil(subscriptions.playlists.all[0].unlistedTrackIDs)

        services = FakeServices(service, identifiesUnofficialTracks: true)
        await subscriptions.finish()
        subscriptions = await opened()
        XCTAssertNil(subscriptions.playlists[id]?.excludesUnofficialTracks)
        XCTAssertEqual(subscriptions.keepsUnofficialOut(id), false)
    }

    /// A subscription with the option off, whose songs don't say yet what the service now knows.
    private func subscribedBeforeTheServiceSaidSo() async throws -> String {
        try await offerUnofficialSongs([])
        let id = try await subscribe()
        subscriptions.setKeepsUnofficialOut(false, of: id)
        await service.mark(.unofficial, ["Hyperballad"])
        return id
    }

    func testTheOptionTurnedOnDuringAnEditAsksOnceTheEditIsDone() async throws {
        let id = try await subscribedBeforeTheServiceSaidSo()
        await service.suspendNextDescription()
        subscriptions.edits.setDescription("Night", of: id)
        await service.waitUntilDescriptionInFlight()
        subscriptions.setKeepsUnofficialOut(true, of: id)
        var songs = try await listed()
        XCTAssertEqual(songs, ["Hyperballad", "Jóga"])
        await service.resumeDescription()
        try await until("asked after the edit") { test.session.library?.allRows.map(\.title) == ["Jóga"] }
        songs = try await listed()
        XCTAssertEqual(songs, ["Jóga"])
    }

    func testTheOptionTurnedOnDuringADownloadAsksOnceItEnds() async throws {
        let id = try await subscribedBeforeTheServiceSaidSo()
        await service.addSource(songs: 0)
        let library = try XCTUnwrap(test.session.library), playlist = try XCTUnwrap(library.playlists.first { $0.id == id })
        let missing = subscriptions.playlists.rows(for: playlist, library: library)[1]
        subscriptions.toggleDownload(of: missing, in: id)
        for _ in 0..<200 where await service.downloading.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        subscriptions.setKeepsUnofficialOut(true, of: id)
        XCTAssertNil(subscriptions.playlists[id]?.tracks.first?.trackRef.authenticity)
        subscriptions.stop(id)
        try await until("asked after the download") { test.session.library?.allRows.map(\.title) == ["Jóga"] }
        XCTAssertEqual(subscriptions.playlists[id]?.tracks.first?.trackRef.authenticity, .unofficial)
        // Asking downloads nothing: the stopped song stays stopped.
        try await settle(id)
        let downloading = await service.downloading
        XCTAssertEqual(downloading, [])
    }

    func testTheOptionStaysOfferedWhileOnEvenIfTheServiceNoLongerIdentifiesSongs() async throws {
        try await offerUnofficialSongs()
        let id = try await subscribe()
        services = FakeServices(service)
        await subscriptions.finish()
        subscriptions = await opened()
        XCTAssertEqual(subscriptions.keepsUnofficialOut(id), true)
        subscriptions.setKeepsUnofficialOut(false, of: id)
        XCTAssertNil(subscriptions.keepsUnofficialOut(id))
    }

    func testAGridTileOffersTheOptionEvenForAnEmptySubscription() async throws {
        services = FakeServices(service, identifiesUnofficialTracks: true)
        await subscriptions.finish()
        subscriptions = await opened()
        await service.removeAllSongs()
        let id = try await subscribe()
        XCTAssertEqual(try titles(id), [])
        let tile = try XCTUnwrap(subscriptions.playlists.grid(of: nil, in: try XCTUnwrap(test.session.library)).first).id
        XCTAssertNotEqual(tile, id)
        XCTAssertEqual(subscriptions.keepsUnofficialOut(gridTile: tile), true)
        subscriptions.setKeepsUnofficialOut(false, gridTile: tile)
        XCTAssertEqual(subscriptions.keepsUnofficialOut(gridTile: tile), false)
        XCTAssertEqual(subscriptions.playlists[id]?.excludesUnofficialTracks, false)
        subscriptions.setKeepsUnofficialOut(true, gridTile: tile)
        XCTAssertEqual(subscriptions.keepsUnofficialOut(id), true)

        let own = test.session.createPlaylist(base: "Mine")
        XCTAssertNil(subscriptions.keepsUnofficialOut(own))
        XCTAssertNil(subscriptions.keepsUnofficialOut(gridTile: "playlist:" + own))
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

    // MARK: Downloading

    private func row(_ title: String, in id: String) throws -> TrackRow {
        let library = try XCTUnwrap(test.session.library), playlist = try XCTUnwrap(library.playlists.first { $0.id == id })
        return try XCTUnwrap(subscriptions.playlists.rows(for: playlist, library: library).first { $0.title == title })
    }
    private func phase(_ title: String, in id: String) throws -> DownloadPhase? {
        subscriptions.playlists.download(of: try row(title, in: id), in: id)
    }
    private func until(_ what: String, _ isTrue: () async throws -> Bool) async throws {
        for _ in 0..<150 { if try await isTrue() { return }; try await Task.sleep(nanoseconds: 20_000_000) }
        XCTFail("never happened: \(what)")
    }
    /// The service's playlist with a download source: one song is here, three aren't.
    private func subscribeWithSource() async throws -> String {
        await service.addSource(songs: 2)
        try await subscriptions.subscribe(to: "example.com/mix", with: services.plugin)
        let id = try XCTUnwrap(subscriptions.playlists.all.first).playlistID.uuidString
        try await until("the playlist in the library") { self.test.session.library?.playlists.contains { $0.id == id } == true }
        return id
    }

    func testDownloadsFollowTheChosenNumberAndSayHowFarTheyAre() async throws {
        let id = try await subscribeWithSource()
        try await until("half of the first song") { try self.phase("Not here", in: id) == .downloading(0.5) }
        XCTAssertNil(try phase("Hyperballad", in: id))
        XCTAssertEqual(try phase("More 0", in: id), .waiting)
        XCTAssertEqual(subscriptions.playlists.download(of: [id]), .downloading(0.5 / 3))
        let one = await service.downloading
        XCTAssertEqual(one, ["Not here"])
        services.simultaneousDownloads = 2
        subscriptions.simultaneousDownloadsChanged()
        try await until("a second song") { await self.service.downloading.count == 2 }
    }

    func testStoppingOneSongLeavesTheOthersAndHoldsUntilAskedAgain() async throws {
        let id = try await subscribeWithSource()
        try await until("the first song") { try self.phase("Not here", in: id) == .downloading(0.5) }
        subscriptions.toggleDownload(of: try row("Not here", in: id), in: id)
        XCTAssertEqual(try phase("Not here", in: id), .offered)
        try await until("the next song") { try self.phase("More 0", in: id) == .downloading(0.5) }
        XCTAssertTrue(subscriptions.playlists.isSyncing(id))

        // Asked again, it goes ahead of the one still waiting.
        subscriptions.toggleDownload(of: try row("Not here", in: id), in: id)
        XCTAssertEqual(try phase("Not here", in: id), .waiting)
        subscriptions.toggleDownload(of: try row("More 0", in: id), in: id)
        try await until("the song asked for") { try self.phase("Not here", in: id) == .downloading(0.5) }
        XCTAssertEqual(try phase("More 1", in: id), .waiting)
    }

    func testStoppedSongsAreNotDownloadedByThemselvesAgain() async throws {
        let id = try await subscribeWithSource()
        try await until("the first song") { try self.phase("Not here", in: id) == .downloading(0.5) }
        subscriptions.toggleDownload(of: [id])
        try await settle(id)
        XCTAssertEqual(subscriptions.playlists.download(of: [id]), .offered)
        XCTAssertNil(subscriptions.playlists[id]?.lastError)

        subscriptions.refresh(id)
        try await settle(id)
        let none = await service.downloading
        XCTAssertEqual(none, [])
        XCTAssertEqual(try phase("More 1", in: id), .offered)

        // After a relaunch too, and the button still brings them all.
        await subscriptions.finish()
        subscriptions = await opened()
        XCTAssertEqual(subscriptions.playlists.download(of: [id]), .offered)
        subscriptions.toggleDownload(of: [id])
        try await until("the first song again") { try self.phase("Not here", in: id) == .downloading(0.5) }
        XCTAssertEqual(try phase("More 1", in: id), .waiting)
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

    // MARK: Replacement & safe trashing

    private func prepareUpgradeTrack() async throws -> (playlistID: String, oldTrack: LibraryTrack, oldFile: URL) {
        let downloads = test.base.appendingPathComponent("Downloads")
        let oldFile = downloads.appendingPathComponent("old-hyperballad.wav")
        try TestLibrary.wav(at: oldFile, level: 1)
        let oldTrack = LibraryTrack(
            path: oldFile.path, title: "Hyperballad", artist: "Björk",
            album: "Album", genre: "Pop", durationMs: 1_000, fileExtension: "wav"
        )
        let cache = PortableLibraryCache(tracks: [oldTrack])
        try test.store.save(cache)
        test.session.install(
            LoadedPortableLibrary(store: test.store, cache: cache, configured: true),
            indexed: Library.portable(cache, source: "", artworkFolder: test.store.artwork)
        )
        await service.configureUpgradeOnly(for: oldTrack.title)
        let id = try await subscribe()
        let entry = try XCTUnwrap(subscriptions.playlists[id])
        subscriptions.playlists.update(entry.id) {
            let first = $0.tracks[0]
            $0.tracks[0] = SubscribedTrackEntry(
                key: first.key, trackRef: first.trackRef, position: first.position,
                libraryTrackID: oldTrack.id, status: .available, isYouTubeFallback: true
            )
        }
        return (id, oldTrack, oldFile)
    }

    func testReplacementKeepsOldFileWhenSaveIsDelayedThenRefused() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        var saveErrors: [String] = []
        test.session.onError = { saveErrors.append($0) }

        var releaseGate: CheckedContinuation<Void, Never>?
        let gateEntered = expectation(description: "exclusive gate entered")
        let gateTask = Task {
            try await test.session.exclusive {
                gateEntered.fulfill()
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    releaseGate = continuation
                }
            }
        }
        await fulfillment(of: [gateEntered], timeout: 2)

        subscriptions.refresh(id)
        try await settle(id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "Old file must stay while save is delayed")

        let hostDir = test.store.hostFolder.url
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: hostDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hostDir.path) }

        releaseGate?.resume()
        _ = try? await gateTask.value
        try await until("save attempt finished") { !self.test.session.saving && !saveErrors.isEmpty }

        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "Old file must stay when save is refused")
        XCTAssertEqual(test.session.loaded?.cache.tracks.map(\.id), [oldTrack.id])
    }

    func testReplacementKeepsOldFileWhenReferencedBySecondPlaylist() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        let secondID = test.session.createPlaylist(base: "Keep")
        test.session.addTracks([oldTrack.id.uuidString], toPlaylist: secondID)
        try await test.session.flush()

        subscriptions.refresh(id)
        try await settle(id)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()

        let saved = try await test.saved()
        let second = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == secondID })
        XCTAssertEqual(second.trackIDs, [oldTrack.id])
        XCTAssertTrue(saved.tracks.contains { $0.id == oldTrack.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "Old file must stay when referenced by another playlist")
    }

    func testReplacementKeepsOldFileWhenSecondPlaylistReferencesItInSameBatch() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        let secondID = test.session.createPlaylist(base: "Keep")
        try await test.session.flush()

        var releaseGate: CheckedContinuation<Void, Never>?
        let gateEntered = expectation(description: "exclusive gate entered")
        let gateTask = Task {
            try await test.session.exclusive {
                gateEntered.fulfill()
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    releaseGate = continuation
                }
            }
        }
        await fulfillment(of: [gateEntered], timeout: 2)

        subscriptions.refresh(id)
        try await settle(id)
        test.session.addTracks([oldTrack.id.uuidString], toPlaylist: secondID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path))

        releaseGate?.resume()
        try await gateTask.value
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()
        let saved = try await test.saved()
        let second = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == secondID })
        XCTAssertEqual(second.trackIDs, [oldTrack.id])
        XCTAssertTrue(saved.tracks.contains { $0.id == oldTrack.id }, "Old track must remain in cache when referenced in the same batch")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "Old file must stay when referenced in the actually saved library")
    }

    func testReplacementKeepsOldFileWhenSecondPlaylistReferencesItInNextBatch() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        let secondID = test.session.createPlaylist(base: "Keep")
        try await test.session.flush()

        var releaseGate: CheckedContinuation<Void, Never>?
        let gateEntered = expectation(description: "exclusive gate entered")
        let gateTask = Task {
            try await test.session.exclusive {
                gateEntered.fulfill()
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    releaseGate = continuation
                }
            }
        }
        await fulfillment(of: [gateEntered], timeout: 2)

        // Queued before refresh's write in Batch 1: its completion queues addTracks into Batch 2.
        let batch2Queued = expectation(description: "Batch 2 queued")
        test.session.write("hook", completion: { _ in
            self.test.session.addTracks([oldTrack.id.uuidString], toPlaylist: secondID)
            batch2Queued.fulfill()
        }) { _, _ in }
        subscriptions.refresh(id)
        try await settle(id)

        releaseGate?.resume()
        try await gateTask.value
        await fulfillment(of: [batch2Queued], timeout: 2)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()

        let saved = try await test.saved()
        let second = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == secondID })
        XCTAssertEqual(second.trackIDs, [oldTrack.id])
        XCTAssertTrue(saved.tracks.contains { $0.id == oldTrack.id }, "Old track must remain in cache when referenced in the next batch")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "Old file must stay when referenced in the next batch")
    }

    func testReplacementTrashesOldFileAfterConfirmedSaveWhenUnreferenced() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()

        subscriptions.refresh(id)
        try await settle(id)

        try await until("old track removed and file trashed") {
            !FileManager.default.fileExists(atPath: oldFile.path)
                && self.test.session.loaded?.cache.tracks.contains { $0.id == oldTrack.id } == false
        }
        let saved = try await test.saved()
        XCTAssertFalse(saved.tracks.contains { $0.id == oldTrack.id })
    }

    func testSharedFilePathAcrossDistinctUUIDsStaysIntactOnReplacementAndUnsubscribe() async throws {
        let (id, oldTrack, sharedFile) = try await prepareUpgradeTrack()
        let secondID = test.session.createPlaylist(base: "Keep")
        let duplicateTrack = LibraryTrack(
            path: sharedFile.path, title: "Hyperballad (Copy)", artist: "Björk",
            album: "Album", genre: "Pop", durationMs: 1_000, fileExtension: "wav"
        )
        test.session.write("add duplicate") { $0.tracks.append(duplicateTrack) }
        test.session.addTracks([duplicateTrack.id.uuidString], toPlaylist: secondID)
        try await test.session.flush()

        subscriptions.refresh(id)
        try await settle(id)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()
        var saved = try await test.saved()
        XCTAssertFalse(saved.tracks.contains { $0.id == oldTrack.id })
        XCTAssertTrue(saved.tracks.contains { $0.id == duplicateTrack.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: sharedFile.path), "Shared file must stay when another UUID still uses its path")

        subscriptions.unsubscribeRemovingMusic(id)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()
        saved = try await test.saved()
        XCTAssertTrue(saved.tracks.contains { $0.id == duplicateTrack.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: sharedFile.path), "Shared file must stay on unsubscribe when another UUID uses its path")
    }

    func testLateAddTracksAfterRemovalDoesNotLeaveOrphanedUUID() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        let secondID = test.session.createPlaylist(base: "Late")
        try await test.session.flush()

        subscriptions.refresh(id)
        try await settle(id)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()

        test.session.addTracks([oldTrack.id.uuidString], toPlaylist: secondID)
        let saved = try await test.saved()
        let second = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == secondID })
        XCTAssertEqual(second.trackIDs, [])
        XCTAssertFalse(saved.tracks.contains { $0.id == oldTrack.id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
    }

    func testInFlightAddToSecondSubscriptionDoesNotRestoreRemovedTrackOrWriteOrphanedUUID() async throws {
        let (idA, oldTrack, oldFile) = try await prepareUpgradeTrack()
        try await subscriptions.subscribe(to: "example.com/mix-b", with: services.plugin)
        let idB = try XCTUnwrap(subscriptions.playlists.all.first { $0.sourcePlaylistID == "mix-b" }).playlistID.uuidString
        try await settle(idB)

        await service.suspendNextAdd()
        test.session.addTracks([oldTrack.id.uuidString], toPlaylist: idB)
        await service.waitUntilAddInFlight()

        subscriptions.refresh(idA)
        try await settle(idA)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()

        await service.resumeAdd()
        try await settle(idB)
        try await test.session.flush()
        await SubscriptionFinalization.waitForIdle()

        let saved = try await test.saved()
        XCTAssertFalse(saved.tracks.contains { $0.id == oldTrack.id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))

        let playlistA = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == idA })
        XCTAssertFalse(playlistA.trackIDs.contains(oldTrack.id))
        XCTAssertEqual(playlistA.trackIDs.count, 1)

        let playlistB = try XCTUnwrap(saved.playlists.first { $0.id.uuidString == idB })
        XCTAssertEqual(playlistB.trackIDs, [])
        let entryB = try XCTUnwrap(subscriptions.playlists[idB])
        XCTAssertEqual(entryB.tracks.count, 1)
        XCTAssertNil(entryB.tracks[0].libraryTrackID)
        XCTAssertEqual(entryB.tracks[0].status, .pending)
    }

    func testUnsubscribeRemovingMusicKeepsFileWhenSaveFailsThenTrashesAfterSuccess() async throws {
        let (id, oldTrack, oldFile) = try await prepareUpgradeTrack()
        let hostDir = test.store.hostFolder.url
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: hostDir.path)
        var saveErrors: [String] = []
        test.session.onError = { saveErrors.append($0) }

        subscriptions.unsubscribeRemovingMusic(id)
        try await until("unsubscribe save refused") { !self.test.session.saving && !saveErrors.isEmpty }
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path), "File must stay when unsubscribe save is refused")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hostDir.path)
        try await test.session.flush()
        // Re-subscribe to a fresh playlist pointing to oldFile and unsubscribe cleanly while writable.
        let id2 = try await subscribe()
        subscriptions.unsubscribeRemovingMusic(id2)
        try await until("unsubscribed track removed and file trashed") {
            !FileManager.default.fileExists(atPath: oldFile.path)
                && self.test.session.loaded?.cache.tracks.contains { $0.id == oldTrack.id } == false
        }
        let saved = try await test.saved()
        XCTAssertFalse(saved.tracks.contains { $0.id == oldTrack.id })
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
    var simultaneousDownloads = 1

    init(_ fake: FakeService, identifiesUnofficialTracks: Bool = false) {
        self.fake = fake
        let notice = PluginServiceNotice(matchingErrorKeywords: ["verify"], message: "Needs a phone", alertMessage: "Verify first", actionLabel: "Verify…", url: "https://example.com")
        let manifest = PluginManifest(id: "example", name: "Example", version: "1", description: "", roles: ["playlistSource"], executable: [:],
                                      playlistFeatures: .init(canCreate: true, canEditDescription: true, artworkVerificationNotice: notice,
                                                              identifiesUnofficialTracks: identifiesUnofficialTracks))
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
    private var secondTracks: [TrackRef] = []
    func removeAllSongs() { tracks = [] }
    private var holdNextAdd = false
    private var addArrived = false
    private var addInFlight: CheckedContinuation<Void, Never>?
    private var addGate: CheckedContinuation<Void, Never>?

    /// The playlist's songs as they are now said to be, without changing its revision.
    func mark(_ authenticity: TrackAuthenticity, _ titles: [String]) {
        for index in tracks.indices where titles.contains(tracks[index].title) { tracks[index].authenticity = authenticity }
    }

    private var holdDescription = false, descriptionArrived = false
    private var descriptionInFlight: CheckedContinuation<Void, Never>?
    private var descriptionGate: CheckedContinuation<Void, Never>?
    func suspendNextDescription() { holdDescription = true }
    func waitUntilDescriptionInFlight() async {
        guard !descriptionArrived else { return }
        await withCheckedContinuation { descriptionInFlight = $0 }
    }
    func resumeDescription() {
        holdDescription = false
        descriptionGate?.resume()
        descriptionGate = nil
    }

    static func song(_ id: String, _ title: String) -> TrackRef {
        TrackRef(source: "example", sourceID: id, title: title, artists: ["Björk"], album: "Album", remoteItemUID: "uid-" + id)
    }

    func suspendNextAdd() {
        holdNextAdd = true
        addArrived = false
    }
    func waitUntilAddInFlight() async {
        guard holdNextAdd, !addArrived else { return }
        await withCheckedContinuation { addInFlight = $0 }
    }
    func resumeAdd() {
        holdNextAdd = false
        addArrived = false
        addGate?.resume()
        addGate = nil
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
        if url.lastPathComponent == "mix-b" {
            return PlaylistFetchResult(playlist: Playlist(source: "example", sourceID: "mix-b", title: "Mix B", revision: "\(secondTracks.count)"), tracks: secondTracks)
        }
        return PlaylistFetchResult(playlist: Playlist(source: "example", sourceID: "mix", title: "Mix", revision: "\(tracks.count)"), tracks: tracks)
    }
    func listUserPlaylists() throws -> [RemotePlaylistSummary] {
        try edit("list")
        return [RemotePlaylistSummary(id: "mix", title: "Mix", url: URL(string: "https://example.com/mix")!)]
    }
    func createPlaylist(request: PlaylistCreateRequest) throws -> PlaylistCreateResult {
        PlaylistCreateResult(playlist: Playlist(source: "example", sourceID: "new", title: request.name, revision: "0"), url: URL(string: "https://example.com/new")!)
    }
    func addTracksToPlaylist(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult {
        if holdNextAdd {
            addArrived = true
            addInFlight?.resume()
            addInFlight = nil
            await withCheckedContinuation { addGate = $0 }
        }
        try edit("add")
        let found = request.tracks.enumerated().map { PlaylistAddedTrackResult(index: $0.offset, matchedTrack: Self.song("new-\($0.offset)", $0.element.title)) }
        if request.playlistID == "mix-b" { secondTracks += found.map(\.matchedTrack) }
        else { tracks += found.map(\.matchedTrack) }
        return PlaylistAddTracksResult(added: found)
    }
    func removeTracksFromPlaylist(request: PlaylistRemoveTracksRequest) throws { try edit("remove " + request.trackIDs.joined()) }
    func reorderPlaylist(request: PlaylistReorderRequest) throws { try edit("reorder") }
    func renamePlaylist(request: PlaylistRenameRequest) throws { try edit("rename " + request.name) }
    func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws {
        if holdDescription {
            descriptionArrived = true
            descriptionInFlight?.resume()
            descriptionInFlight = nil
            await withCheckedContinuation { descriptionGate = $0 }
        }
        try edit("describe " + request.description)
    }
    func setPlaylistArtwork(request: PlaylistArtworkRequest) throws { try edit("cover") }

    func fetchPlaylist(pluginID: String, url: String) throws -> PlaylistFetchResult { try fetch(url: URL(string: url)!) }

    /// With a source, downloads reach half and stay there until they are stopped or refused.
    private var hasSource = false
    private var upgradeTargets: Set<String> = []
    private(set) var downloading: [String] = []
    func addSource(songs: Int) {
        hasSource = true
        tracks += (0..<songs).map { Self.song("more-\($0)", "More \($0)") }
    }
    func configureUpgradeOnly(for title: String) {
        hasSource = true
        tracks = [Self.song("hb", title)]
        upgradeTargets = [title]
    }
    func orderedResolvers(includeYouTubeFallback: Bool) -> [String] { hasSource ? ["source"] : [] }
    func searchCandidates(resolverID: String, track: TrackRef, policy: QualityPolicy, onPartial: @escaping @Sendable ([Candidate]) -> Void) -> [Candidate] {
        if upgradeTargets.contains(track.title) {
            return [Candidate(resolver: "source", token: track.title, displayName: track.title, title: track.title, artist: "Björk", durationMs: 1_000, container: "wav", codec: "pcm", bitrateKbps: 1411)]
        }
        // Nothing better than the song that is here.
        return track.title == "Hyperballad" ? [] : [Candidate(resolver: "source", token: track.title, displayName: track.title, title: track.title, artist: "Björk", container: "mp3", codec: "mp3", bitrateKbps: 320)]
    }
    func downloadCandidate(resolverID: String, candidate: Candidate, destinationDir: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if upgradeTargets.contains(candidate.token) {
            try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
            let url = destinationDir.appendingPathComponent("upgraded-\(UUID().uuidString).wav")
            try Self.wav(at: url, level: 7)
            return url
        }
        downloading.append(candidate.token)
        onProgress(0.5)
        defer { downloading.removeAll { $0 == candidate.token } }
        try await Task.sleep(nanoseconds: 60_000_000_000)
        throw PluginError(code: .unsupported, message: "")
    }

    private static func wav(at url: URL, level: UInt8) throws {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(repeating: level, count: 8000 * 2)
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        try (data + Data("data".utf8) + bytes(UInt32(samples.count)) + samples).write(to: url)
    }
}
