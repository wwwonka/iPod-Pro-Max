import Foundation
import LibraryKit
import PluginKit
import SubscriptionKit
import XCTest

final class SubscriptionLifecycleTests: XCTestCase {
    // MARK: - URL Parsing

    func testParseSourceURLCleanUpAndAcceptedSchemes() {
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL(""))
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL("   \n\t  "))
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL("ftp://example.com/playlist"))
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL("file:///tmp/playlist.m3u"))
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL("javascript:alert(1)"))
        XCTAssertNil(SubscriptionLifecycle.parseSourceURL("https://[invalid"))

        let bare = SubscriptionLifecycle.parseSourceURL("  open.spotify.com/playlist/abc  ")
        XCTAssertEqual(bare?.trimmed, "open.spotify.com/playlist/abc")
        XCTAssertEqual(bare?.normalized, "https://open.spotify.com/playlist/abc")
        XCTAssertEqual(bare?.url.absoluteString, "https://open.spotify.com/playlist/abc")

        let http = SubscriptionLifecycle.parseSourceURL("http://music.youtube.com/playlist?list=PL1")
        XCTAssertEqual(http?.url.scheme, "http")

        let upperHTTPS = SubscriptionLifecycle.parseSourceURL("HTTPS://open.spotify.com/playlist/abc")
        XCTAssertEqual(upperHTTPS?.url.scheme?.lowercased(), "https")

        let spotifyURI = SubscriptionLifecycle.parseSourceURL("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")
        XCTAssertEqual(spotifyURI?.normalized, "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")
        XCTAssertEqual(spotifyURI?.url.scheme, "spotify")

        let ytmusicURI = SubscriptionLifecycle.parseSourceURL("ytmusic://playlist/PL123")
        XCTAssertEqual(ytmusicURI?.url.scheme, "ytmusic")
    }

    // MARK: - 15-Minute Open Refresh Rule

    func testShouldRefreshOnOpenRespectsSyncingAndFifteenMinuteThreshold() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let neverSynced = SubscriptionEntry(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/1",
            title: "Never Synced",
            lastSyncedAt: nil
        )
        XCTAssertTrue(SubscriptionLifecycle.shouldRefreshOnOpen(neverSynced, isSyncing: false, now: now))
        XCTAssertFalse(SubscriptionLifecycle.shouldRefreshOnOpen(neverSynced, isSyncing: true, now: now))

        var recent = neverSynced
        recent.lastSyncedAt = now.addingTimeInterval(-(15 * 60 - 1))
        XCTAssertFalse(SubscriptionLifecycle.shouldRefreshOnOpen(recent, isSyncing: false, now: now))

        var exactBoundary = neverSynced
        exactBoundary.lastSyncedAt = now.addingTimeInterval(-(15 * 60))
        XCTAssertTrue(SubscriptionLifecycle.shouldRefreshOnOpen(exactBoundary, isSyncing: false, now: now))
        XCTAssertFalse(SubscriptionLifecycle.shouldRefreshOnOpen(exactBoundary, isSyncing: true, now: now))
    }

    // MARK: - New Subscription Creation & Linking

    func testMakeSubscriptionSetsDefaultTitleAndLinksExistingLibraryTracks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sub-create-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let dlDir = root.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)

        let existingFile = dlDir.appendingPathComponent("matched.mp3")
        try AudioFixtures.threeSecondMP3.write(to: existingFile)

        let matchedTrack = LibraryTrack(
            path: existingFile.path,
            title: "Matched Song",
            artist: "Artist A",
            durationMs: 3_000,
            fileExtension: "mp3",
            sourcePluginID: "spotify",
            sourceTrackID: "s1"
        )

        let ref1 = TrackRef(source: "spotify", sourceID: "s1", title: "Matched Song", artists: ["Artist A"], durationMs: 3_000)
        let ref2 = TrackRef(source: "spotify", sourceID: "s2", title: "Missing Song", artists: ["Artist B"], durationMs: 180_000)
        let fetched = PlaylistFetchResult(
            playlist: PluginKit.Playlist(
                source: "spotify",
                sourceID: "pl-remote",
                title: "",
                owner: "Owner",
                artworkURL: URL(string: "https://example.com/cover.jpg"),
                revision: "rev-1",
                description: "Notes",
                ownerURL: URL(string: "https://example.com/owner")
            ),
            tracks: [ref1, ref2]
        )

        let now = Date(timeIntervalSince1970: 1_700_000_500)
        let created = SubscriptionLifecycle.makeSubscription(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: URL(string: "https://open.spotify.com/playlist/pl-remote")!,
            fetched: fetched,
            existingTracks: [matchedTrack],
            downloadFolderPath: dlDir.path,
            syncFavorites: true,
            now: now
        )

        XCTAssertEqual(created.entry.title, "Subscribed Playlist")
        XCTAssertEqual(created.entry.owner, "Owner")
        XCTAssertEqual(created.entry.description, "Notes")
        XCTAssertEqual(created.entry.ownerURL, URL(string: "https://example.com/owner"))
        XCTAssertEqual(created.entry.syncFavorites, true)
        XCTAssertEqual(created.entry.lastSyncedAt, now)
        XCTAssertEqual(created.entry.dateAdded, now)

        XCTAssertEqual(created.entry.tracks.count, 2)
        XCTAssertEqual(created.entry.tracks[0].libraryTrackID, matchedTrack.id)
        XCTAssertEqual(created.entry.tracks[0].status, .available)
        XCTAssertNil(created.entry.tracks[1].libraryTrackID)
        XCTAssertEqual(created.entry.tracks[1].status, .pending)

        XCTAssertEqual(created.initialTrackIDs, [matchedTrack.id])
        XCTAssertEqual(created.playlist.trackIDs, [matchedTrack.id])
        XCTAssertEqual(created.playlist.subscriptionID, created.entry.id)
        XCTAssertTrue(created.hasMissingTracks)

        // If all tracks link locally, hasMissingTracks is false
        let allLinked = SubscriptionLifecycle.makeSubscription(
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: URL(string: "https://open.spotify.com/playlist/pl-remote")!,
            fetched: PlaylistFetchResult(
                playlist: PluginKit.Playlist(source: "spotify", sourceID: "pl-remote", title: "Named", revision: "r"),
                tracks: [ref1]
            ),
            existingTracks: [matchedTrack],
            downloadFolderPath: dlDir.path,
            now: now
        )
        XCTAssertEqual(allLinked.entry.title, "Named")
        XCTAssertNil(allLinked.entry.syncFavorites)
        XCTAssertFalse(allLinked.hasMissingTracks)
    }

    // MARK: - Unsubscribe Remove Everything

    func testPlanRemoveEverythingExcludesSharedAndExternalTracks() {
        let subPlaylistID = UUID()
        let otherPlaylistID = UUID()

        let trackInDownloadExclusive = LibraryTrack(
            path: "/tmp/Downloads/Artist/Song1.mp3",
            title: "Exclusive Download",
            fileExtension: "mp3"
        )
        let trackSharedWithOtherPlaylist = LibraryTrack(
            path: "/tmp/Downloads/Artist/Song2.mp3",
            title: "Shared Download",
            fileExtension: "mp3"
        )
        let trackOutsideDownload = LibraryTrack(
            path: "/tmp/Music/Artist/Song3.mp3",
            title: "User Music",
            fileExtension: "mp3"
        )
        let trackSiblingPrefix = LibraryTrack(
            path: "/tmp/DownloadsBackup/Artist/Song4.mp3",
            title: "Sibling Prefix",
            fileExtension: "mp3"
        )

        let sub = SubscriptionEntry(
            playlistID: subPlaylistID,
            sourcePluginID: "spotify",
            sourceName: "Spotify",
            sourceURL: "https://open.spotify.com/playlist/1",
            title: "Sub",
            tracks: [
                SubscribedTrackEntry(key: "k1", trackRef: TrackRef(source: "spotify", sourceID: "1", title: "1", artists: []), position: 0, libraryTrackID: trackInDownloadExclusive.id, status: .available),
                SubscribedTrackEntry(key: "k2", trackRef: TrackRef(source: "spotify", sourceID: "2", title: "2", artists: []), position: 1, libraryTrackID: trackSharedWithOtherPlaylist.id, status: .available),
                SubscribedTrackEntry(key: "k3", trackRef: TrackRef(source: "spotify", sourceID: "3", title: "3", artists: []), position: 2, libraryTrackID: trackOutsideDownload.id, status: .available),
                SubscribedTrackEntry(key: "k4", trackRef: TrackRef(source: "spotify", sourceID: "4", title: "4", artists: []), position: 3, libraryTrackID: trackSiblingPrefix.id, status: .available),
            ]
        )

        let playlists = [
            LibraryPlaylist(id: subPlaylistID, name: "Sub", trackIDs: [trackInDownloadExclusive.id, trackSharedWithOtherPlaylist.id, trackOutsideDownload.id, trackSiblingPrefix.id], subscriptionID: sub.id),
            LibraryPlaylist(id: otherPlaylistID, name: "Manual", trackIDs: [trackSharedWithOtherPlaylist.id]),
        ]
        let allTracks = [trackInDownloadExclusive, trackSharedWithOtherPlaylist, trackOutsideDownload, trackSiblingPrefix]

        let plan = SubscriptionLifecycle.planRemoveEverything(
            for: sub,
            allPlaylists: playlists,
            allTracks: allTracks,
            downloadFolder: URL(fileURLWithPath: "/tmp/Downloads", isDirectory: true)
        )

        // Playback stops all non-shared tracks, while disk/library removal only touches files inside /tmp/Downloads/
        XCTAssertEqual(
            plan.playbackTrackIDs,
            [trackInDownloadExclusive.id, trackOutsideDownload.id, trackSiblingPrefix.id]
        )
        XCTAssertEqual(plan.libraryTrackIDsToRemove, [trackInDownloadExclusive.id])
        XCTAssertEqual(plan.fileURLsToTrash, [URL(fileURLWithPath: trackInDownloadExclusive.path)])

        // Nil download folder trashes nothing on disk
        let noDownloadFolder = SubscriptionLifecycle.planRemoveEverything(
            for: sub,
            allPlaylists: playlists,
            allTracks: allTracks,
            downloadFolder: nil
        )
        XCTAssertEqual(noDownloadFolder.playbackTrackIDs, plan.playbackTrackIDs)
        XCTAssertTrue(noDownloadFolder.libraryTrackIDsToRemove.isEmpty)
        XCTAssertTrue(noDownloadFolder.fileURLsToTrash.isEmpty)
    }
}
