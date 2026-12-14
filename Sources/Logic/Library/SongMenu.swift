import Foundation

/// Entries, titles, order and conditions for every song, album and artist menu in the app.
public enum SongMenu {
    public struct PlaylistChoice: Equatable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public enum Item: Equatable {
        case play(title: String)
        case shuffle(title: String)
        case playNext
        case addToQueue
        case addToPlaylist([PlaylistChoice])
        case removeFromPlaylist(title: String)
        case revealInFinder
        case download(title: String, stopsActive: Bool)
        case copySongInfo(String)
        case batchLookup
        case trackInfo(title: String)
        case choosePhoto(title: String)
        case sendToDevice(id: String, title: String, enabled: Bool)
        case separator

        public var title: String {
            switch self {
            case .play(let title), .shuffle(let title), .removeFromPlaylist(let title),
                 .download(let title, _), .trackInfo(let title), .choosePhoto(let title),
                 .sendToDevice(_, let title, _):
                return title
            case .playNext: return "Play Next"
            case .addToQueue: return "Add to Queue"
            case .addToPlaylist: return "Add to Playlist"
            case .revealInFinder: return "Reveal in Finder"
            case .copySongInfo: return "Copy Song Info"
            case .batchLookup: return "Fetch Metadata & Album Art"
            case .separator: return ""
            }
        }
    }

    public enum Context: Equatable {
        case trackList(clicked: TrackRow?, currentPlaylistID: String?, removeTitle: String, downloadPhase: DownloadPhase?, canBatchLookup: Bool)
        case artistSongs(canBatchLookup: Bool)
        case albumSongs(canBatchLookup: Bool)
        case artistSelection(title: String?, canChoosePhoto: Bool)
        case artistHeader(allowsPhotoSelection: Bool, devices: [String], busyDevices: Set<String>)
        case albumHeader(canBatchLookup: Bool, devices: [String], busyDevices: Set<String>)
    }

    public static let moreHelp = "More"

    public static func playlistChoices(
        _ playlists: [PlaylistInfo],
        excluding currentPlaylistID: String? = nil,
        sourceName: (String) -> String? = { _ in nil }
    ) -> [PlaylistChoice] {
        playlists
            .filter { !$0.isFolder && $0.id != currentPlaylistID }
            .map { playlist in
                let suffix = playlist.subscriptionID != nil ? sourceName(playlist.id) : nil
                let title = suffix.map { "\(playlist.name) (\($0))" } ?? playlist.name
                return PlaylistChoice(id: playlist.id, title: title)
            }
    }

