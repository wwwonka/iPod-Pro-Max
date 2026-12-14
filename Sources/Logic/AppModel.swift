import Foundation
import iPodKit
import LibraryKit

/// The controllers behind the main window, each given what it needs. This is the one place that
/// says who talks to whom; the window reads them and forwards what the user does.
@MainActor
public final class AppModel {
    public static let shared = AppModel()

    public let session = LibrarySession()
    public let navigation: AppNavigation
    public let sources: LibrarySources
    public let devices: ConnectedDevices
    public let organization: MusicFolderOrganization
    public let metadata: MetadataEdits
    public let subscriptions: SubscriptionController
    public let plugins = PluginController()
    /// The songs offered to others by the plug-ins that share music.
    public let sharing: LibrarySharing
    /// The last thing said to the user: what is being done, what it gave, or why it can't be.
    public private(set) var status = "" { didSet { didChange.send() } }
    /// Something the window shows changed in one of them.
    public let didChange = ChangeSignal()

    /// Once, when the library first opens: the window takes the size and columns it had.
    public var onFirstOpen: (PortableSettings?, PortableLibraryStore) async -> Void = { _, _ in }
    /// Writes where the window is, with everything else that waits to be saved.
    public var saveWindow: () async throws -> Void = {}

    private let transfer = MusicTransfer.shared, podcasts = PodcastController.shared, photos = PhotoChoices.shared
    private let artistPhotos = ArtistPhotoController.shared
    private let selection = SyncSelectionController.shared
    private let playback = PlaybackController.shared, player = PlayerDisplayController.shared
    private var observations: [ChangeObservation] = []
    private var opened = false

    private init() {
        let settings = SettingsController.shared, activity = PlayerActivityController.shared
        navigation = AppNavigation(session: session, preferences: .shared)
        sources = LibrarySources(session: session, settings: settings)
        organization = MusicFolderOrganization(session: session, settings: settings, activity: activity)
        sharing = LibrarySharing(plugins: plugins)
        subscriptions = SubscriptionController(session: session, services: plugins)
        metadata = MetadataEdits(session: session, organization: organization, activity: activity)
        devices = ConnectedDevices(session: session, navigation: navigation, transfer: transfer,
                                   imports: DeviceSongImport(session: session, settings: settings, activity: activity), activity: activity)

        settings.onSetKeepMusicFoldersOrganized = { [organization] enabled in Task { await organization.setEnabled(enabled) } }
        settings.onUndoOrganization = { [organization] in Task { await organization.undoLastMoves() } }
        metadata.lyricsProviders = { [plugins] in plugins.lyricsProviders }
        metadata.onSaved = { [playback] in playback.refreshMetadata($0) }
        connectLibrary()
        connectSubscriptions()
        connectDevices()
        connectPlayback()
        connectExit()
        observations = [session.didChange, navigation.didChange, sources.didChange, devices.didChange, subscriptions.playlists.didChange]
            .map { $0.observe { [didChange] in didChange.send() } }
    }

    public func say(_ message: String) { status = message }

    // MARK: Library

    private func connectLibrary() {
        session.onError = { [unowned self] in say($0) }
        session.onReindexed = { [unowned self] in
            showArtistPhotos()
            sharing.update(tracks: session.loaded?.cache.tracks ?? [], device: devices.all.first)
            selection.updateLibrary(session.loaded)
        }
        sources.say = { [unowned self] in say($0) }
        sources.onOpened = { [unowned self] in await libraryOpened($0, indexed: $1) }
        artistPhotos.onChange = { [unowned self] in showArtistPhotos() }
        podcasts.onError = { [unowned self] in say($0) }
        podcasts.onStatus = { [unowned self] in say($0) }
        photos.onError = { [unowned self] in say($0) }
        navigation.onGo = { [unowned self] page in
            switch page {
            case .device(let id): selection.setConnectedDevices(devices.all, preferredDeviceID: id)
            case .playlist(let id): subscriptions.opened(id)
            default: break
            }
        }
    }

    private func libraryOpened(_ loaded: LoadedPortableLibrary, indexed: Library) async {
        let store = loaded.store
        selection.updateLibrary(loaded)
        showSettings(of: store)
        await artistPhotos.load(store: store)
        showArtistPhotos()
        if ProcessInfo.processInfo.environment["IPPM_BENCH_VIEWS"] == nil { artistPhotos.fetchMissing(indexed.artists.map(\.id)) }
        let first = !opened
        opened = true
        if first {
            await photos.load(store: store)
            await podcasts.load(store: store)
            Task { await subscriptions.open(store) }
        }
        sharing.open(store, tracks: loaded.cache.tracks, device: devices.all.first)
        if first {
            let saved = await Task.detached(priority: .utility) { store.data.read(PortableSettings.self, from: "settings.json") }.value
            navigation.restore(saved, store: store, stayingOnDevice: devices.openedOnDevice)
            await onFirstOpen(saved, store)
        }
    }

