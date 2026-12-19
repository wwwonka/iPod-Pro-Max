import LibraryKit
import XCTest
@testable import AppLogic

@MainActor
final class PortablePreferencesTests: XCTestCase {
    func testWidthPreferencesAreIndependentByList() async throws {
        try library.open(["Sun"])
        library.appearance.load(nil, store: library.store)
        library.appearance.setColumnWidths(["title": 0.4], for: .allSongs)
        library.appearance.setColumnWidths(["title": 0.6], for: .recentMusic)
        try await PortablePreferences.shared.flush()
        let reopened = ListAppearance()
        reopened.load(saved(), store: library.store)
        XCTAssertEqual(reopened.columnWidths(for: .allSongs), ["title": 0.4])
        XCTAssertEqual(reopened.columnWidths(for: .recentMusic), ["title": 0.6])
        XCTAssertTrue(reopened.columnWidths(for: .favorites).isEmpty)
    }

    func testInsertingAColumnSavesOrderAndVisibilityTogether() async throws {
        var before = PortableSettings()
        before.trackColumnOrderByList = ["later": ["x"], "allSongs": ["title", "bpm", "artist"]]
        before.hiddenTrackColumnsByList = ["allSongs": ["dateAdded", "bpm"]]
        before.trackColumnWidthsByList = ["allSongs": ["title": 0.4]]
        try library.store.data.write(before, to: "settings.json")
        let appearance = ListAppearance()
        appearance.load(saved(), store: library.store)
        var seen: [(order: [String], hidden: Set<String>)] = []
        let observation = appearance.didChange.observe {
            seen.append((appearance.columnOrder(for: .allSongs), appearance.hiddenColumns(for: .allSongs)))
        }
        defer { withExtendedLifetime(observation) {} }
        XCTAssert(appearance.insertColumn("dateAdded", before: "artist", for: .allSongs))
        XCTAssert(!appearance.insertColumn("dateAdded", before: "artist", for: .allSongs))
        XCTAssertEqual(seen.count, 1, "One change, and none when nothing moves")
        let order = ["sync", "number", "title", "dateAdded", "artist", "album", "year", "time",
                     "albumArtist", "genre", "composer", "discNumber", "rating", "status", "favorite"]
        XCTAssertEqual(seen.first?.order, order)
        XCTAssertEqual(seen.first?.hidden, TrackListColumns.optional.union(["bpm"]))

        try await PortablePreferences.shared.flush()
        let after = try XCTUnwrap(saved())
        XCTAssertEqual(after.version, 1)
        XCTAssertEqual(after.trackColumnOrderByList["later"], ["x"])
        XCTAssertEqual(after.trackColumnOrderByList["allSongs"]?.contains("bpm"), true)
        XCTAssertEqual(after.hiddenTrackColumnsByList["allSongs"], ["bpm"])
        XCTAssertEqual(after.hiddenTrackColumns, ["bpm"])
        XCTAssertEqual(after.trackColumnWidthsByList, before.trackColumnWidthsByList)
        let reopened = ListAppearance()
        reopened.load(after, store: library.store)
        XCTAssertEqual(reopened.columnOrder(for: .allSongs), order)
    }

