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