    public static func items(for songs: [TrackRow], playlists: [PlaylistChoice] = [], context: Context) -> [Item] {
        switch context {
        case let .trackList(clicked, currentPlaylistID, removeTitle, downloadPhase, canBatchLookup):
            if let clicked, clicked.path == nil {
                return unavailableTrackItems(clicked: clicked, currentPlaylistID: currentPlaylistID, removeTitle: removeTitle, downloadPhase: downloadPhase)
            }
            return trackListItems(songs: songs, playlists: playlists, currentPlaylistID: currentPlaylistID, removeTitle: removeTitle, canBatchLookup: canBatchLookup)

        case let .artistSongs(canBatchLookup):
            var result: [Item] = []
            if songs.count == 1, songs[0].path != nil {
                result.append(.play(title: "Play"))
                result.append(.separator)
            }
            result += [.playNext, .addToQueue]
            if !playlists.isEmpty { result.append(.addToPlaylist(playlists)) }
            if songs.contains(where: { $0.path != nil }) { result.append(.revealInFinder) }
            appendMetadata(&result, songs: songs, canBatchLookup: canBatchLookup)
            return result

        case let .albumSongs(canBatchLookup):
            var result: [Item] = [.playNext, .addToQueue]
            appendMetadata(&result, songs: songs, canBatchLookup: canBatchLookup)
            return result

        case let .artistSelection(title, canChoosePhoto):
            var result: [Item] = []
            if !playlists.isEmpty, !songs.isEmpty {
                result.append(.addToPlaylist(playlists))
                result.append(.separator)
            }
            if songs.contains(where: { $0.path != nil }) {
                let suffix = title.map { " \"\($0)\"" } ?? ""
                result += [.shuffle(title: "Shuffle\(suffix)"), .playNext, .addToQueue]
            }
            if !songs.isEmpty || canChoosePhoto {
                if !result.isEmpty { result.append(.separator) }
                if !songs.isEmpty { result.append(.trackInfo(title: TrackInfoSelection.title(count: songs.count))) }
                if canChoosePhoto { result.append(.choosePhoto(title: "Change Artist Photo…")) }
            }
            return result

        case let .artistHeader(allowsPhotoSelection, devices, busyDevices):
            var result: [Item] = [.play(title: "Play"), .shuffle(title: "Shuffle"), .addToQueue]
            if allowsPhotoSelection {
                result.append(.separator)
                result.append(.choosePhoto(title: "Choose Artist Photo…"))
            }
            appendDevices(&result, devices: devices, busyDevices: busyDevices, prefix: "Send to")
            return result

        case let .albumHeader(canBatchLookup, devices, busyDevices):
            var result: [Item] = [.play(title: "Play Album"), .shuffle(title: "Shuffle Album"), .addToQueue]
            appendMetadata(&result, songs: songs, canBatchLookup: canBatchLookup)
            appendDevices(&result, devices: devices, busyDevices: busyDevices, prefix: "Send Album to")
            return result
        }
    }

    private static func unavailableTrackItems(
        clicked: TrackRow,
        currentPlaylistID: String?,
        removeTitle: String,
        downloadPhase: DownloadPhase?
    ) -> [Item] {
        guard let downloadPhase else { return [] }
        let downloadTitle = downloadPhase.isUnderWay ? "Stop Download" : downloadPhase == .offered ? "Download" : "Try Again"
        let songInfo = clicked.artist.isEmpty ? clicked.title : "\(clicked.artist) - \(clicked.title)"
        var result: [Item] = [
            .download(title: downloadTitle, stopsActive: downloadPhase.isUnderWay),
            .copySongInfo(songInfo),
        ]
        if currentPlaylistID != nil {
            result.append(.separator)
            result.append(.removeFromPlaylist(title: removeTitle))
        }
        return result
    }

    private static func trackListItems(
        songs: [TrackRow],
        playlists: [PlaylistChoice],
        currentPlaylistID: String?,
        removeTitle: String,
        canBatchLookup: Bool
    ) -> [Item] {
        var result: [Item] = []
        if songs.count == 1 {
            result.append(.play(title: "Play"))
            result.append(.separator)
        }
        result += [.playNext, .addToQueue]
        if !playlists.isEmpty { result.append(.addToPlaylist(playlists)) }
        if currentPlaylistID != nil { result.append(.removeFromPlaylist(title: removeTitle)) }
        result.append(.revealInFinder)
        if !songs.isEmpty {
            if canBatchLookup, songs.contains(where: { $0.path != nil }) {
                result.append(.separator)
                result.append(.batchLookup)
            }
            result.append(.trackInfo(title: TrackInfoSelection.title(count: songs.count)))
        }
        return result
    }

    private static func appendMetadata(_ result: inout [Item], songs: [TrackRow], canBatchLookup: Bool) {
        guard !songs.isEmpty else { return }
        result.append(.separator)
        if canBatchLookup, songs.contains(where: { $0.path != nil }) {
            result.append(.batchLookup)
        }
        result.append(.trackInfo(title: TrackInfoSelection.title(count: songs.count)))
    }

    private static func appendDevices(_ result: inout [Item], devices: [String], busyDevices: Set<String>, prefix: String) {
        guard !devices.isEmpty else { return }
        result.append(.separator)
        for device in devices {
            let title = devices.count > 1 ? "\(prefix) \(device)" : "\(prefix) iPod"
            result.append(.sendToDevice(id: device, title: title, enabled: !busyDevices.contains(device)))
        }
    }
}
