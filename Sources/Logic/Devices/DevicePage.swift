import Foundation
import iPodKit
import LibraryKit
import MediaKit

/// One iPod's page: what it holds, its sync choices, its name, and the songs its tabs list. Kept as
/// long as the iPod is connected, so coming back to it costs nothing. `summary` describes the first
/// tab; the others are `rows`.
@MainActor
public final class DevicePage {
    public let didChange = ChangeSignal()
    public private(set) var device: IPodDevice
    public private(set) var nameEdit: DeviceNameEdit
    /// Changes when the iPod must be read again, for what a view reads itself (photos).
    public private(set) var revision = 0

    /// As in iTunes: Summary, then one tab per kind of content.
    public var tab = Tab.summary {
        didSet {
            guard tab != oldValue else { return }
            didChange.send()
            readRows()
        }
    }
    /// Music shows only what this library doesn't have.
    public var onlyNotInLibrary = false { didSet { showSongs(); didChange.send() } }
    /// The songs selected in the list.
    public var selection: [String] = [] {
        didSet { if selection.isEmpty != oldValue.isEmpty { didChange.send() } }
    }
    public private(set) var isDeleting = false { didSet { didChange.send() } }

    private unowned let devices: ConnectedDevices
    private let cache: DevicePageCache, imports: DeviceSongImport, activity: PlayerActivityController
    let session: LibrarySession, transfer: MusicTransfer, syncSelection: SyncSelectionController
    private var syncSelectionChanges: ChangeObservation?

    /// The iPod's songs, read when the Music tab first opens.
    private var songs: [OnDeviceMusicService.OnDeviceTrack]?
    private var songRows: [TrackRow] = []
    public private(set) var artworkFolder: URL?
    /// The list of another tab, and which one.
    private var others: (tab: Tab, rows: [TrackRow])?
    private var reading: Task<Void, Never>?

    init(_ device: IPodDevice, of devices: ConnectedDevices) {
        self.device = device
        self.devices = devices
        cache = devices.cache
        imports = devices.imports
        activity = devices.activity
        session = devices.session
        transfer = devices.transfer
        syncSelection = devices.selection
        nameEdit = DeviceNameEdit(name: device.displayName)
        nameEdit.name = name
        syncSelectionChanges = syncSelection.didChange.observe { [weak self] in self?.didChange.send() }
        read()
    }

    // MARK: What the iPod holds

    /// Nil until the iPod is read; then always the last thing known, even while it is read again.
    private var snapshot: DevicePageCache.Snapshot? { cache.cached(for: device) }
    var contents: DeviceContentsSummary? { snapshot?.contents }
    var options: DeviceOptions? { snapshot?.options }
    public var nameRules: DeviceNameInputRules { snapshot?.nameInputRules ?? (device.isSimulated ? .general : .fat) }
    /// A transfer or an edit is using the iPod.
    public var isBusy: Bool { devices.busy.contains(device.id) }
    public var canImport: Bool { device.supportLevel != .unsupported && !isBusy && !isDeleting && !imports.running.contains(device.id) }
    public var canDelete: Bool { !isBusy && !isDeleting }

    private var name: String {
        guard let name = contents?.name, !name.isEmpty else { return device.displayName }
        return name
    }

    /// The same iPod, mounted again: elsewhere, or renamed.
    func show(_ device: IPodDevice) {
        guard device != self.device else { return }
        self.device = device
        if !nameEdit.isSaving { nameEdit = DeviceNameEdit(name: name) }
        reread()
    }

    /// Something changed on the iPod, or in what the library has of it.
    func reread() {
        revision += 1
        read()
        readRows()
        didChange.send()
    }

    private func read() {
        Task { [weak self, device] in
            guard await self?.cache.load(device) != nil, let self, self.device == device else { return }
            nameEdit.name = name
            didChange.send()
        }
    }

    // MARK: Songs

    /// The open tab's list; nil while the iPod is read, and on tabs without a list.
    public var rows: [TrackRow]? {
        if tab == .music { return songs == nil ? nil : songRows }
        return others?.tab == tab ? others?.rows : nil
    }

