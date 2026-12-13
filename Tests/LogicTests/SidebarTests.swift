import AppLogic
import XCTest

final class SidebarTests: XCTestCase {
    func testEveryRememberedPageComesBack() {
        let pages: [SidebarItem] = [.allPlaylists, .music, .recentMusic, .artists, .albums, .soundtracks, .classical,
                                    .favorites, .podcasts, .recentPodcasts, .audiobooks, .videos, .movies, .tvShows,
                                    .webVideos, .musicVideos, .photos, .games, .contacts, .calendars, .notes, .files,
                                    .firmware, .playlist("a:b"), .videoPlaylist("c")]
        for page in pages {
            XCTAssertEqual(page.persistentName.flatMap(SidebarItem.init(persistentName:)), page)
        }
        XCTAssertNil(SidebarItem.device("x").persistentName, "an iPod's page isn't remembered")
        XCTAssertNil(SidebarItem(persistentName: "unknown"))
    }

    func testSavedOrderKeepsNewRowsAndForgetsOldOnes() {
        let rows = [SidebarItem.albums, .artists, .favorites].map { SidebarSection.Row(title: "", icon: "", item: $0) }
            + [SidebarSection.Row(title: "New Playlist…", icon: "")]
        let ordered = orderedSidebarRows(rows, order: ["favorites", "removed", "albums"])
        XCTAssertEqual(ordered.map(\.item), [.favorites, .albums, .artists, nil])
        XCTAssertEqual(orderedSidebarRows(rows, order: nil).map(\.item), rows.map(\.item))
    }

    @MainActor private func titles(_ sections: [SidebarSection]) -> [String] { sections.map(\.title) }

    @MainActor func testEachLibrarySectionHasItsOwnSidebar() {
        XCTAssertEqual(titles(sidebarSections(devices: [], playlists: [])), ["iPods", "Music", "Playlists"])
        XCTAssertEqual(titles(sidebarSections(devices: [], playlists: [], media: .videos)), ["Videos", "Video Playlists"])
        XCTAssertEqual(titles(sidebarSections(devices: [], playlists: [], media: .podcasts)), ["Podcasts"])
        XCTAssertEqual(sidebarSections(devices: [], playlists: [], media: .photos).first?.rows.map(\.title), ["All Photos"])
    }

    @MainActor func testPlaylistsNestInTheirFolder() {
        let playlists = [PlaylistInfo(id: "f", name: "Folder", trackIDs: [], isFolder: true),
                         PlaylistInfo(id: "in", name: "Inside", trackIDs: [], parentID: "f"),
                         PlaylistInfo(id: "lost", name: "Lost", trackIDs: [], parentID: "deleted folder")]
        let rows = sidebarSections(devices: [], playlists: playlists).last!.rows
        XCTAssertEqual(rows.map(\.item), [.allPlaylists, .playlist("f"), .playlist("lost")], "a playlist is never lost with its folder")
        XCTAssertEqual(rows[1].children.map(\.title), ["Inside"])
    }

    @MainActor func testOnlySubscribedPlaylistsShowTheirService() {
        let playlists = [PlaylistInfo(id: "mine", name: "Mine", trackIDs: []),
                         PlaylistInfo(id: "sub", name: "Online", trackIDs: [], subscriptionID: "s")]
        var asked: [String] = []
        let rows = sidebarSections(devices: [], playlists: playlists, subscription: {
            asked.append($0.id)
            return SidebarSubscription(sourcePluginID: "service", isSyncing: true, error: "Signed out")
        }).last!.rows
        XCTAssertEqual(asked, ["sub"])
        XCTAssertEqual(rows.map(\.sourcePluginID), [nil, nil, "service"])
        XCTAssertEqual(rows.map(\.hasError), [false, false, true])
        XCTAssertEqual(rows.map(\.isSyncing), [false, false, true])
    }

    func testTheRailKeepsMainSectionsFirstAndHiddenOnesOut() {
        XCTAssertEqual(RailOrder.normalized([.games, .videos, .music], hidden: [.photos]),
                       [.videos, .music, .podcasts, .audiobooks, .games])
        XCTAssertEqual(RailOrder.showing(.podcasts, in: [.music, .videos]), [.music, .podcasts, .videos])
        XCTAssertEqual(RailOrder.defaultOrder(of: [.games, .videos, .music]), [.music, .videos, .games])
    }
}
