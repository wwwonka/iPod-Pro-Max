import Foundation
import LibraryKit
import XCTest
@testable import AppLogic

@MainActor
final class LibrarySessionTests: XCTestCase {
    private var library: TestLibrary!
    private var session: LibrarySession { library.session }

    override func setUp() async throws {
        library = try TestLibrary()
        try library.open(["A", "B"])
    }
    override func tearDown() async throws {
        unlock()
        library.remove()
    }

    private var file: URL { library.store.hostFolder.url }
    private func lock() { try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: file.path) }
    private func unlock() { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }

    func testAPlaylistIsShownAtOnceThenSaved() async throws {
        let id = session.createPlaylist(base: "New Playlist")
        XCTAssertEqual(session.library?.playlists.map(\.name), ["New Playlist"])
        XCTAssertTrue(session.saving)
        session.createPlaylist(base: "New Playlist")
        session.renamePlaylist(id, to: "  Summer ")
        let saved = try await library.saved().playlists.map(\.name)
        XCTAssertEqual(saved, ["Summer", "New Playlist 2"])
        XCTAssertEqual(session.library?.playlists.map(\.name), saved)
        XCTAssertFalse(session.saving)
    }

    func testEditsMadeDuringASaveAreWrittenTogether() async throws {
        var reindexed = 0
        session.onReindexed = { reindexed += 1 }
        session.write("first") { $0.tracks[0].title = "1" }
        await Task.yield()
        for number in 2...20 { session.write("edit") { $0.tracks[0].title = "\(number)" } }
        let title = try await library.saved().tracks[0].title
        XCTAssertEqual(title, "20")
        XCTAssertLessThanOrEqual(reindexed, 2)
    }

    func testAPlaylistEditDoesNotReindexTheSongs() async throws {
        session.onReindexed = { XCTFail("Songs did not change") }
        session.createPlaylist(base: "P")
        try await session.flush()
    }

    func testAFailedSaveIsToldAndWrittenLater() async throws {
        var problems: [String] = []
        session.onError = { problems.append($0) }
        lock()
        session.createPlaylist(base: "Kept")
        while session.saving { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems.first?.hasPrefix("Couldn't save") == true, problems.first ?? "")
        unlock()
        let saved = try await library.saved().playlists.map(\.name)
        XCTAssertEqual(saved, ["Kept"])
    }

    func testAFavoriteShowsBeforeItIsSaved() async throws {
        let row = try XCTUnwrap(session.library?.allRows.first)
        XCTAssertFalse(library.appearance.isFavorite(row))
        session.setFavorite(true, ids: [row.id])
        XCTAssertTrue(library.appearance.isFavorite(row))
        let saved = try await library.saved()
        XCTAssertEqual(saved.tracks.filter { $0.isFavorite == true }.map(\.id.uuidString), [row.id])
        XCTAssertEqual(session.library?.allRows.first { $0.id == row.id }?.isFavorite, true)
    }
}
