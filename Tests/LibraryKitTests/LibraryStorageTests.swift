import XCTest
@testable import LibraryKit

/// What the app remembers survives unplugged iPods, damaged files and moved folders.
final class LibraryStorageTests: XCTestCase {
    func testTrackWidthsRoundTripAndLegacySettings() throws {
        let decoder = JSONDecoder()
        var settings = try decoder.decode(PortableSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.trackColumnWidthsByList, [:])
        settings.trackColumnWidthsByList = ["allSongs": ["title": 0.55, "artist": 0.45]]
        XCTAssertEqual(try decoder.decode(PortableSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    /// A folder that looks like a connected iPod, inside a folder to delete afterwards.
    private func fixture() throws -> (base: URL, mountPoint: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("library-storage-" + UUID().uuidString)
        let root = base.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("iPod_Control"), withIntermediateDirectories: true)
        return (base, root)
    }

    func testUnavailablePortableRegistryDoesNotRecreateMountPoint() throws {
        let (base, mountPoint) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = PortableLibraryStore(root: mountPoint, hostID: "a")
        try FileManager.default.removeItem(at: mountPoint)
        XCTAssertThrowsError(try store.register(name: "Host"))
        XCTAssertThrowsError(try store.save(PortableLibraryCache()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mountPoint.path))
    }

    func testFavoriteRoundTripAndOldTracksRemainCompatible() throws {
        let track = LibraryTrack(path: "/music/a.mp3", title: "A", fileExtension: "mp3", rating: 4)
        let legacy = try JSONEncoder().encode(track)
        XCTAssertNil(try JSONDecoder().decode(LibraryTrack.self, from: legacy).isFavorite)
        var favorite = track
        favorite.isFavorite = true
        let restored = try JSONDecoder().decode(LibraryTrack.self, from: JSONEncoder().encode(favorite))
        XCTAssertEqual(restored.isFavorite, true)
        XCTAssertEqual(restored.rating, 4, "Favorites must not alter the iPod star rating")
        let (base, mountPoint) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = PortableLibraryStore(root: mountPoint, hostID: "favorite-test")
        try store.save(PortableLibraryCache(tracks: [favorite]))
        XCTAssertEqual(try store.cache().tracks.first?.isFavorite, true)
        favorite.isFavorite = false
        try store.save(PortableLibraryCache(tracks: [favorite]))
        XCTAssertEqual(try store.cache().tracks.first?.isFavorite, false)
        XCTAssertEqual(try JSONDecoder().decode(LibraryTrack.self, from: JSONEncoder().encode(favorite)).isFavorite, false)
    }

    func testOfflineFavoriteReferenceFollowsRelocatedSource() {
        let id = UUID()
        var cache = PortableLibraryCache()
        cache.favoriteReferences = [PortableFavoriteReference(id: id, path: "/old/music/album/song.mp3")]
        cache.relocateFavoriteReferences(from: "/old/music", to: "/new/music")
        XCTAssertEqual(cache.favoriteReferences?.first?.path, "/new/music/album/song.mp3")
        XCTAssertEqual(cache.cachedTracksIncludingFavorites().first?.id, id)
        XCTAssertTrue(cache.tracks.isEmpty)
        cache.forgetFavoriteReferences(under: "/new/music")
        XCTAssertTrue(cache.favoriteReferences?.isEmpty == true)
    }

    func testMovingSourceDoesNotRelocateEntriesCoveredByRemainingSource() {
        let child = PortableFavoriteReference(id: UUID(), path: "/music/child/song.mp3")
        let moved = PortableFavoriteReference(id: UUID(), path: "/music/other/song.mp3")
        var cache = PortableLibraryCache()
        cache.favoriteReferences = [child, moved]
        cache.offlineTracks = [LibraryTrack(id: child.id, path: child.path, title: "Child", fileExtension: "mp3", isFavorite: true)]
        cache.relocateFavoriteReferences(from: "/music", to: "/new", keeping: ["/music/child"])
        XCTAssertEqual(cache.favoriteReferences?.first(where: { $0.id == child.id })?.path, child.path)
        XCTAssertEqual(cache.favoriteReferences?.first(where: { $0.id == moved.id })?.path, "/new/other/song.mp3")
        XCTAssertEqual(cache.offlineTracks?.first?.path, child.path)
    }

    func testRemovingSourceKeepsOfflineFavoritesCoveredByAnotherSource() {
        let nested = PortableFavoriteReference(id: UUID(), path: "/music/live/song.mp3")
        let sibling = PortableFavoriteReference(id: UUID(), path: "/music/other/song.mp3")
        let lookalike = PortableFavoriteReference(id: UUID(), path: "/music/live-other/song.mp3")
        var cache = PortableLibraryCache()
        cache.favoriteReferences = [nested, sibling, lookalike]
        cache.forgetFavoriteReferences(under: "/music", keeping: ["/music/live/"])
        XCTAssertEqual(cache.favoriteReferences, [nested])
        cache.forgetFavoriteReferences(under: "/music/live", keeping: [])
        XCTAssertTrue(cache.favoriteReferences?.isEmpty == true)
    }

    func testDuplicateMusicReferencesPreservePlaylistAndFavorites() {
        let firstID = UUID(), playlistID = UUID()
        let first = LibraryTrack(id: firstID, path: "/music/live/song.mp3", title: "Song", fileExtension: "mp3", rating: 3, isFavorite: true)
        let second = LibraryTrack(id: playlistID, path: "/music/live/../live/song.mp3", title: "Song", fileExtension: "mp3")
        var cache = PortableLibraryCache(tracks: [first, second], playlists: [LibraryPlaylist(name: "Saved", trackIDs: [firstID, playlistID])])
        cache.coalesceMusicTracks { URL(fileURLWithPath: $0).standardizedFileURL.path }
        XCTAssertEqual(cache.tracks.count, 1)
        XCTAssertEqual(cache.tracks[0].id, firstID)
        XCTAssertEqual(cache.tracks[0].isFavorite, true)
        XCTAssertEqual(cache.tracks[0].rating, 3)
        XCTAssertEqual(cache.playlists[0].trackIDs, [firstID, firstID])
    }

    func testOfflineTracksRetainIdentityAndChoicesButStayOutOfView() {
        let added = Date(timeIntervalSince1970: 1_000)
        let favorite = LibraryTrack(path: "/music/favorite.mp3", title: "Favorite", fileExtension: "mp3", rating: 4, isFavorite: true, playCount: 12, dateAdded: added)
        let playlistTrack = LibraryTrack(path: "/music/playlist.mp3", title: "Playlist track", fileExtension: "mp3", dateAdded: added)
        var cache = PortableLibraryCache(tracks: [], playlists: [LibraryPlaylist(name: "Saved", trackIDs: [playlistTrack.id])])
        cache.reconcileOfflineTracks(previous: [favorite, playlistTrack], keeping: ["/music"])
        XCTAssertTrue(cache.tracks.isEmpty)
        let hints = cache.cachedTracksIncludingFavorites()
        XCTAssertEqual(hints.first { $0.id == favorite.id }?.rating, 4)
        XCTAssertEqual(hints.first { $0.id == favorite.id }?.playCount, 12)
        XCTAssertEqual(hints.first { $0.id == favorite.id }?.dateAdded, added)
        XCTAssertEqual(hints.first { $0.id == playlistTrack.id }?.id, playlistTrack.id)
        cache.forgetFavoriteReferences(under: "/music")
        XCTAssertTrue(cache.cachedTracksIncludingFavorites().isEmpty)
    }

    func testFailedRepairPreservesValidBackup() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("failed-repair-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = DeviceDataFolder(url: base)
        let old = PortableSettings()
        try folder.write(old, to: "settings.json")
        var next = old; next.sidebarOpen = false
        try folder.write(next, to: "settings.json")
        let primary = base.appendingPathComponent("settings.json")
        let backup = base.appendingPathComponent("settings.json.bak")
        let originalBackup = try Data(contentsOf: backup)
        try Data("{broken".utf8).write(to: primary)
        XCTAssertThrowsError(try folder.write(next, to: "settings.json", replacing: { _, _ in
            throw LibraryStorageError.io("Simulated write failure")
        }))
        XCTAssertEqual(try Data(contentsOf: backup), originalBackup)
        XCTAssertTrue(try XCTUnwrap(folder.readChecked(PortableSettings.self, from: "settings.json")).sidebarOpen)
        try folder.write(next, to: "settings.json")
        XCTAssertFalse(try XCTUnwrap(folder.readChecked(PortableSettings.self, from: "settings.json")).sidebarOpen)
        XCTAssertEqual(try Data(contentsOf: backup), originalBackup)
    }

    func testUnreadablePrimaryCanReachRepairWithoutTouchingBackup() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("unreadable-primary-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = DeviceDataFolder(url: base)
        let settings = PortableSettings()
        try folder.write(settings, to: "settings.json")
        try folder.write(settings, to: "settings.json")
        let primary = base.appendingPathComponent("settings.json")
        let backup = base.appendingPathComponent("settings.json.bak")
        let previous = try Data(contentsOf: backup)
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        var attemptedRepair = false
        XCTAssertThrowsError(try folder.write(settings, to: "settings.json", replacing: { _, destination in
            attemptedRepair = destination.standardizedFileURL.path == primary.standardizedFileURL.path
            throw LibraryStorageError.io("Simulated write failure")
        }))
        XCTAssertTrue(attemptedRepair, "Unreadable primary should not prevent trying to repair it")
        XCTAssertEqual(try Data(contentsOf: backup), previous)
    }

    func testCorruptLibraryDoesNotBecomeAnEmptyCache() throws {
        let (base, mountPoint) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = PortableLibraryStore(root: mountPoint, hostID: "corrupt-test")
        XCTAssertTrue(try store.cacheChecked().tracks.isEmpty, "A genuinely absent cache starts empty")
        try FileManager.default.createDirectory(at: store.hostFolder.url, withIntermediateDirectories: true)
        let current = store.hostFolder.url.appendingPathComponent("library.json")
        let backup = store.hostFolder.url.appendingPathComponent("library.json.bak")
        let broken = Data("{broken".utf8)
        try broken.write(to: current); try broken.write(to: backup)
        XCTAssertThrowsError(try store.cacheChecked())
        XCTAssertThrowsError(try store.cache())
        XCTAssertEqual(try Data(contentsOf: current), broken)
        XCTAssertEqual(try Data(contentsOf: backup), broken)
    }

    func testFailedLibrarySaveIsRetriedBeforeEjection() async throws {
        let (base, mountPoint) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = PortableLibraryStore(root: mountPoint, hostID: "retry-test")
        let writer = PortableLibraryWriter()
        let song = LibraryTrack(path: "/song.mp3", title: "Song", fileExtension: "mp3", isFavorite: true)
        let unavailable = base.appendingPathComponent("detached-control")
        try FileManager.default.moveItem(at: mountPoint.appendingPathComponent("iPod_Control"), to: unavailable)
        do { try await writer.save(PortableLibraryCache(tracks: [song]), to: store); XCTFail("Save must fail without the device") } catch {}
        var ejected = false
        do { try await writer.flush(); ejected = true } catch {}
        XCTAssertFalse(ejected, "A failed flush must prevent ejection")
        try FileManager.default.moveItem(at: unavailable, to: mountPoint.appendingPathComponent("iPod_Control"))
        try await writer.flush()
        XCTAssertEqual(try store.cacheChecked().tracks.first?.isFavorite, true)
    }

    func testLibraryGateWaitsForEarlierWriteBeforeRefresh() async {
        let gate = PortableLibraryGate()
        await gate.acquire()
        let started = expectation(description: "refresh is waiting")
        let finished = expectation(description: "refresh runs after save")
        let flag = TestOperationFlag()
        let refresh = Task {
            started.fulfill()
            await gate.acquire()
            await flag.mark()
            finished.fulfill()
            await gate.release()
        }
        await fulfillment(of: [started], timeout: 2)
        let ranTooEarly = await flag.value
        XCTAssertFalse(ranTooEarly, "Refresh must not start before the write releases the gate")
        await gate.release()
        await fulfillment(of: [finished], timeout: 2)
        await refresh.value
    }

    func testPartialPreferencesAndCrossPlatformJSONPreserveChoices() throws {
        let decoder = JSONDecoder()
        let partial = try decoder.decode(PortableSettings.self, from: Data(#"{"musicViewMode":"By Artist","futureField":42}"#.utf8))
        XCTAssertEqual(partial.version, 1); XCTAssertTrue(partial.syncArtwork); XCTAssertEqual(partial.musicViewMode, "By Artist")
        XCTAssertTrue(partial.sidebarOpen); XCTAssertTrue(partial.sectionTabs.isEmpty); XCTAssertTrue(partial.gridArtworkSizes.isEmpty)
        var choices = partial
        choices.lastTab = "movies"; choices.sidebarWidth = 287; choices.sidebarOpen = false; choices.gridArtworkSizes["albums"] = 220
        choices.sectionTabs = ["music": "albums", "videos": "movies"]
        let saved = try decoder.decode(PortableSettings.self, from: JSONEncoder().encode(choices))
        XCTAssertEqual(saved.lastTab, "movies"); XCTAssertEqual(saved.sidebarWidth, 287)
        XCTAssertFalse(saved.sidebarOpen); XCTAssertEqual(saved.sectionTabs, choices.sectionTabs); XCTAssertEqual(saved.gridArtworkSizes["albums"], 220)
        let roundTrip = try decoder.decode(PortableSettings.self, from: JSONEncoder().encode(partial))
        XCTAssertEqual(roundTrip.musicViewMode, partial.musicViewMode)
        // The favorite icon and the hidden list columns: defaults when absent, kept once chosen.
        XCTAssertEqual(partial.favoriteIcon, "heart"); XCTAssertNil(partial.hiddenTrackColumns)
        choices.favoriteIcon = "star"; choices.hiddenTrackColumns = ["artist", "year"]
        let list = try decoder.decode(PortableSettings.self, from: JSONEncoder().encode(choices))
        XCTAssertEqual(list.favoriteIcon, "star"); XCTAssertEqual(list.hiddenTrackColumns, ["artist", "year"])
        XCTAssertFalse(partial.albumFavoritesOnly)
        XCTAssertEqual(partial.albumSortPrimary, "title")
        XCTAssertEqual(partial.albumSortSecondary, "artist")
        XCTAssertTrue(partial.albumSortAscending)
        choices.albumFavoritesOnly = true
        choices.albumSortPrimary = "rating"
        choices.albumSortSecondary = "year"
        choices.albumSortAscending = false
        XCTAssertTrue(partial.gridSorts.isEmpty)
        choices.gridSorts["playlists"] = GridSortSetting(primary: "songs", secondary: "title", ascending: false)
        let browser = try decoder.decode(PortableSettings.self, from: JSONEncoder().encode(choices))
        XCTAssertTrue(browser.albumFavoritesOnly)
        XCTAssertEqual(browser.albumSortPrimary, "rating")
        XCTAssertEqual(browser.albumSortSecondary, "year")
        XCTAssertFalse(browser.albumSortAscending)
        XCTAssertEqual(browser.gridSorts["playlists"], GridSortSetting(primary: "songs", secondary: "title", ascending: false))
        let hosts = try decoder.decode(KnownHosts.self, from: Data(#"{"hosts":[{"id":"windows","name":"PC"},{"id":"linux"}]}"#.utf8))
        XCTAssertEqual(hosts.version, 1); XCTAssertTrue(hosts.hosts[0].sources.isEmpty); XCTAssertEqual(hosts.hosts[1].name, "linux")
        let cache = try decoder.decode(PortableLibraryCache.self, from: Data(#"{"tracks":[]}"#.utf8))
        XCTAssertTrue(cache.playlists.isEmpty)
        XCTAssertTrue(cache.videoPlaylists.isEmpty)
        let legacyDocument = try decoder.decode(LibraryDocument.self, from: Data(#"{"tracks":[],"playlists":[]}"#.utf8))
        XCTAssertTrue(legacyDocument.videoPlaylists.isEmpty)
    }

    func testVideoPlaylistsRoundTripSeparatelyFromMusicPlaylists() throws {
        let music = LibraryPlaylist(name: "Songs")
        let video = LibraryPlaylist(name: "Clips")
        let cache = PortableLibraryCache(playlists: [music], videoPlaylists: [video])
        let decoded = try JSONDecoder().decode(PortableLibraryCache.self, from: JSONEncoder().encode(cache))
        XCTAssertEqual(decoded.playlists, [music])
        XCTAssertEqual(decoded.videoPlaylists, [video])
    }

    func testBackupPreferencesRecoverWithoutErasingOtherFields() throws {
        let (base, mountPoint) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let folder = DeviceDataFolder(mountPoint: mountPoint)
        var settings = PortableSettings(); settings.musicViewMode = "By Artist"; settings.syncArtwork = false
        try folder.write(settings, to: "settings.json")
        try folder.write(settings, to: "settings.json")
        try Data("{".utf8).write(to: folder.url.appendingPathComponent("settings.json"))
        let recovered = try XCTUnwrap(folder.read(PortableSettings.self, from: "settings.json"))
        XCTAssertEqual(recovered.musicViewMode, "By Artist"); XCTAssertFalse(recovered.syncArtwork)
    }

    func testHostsArePortableAndRelocationKeepsSourceIdentity() throws {
        let (base, root) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let a = PortableLibraryStore(root: root, hostID: "mac")
        let original = try a.register(name: "Mac", musicFolder: URL(fileURLWithPath: "/music"))
        let relocated = try a.register(name: "Renamed Mac", musicFolder: URL(fileURLWithPath: "/new/music"))
        XCTAssertEqual(original.sources.first?.id, relocated.sources.first?.id)
        let b = PortableLibraryStore(root: root, hostID: "windows")
        _ = try b.register(name: "PC", musicFolder: URL(fileURLWithPath: "/pc-music"))
        let registry = try XCTUnwrap(a.data.read(KnownHosts.self, from: "known_hosts.json"))
        XCTAssertEqual(registry.hosts.count, 2)
        XCTAssertEqual(registry.hosts.first { $0.id == "mac" }?.sources.first?.path, "/new/music")
        try a.save(PortableLibraryCache(tracks: [LibraryTrack(path: "/music/a.mp3", title: "A", fileExtension: "mp3")]))
        XCTAssertEqual(try a.cache().tracks.count, 1)
        XCTAssertTrue(try b.cache().tracks.isEmpty)
    }

    func testDamagedRegistryDoesNotEraseKnownHosts() throws {
        let (base, root) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = PortableLibraryStore(root: root, hostID: "a")
        _ = try store.register(name: "Mac")
        let file = store.data.url.appendingPathComponent("known_hosts.json")
        let damaged = Data("{".utf8)
        try damaged.write(to: file)
        XCTAssertThrowsError(try store.register(name: "Renamed"))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    func testSafeReplaceAndDataFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("librarykit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = DeviceDataFolder(mountPoint: dir)
        var record = DeviceSyncRecord(deviceID: "x", deviceName: "Test")
        record.lyricsFixedDates[UUID()] = Date(timeIntervalSince1970: 1_700_000_000.123456)
        try folder.write(record, to: "r.json")
        record.deviceName = "Second"
        try folder.write(record, to: "r.json")
        let back = try XCTUnwrap(folder.read(DeviceSyncRecord.self, from: "r.json"))
        XCTAssertEqual(back, record, "dates must survive with their fractions of a second")
        // A damaged file falls back to the previous generation.
        try Data("{".utf8).write(to: folder.url.appendingPathComponent("r.json"))
        XCTAssertEqual(folder.read(DeviceSyncRecord.self, from: "r.json")?.deviceName, "Test")
    }

    func testDataFolderReadsLegacyFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("librarykit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = DeviceDataFolder(url: dir.appendingPathComponent("iPod Pro Max/Data", isDirectory: true))
        try legacy.write(DeviceSyncRecord(deviceID: "x", deviceName: "Old"), to: "r.json")
        let folder = DeviceDataFolder(mountPoint: dir)
        XCTAssertEqual(folder.url.lastPathComponent, "Persistent Data")
        XCTAssertEqual(folder.read(DeviceSyncRecord.self, from: "r.json")?.deviceName, "Old")
        try folder.write(DeviceSyncRecord(deviceID: "x", deviceName: "New"), to: "r.json")
        XCTAssertEqual(folder.read(DeviceSyncRecord.self, from: "r.json")?.deviceName, "New")
    }
}

private actor TestOperationFlag {
    private(set) var value = false
    func mark() { value = true }
}
