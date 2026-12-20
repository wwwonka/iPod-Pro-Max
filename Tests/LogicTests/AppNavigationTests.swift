import LibraryKit
import XCTest
@testable import AppLogic

@MainActor
final class AppNavigationTests: XCTestCase {
    private var library: TestLibrary!
    private let preferences = PortablePreferences()
    private lazy var navigation = AppNavigation(session: library.session, preferences: preferences)

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library.remove() }

    private func restore(_ change: (inout PortableSettings) -> Void = { _ in }, stayingOnDevice: Bool = false) {
        var settings = PortableSettings()
        change(&settings)
        navigation.restore(settings, store: library.store, stayingOnDevice: stayingOnDevice)
    }

    private func saved() async throws -> PortableSettings {
        try await preferences.flush()
        return try XCTUnwrap(library.store.data.read(PortableSettings.self, from: "settings.json"))
    }

    func testOnlyAPageOpenedFromAnotherHasAParent() {
        navigation.go(to: .music)
        navigation.go(to: .albums)
        XCTAssertTrue(navigation.canGoBack, "the sidebar history still goes back")
        XCTAssertFalse(navigation.hasParentPage, "a first-level page reached from the sidebar has no parent")
        navigation.open(gridAlbum: "album")
        XCTAssertTrue(navigation.hasParentPage && navigation.canGoBack)
        navigation.closeDetail()
        XCTAssertFalse(navigation.hasParentPage)
        navigation.go(to: .allPlaylists)
        navigation.open(playlistFolder: "folder")
        XCTAssertTrue(navigation.hasParentPage, "a folder opened from All Playlists is a second page")
        navigation.closeDetail()
        XCTAssertEqual(navigation.page, .allPlaylists)
        XCTAssertFalse(navigation.hasParentPage)
    }

    func testGoingElsewhereClosesWhatWasOpen() {
        navigation.go(to: .albums)
        navigation.open(album: "one")
        navigation.select(songs: ["a"])
        navigation.go(to: .favorites)
        XCTAssertNil(navigation.album)
        XCTAssertEqual(navigation.selectedSongs, [])
    }

    func testPickingThePageAgainReturnsToItsTopLevel() {
        navigation.go(to: .allPlaylists)
        navigation.open(playlistFolder: "folder")
        navigation.go(to: .allPlaylists)
        XCTAssertNil(navigation.playlistFolder)
        XCTAssertEqual(navigation.page, .allPlaylists)
    }

    func testAConnectedIPodShowsWithoutClosingTheAlbum() {
        var gone: [SidebarItem] = []
        navigation.onGo = { gone.append($0) }
        navigation.go(to: .albums)
        navigation.open(album: "one")
        navigation.show(.device("iPod"))
        XCTAssertTrue(navigation.isDevicePage)
        XCTAssertEqual(navigation.album, "one")
        XCTAssertEqual(gone, [.albums], "The user didn't ask for the iPod's page")
    }

    func testEachSectionOpensWhereItWasLeft() {
        restore()
        navigation.go(to: .artists)
        navigation.open(section: .videos)
        XCTAssertEqual(navigation.page, .videos)
        navigation.go(to: .movies)
        navigation.open(section: .music)
        XCTAssertEqual(navigation.page, .artists)
        navigation.open(section: .videos)
        XCTAssertEqual(navigation.page, .movies)
        navigation.go(to: .playlist("deleted"))
        navigation.go(to: .photos)
        navigation.open(section: .music)
        XCTAssertEqual(navigation.page, .music, "A deleted playlist gives way to its section")
    }

    func testBrowseViewsKeepTheirOwnGroups() {
        navigation.go(to: .artists)
        XCTAssertEqual(navigation.selectedGroups, [NamedGroup.allArtistsID])
        navigation.selectedGroups = []
        navigation.go(to: .classical)
        navigation.selectedGroups = ["Bach"]
        navigation.go(to: .artists)
        XCTAssertEqual(navigation.selectedGroups, [NamedGroup.allArtistsID], "Artists always opens on something")
        navigation.go(to: .classical)
        XCTAssertEqual(navigation.selectedGroups, ["Bach"])
    }

    func testRevealingTheSongComesBackToWhereItStarted() {
        navigation.go(to: .albums)
        navigation.open(album: "one")
        let origin = navigation.place
        navigation.go(to: .photos)
        navigation.go(backTo: origin, selecting: "a")
        XCTAssertEqual(navigation.page, .albums)
        XCTAssertEqual(navigation.album, "one")
        XCTAssertEqual(navigation.selectedSongs, ["a"])
    }

    func testTheNextLaunchOpensTheLastPage() async throws {
        restore()
        navigation.go(to: .artists)
        let settings = try await saved()
        XCTAssertEqual(settings.lastTab, "artists")
        XCTAssertEqual(settings.sectionTabs, ["music": "artists"])
        XCTAssertEqual(settings.musicViewMode, "By Artist")

        let next = AppNavigation(session: library.session, preferences: preferences)
        next.restore(settings, store: library.store, stayingOnDevice: false)
        XCTAssertEqual(next.page, .artists)
    }

    func testALaunchOnAnIPodStaysOnIt() {
        navigation.show(.device("iPod"))
        restore({ $0.lastTab = "albums" }, stayingOnDevice: true)
        XCTAssertTrue(navigation.isDevicePage)
        navigation.open(section: .music)
        XCTAssertEqual(navigation.page, .albums)
    }

    func testALaunchNeverOpensADeletedPlaylist() {
        restore { $0.lastTab = "videoPlaylist:gone" }
        XCTAssertEqual(navigation.page, .videos)
    }

    func testHidingTheOpenPageLeavesIt() async throws {
        restore()
        navigation.go(to: .favorites)
        navigation.toggleEntry("favorites")
        XCTAssertEqual(navigation.page, .albums)
        let settings = try await saved()
        XCTAssertEqual(settings.hiddenSidebarEntries?.contains("favorites"), true)
    }

    func testOrderedRowsAreRemembered() async throws {
        restore()
        navigation.reorder("Music", to: [.albums, .artists])
        let settings = try await saved()
        XCTAssertEqual(settings.sidebarOrder, ["Music": ["albums", "artists"]])
        XCTAssertEqual(navigation.sidebarOrder, settings.sidebarOrder)
    }

    func testCloseDetailClosesOpenAlbumOrPlaylistFolder() {
        navigation.go(to: .albums)
        navigation.open(album: "one")
        navigation.closeDetail()
        XCTAssertNil(navigation.album)

        navigation.go(to: .allPlaylists)
        navigation.open(playlistFolder: "folder-1")
        navigation.closeDetail()
        XCTAssertNil(navigation.playlistFolder)
    }

    func testBackReturnsToThePreviousPlaylistPage() throws {
        _ = try library.open([])
        var fixture = try XCTUnwrap(library.session.library)
        fixture.playlists = [
            PlaylistInfo(id: "a", name: "Playlist A", trackIDs: []),
            PlaylistInfo(id: "b", name: "Playlist B", trackIDs: [])
        ]
        library.session.library = fixture

        XCTAssertFalse(navigation.canGoBack)
        navigation.go(to: .playlist("a"))
        XCTAssertTrue(navigation.canGoBack)
        navigation.go(to: .playlist("b"))
        navigation.closeDetail()
        XCTAssertEqual(navigation.page, .playlist("a"))
        XCTAssertFalse(navigation.canGoBack)
    }

    func testGridAlbumOverlayClosesToAlbumsGridWhetherPreviousPageExistsOrNot() {
        restore { $0.lastTab = "albums" }
        XCTAssertEqual(navigation.page, .albums)
        XCTAssertFalse(navigation.canGoBack)

        navigation.open(gridAlbum: "album-1")
        XCTAssertEqual(navigation.gridAlbum, "album-1")
        XCTAssertTrue(navigation.canGoBack)
        navigation.closeDetail()
        XCTAssertNil(navigation.gridAlbum)
        XCTAssertEqual(navigation.page, .albums)
        XCTAssertFalse(navigation.canGoBack)

        navigation.show(.music)
        navigation.go(to: .albums)
        XCTAssertTrue(navigation.canGoBack)
        navigation.open(gridAlbum: "album-2")
        XCTAssertEqual(navigation.gridAlbum, "album-2")

        var overlayClosing = false
        navigation.interceptGridBack = {
            if overlayClosing { return true }
            overlayClosing = true
            return false
        }
        navigation.closeDetail()
        XCTAssertNil(navigation.gridAlbum)
        XCTAssertEqual(navigation.page, .albums, "closing the album overlay must stay on Albums")
        XCTAssertTrue(navigation.canGoBack)

        navigation.closeDetail()
        XCTAssertEqual(navigation.page, .albums, "a second Back while the overlay fades out must not pop previousPage")

        overlayClosing = false
        navigation.interceptGridBack = nil
        navigation.closeDetail()
        XCTAssertEqual(navigation.page, .music)
        XCTAssertFalse(navigation.canGoBack)
    }
}