    /// Names the list, for a table that keeps its place per list.
    public var listKey: String { "\(device.id)-\(revision)-\(tab.rawValue)" }

    /// "3 songs on this iPod".
    public var rowCount: String {
        guard let rows else { return "" }
        if tab == .music, onlyNotInLibrary, let songs {
            return "\(rows.count) of \(songs.count) song\(songs.count == 1 ? "" : "s") not in this library"
        }
        return tab.count(rows.count)
    }

    private func readRows() {
        reading?.cancel()
        guard let kind = tab.kind else { return }
        reading = Task { [weak self] in
            if kind == .music { await self?.readSongs() } else { await self?.readOthers(kind) }
        }
    }

    private func readSongs() async {
        let device = device, tracks = session.loaded?.cache.tracks ?? []
        var snapshot = cache.refreshMusicMembership(for: device, libraryTracks: tracks)
        if snapshot == nil { snapshot = await cache.loadMusic(for: device, libraryTracks: tracks) }
        guard !Task.isCancelled, device == self.device else { return }
        songs = snapshot?.tracks ?? []
        artworkFolder = snapshot?.artworkFolder
        showSongs()
        didChange.send()
    }

    private func showSongs() {
        songRows = (songs ?? []).filter { !onlyNotInLibrary || !$0.inLibrary }.map { song in
            TrackRow(id: song.id, title: song.title, artist: song.artist, album: song.album,
                     number: song.trackNumber > 0 ? "\(song.trackNumber)" : "", year: song.year > 0 ? "\(song.year)" : "",
                     duration: formatDuration(Int(song.durationMs)), path: song.filePath, artworkKey: song.artworkKey, dateAdded: song.dateAdded)
        }
    }

    private func readOthers(_ kind: DeviceTrackRemoval.Kind) async {
        let device = device, tab = tab
        let rows = await Task.detached(priority: .userInitiated) { () -> [TrackRow]? in
            guard let database = try? device.readDatabase() else { return nil }
            return DeviceTrackRemoval.tracks(in: database, kind: kind).map { track in
                TrackRow(id: String(track.dbid), title: track.title ?? "", artist: track.artist ?? "", album: track.album ?? "",
                         number: track.trackNumber > 0 ? "\(track.trackNumber)" : "", year: track.year > 0 ? "\(track.year)" : "",
                         duration: formatDuration(Int(track.durationMs)), path: track.fileURL(mountPoint: device.mountPoint)?.path,
                         dateAdded: track.timeAdded)
            }
        }.value
        guard !Task.isCancelled, device == self.device, tab == self.tab else { return }
        others = (tab, rows ?? [])
        didChange.send()
    }