    func testOptionalColumnsStayHiddenWithOldSettingsAndSaveWhenShown() async throws {
        let old = Data(#"{"version":1,"hiddenTrackColumns":["year"],"hiddenTrackColumnsByList":{"allSongs":["year"],"playlist":[]},"trackColumnOrderByList":{"allSongs":["title","artist"]}}"#.utf8)
        var before = try JSONDecoder().decode(PortableSettings.self, from: old)
        XCTAssertTrue(before.shownTrackColumnsByList.isEmpty)
        before.shownTrackColumnsByList = ["later": ["x"], "playlist": ["later"]]
        try library.store.data.write(before, to: "settings.json")
        let appearance = ListAppearance(), optional = TrackListColumns.optional
        appearance.load(saved(), store: library.store)
        XCTAssertEqual(appearance.hiddenColumns(for: .allSongs), optional.union(["year"]))
        XCTAssertEqual(appearance.hiddenColumns(for: .playlist), optional)

        XCTAssert(appearance.insertColumn("genre", before: "artist", for: .allSongs))
        appearance.setColumn("rating", hidden: false, for: .playlist)
        appearance.setColumnWidths(["genre": 0.2], for: .allSongs)
        try await PortablePreferences.shared.flush()
        let after = try XCTUnwrap(saved())
        XCTAssertEqual(after.shownTrackColumnsByList, ["later": ["x"], "playlist": ["later", "rating"], "allSongs": ["genre"]])
        XCTAssertEqual(after.hiddenTrackColumnsByList, ["allSongs": ["year"], "playlist": []])
        let reopened = ListAppearance()
        reopened.load(after, store: library.store)
        XCTAssertEqual(reopened.hiddenColumns(for: .allSongs), optional.subtracting(["genre"]).union(["year"]))
        XCTAssertEqual(reopened.hiddenColumns(for: .playlist), optional.subtracting(["rating"]))
        XCTAssertEqual(reopened.hiddenColumns(for: .favorites), TrackListKind.favorites.defaultHiddenColumns)
        XCTAssertEqual(Array(reopened.columnOrder(for: .allSongs).prefix(5)), ["sync", "number", "title", "genre", "artist"])
        XCTAssertEqual(reopened.columnWidths(for: .allSongs), ["genre": 0.2])

        reopened.setColumn("genre", hidden: true, for: .allSongs)
        try await PortablePreferences.shared.flush()
        XCTAssertNil(saved()?.shownTrackColumnsByList["allSongs"])
    }

    func testSettingsWithoutColumnOrderKeepEveryListsDefaults() throws {
        let old = try JSONDecoder().decode(PortableSettings.self, from: Data(#"{"version":1}"#.utf8))
        XCTAssertTrue(old.trackColumnOrderByList.isEmpty)
        let appearance = ListAppearance()
        appearance.load(old, store: library.store)
        for kind in TrackListKind.allCases {
            XCTAssertEqual(appearance.columnOrder(for: kind), trackColumns.map(\.id))
            XCTAssertEqual(appearance.hiddenColumns(for: kind), kind.defaultHiddenColumns)
            XCTAssertTrue(appearance.columnWidths(for: kind).isEmpty)
        }
    }

    private var library: TestLibrary!
    private let preferences = PortablePreferences()

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library.remove() }

    private func saved(in store: PortableLibraryStore? = nil) -> PortableSettings? {
        (store ?? library.store).data.read(PortableSettings.self, from: "settings.json")
    }

    func testChangesAreWrittenTogetherAndKeepTheRest() async throws {
        var before = PortableSettings()
        before.favoriteIcon = "star"
        before.listWidths = ["artists": 300]
        try library.store.data.write(before, to: "settings.json")

        preferences.change(in: library.store) { $0.lastTab = "albums" }
        preferences.change(in: library.store) { $0.listWidths["podcasts"] = 260 }
        XCTAssertNil(saved()?.lastTab, "Nothing is written while the user is still changing things")
        try await preferences.flush()
        XCTAssertEqual(saved()?.lastTab, "albums")
        XCTAssertEqual(saved()?.listWidths, ["artists": 300, "podcasts": 260])
        XCTAssertEqual(saved()?.favoriteIcon, "star")
    }

    func testAFailedWriteIsTriedAgain() async throws {
        let mount = library.base.appendingPathComponent("iPod"), away = library.base.appendingPathComponent("away")
        try FileManager.default.moveItem(at: mount, to: away)
        preferences.change(in: library.store) { $0.lastTab = "albums" }
        do { try await preferences.flush(); XCTFail("The iPod is gone") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: mount.path))
        try FileManager.default.moveItem(at: away, to: mount)
        try await preferences.flush()
        XCTAssertEqual(saved()?.lastTab, "albums")
    }

    func testOpeningAnotherLibraryLeavesTheFirstAlone() async throws {
        let other = try TestLibrary()
        defer { other.remove() }
        preferences.change(in: library.store) { $0.lastTab = "albums" }
        preferences.change(in: other.store) { $0.sidebarOpen = false }
        try await preferences.flush()
        XCTAssertNil(saved())
        XCTAssertEqual(saved(in: other.store)?.sidebarOpen, false)
        XCTAssertNil(saved(in: other.store)?.lastTab)
    }
}
