import DeviceKit
import Foundation
import iPodKit
import LibraryKit

/// The iPods plugged in and what can be done with them: follows them as they come and go, opens the
/// page of the one that arrives, and syncs, fills or ejects them.
@MainActor
public final class ConnectedDevices {
    public let didChange = ChangeSignal()
    public private(set) var all: [IPodDevice] = []
    /// The iPods a transfer or an edit is using.
    public private(set) var busy: Set<String> = [] { didSet { didChange.send() } }
    /// False until the iPods found at launch are shown; those that come later slide in.
    public private(set) var settled = false { didSet { didChange.send() } }
    /// The app was opened with an iPod, whose page is shown first.
    public private(set) var openedOnDevice = false

    /// The iPods mounted changed, before the page shown follows.
    var onFound: ([IPodDevice]) -> Void = { _ in }
    /// Once, after the first look: the iPod whose page opens the app, if any.
    public var onLaunch: (IPodDevice?) -> Void = { _ in }
    /// What an action answers, for the player; and what went wrong, for a dialog.
    var say: (String) -> Void = { _ in }
    public var onProblem: (String) -> Void = { _ in }
    /// Asks before what can't be undone; nothing is done until the app can ask.
    public var confirm: (Question) -> Bool = { _ in false }
    /// Everything waiting to be written, before an iPod goes.
    var flush: (IPodDevice) async throws -> Void = { _ in }
    var ejector: (IPodDevice) async throws -> Void = Ejector.eject

    /// What was read of each iPod, and its options.
    public let cache = DevicePageCache()
    /// Which songs go to the iPod in use.
    public let selection: SyncSelectionController
    public let transfer: MusicTransfer
    public let renaming: DeviceRenameController
    let session: LibrarySession, imports: DeviceSongImport, activity: PlayerActivityController
    private let navigation: AppNavigation, podcasts: PodcastController, photos: PhotoChoices
    private let launchRoot: URL?
    /// `IPPM_SELECT_MUSIC=1`: stays on Music, to look at its page and sidebar.
    private let staysOnMusic = ProcessInfo.processInfo.environment["IPPM_SELECT_MUSIC"] != nil
    private var looked = false
    private var pages: [String: DevicePage] = [:]

    init(session: LibrarySession, navigation: AppNavigation, settings: SettingsController, activity: PlayerActivityController,
         podcasts: PodcastController, photos: PhotoChoices, launchRoot: URL? = PortableRoot.url) {
        self.session = session
        self.navigation = navigation
        self.activity = activity
        self.podcasts = podcasts
        self.photos = photos
        self.launchRoot = launchRoot
        imports = DeviceSongImport(session: session, settings: settings, activity: activity)
        selection = SyncSelectionController(options: cache)
        transfer = MusicTransfer(selection: selection, activity: activity)
        renaming = DeviceRenameController(transfer: transfer, cache: cache)

        cache.onOptionsChanged = { [selection] in selection.optionsChanged($0, of: $1) }
        // Only which songs the library has too is read again.
        imports.onImported = { [weak self, cache] device, tracks in
            _ = cache.refreshMusicMembership(for: device, libraryTracks: tracks)
            self?.pages[device.id]?.reread()
        }
        transfer.beforeTransfer = { [weak self] device in try await self?.flush(device) }
        transfer.onStatus = { [weak self] in self?.say($0) }
        transfer.onActivityChanged = { [weak self] in self?.busy = $0 }
        transfer.onDeviceFinished = { [weak self] in self?.contentsChanged($0) }
        transfer.onPodcastResult = { [podcasts] in podcasts.apply($0) }
        transfer.onDrop = { [weak self] in self?.send($0, to: $1) ?? false }
    }

    public var ids: [String] { all.map(\.id) }
    public subscript(id: String) -> IPodDevice? { all.first { $0.id == id } }
    /// The iPod whose page is shown.
    public var shown: IPodDevice? { navigation.page.deviceID.flatMap { self[$0] } }
    /// The first one a transfer is running on.
    public var transferring: IPodDevice? { all.first(where: transfer.isRunning) }

    /// What this iPod's page shows, kept as long as it is connected.
    public func page(for device: IPodDevice) -> DevicePage {
        if let page = pages[device.id] { return page }
        let page = DevicePage(device, of: self)
        pages[device.id] = page
        return page
    }

    // MARK: Coming and going

    /// Follows the iPods until the task ends. Waits on the OS's notifications: nothing runs in between.
    public func watch() async {
        let look: @MainActor () async -> Void = { [weak self, renaming] in
            let found = await Task.detached(priority: .utility) { connectedIPods() }.value
            self?.update(renaming.retainingActive(in: found))
        }
        renaming.refreshDevices = look
        defer { renaming.refreshDevices = nil }
        await look()
        for await _ in VolumeWatcher.changes() { await look() }
    }

