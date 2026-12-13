import Foundation
/// Bridge between the menu bar and `ContentView`: the view registers what each command does once it
/// is up, the menus only call them (nothing happens before that).
@MainActor
enum AppCommands {
    static var addMusicFolder: (() -> Void)?
    static var addAudiobooksFolder: (() -> Void)?
    static var addPhotosFolder: (() -> Void)?
    static var openSettings: (() -> Void)?
    static var openTrackInfo: (() -> Void)?
    static var canOpenTrackInfo: (() -> Bool)?
    static var fetchTrackMetadata: (() -> Void)?
    static var toggleTrackFavorite: (() -> Void)?
    static var isSelectionFavorited: (() -> Bool)?
    static var enqueueSelectedNext: (() -> Void)?
    static var enqueueSelectedLast: (() -> Void)?
    static var canEnqueueSelected: (() -> Bool)?
    static var revealSelectedTracks: (() -> Void)?
    static var canRevealSelectedTracks: (() -> Bool)?
    static var createPlaylist: ((_ isFolder: Bool) -> Void)?
    static var newSubscription: (() -> Void)?
    static var importRemotePlaylists: (() -> Void)?
    static var newSpotifyPlaylist: (() -> Void)?
    static var newYouTubeMusicPlaylist: (() -> Void)?
    static var newSubscriptionWithURL: ((_ url: String) -> Void)?
    static var openPlaylistByID: ((_ playlistID: String) -> Void)?
    /// Records a folder (kind = `SourceKind.rawValue`) chosen in the Settings window, then refreshes the
    /// library. The choosing happens in Settings; the main window is only asked to do the work.
    static var addSource: ((_ kind: String, _ folder: URL) -> Void)?
    static var removeSource: ((_ id: UUID) -> Void)?
}
