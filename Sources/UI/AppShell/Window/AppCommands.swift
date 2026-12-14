/// What only the main window can open for a menu or another window: a folder chooser, a sheet, Settings.
/// The window fills them in once it is up; nothing happens before. Everything else is asked of `AppModel`.
@MainActor
public enum AppCommands {
    public static var addMusicFolder: (() -> Void)?
    public static var addAudiobooksFolder: (() -> Void)?
    public static var addPhotosFolder: (() -> Void)?
    public static var openSettings: (() -> Void)?
    /// Get Info on the songs picked in the list that has the keyboard.
    static var openTrackInfo: (() -> Void)?
    static var canOpenTrackInfo: (() -> Bool)?
    /// Starts from this link, or from an empty field.
    public static var newSubscription: ((_ url: String) -> Void)?
    static var importRemotePlaylists: (() -> Void)?
    static var newRemotePlaylist: ((_ pluginID: String) -> Void)?
}
