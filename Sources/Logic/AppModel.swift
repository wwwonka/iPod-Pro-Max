import Foundation
import iPodKit
import LibraryKit

/// The controllers behind the main window, each given what it needs. This is the one place that
/// says who talks to whom; the window reads them and forwards what the user does.
@MainActor
public final class AppModel {
    public static let shared = AppModel()

    /// What lists share: the favorite icon and the visible columns.
    public let appearance = ListAppearance()
    /// Filter, sort and direction for the Albums grid.
    public let albumBrowser = AlbumBrowserPreferences()
    public let settings = SettingsController()
    /// What the player says is being done.
    public let activity = PlayerActivityController()
    public let playback = PlaybackController()
    /// What the player shows of the song.
    public let player: PlayerDisplayController
    public let session: LibrarySession
    public let navigation: AppNavigation
    public let sources: LibrarySources
    public let podcasts: PodcastController
    public let photos = PhotoChoices()
    public let artistPhotos = ArtistPhotoController()
    public let devices: ConnectedDevices
    /// What the page shown contains.
    public let shown: ShownPage
    /// The songs picked, for the menu bar.
    public let selected: SelectedSongs
    public let organization: MusicFolderOrganization
    public let metadata: MetadataEdits
    public let subscriptions: SubscriptionController
    public let playlists: PlaylistActions
    public let plugins = PluginController()
    public let globalSearch = GlobalSearchController()
    /// The songs offered to others by the plug-ins that share music.
    public let sharing: LibrarySharing
    /// Spectra and waveforms kept to draw faster.
    public let temporaryFiles = TemporaryCacheController()

    /// The last thing said to the user: what is being done, what it gave, or why it can't be.
    public private(set) var status = "" { didSet { didChange.send() } }
    /// Something the window shows changed in one of them.
    public let didChange = ChangeSignal()

    /// Once, when the library first opens: the window takes the size and columns it had.
    public var onFirstOpen: (PortableSettings?, PortableLibraryStore) async -> Void = { _, _ in }
    /// Writes where the window is, with everything else that waits to be saved.
    public var saveWindow: () async throws -> Void = {}

    private var observations: [ChangeObservation] = [], idleDevice: [ChangeObservation] = []
    private var opened = false

    /// The app uses `shared`; a test makes its own.
    init() {
        player = PlayerDisplayController(playback: playback, activity: activity)
        session = LibrarySession(appearance: appearance)
        navigation = AppNavigation(session: session, preferences: .shared)
        sources = LibrarySources(session: session, settings: settings)
        podcasts = PodcastController(activity: activity)
        devices = ConnectedDevices(session: session, navigation: navigation, settings: settings, activity: activity, podcasts: podcasts, photos: photos)
        organization = MusicFolderOrganization(session: session, settings: settings, activity: activity)
        metadata = MetadataEdits(session: session, organization: organization, activity: activity)
        sharing = LibrarySharing(plugins: plugins)
        subscriptions = SubscriptionController(session: session, services: plugins)
        shown = ShownPage(session: session, navigation: navigation, sources: sources, podcasts: podcasts, subscriptions: subscriptions, appearance: appearance, albumBrowser: albumBrowser)
        selected = SelectedSongs(session: session, navigation: navigation, appearance: appearance, playback: playback, metadata: metadata)
        playlists = PlaylistActions(session: session, navigation: navigation, sources: sources, subscriptions: subscriptions, devices: devices)

        settings.onRead = { [unowned self] settings, store in
            player.load(settings, store: store)
            temporaryFiles.load(settings, store: store)
            appearance.load(settings, store: store)
            albumBrowser.load(settings, store: store)
        }
        settings.onSetKeepMusicFoldersOrganized = { [organization] enabled in Task { await organization.setEnabled(enabled) } }
        settings.onUndoOrganization = { [organization] in Task { await organization.undoLastMoves() } }
        metadata.lyricsProviders = { [plugins] in plugins.lyricsProviders }
        metadata.onSaved = { [playback] in playback.refreshMetadata($0) }
        connectLibrary()
        connectSubscriptions()
        connectDevices()
        connectPlayback()
        connectExit()
        observations = [session.didChange, navigation.didChange, sources.didChange, devices.didChange, subscriptions.playlists.didChange, playlists.didChange, podcasts.didChange]
            .map { $0.observe { [didChange, weak self] in
                didChange.send()
                self?.refreshGlobalSearch()
            } }
        refreshGlobalSearch()
    }

    /// The player shows it, unless it shows a transfer: the last thing said counts once the transfer is over.
    public func say(_ message: String) {
        guard message != status else { return }
        status = message
        Task { if status == message, devices.transferring == nil { activity.notice(message) } }
    }

    // MARK: What a sheet works on

    public func newSubscription(at address: String) -> NewSubscription {
        NewSubscription(at: address, plugins: plugins, subscriptions: subscriptions)
    }

    public func playlistImport() -> PlaylistImport { PlaylistImport(plugins: plugins, subscriptions: subscriptions) }

    // MARK: Library

    private func connectLibrary() {
        session.onError = { [unowned self] in say($0) }
        session.onReindexed = { [unowned self] in
            showArtistPhotos()
            sharing.update(tracks: session.loaded?.cache.tracks ?? [], device: devices.all.first)
            devices.selection.updateLibrary(session.loaded)
        }
        sources.say = { [unowned self] in say($0) }
        sources.onOpened = { [unowned self] in await libraryOpened($0, indexed: $1) }
        artistPhotos.onChange = { [unowned self] in showArtistPhotos() }
        podcasts.onError = { [unowned self] in say($0) }
        podcasts.onStatus = { [unowned self] in say($0) }
        photos.onError = { [unowned self] in say($0) }
        session.allowsPlaylistReorder = { [weak navigation] id in
            guard let navigation, navigation.playlistID == id else { return true }
            return navigation.canReorderPlaylist(id)
        }
        navigation.onGo = { [unowned self] page in
            switch page {
            case .device(let id): devices.selection.setConnectedDevices(devices.all, preferredDeviceID: id)
            case .playlist(let id): subscriptions.opened(id)
            default: break
            }
        }
    }