    /// The Summary button opens the list to choose from; from there, the selected songs are imported.
    public func importSongs() {
        guard tab == .music else {
            tab = .music
            if selection.isEmpty { activity.notice("Select songs in Music on this iPod to import.") }
            return
        }
        let shown = Set(songRows.map(\.id))
        let byID = Dictionary((songs ?? []).filter { shown.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let chosen = selection.compactMap { byID[$0] }
        guard !chosen.isEmpty else { return activity.notice("Select songs in the list to import.") }
        imports.start(chosen, from: device)
    }

    /// Deletes songs from the iPod at once, after asking.
    public func delete(_ ids: [String]) {
        let dbids = Set(ids.compactMap(UInt64.init))
        guard !dbids.isEmpty, canDelete, devices.confirm(Question(
            title: dbids.count == 1 ? "Delete this song from the iPod?" : "Delete \(dbids.count) songs from the iPod?",
            detail: "They are removed from the iPod only. Your library and its files are not touched.", action: "Delete")) else { return }
        let device = device
        // Checked again after the question: holds the iPod so no transfer writes it meanwhile.
        guard transfer.beginEdit(device) else { return activity.notice("The iPod is busy. Try again when the transfer ends.") }
        isDeleting = true
        let id = "ipod-delete-" + device.id
        activity.begin(id, kind: .sync, title: "Deleting from \(device.displayName)")
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try DeviceTrackRemoval.remove(dbids: dbids, from: device); return nil }
                catch { return error.localizedDescription }
            }.value
            transfer.endEdit(device)
            activity.finish(id, error: failure.map { "Couldn't delete from the iPod: \($0)" })
            if failure == nil {
                songs = songs?.filter { !dbids.contains($0.dbid) }
                others?.rows.removeAll { UInt64($0.id).map(dbids.contains) == true }
                showSongs()
            }
            isDeleting = false
            devices.contentsChanged(device)
        }
    }

    // MARK: Sync choices

    /// New songs stay off this iPod until they are checked.
    var isManual: Bool {
        syncSelection.activeDevice == device ? syncSelection.isManual : options?.isManualSyncSelection ?? false
    }

    /// Saved on the iPod soon after, all changes together.
    func change(_ change: (inout DeviceOptions) -> Void) {
        guard let saved = options else { return }
        var options = saved
        change(&options)
        guard options != saved else { return }
        cache.stage(options, for: device)
        didChange.send()
    }

    func selectAutomatically() {
        guard devices.confirm(Question(title: "Switch to Automatic Sync Selection?",
            detail: "All songs in your library will be checked for \"\(nameEdit.shown)\", and new songs added later will be selected automatically.",
            action: "Switch to Automatic")) else { return }
        syncSelection.resetToAutomatic(for: device)
        didChange.send()
    }

    func sync() { devices.sync(device) }
    func eject() { devices.eject(device.id) }

    // MARK: Name

    public func editName() { nameEdit.begin(); didChange.send() }
    public func cancelNameEdit() { nameEdit.isEditing = false; didChange.send() }

    /// Written to the iPod at once, so the new name shows even without a sync.
    public func rename(_ proposed: String) {
        let name = proposed.trimmingCharacters(in: .whitespaces)
        guard !isBusy, !nameEdit.isSaving else { return }
        if name == nameEdit.shown { return cancelNameEdit() }
        do { _ = try DeviceName.validate(name) }
        catch { return activity.notice(error.localizedDescription) }
        let device = device, id = "rename-" + device.id
        activity.begin(id, kind: .sync, title: "Renaming \(nameEdit.shown)")
        nameEdit.save(name)
        didChange.send()
        Task {
            do {
                try await devices.renaming.rename(device, to: name)
                nameEdit.saved()
                devices.renamed(device, to: name)
                activity.finish(id)
                activity.notice("Renamed to \(name)")
            } catch {
                nameEdit.failed()
                activity.finish(id, error: error.localizedDescription)
            }
            didChange.send()
        }
    }
}

/// An iPod's name while it is changed: the new one shows as soon as it is submitted, and what was
/// typed comes back if it can't be saved.
public struct DeviceNameEdit: Equatable, Sendable {
    /// The name on the iPod.
    public var name: String
    public var draft = ""
    public var isEditing = false
    public private(set) var isSaving = false

    public init(name: String) { self.name = name }

    public var shown: String { isSaving ? draft : name }

    public mutating func begin() {
        draft = shown
        isEditing = true
    }
    public mutating func save(_ name: String) {
        draft = name
        isSaving = true
        isEditing = false
    }
    public mutating func saved() {
        name = draft
        isSaving = false
    }
    public mutating func failed() {
        isSaving = false
        isEditing = true
    }
}

extension DevicePage {
    public enum Tab: String, CaseIterable, Sendable {
        case summary = "Summary", music = "Music", podcasts = "Podcasts", audiobooks = "Audiobooks"
        case videos = "Videos", photos = "Photos"

        /// The tracks a list tab shows; nil for Summary and Photos.
        var kind: DeviceTrackRemoval.Kind? {
            switch self {
            case .music: .music
            case .podcasts: .podcasts
            case .audiobooks: .audiobooks
            case .videos: .videos
            case .summary, .photos: nil
            }
        }

        /// "3 songs on this iPod".
        public func count(_ n: Int) -> String {
            let noun = switch self {
            case .podcasts: "episode"
            case .audiobooks: "audiobook"
            case .videos: "video"
            case .photos: "photo"
            case .music, .summary: "song"
            }
            return "\(n) \(noun)\(n == 1 ? "" : "s") on this iPod"
        }
    }
}
