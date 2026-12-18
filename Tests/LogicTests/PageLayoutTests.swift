import AppLogic
import XCTest

@MainActor final class PageLayoutTests: XCTestCase {
    private let allPages: [SidebarItem] = [
        .device("ipod-1"),
        .allPlaylists,
        .music, .recentMusic, .artists, .albums, .soundtracks, .classical, .favorites,
        .podcasts, .recentPodcasts, .audiobooks,
        .videos, .movies, .tvShows, .webVideos, .musicVideos, .photos,
        .games, .contacts, .calendars, .notes, .files, .firmware,
        .playlist("pl-1"),
        .videoPlaylist("vpl-1"),
    ]

    func testEveryGridKindSavesUnderItsOwnKeyAndOffersSortKeys() {
        let kinds: [PageLayout.GridKind] = [.albums, .playlists, .games]
        XCTAssertEqual(kinds.map(\.settingsKey), ["albums", "playlists", "games"])
        for kind in kinds {
            XCTAssertTrue(AlbumSortKey.keys(for: kind).contains(AlbumBrowserOptions.standard(for: kind).primary))
        }
    }

    func testEverySidebarItemMapsToExpectedLayout() {
        XCTAssertEqual(SidebarItem.music.layout, .list)
        XCTAssertEqual(SidebarItem.recentMusic.layout, .list)
        XCTAssertEqual(SidebarItem.favorites.layout, .list)
        XCTAssertEqual(SidebarItem.recentPodcasts.layout, .list)
        XCTAssertEqual(SidebarItem.audiobooks.layout, .list)
        XCTAssertEqual(SidebarItem.videos.layout, .list)
        XCTAssertEqual(SidebarItem.movies.layout, .list)
        XCTAssertEqual(SidebarItem.tvShows.layout, .list)
        XCTAssertEqual(SidebarItem.webVideos.layout, .list)
        XCTAssertEqual(SidebarItem.musicVideos.layout, .list)
        XCTAssertEqual(SidebarItem.videoPlaylist("vpl").layout, .list)
        XCTAssertEqual(SidebarItem.contacts.layout, .list)
        XCTAssertEqual(SidebarItem.calendars.layout, .list)
        XCTAssertEqual(SidebarItem.notes.layout, .list)
        XCTAssertEqual(SidebarItem.files.layout, .list)
        XCTAssertEqual(SidebarItem.firmware.layout, .list)

        XCTAssertEqual(SidebarItem.albums.layout, .grid(.albums))
        XCTAssertEqual(SidebarItem.allPlaylists.layout, .grid(.playlists))
        XCTAssertEqual(SidebarItem.games.layout, .grid(.games))

        XCTAssertEqual(SidebarItem.artists.layout, .browse(.init(
            source: .libraryGroups, allEntryTitle: "All Artists", allowsGroupPhoto: true)))
        XCTAssertEqual(SidebarItem.soundtracks.layout, .browse(.init(
            source: .libraryGroups, allEntryTitle: "All Soundtracks")))
        XCTAssertEqual(SidebarItem.classical.layout, .browse(.init(
            source: .libraryGroups, allEntryTitle: "All Classical")))
        XCTAssertEqual(SidebarItem.podcasts.layout, .browse(.init(
            source: .podcasts)))

        XCTAssertEqual(SidebarItem.playlist("p").layout, .collection)
        XCTAssertEqual(SidebarItem.photos.layout, .photos)
        XCTAssertEqual(SidebarItem.device("ipod").layout, .device)

        XCTAssertEqual(allPages.count, 26)
    }

    func testBrowseWidthUsesExistingArtistsPreferenceAcrossAllSplitViews() {
        var widths = ["artists": 301.0, "podcasts": 200.0, "soundtracks": 222.0]
        for page in [SidebarItem.podcasts, .artists, .soundtracks, .classical] {
            guard case .browse(let options) = page.layout else { return XCTFail() }
            XCTAssertEqual(widths[options.widthKey], page == .podcasts ? 301 : 333)
            widths[options.widthKey] = 333
        }
    }

    func testToolbarActionsMatchEachSectionAndOpenDetailState() {
        for page in [SidebarItem.music, .artists, .recentMusic, .favorites, .soundtracks, .classical] {
            XCTAssertEqual(page.toolbarActions(), [.addMusic, .refreshLibrary])
        }

        XCTAssertEqual(SidebarItem.albums.toolbarActions(albumOpen: false), [.addMusic, .refreshLibrary, .albumFilter])
        XCTAssertEqual(SidebarItem.albums.toolbarActions(albumOpen: true),
                       [.addMusic, .refreshLibrary, .backToAll(title: "All Albums")])

        XCTAssertEqual(SidebarItem.allPlaylists.toolbarActions(playlistFolderOpen: false), [])
        XCTAssertEqual(SidebarItem.allPlaylists.toolbarActions(playlistFolderOpen: true),
                       [.backToAll(title: "All Playlists")])

        XCTAssertEqual(SidebarItem.podcasts.toolbarActions(), [.addPodcast, .refreshPodcasts])
        XCTAssertEqual(SidebarItem.recentPodcasts.toolbarActions(), [.addPodcast, .refreshPodcasts])
        XCTAssertEqual(SidebarItem.audiobooks.toolbarActions(), [.addAudiobooks, .refreshLibrary])
        XCTAssertEqual(SidebarItem.videoPlaylist("v1").toolbarActions(),
                       [.renameVideoPlaylist("v1"), .deleteVideoPlaylist("v1")])

        for page in [SidebarItem.videos, .movies, .tvShows, .webVideos, .musicVideos,
                     .playlist("p1"), .photos, .games, .contacts, .calendars, .notes,
                     .files, .firmware, .device("d1")] {
            XCTAssertEqual(page.toolbarActions(), [], "\(page) has no extra toolbar buttons")
        }
    }

    func testTableAndPreferenceKeysStayCompatibleWithExistingDiskFormat() {
        XCTAssertEqual(SidebarItem.artists.tableViewKey, "music")
        for page in allPages where page != .artists {
            XCTAssertEqual(page.tableViewKey, "\(page)")
        }

        XCTAssertEqual(SidebarItem.recentMusic.tableSortScope, "recent")
        for page in allPages where page != .recentMusic {
            XCTAssertEqual(page.tableSortScope, "")
        }

        for page in allPages {
            let expectedVideo = [.videos, .movies, .tvShows, .webVideos, .musicVideos, .videoPlaylist("vpl-1")].contains(page)
            XCTAssertEqual(page.usesVideoPlaylists, expectedVideo, "\(page)")
        }
    }
}
