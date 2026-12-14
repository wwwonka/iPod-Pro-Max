import LibraryKit
import XCTest
@testable import AppLogic

@MainActor
final class LibrarySourcesTests: XCTestCase {
    private var library: TestLibrary!
    private var said: [String] = []
    private lazy var sources: LibrarySources = {
        let sources = LibrarySources(session: library.session, settings: SettingsController(), root: library.store.data.url.deletingLastPathComponent().deletingLastPathComponent())
        sources.say = { [unowned self] in said.append($0) }
        return sources
    }()

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library.remove() }

    /// A folder of one song, as the library reads it.
    private func folder(_ name: String, song: String) throws -> URL {
        let folder = library.base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try TestLibrary.wav(at: folder.appendingPathComponent(song + ".wav"))
        return folder
    }

    private var titles: [String] { (library.session.library?.allRows.map(\.title) ?? []).sorted() }

    func testOpensTheFirstMusicFolder() async throws {
        var opened = 0
        sources.onOpened = { [unowned self] _, _ in
            opened += 1
            XCTAssertTrue(sources.scanning)
        }
        await sources.open(musicFolder: try folder("One", song: "Jóga"), refresh: true)
        XCTAssertEqual(titles, ["Jóga"])
        XCTAssertEqual(opened, 1)
        XCTAssertFalse(sources.scanning)
        XCTAssertEqual(said, [])
    }

    func testAddsAndRemovesAFolder() async throws {
        await sources.open(musicFolder: try folder("One", song: "Jóga"), refresh: true)
        let two = try folder("Two", song: "Hunter")
        let added = await sources.add(.music, folder: two)
        XCTAssertTrue(added)
        XCTAssertEqual(titles, ["Hunter", "Jóga"])
        let store = try XCTUnwrap(library.session.loaded?.store)
        let hosts = try XCTUnwrap(store.data.read(KnownHosts.self, from: "known_hosts.json")).hosts
        let source = try XCTUnwrap(hosts.flatMap(\.sources).first { $0.path == two.path })
        let removed = await sources.remove(source.id)
        XCTAssertTrue(removed)
        XCTAssertEqual(titles, ["Jóga"])
        let removedAgain = await sources.remove(source.id)
        XCTAssertFalse(removedAgain)
        XCTAssertEqual(said, [])
    }

    func testSaysWhenNoFolderIsChosenYet() async {
        await sources.open(refresh: false)
        XCTAssertNotNil(library.session.library)
        XCTAssertEqual(said, ["Choose your music folder with +."])
    }

    func testNeedsAnOpenLibraryToAddAFolder() async throws {
        let added = await sources.add(.music, folder: try folder("One", song: "Jóga"))
        XCTAssertFalse(added)
        XCTAssertEqual(said, ["Couldn't add folder: Launch the app from the iPod to use its portable library."])
    }
}