    private func refreshGlobalSearch() {
        globalSearch.update(
            library: session.library,
            podcasts: podcasts.shows,
            audiobooks: sources.audiobooks,
            libraryRevision: session.revision,
            podcastRevision: podcasts.contentRevision)
    }

    private func libraryOpened(_ loaded: LoadedPortableLibrary, indexed: Library) async {
        let store = loaded.store
        devices.selection.updateLibrary(loaded)
        showSettings(of: store)
        globalSearch.replace(library: indexed, podcasts: podcasts.shows,
                             audiobooks: sources.audiobooks)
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
        settings.attach(store)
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
        plugins.downloads.onSimultaneousCountChanged = { [subscriptions] in subscriptions.simultaneousDownloadsChanged() }
        subscriptions.onMusicSourceAdded = { [unowned self] in showSettings(of: $0) }
        plugins.accounts.onSignedOut = { [subscriptions] in subscriptions.forgetAccountPlaylists(at: $0) }
    }

    // MARK: iPods

    private func connectDevices() {
        devices.onFound = { [unowned self] found in
            if let tracks = session.loaded?.cache.tracks { sharing.update(tracks: tracks, device: found.first) }
        }
        plugins.onSharingChanged = { [sharing] in sharing.sharingChanged() }
        devices.say = { [unowned self] in say($0) }
        devices.flush = { [unowned self] device in try await flush(for: device) }
        devices.cache.onInvalidated = { [player] in player.invalidateIdleSpace(for: $0.id) }
        // At rest, the player shows the free space of the iPod being looked at.
        showIdleDevice()
        idleDevice = [devices.didChange, navigation.didChange].map { $0.observe { [unowned self] in showIdleDevice() } }
    }

    private func showIdleDevice() { player.setIdleDevices(devices.all, selectedID: navigation.page.deviceID) }

    // MARK: Playback

    /// Plays a song of the library, then the ones shown after it.
    public func play(_ row: TrackRow, in rows: [TrackRow]) {
        guard let library = session.library else { return }
        playback.start(row, in: rows, covers: library.artworkFolder)
    }

    /// Plays a song from an iPod; the player's title leads back to that iPod.
    public func play(_ row: TrackRow, in rows: [TrackRow], artworkFolder: URL?, from device: IPodDevice) {
        playback.start(row, in: rows, covers: artworkFolder)
        player.registerSource(rows.map(\.id)) { [navigation] _ in navigation.show(.device(device.id)) }
    }

    private func connectPlayback() {
        playback.host.didReset = { [player] in player.clearSources() }
        playback.host.didAnalyze = { [player] in player.setSpectrum($0, forTrackID: $1) }
        playback.host.songs = { [unowned self] in (rows($0), session.library?.artworkFolder) }
        player.canReveal = { [unowned self] id in
            session.library?.trackIDs.contains(id) == true || sources.audiobookRows.contains { $0.id == id }
                || UUID(uuidString: id).map(podcasts.episodeIDs.contains) == true
        }
        player.favoriteValue = { [session, appearance] id in
            session.library?.songRows.first { $0.id == id }.map { appearance.isFavorite($0) }
        }
        player.onFavorite = { [session] id, favorite in session.setFavorite(favorite, ids: [id]) }
    }

    /// The rows of these songs, audiobook chapters and podcast episodes, in this order.
    private func rows(_ ids: [String]) -> [TrackRow] {
        let wanted = Set(ids)
        let episodes = podcasts.shows.flatMap { show in show.episodes.compactMap { episode in
            episode.localPath.map { TrackRow(id: episode.id.uuidString, title: episode.title, artist: show.author ?? show.title, album: show.title, number: "", year: "", duration: "", path: $0, playbackKind: .podcast, artworkKey: show.artworkKey) }
        } }
        let found = ((session.library?.songRows ?? []) + sources.audiobookRows + episodes).filter { wanted.contains($0.id) }
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    // MARK: Saving and leaving

    /// Writes everything that waits to be saved.
    public func flush() async throws {
        try await flush(for: nil)
    }

    private func flush(for device: IPodDevice?) async throws {
        try await session.flush()
        try await saveWindow()
        try await PortablePreferences.shared.flush()
        try await podcasts.flush()
        await photos.flush()
        try await devices.selection.flush(for: device)
        if let device { try await devices.cache.flush(device) }
        else { try await devices.cache.flushAll() }
    }

    private func connectExit() {
        let lifecycle = ApplicationLifecycle.shared
        // A save can fail after a short-lived model (a test's) is gone.
        lifecycle.onError = { [weak self] in self?.say($0) }
        lifecycle.savePreferences = { [unowned self] in try await flush() }
        lifecycle.beforeExit = { [unowned self] in
            devices.transfer.acceptingDrops = false
            defer { devices.transfer.acceptingDrops = true }
            try await flush()
            await subscriptions.finish()
            await sharing.stop()
            await devices.transfer.finishActiveTransfers()
            await plugins.shutdown()
            try await flush()
            await playback.prepareForExit()
            await temporaryFiles.exitCleanup()
        }
    }
}
