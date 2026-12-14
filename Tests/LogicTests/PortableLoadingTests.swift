#if os(macOS)
import Foundation
import iPodKit
import LibraryKit
import XCTest
@testable import AppLogic

/// Reading the music folders again must never lose who a song is: its favorite, rating, plays and
/// playlists stay with it when a disk is unplugged, a folder moves or another one overlaps it.
@MainActor
final class PortableLoadingTests: XCTestCase {
    private var base: URL!
    private var root: URL { base.appendingPathComponent("iPod") }
    private var music: URL { base.appendingPathComponent("Music") }
    private var nested: URL { music.appendingPathComponent("Nested") }
    private var moved: URL { base.appendingPathComponent("Moved") }

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("portable-loading-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try IPodDevice.createSimulatedIPod(at: root)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    // MARK: One folder

    func testAFavoriteComesBackWithItsFile() async throws {
        let song = try add("Song", to: music)
        var loaded = try await load(music)
        let id = try XCTUnwrap(loaded.cache.tracks.first?.id)
        loaded.cache.tracks[0].isFavorite = true
        try save(loaded)

        try remove(song)
        let missing = try await load()
        XCTAssertTrue(missing.cache.tracks.isEmpty)
        XCTAssertEqual(missing.cache.favoriteReferences?.map(\.id), [id])

        try add("Song", to: music)
        let back = try await load()
        XCTAssertEqual(back.cache.tracks.map(\.id), [id])
        XCTAssertEqual(back.cache.tracks.first?.isFavorite, true)
    }

    /// Even when the app quit before reading the folders again.
    func testRemovingAFolderForgetsItsFavorites() async throws {
        try add("Song", to: music)
        var loaded = try await load(music)
        loaded.cache.tracks[0].isFavorite = true
        try save(loaded)
        try loaded.store.removeSource(id: try source(music, in: loaded.store).id)
        let removed = try await load()
        XCTAssertTrue(removed.cache.tracks.isEmpty)
        XCTAssertEqual(removed.cache.favoriteReferences?.isEmpty, true)
    }

    func testADamagedLibraryIsLeftUntouched() async throws {
        let store = try await load(music).store
        let files = ["library.json", "library.json.bak"].map(store.hostFolder.url.appendingPathComponent)
        for file in files { try Data("{broken".utf8).write(to: file) }
        do {
            _ = try await load()
            XCTFail("A damaged library must not be replaced")
        } catch {
            for file in files { XCTAssertEqual(try Data(contentsOf: file), Data("{broken".utf8)) }
        }
    }

    // MARK: A folder inside another

    func testOverlappingFoldersDoNotDoubleSongs() async throws {
        let known = try await openNested()
        for _ in 0..<2 { try await assertKnown(known, in: nested) }
    }

    func testAHiddenFolderIsReadWhenAsked() async throws {
        let known = try await openNested()
        let hidden = music.appendingPathComponent(".Hidden")
        let song = try add("Hidden", to: hidden)
        _ = try known.store.addSource(kind: .music, path: hidden.path)
        let loaded = try await load()
        XCTAssertTrue(loaded.cache.tracks.contains { $0.path == song.path })
    }

    func testAMovedFolderKeepsItsSongs() async throws {
        let known = try await openNested()
        try move(nested, to: moved, in: known.store)
        try await assertKnown(known, in: moved)
    }

    /// Its files come back one at a time, and it moves again in between.
    func testAFolderMovedTwiceWhileItsFilesWereAway() async throws {
        let known = try await openNested()
        try known.removeFiles(in: nested)
        let child = try source(nested, in: known.store).id.uuidString
        try move(nested, to: moved, in: known.store)
        var loaded = try await load()
        XCTAssertEqual(loaded.cache.sourcePaths?[child], moved.path)
        XCTAssertEqual(loaded.cache.sourcePathHistory?[child]?.contains(nested.path), true)

        try add("Favorite", to: moved)
        loaded = try await load()
        XCTAssertEqual(track("Favorite", in: moved, of: loaded)?.id, known.favorite)
        XCTAssertEqual(loaded.cache.sourcePathHistory?[child]?.contains(nested.path), true)

        let again = base.appendingPathComponent("Moved Again")
        try move(moved, to: again, in: known.store)
        loaded = try await load()
        XCTAssertEqual(track("Favorite", in: again, of: loaded)?.id, known.favorite)

        try add("Playlist", to: again)
        loaded = try await assertKnown(known, in: again)
        XCTAssertNil(loaded.cache.sourcePathHistory?[child], "Every song is found: old places are forgotten")
    }

    func testRemovingTheOuterFolderKeepsTheInnerOne() async throws {
        let known = try await openNested()
        try known.removeFiles(in: nested)
        try move(nested, to: moved, in: known.store)
        _ = try await load()
        try known.store.removeSource(id: try source(music, in: known.store).id)
        let without = try await load()
        XCTAssertEqual(without.cache.offlineTracks?.contains { $0.id == known.favorite }, true)
        try add("Favorite", to: moved)
        try add("Playlist", to: moved)
        try await assertKnown(known, in: moved)
    }

    func testMovingTheOuterFolderLeavesTheInnerOne() async throws {
        let known = try await openNested()
        try known.removeFiles(in: nested)
        _ = try await load()
        _ = try known.store.register(name: "Test", musicFolder: base.appendingPathComponent("Elsewhere"))
        let parentMoved = try await load()
        let song = nested.appendingPathComponent("Favorite.wav")
        XCTAssertEqual(parentMoved.cache.offlineTracks?.contains { $0.id == known.favorite && $0.path == song.path }, true)
        try add("Favorite", to: nested)
        let back = try await load()
        XCTAssertEqual(track("Favorite", in: nested, of: back)?.id, known.favorite)
    }

    /// The outer folder is removed while the inner one is away, with and without the app quitting in between.
    func testAFavoriteAwayOutlivesTheOuterFolder() async throws {
        let known = try await openNested()
        try known.removeFiles(in: nested)
        let before = try await load()
        try known.store.removeSource(id: try source(music, in: known.store).id)
        let removed = try await PortableLoading.load(refresh: true, removedKind: .music, removedSourcePath: music.path, root: root, legacyLibraryURL: noLegacy)
        XCTAssertTrue(removed.cache.tracks.isEmpty)
        XCTAssertEqual(removed.cache.favoriteReferences?.contains { $0.id == known.favorite }, true)

        try known.store.save(before.cache)
        let restarted = try await load()
        XCTAssertTrue(restarted.cache.tracks.isEmpty)
        XCTAssertEqual(restarted.cache.favoriteReferences?.contains { $0.id == known.favorite }, true)

        try add("Favorite", to: nested)
        try add("Playlist", to: nested)
        try await assertKnown(known, in: nested)
    }

    /// The folder moved, its files were away at first, then came back changed.
    func testARelocatedFolderKeepsItsSongsEvenChanged() async throws {
        let known = try await openNested()
        try known.store.removeSource(id: try source(music, in: known.store).id)
        _ = try await load()
        try known.removeFiles(in: nested)
        try FileManager.default.moveItem(at: nested, to: moved)
        _ = try known.store.register(name: "Test", musicFolder: moved)
        let away = try await load()
        XCTAssertTrue(away.cache.tracks.isEmpty)
        XCTAssertEqual(away.cache.offlineTracks?.contains { $0.id == known.inPlaylist && $0.path.hasPrefix(moved.path + "/") }, true)
        for name in ["Favorite", "Playlist"] {
            let file = try add(name, to: moved)
            var data = try Data(contentsOf: file)
            data.append(0)
            try data.write(to: file)
        }
        try await assertKnown(known, in: moved)
    }

    // MARK: From the first versions

    func testTheFirstLibraryFormatKeepsItsSongsAndPlaylists() async throws {
        let song = try add("Song", to: music)
        let track = LibraryTrack(path: song.path, title: "Song", fileExtension: "wav")
        var old = LibraryKit.LibraryDocument(tracks: [track], playlists: [LibraryPlaylist(name: "Old", trackIDs: [track.id])])
        old.musicFolderPath = music.path
        let bytes = try JSONEncoder().encode(old)
        try bytes.write(to: noLegacy)
        for refresh in [false, true] {
            let loaded = try await PortableLoading.load(refresh: refresh, root: root, legacyLibraryURL: noLegacy)
            XCTAssertEqual(loaded.cache.tracks.map(\.id), [track.id])
            XCTAssertEqual(loaded.cache.playlists.first?.trackIDs, [track.id])
        }
        XCTAssertEqual(try Data(contentsOf: noLegacy), bytes, "The old file is never changed")
    }

    // MARK: Helpers

    private var noLegacy: URL { base.appendingPathComponent("first-library.json") }

    private func load(_ folder: URL? = nil) async throws -> LoadedPortableLibrary {
        try await PortableLoading.load(folder: folder, refresh: true, root: root, legacyLibraryURL: noLegacy)
    }

    private func save(_ loaded: LoadedPortableLibrary) throws {
        var cache = loaded.cache
        cache.reconcileFavoriteReferences()
        try loaded.store.save(cache)
    }

    @discardableResult
    private func add(_ name: String, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name + ".wav")
        try TestLibrary.wav(at: file)
        return file
    }