    private func showSettings(of store: PortableLibraryStore) {
        SettingsController.shared.attach(store)
        plugins.open(store)
    }

    private func showArtistPhotos() {
        guard let library = session.library else { return }
        session.library = library.withArtistPhotos { [artistPhotos] in artistPhotos.url(for: $0) }
    }

    // MARK: Subscriptions

    private func connectSubscriptions() {
        session.subscriptions = subscriptions
        subscriptions.onSubscribed = { [navigation] in navigation.go(to: .playlist($0)) }
        subscriptions.onSongsRemoved = { [playback] in playback.removeTracks(ids: $0) }
        subscriptions.onMusicSourceAdded = { [unowned self] in showSettings(of: $0) }
        plugins.accounts.onSignedOut = { [subscriptions] in subscriptions.forgetAccountPlaylists(at: $0) }
    }

    // MARK: iPods

    private func connectDevices() {
        devices.onFound = { [unowned self] found in
            selection.setConnectedDevices(found, preferredDeviceID: navigation.page.deviceID)
            if let tracks = session.loaded?.cache.tracks { sharing.update(tracks: tracks, device: found.first) }
        }
        plugins.onSharingChanged = { [sharing] in sharing.sharingChanged() }
        devices.say = { [unowned self] in say($0) }
        devices.flush = { [unowned self] in try await flush() }
        transfer.beforeTransfer = { [unowned self] _ in try await flush() }
        transfer.onStatus = { [unowned self] in say($0) }
        transfer.onActivityChanged = { [devices] in devices.setBusy($0) }
        transfer.onDeviceFinished = { [devices] in devices.contentsChanged($0) }
        transfer.onPodcastResult = { [podcasts] in podcasts.apply($0) }
        transfer.onDrop = { [devices] in devices.send($0, to: $1) }
    }

    // MARK: Playback

    /// Plays a song of the library, then the ones shown after it.
    public func play(_ row: TrackRow, in rows: [TrackRow]) {
        guard let library = session.library else { return }
        playback.artworkFolder = library.artworkFolder
        playback.start(row, in: rows)
    }

    /// Plays a song from an iPod; the player's title leads back to that iPod.
    public func play(_ row: TrackRow, in rows: [TrackRow], artworkFolder: URL?, from device: IPodDevice) {
        playback.artworkFolder = artworkFolder
        playback.start(row, in: rows)
        player.registerSource(rows.map(\.id)) { [navigation] _ in navigation.show(.device(device.id)) }
    }

    private func connectPlayback() {
        playback.host.didReset = { [player] in player.clearSources() }
        playback.host.startSelection = { [unowned self] in play($0, in: $1) }
        playback.host.rows = { [unowned self] in rows($0) }
        player.canReveal = { [unowned self] id in
            session.library?.trackIDs.contains(id) == true || sources.audiobookRows.contains { $0.id == id }
                || UUID(uuidString: id).map(podcasts.episodeIDs.contains) == true
        }
        player.favoriteValue = { [session] id in
            session.library?.allRows.first { $0.id == id }.map { ListAppearance.shared.isFavorite($0) }
        }
        player.onFavorite = { [session] id, favorite in session.setFavorite(favorite, ids: [id]) }
    }

    /// The rows of these songs, audiobook chapters and podcast episodes, in this order.
    private func rows(_ ids: [String]) -> [TrackRow] {
        let wanted = Set(ids)
        let episodes = podcasts.shows.flatMap { show in show.episodes.compactMap { episode in
            episode.localPath.map { TrackRow(id: episode.id.uuidString, title: episode.title, artist: show.author ?? show.title, album: show.title, number: "", year: "", duration: "", path: $0, playbackKind: .podcast, artworkKey: show.artworkKey) }
        } }
        let found = ((session.library?.allRows ?? []) + sources.audiobookRows + episodes).filter { wanted.contains($0.id) }
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    // MARK: Saving and leaving

    /// Writes everything that waits to be saved.
    public func flush() async throws {
        try await session.flush()
        try await saveWindow()
        try await PortablePreferences.shared.flush()
        try await podcasts.flush()
        await photos.flush()
        try await selection.flush()
        try await DevicePageCache.shared.flushAll()
    }

    private func connectExit() {
        let lifecycle = ApplicationLifecycle.shared
        lifecycle.onError = { [unowned self] in say($0) }
        lifecycle.savePreferences = { [unowned self] in try await flush() }
        lifecycle.beforeExit = { [unowned self] in
            transfer.acceptingDrops = false
            defer { transfer.acceptingDrops = true }
            try await flush()
            await subscriptions.finish()
            await sharing.stop()
            await transfer.finishActiveTransfers()
            await plugins.shutdown()
            try await flush()
            await playback.prepareForExit()
            await TemporaryCacheController.shared.exitCleanup()
        }
    }
}
