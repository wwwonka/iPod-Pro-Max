import Foundation

/// What the user does with whole playlists, with what is asked before and where it leads.
/// Their songs and order are changed through `LibrarySession`.
@MainActor
public final class PlaylistActions {
    public let didChange = ChangeSignal()
    /// The playlist just created, whose name the sidebar lets the user type.
    public private(set) var naming: String? { didSet { didChange.send() } }

    /// Nothing is done until the app can ask.
    public var confirm: (Question) -> Bool = { _ in false }
    public var askName: (NameQuestion) -> String? = { _ in nil }
    public var choose: (Question) async -> Question.Answer? = { _ in nil }

    private let session: LibrarySession, navigation: AppNavigation, sources: LibrarySources
    private let subscriptions: SubscriptionController, devices: ConnectedDevices

    init(session: LibrarySession, navigation: AppNavigation, sources: LibrarySources, subscriptions: SubscriptionController, devices: ConnectedDevices) {
        self.session = session
        self.navigation = navigation
        self.sources = sources
        self.subscriptions = subscriptions
        self.devices = devices
    }

    /// Created at once with a free name, which can then be typed over in the sidebar.
    public func create(isFolder: Bool) {
        let id = session.createPlaylist(base: isFolder ? "New Folder" : "New Playlist", isFolder: isFolder)
        navigation.show(.playlist(id))
        naming = id
    }

    public func stopNaming() { naming = nil }

    /// A subscribed playlist is unsubscribed from instead, which asks what to do with its music.
    public func delete(_ id: String) {
        guard let playlist = session.library?.playlists.first(where: { $0.id == id }) else { return }
        guard playlist.subscriptionID == nil else { return unsubscribe(id) }
        guard confirm(Question(title: "Delete Playlist?", detail: "Delete “\(playlist.name)”? Your music files won't be deleted.", action: "Delete")) else { return }
        session.deletePlaylist(id)
        navigation.go(to: .music)
    }

    public func unsubscribe(_ id: String) {
        guard let playlist = session.library?.playlists.first(where: { $0.id == id }), playlist.subscriptionID != nil else { return }
        let question = Question(
            title: "Unsubscribe from “\(playlist.name)”?",
            detail: "You can keep this playlist and its downloaded music in your library, or remove the playlist and move its downloaded files to the Trash.",
            action: "Unsubscribe and Keep Music", alternative: "Unsubscribe and Remove Everything")
        Task {
            switch await choose(question) {
            case .action: subscriptions.unsubscribeKeepingMusic(id)
            case .alternative:
                subscriptions.unsubscribeRemovingMusic(id)
                if navigation.playlistID == id { navigation.go(to: .music) }
            case nil: break
            }
        }
    }

    public func send(_ id: String, to device: String) {
        let songs = session.trackIDs(forPlaylist: id)
        if !songs.isEmpty { devices.send(songs, to: device) }
    }

    // MARK: Videos

    public func createVideoPlaylist() {
        guard !sources.scanning, !session.saving, session.loaded != nil,
              let name = askName(NameQuestion(title: "New Video Playlist", detail: "Choose a name for your video playlist.",
                                              placeholder: "Video playlist name", action: "Create")) else { return }
        session.createVideoPlaylist(named: name)
    }

    public func renameVideoPlaylist(_ id: String) {
        guard let playlist = session.library?.videoPlaylists.first(where: { $0.id == id }),
              let name = askName(NameQuestion(title: "Rename Video Playlist", value: playlist.name, action: "Rename")) else { return }
        session.renameVideoPlaylist(id, to: name)
    }

    public func deleteVideoPlaylist(_ id: String) {
        guard let playlist = session.library?.videoPlaylists.first(where: { $0.id == id }),
              confirm(Question(title: "Delete Video Playlist?", detail: "Delete “\(playlist.name)”? Your video files won't be deleted.", action: "Delete")) else { return }
        session.deleteVideoPlaylist(id)
        navigation.go(to: .videos)
    }
}