    /// The iPods mounted now: one that arrives opens its page, and Music replaces the page of one that left.
    public func update(_ found: [IPodDevice]) {
        func isSame(_ a: IPodDevice, _ b: IPodDevice) -> Bool { a.id == b.id && a.mountPoint == b.mountPoint }
        let names = found.map(\.id)
        ConnectedDeviceTitles.names = Dictionary(found.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        if names != ids { log("[app] iPods: \(names.isEmpty ? "none" : names.joined(separator: ", "))") }
        let arrived = found.filter { new in !all.contains { isSame($0, new) } }
        if !arrived.isEmpty { Task { await cache.prefetch(arrived) } }
        for left in all where !found.contains(where: { isSame($0, left) }) {
            transfer.cancel(left)
            cache.forget(left)
        }
        all = found
        pages = pages.filter { names.contains($0.key) }
        for device in found { pages[device.id]?.show(device) }
        didChange.send()
        let shownID = navigation.page.deviceID
        selection.setConnectedDevices(found, preferredDeviceID: shownID)
        onFound(found)
        if let first = arrived.first {
            navigation.show(staysOnMusic ? .music : .device(first.id))
        } else if let shownID, !names.contains(shownID) {
            navigation.show(.music)
        }
        if !looked { looked = true; launch(on: arrived.first) }
    }

    /// The iPod the app was opened from, else the one the first page shows.
    private func launch(on first: IPodDevice?) {
        let root = launchRoot.map(FileOps.canonicalPath)
        let device = all.first { root == FileOps.canonicalPath($0.mountPoint) } ?? first
        openedOnDevice = device != nil && !staysOnMusic
        if openedOnDevice, let device { navigation.show(.device(device.id)) }
        onLaunch(device)
        DispatchQueue.main.async { self.settled = true }
    }

    // MARK: What changed on an iPod

    public func contentsChanged(_ device: IPodDevice) {
        cache.invalidate(device)
        pages[device.id]?.reread()
    }

    func renamed(_ device: IPodDevice, to name: String) {
        ConnectedDeviceTitles.names[device.id] = name
        pages[device.id]?.reread()
        didChange.send()
    }

    // MARK: Actions

    /// Makes the iPod what its page says it should be.
    public func sync(_ device: IPodDevice) {
        guard let loaded = session.loaded else { return activity.notice("Open a music library before syncing.") }
        guard device.supportLevel != .unsupported else { return activity.notice("This iPod's database signature is not supported yet.") }
        guard let preparation = selection.preparation else { return activity.notice("Open a music library before syncing.") }
        Task {
            do {
                try await selection.flush(for: device)
                try await cache.flush(device)
                let options = await cache.load(device)?.options ?? DeviceOptions()
                let snapshot = try await selection.selectionState(for: device, preparation: preparation)
                transfer.enqueueFullSync(device: device, loaded: loaded, options: options, shows: podcasts.shows,
                                         selection: snapshot, photoSelection: loaded.store.loadPhotoSelection())
            } catch {
                activity.notice(error.localizedDescription)
            }
        }
    }

    /// Copies dragged or chosen rows: songs, audiobook chapters or podcast episodes, which share the same tables.
    @discardableResult
    public func send(_ rows: [String], to id: String) -> Bool {
        guard let device = self[id], let loaded = session.loaded else { return false }
        let rows = rows.compactMap(UUID.init(uuidString:))
        let episodes = Set(rows).intersection(podcasts.episodeIDs)
        let tracks = rows.filter { !episodes.contains($0) }
        if !tracks.isEmpty { transfer.enqueue(ids: tracks, device: device, loaded: loaded) }
        if !episodes.isEmpty {
            Task {
                let shows = await podcasts.shows(forDropped: episodes)
                if shows.isEmpty { say("None of those episodes could be downloaded.") }
                else { transfer.enqueuePodcasts(shows: shows, device: device, loaded: loaded) }
            }
        }
        return true
    }

    public func sendPodcasts(to id: String) {
        guard let device = self[id], let loaded = session.loaded else { return }
        transfer.enqueuePodcasts(shows: podcasts.shows, device: device, loaded: loaded)
    }

    public func sendPhotos(to id: String) {
        guard let device = self[id], let loaded = session.loaded else { return }
        transfer.enqueuePhotos(device: device, loaded: loaded, selection: photos.selection)
    }

    /// Saves everything, then lets the iPod go; it leaves the list when its volume does.
    public func eject(_ id: String) {
        guard let device = self[id] else { return }
        guard transfer.beginEject(device) else { return say("Cancel or finish the transfer before ejecting.") }
        log("[app] ejecting \(id)")
        Task {
            defer { transfer.endEject(device) }
            do {
                try await flush(device)
                try await ejector(device)
            } catch {
                onProblem("Couldn't eject \(id): \(error.localizedDescription)")
            }
        }
    }
}
