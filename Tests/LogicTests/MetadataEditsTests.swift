import iPodKit
import LibraryKit
import MediaKit
import XCTest
@testable import AppLogic

/// Editing songs and keeping their folders organized, on a throwaway library with real files.
@MainActor
final class MetadataEditsTests: XCTestCase {
    private var library: TestLibrary!
    private var base: URL { library.base }
    private var music: URL { library.music }
    private var session: LibrarySession { library.session }
    private let settings = SettingsController()
    private let activity = PlayerActivityController()
    private lazy var organization = MusicFolderOrganization(session: session, settings: settings, activity: activity)
    private lazy var edits = MetadataEdits(session: session, organization: organization, activity: activity)

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library.remove() }

    private var organized: Bool { organization.rules.enabled }
    private func savedPaths() async throws -> [String] { try await library.saved().tracks.map(\.path).sorted() }

    // MARK: Folders

    func testTurningOrganizationOnMovesOnlyWhatTheUserAccepts() async throws {
        let track = try library.open(["Jóga"])[0]
        var reviewed = 0
        organization.prompts.review = { moves in reviewed = moves.count; return .cancel }
        await organization.setEnabled(true)
        XCTAssertEqual(reviewed, 1)
        XCTAssertFalse(organized)

        organization.prompts.review = { _ in .enableOnly }
        await organization.setEnabled(true)
        XCTAssertTrue(organized)
        XCTAssertTrue(settings.keepMusicFoldersOrganized)
        XCTAssertTrue(FileManager.default.fileExists(atPath: track.path), "Enabling alone moves nothing")
    }

    func testMovedFilesAreFollowedByTheLibraryAndCanGoBack() async throws {
        let track = try library.open(["Jóga"])[0]
        organization.prompts.review = { _ in .enableAndMove }
        await organization.setEnabled(true)
        let moved = music.standardizedFileURL.appendingPathComponent("Music/Björk/Album/Jóga.txt").path
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved))
        let paths = try await savedPaths()
        XCTAssertEqual(paths, [moved])
        XCTAssertTrue(settings.canUndoOrganization)

        await organization.undoLastMoves()
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved), "Refused by default")

        organization.prompts.confirm = { $0.action == "Undo Moves" }
        await organization.undoLastMoves()
        XCTAssertTrue(FileManager.default.fileExists(atPath: track.path))
        let restored = try await savedPaths()
        XCTAssertEqual(restored.map { URL(fileURLWithPath: $0).lastPathComponent }, ["Jóga.txt"])
        XCTAssertFalse(settings.canUndoOrganization)
    }

    // MARK: Editor

    func testEditorValuesComeOncePerSpelling() throws {
        _ = try library.open(["b", "A", "a"])
        XCTAssertEqual(edits.genres, ["Pop"])
        XCTAssertEqual(edits.suggestions.titles, ["A", "b"])
        XCTAssertEqual(edits.suggestions.artists, ["Björk"])
    }

    func testSavingWritesTheLibraryAndReportsTheNewRows() async throws {
        var track = try library.open(["Joga", "Bachelorette"])[0]
        track.path = base.appendingPathComponent("gone.mp3").path // A missing file has no tags to write.
        track.title = "Jóga"
        var shown: [String] = []
        edits.onSaved = { shown = $0.map(\.title) }
        try await edits.save([track])
        XCTAssertEqual(shown, ["Jóga"])
        XCTAssertEqual(edits.track(id: track.id)?.title, "Jóga")
        let saved = try await library.saved()
        XCTAssertEqual(saved.tracks.count, 2)
    }

    func testACoverIsStoredOnceThenRemoved() async throws {
        var tracks = try library.open(["Joga", "Bachelorette"])
        for index in tracks.indices { tracks[index].path = base.appendingPathComponent("gone.mp3").path }
        let picture = try XCTUnwrap(ImageLoading.jpegData(from: PixelBuffer(width: 8, height: 8, bytes: [UInt8](repeating: 200, count: 8 * 8 * 4))))
        try await edits.save(tracks, artwork: MetadataArtwork(byTrack: [tracks[0].id: picture, tracks[1].id: picture]))
        let key = try XCTUnwrap(edits.track(id: tracks[0].id)?.artworkKey)
        XCTAssertEqual(edits.track(id: tracks[1].id)?.artworkKey, key)
        let folder = try XCTUnwrap(edits.artworkFolder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [key + ".jpg"])

        try await edits.save(tracks, artwork: MetadataArtwork(cover: Data()))
        XCTAssertNil(edits.track(id: tracks[0].id)?.artworkKey)
    }

    func testEditedTagsOfferToMoveFilesOnlyWhenFoldersAreOrganized() async throws {
        var track = try library.open(["Jóga"])[0]
        var questions: [Question] = []
        organization.prompts.confirm = { questions.append($0); return false }
        track.source = .file
        track.album = "Homogenic"
        XCTAssertTrue(organization.moves(for: [track]).isEmpty)

        organization.prompts.review = { _ in .enableOnly }
        await organization.setEnabled(true)
        organization.offer(organization.moves(for: [track]))
        XCTAssertEqual(questions.map(\.title), ["Move 1 file to match updated tags?"])
        XCTAssertEqual(questions.first?.detail, "• Jóga.txt → Homogenic/Jóga.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: track.path))
    }

    func testFillingMissingInformationNeedsALibrary() {
        edits.fillMissing([])
        XCTAssertEqual(activity.list.items.map(\.title), ["Open a music library before looking up metadata."])
    }
}