    private func remove(_ file: URL) throws { try FileManager.default.removeItem(at: file) }

    private func track(_ name: String, in folder: URL, of loaded: LoadedPortableLibrary) -> LibraryTrack? {
        loaded.cache.tracks.first { $0.path == folder.appendingPathComponent(name + ".wav").path }
    }

    private func source(_ folder: URL, in store: PortableLibraryStore) throws -> KnownSource {
        try XCTUnwrap(store.currentHost()?.sources.first { $0.path == folder.path })
    }

    /// Moves a folder on the disk and tells the library where it went.
    private func move(_ folder: URL, to destination: URL, in store: PortableLibraryStore) throws {
        try FileManager.default.moveItem(at: folder, to: destination)
        try store.updateCurrentHost { host in
            for index in host.sources.indices where host.sources[index].path == folder.path { host.sources[index].path = destination.path }
        }
    }

    /// A folder inside Music, added by itself too: a favorite with a past, and a song of a playlist.
    private struct Known {
        let store: PortableLibraryStore, favorite: UUID, inPlaylist: UUID
        func removeFiles(in folder: URL) throws {
            for name in ["Favorite", "Playlist"] { try FileManager.default.removeItem(at: folder.appendingPathComponent(name + ".wav")) }
        }
    }

    private func openNested() async throws -> Known {
        try add("Favorite", to: nested)
        try add("Playlist", to: nested)
        var loaded = try await load(music)
        let favorite = try XCTUnwrap(loaded.cache.tracks.firstIndex { $0.path.hasSuffix("/Favorite.wav") })
        loaded.cache.tracks[favorite].isFavorite = true
        loaded.cache.tracks[favorite].rating = 4
        loaded.cache.tracks[favorite].playCount = 12
        loaded.cache.tracks[favorite].dateAdded = Date(timeIntervalSince1970: 1_000)
        let other = try XCTUnwrap(loaded.cache.tracks.first { $0.path.hasSuffix("/Playlist.wav") }).id
        loaded.cache.playlists.append(LibraryPlaylist(name: "Offline", trackIDs: [other]))
        try save(loaded)
        _ = try loaded.store.addSource(kind: .music, path: nested.path)
        let known = Known(store: loaded.store, favorite: loaded.cache.tracks[favorite].id, inPlaylist: other)
        try await assertKnown(known, in: nested)
        return known
    }

    /// Both songs are there, once, with all the user gave them.
    @discardableResult
    private func assertKnown(_ known: Known, in folder: URL, line: UInt = #line) async throws -> LoadedPortableLibrary {
        let loaded = try await load()
        XCTAssertEqual(loaded.cache.tracks.count, 2, line: line)
        let favorite = track("Favorite", in: folder, of: loaded)
        XCTAssertEqual(favorite?.id, known.favorite, line: line)
        XCTAssertEqual(favorite?.isFavorite, true, line: line)
        XCTAssertEqual(favorite?.rating, 4, line: line)
        XCTAssertEqual(favorite?.playCount, 12, line: line)
        XCTAssertEqual(favorite?.dateAdded, Date(timeIntervalSince1970: 1_000), line: line)
        XCTAssertEqual(track("Playlist", in: folder, of: loaded)?.id, known.inPlaylist, line: line)
        XCTAssertEqual(loaded.cache.playlists.first { $0.name == "Offline" }?.trackIDs, [known.inPlaylist], line: line)
        return loaded
    }
}
#endif
