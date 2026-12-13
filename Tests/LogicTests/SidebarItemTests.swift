import AppLogic
import XCTest

final class SidebarItemTests: XCTestCase {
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
}
