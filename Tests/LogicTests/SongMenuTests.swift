import Foundation
import Testing
@testable import AppLogic

@Suite struct SongMenuTests {
    private func song(_ id: String, artist: String = "Artist", title: String = "Song", available: Bool = true) -> TrackRow {
        TrackRow(id: id, title: title, artist: artist, album: "Album", number: "1", year: "", duration: "1:00", path: available ? "/\(id)" : nil)
    }

    private func playlist(_ id: String, _ name: String, folder: Bool = false, subscribed: Bool = false) -> PlaylistInfo {
        PlaylistInfo(id: id, name: name, trackIDs: [], isFolder: folder, subscriptionID: subscribed ? "sub-\(id)" : nil)
    }

    @Test func playlistChoicesExcludeFoldersCurrentPlaylistAndAppendSubscriptionSource() {
        let lists = [
            playlist("folder", "Folder", folder: true),
            playlist("current", "Current", subscribed: true),
            playlist("local", "Favorites"),
            playlist("sub", "Discover", subscribed: true),
        ]
        let choices = SongMenu.playlistChoices(lists, excluding: "current") { id in
            id == "sub" ? "Spotify" : nil
        }
        #expect(choices == [
            SongMenu.PlaylistChoice(id: "local", title: "Favorites"),
            SongMenu.PlaylistChoice(id: "sub", title: "Discover (Spotify)"),
        ])
    }

    @Test func trackListCoversSingleSeveralNotDownloadedAndInsidePlaylist() {
        let one = song("1")
        let two = song("2")
        let missing = song("3", artist: "", title: "No Artist", available: false)
        let namedMissing = song("4", artist: "Artist", title: "Track", available: false)
        let choices = [SongMenu.PlaylistChoice(id: "p2", title: "Other")]

        let single = SongMenu.items(for: [one], playlists: choices, context: .trackList(clicked: one, currentPlaylistID: nil, removeTitle: "Remove from Playlist", downloadPhase: nil, canBatchLookup: true))
        #expect(single.map(\.title) == ["Play", "", "Play Next", "Add to Queue", "Add to Playlist", "Reveal in Finder", "", "Fetch Metadata & Album Art", "Track Info"])

        let severalInPlaylist = SongMenu.items(for: [one, two], playlists: choices, context: .trackList(clicked: one, currentPlaylistID: "p1", removeTitle: "Remove from Playlist", downloadPhase: nil, canBatchLookup: true))
        #expect(severalInPlaylist.map(\.title) == ["Play Next", "Add to Queue", "Add to Playlist", "Remove from Playlist", "Reveal in Finder", "", "Fetch Metadata & Album Art", "Track Info (2 Tracks)"])

        let offered = SongMenu.items(for: [missing], playlists: choices, context: .trackList(clicked: missing, currentPlaylistID: nil, removeTitle: "Remove from Playlist", downloadPhase: .offered, canBatchLookup: true))
        #expect(offered == [.download(title: "Download", stopsActive: false), .copySongInfo("No Artist")])

        let downloadingInPlaylist = SongMenu.items(for: [namedMissing], playlists: choices, context: .trackList(clicked: namedMissing, currentPlaylistID: "p1", removeTitle: "Remove from Playlist", downloadPhase: .downloading(0.4), canBatchLookup: true))
        #expect(downloadingInPlaylist == [.download(title: "Stop Download", stopsActive: true), .copySongInfo("Artist - Track"), .separator, .removeFromPlaylist(title: "Remove from Playlist")])

        let failed = SongMenu.items(for: [namedMissing], playlists: choices, context: .trackList(clicked: namedMissing, currentPlaylistID: nil, removeTitle: "Remove from Playlist", downloadPhase: .failed("err"), canBatchLookup: true))
        #expect(failed.map(\.title) == ["Try Again", "Copy Song Info"])

        let noPhase = SongMenu.items(for: [missing], playlists: choices, context: .trackList(clicked: missing, currentPlaylistID: nil, removeTitle: "Remove from Playlist", downloadPhase: nil, canBatchLookup: true))
        #expect(noPhase.isEmpty)
    }

    @Test func artistSongsAndAlbumSongsKeepTheirDistinctEntries() {
        let one = song("1")
        let two = song("2")
        let unavailable = song("3", available: false)

        let artistOne = SongMenu.items(for: [one], context: .artistSongs(canBatchLookup: true))
        #expect(artistOne.map(\.title) == ["Play", "", "Play Next", "Add to Queue", "Reveal in Finder", "", "Fetch Metadata & Album Art", "Track Info"])

        let artistUnavailable = SongMenu.items(for: [unavailable], context: .artistSongs(canBatchLookup: true))
        #expect(artistUnavailable.map(\.title) == ["Play Next", "Add to Queue", "", "Track Info"])

        let album = SongMenu.items(for: [one, two], context: .albumSongs(canBatchLookup: true))
        #expect(album.map(\.title) == ["Play Next", "Add to Queue", "", "Fetch Metadata & Album Art", "Track Info (2 Tracks)"])
    }

    @Test func artistSelectionAndHeadersKeepTitlesAndBusyStates() {
        let one = song("1")
        let choices = [SongMenu.PlaylistChoice(id: "p1", title: "Mix")]

        let artist = SongMenu.items(for: [one], playlists: choices, context: .artistSelection(title: "Ali Farka Touré", canChoosePhoto: true))
        #expect(artist.map(\.title) == ["Add to Playlist", "", "Shuffle \"Ali Farka Touré\"", "Play Next", "Add to Queue", "", "Track Info", "Change Artist Photo…"])

        let artistHeader = SongMenu.items(for: [], context: .artistHeader(allowsPhotoSelection: true, devices: ["iPod A", "iPod B"], busyDevices: ["iPod B"]))
        #expect(artistHeader == [
            .play(title: "Play"),
            .shuffle(title: "Shuffle"),
            .addToQueue,
            .separator,
            .choosePhoto(title: "Choose Artist Photo…"),
            .separator,
            .sendToDevice(id: "iPod A", title: "Send to iPod A", enabled: true),
            .sendToDevice(id: "iPod B", title: "Send to iPod B", enabled: false),
        ])

        let albumHeader = SongMenu.items(for: [one], context: .albumHeader(canBatchLookup: true, devices: ["OnlyiPod"], busyDevices: []))
        #expect(albumHeader.map(\.title) == ["Play Album", "Shuffle Album", "Add to Queue", "", "Fetch Metadata & Album Art", "Track Info", "", "Send Album to iPod"])
    }
}
