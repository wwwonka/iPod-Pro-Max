import Foundation
import iPodKit
import LibraryKit

/// Holds the active iPod's Sync selection (ADR 0010) in memory for O(1) UI queries and batches
/// disk writes to `Persistent Data/sync-selection.json` off the main actor.
///
/// Checkboxes are shown in Music views only when `isConnected` is true (an iPod is connected).
@MainActor
public final class SyncSelectionController {
    public static let shared = SyncSelectionController()

    public private(set) var activeDevice: IPodDevice?
    private(set) var document = SyncSelectionDocument()
    public private(set) var isManual = false
    private(set) var revision = 0

    public var isConnected: Bool { activeDevice != nil }

    private var store: PortableLibraryStore?
    private var allTargets: [SyncSelectionTarget] = []
    private var targetByID: [String: SyncSelectionTarget] = [:]
    private var includedByID: [String: Bool] = [:]

    private var observers: [(owner: () -> AnyObject?, action: @MainActor () -> Void)] = []
    private var pendingWrite: (device: IPodDevice, document: SyncSelectionDocument)?
    private var saveTask: Task<Void, Never>?
    private var loadToken = 0
    private let writer = SelectionWriter()

    private init() {}

    public func observe(_ owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
        observers.removeAll { $0.owner() == nil }
        observers.append(({ [weak owner] in owner }, action))
    }

    private func notify() {
        revision &+= 1
        observers.removeAll { $0.owner() == nil }
        for observer in observers { observer.action() }
    }

    // MARK: - Library & Device lifecycle

    public func updateLibrary(_ loaded: LoadedPortableLibrary?) {
        self.store = loaded?.store
        guard let loaded else {
            allTargets = []
            targetByID = [:]
            includedByID = [:]
            notify()
            return
        }
        let tracks = loaded.cache.tracks.filter { $0.mediaKind == .song }
        let sources = loaded.store.data.read(KnownHosts.self, from: "known_hosts.json")?
            .hosts.first(where: { $0.id == loaded.store.hostID })?.sources
            .filter { $0.kind == .music }
            .sorted { $0.path.count > $1.path.count } ?? []

        var targets: [SyncSelectionTarget] = []
        targets.reserveCapacity(tracks.count)
        var map: [String: SyncSelectionTarget] = [:]
        map.reserveCapacity(tracks.count)

        for t in tracks {
            let rel = sources.first { t.path.hasPrefix($0.path + "/") }.map { String(t.path.dropFirst($0.path.count + 1)) }
            let target = SyncSelectionTarget(
                trackID: t.id,
                audioFingerprint: t.audioFingerprint,
                fileFingerprint: t.fileFingerprint,
                title: t.title,
                artist: t.artist,
                relativePath: rel
            )
            targets.append(target)
            map[t.id.uuidString] = target
        }
        allTargets = targets
        targetByID = map
        rebuildLookup()
        notify()
    }

    public func setConnectedDevices(_ devices: [IPodDevice], preferredDeviceID: String? = nil) {
        let next: IPodDevice?
        if let preferredDeviceID, let match = devices.first(where: { $0.id == preferredDeviceID }) {
            next = match
        } else if let current = activeDevice, let same = devices.first(where: { $0.id == current.id && $0.mountPoint == current.mountPoint }) {
            next = same
        } else {
            next = devices.first
        }

        if let current = activeDevice, current == next { return }
        if let current = activeDevice, !devices.contains(where: { $0 == current }) {
            // Disconnected device: drop pending write without blocking.
            if pendingWrite?.device == current {
                saveTask?.cancel()
                pendingWrite = nil
            }
        }

        activeDevice = next
        guard let next else {
            document = SyncSelectionDocument()
            isManual = false
            includedByID = [:]
            notify()
            return
        }

        loadToken &+= 1
        let token = loadToken
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> (SyncSelectionDocument, Bool) in
                let doc = (try? SyncSelectionStore.read(from: next.mountPoint)) ?? SyncSelectionDocument()
                let opts = DeviceDataFolder(mountPoint: next.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)
                return (doc, opts?.isManualSyncSelection ?? false)
            }.value
            guard self.loadToken == token, self.activeDevice == next else { return }
            self.document = loaded.0
            self.isManual = loaded.1
            self.rebuildLookup()
            self.notify()
        }
    }

    func reloadOptionsFromCache(for device: IPodDevice, options: DeviceOptions) {
        guard activeDevice == device else { return }
        let nextManual = options.isManualSyncSelection
        if isManual != nextManual {
            isManual = nextManual
            rebuildLookup()
            notify()
        }
    }

    // MARK: - Queries (O(1) per row)

    public func isIncluded(trackID: String) -> Bool {
        guard activeDevice != nil else { return true }
        return includedByID[trackID] ?? !isManual
    }

    public func state(forTrackIDs ids: [String]) -> SyncSelectionState {
        guard activeDevice != nil else { return .all }
        guard !ids.isEmpty else { return isManual ? .none : .all }
        var anyOn = false
        var anyOff = false
        for id in ids {
            if isIncluded(trackID: id) { anyOn = true } else { anyOff = true }
            if anyOn && anyOff { return .partial }
        }
        return anyOn ? .all : .none
    }

    // MARK: - Mutations

    public func setIncluded(_ included: Bool, trackIDs: [String]) {
        guard let device = activeDevice, !trackIDs.isEmpty else { return }
        let targets = trackIDs.compactMap { targetByID[$0] }
        guard !targets.isEmpty else { return }

        let wasManual = isManual
        SyncSelectionRules.setIncluded(
            included,
            for: targets,
            allLibraryTracks: allTargets,
            document: &document,
            manual: &isManual
        )
        if isManual != wasManual {
            var opts = DevicePageCache.shared.cached(for: device)?.options
                ?? DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)
                ?? DeviceOptions()
            opts.manualSyncSelection = isManual
            DevicePageCache.shared.stage(opts, for: device)
        }
        rebuildLookup()
        stageSave(for: device)
        notify()
    }

    func toggle(trackIDs: [String]) {
        let current = state(forTrackIDs: trackIDs)
        setIncluded(current != .all, trackIDs: trackIDs)
    }

    /// Drag-and-drop stays additive and checks what was dropped in Sync selection.
    func markIncludedFromDrop(trackIDs: [UUID], for device: IPodDevice, loaded: LoadedPortableLibrary) {
        let ids = Set(trackIDs)
        let songTracks = loaded.cache.tracks.filter { ids.contains($0.id) && $0.mediaKind == .song }
        guard !songTracks.isEmpty else { return }

        if activeDevice == device {
            setIncluded(true, trackIDs: songTracks.map { $0.id.uuidString })
            return
        }

        // Another connected iPod: update its selection on disk cleanly off the main actor.
        Task.detached(priority: .utility) {
            var doc = (try? SyncSelectionStore.read(from: device.mountPoint)) ?? SyncSelectionDocument()
            let opts = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions()
            var manual = opts.isManualSyncSelection
            guard manual else { return }
            let targets = songTracks.map {
                SyncSelectionTarget(trackID: $0.id, audioFingerprint: $0.audioFingerprint, fileFingerprint: $0.fileFingerprint, title: $0.title, artist: $0.artist)
            }
            SyncSelectionRules.setIncluded(true, for: targets, allLibraryTracks: [], document: &doc, manual: &manual)
            try? SyncSelectionStore.write(doc, to: device.mountPoint)
        }
    }

    public func resetToAutomatic(for device: IPodDevice) {
        if activeDevice == device {
            SyncSelectionRules.resetToAutomatic(document: &document, manual: &isManual)
            var opts = DevicePageCache.shared.cached(for: device)?.options
                ?? DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)
                ?? DeviceOptions()
            opts.manualSyncSelection = false
            DevicePageCache.shared.stage(opts, for: device)
            rebuildLookup()
            stageSave(for: device)
            notify()
        } else {
            var opts = DevicePageCache.shared.cached(for: device)?.options
                ?? DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)
                ?? DeviceOptions()
            opts.manualSyncSelection = false
            DevicePageCache.shared.stage(opts, for: device)
            Task.detached(priority: .utility) {
                try? SyncSelectionStore.write(SyncSelectionDocument(), to: device.mountPoint)
            }
        }
    }

    /// Reads the latest selection for `device` (including any unstaged in-memory edits).
    public func selectionState(for device: IPodDevice) async throws -> (document: SyncSelectionDocument, manual: Bool) {
        if activeDevice == device {
            return (document, isManual)
        }
        if let pending = pendingWrite, pending.device == device {
            let opts = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions()
            return (pending.document, opts.isManualSyncSelection)
        }
        return await Task.detached(priority: .userInitiated) {
            let doc = (try? SyncSelectionStore.read(from: device.mountPoint)) ?? SyncSelectionDocument()
            let opts = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions()
            return (doc, opts.isManualSyncSelection)
        }.value
    }

    public func flush() async throws {
        saveTask?.cancel()
        saveTask = nil
        guard let pending = pendingWrite else { return }
        try await writer.write(pending.document, to: pending.device.mountPoint)
        if pendingWrite?.device == pending.device && pendingWrite?.document == pending.document {
            pendingWrite = nil
        }
    }

    // MARK: - Helpers

    private func rebuildLookup() {
        let index = SyncSelectionRules.makeIndex(document: document, manual: isManual)
        var next: [String: Bool] = [:]
        next.reserveCapacity(allTargets.count)
        for target in allTargets {
            next[target.trackID.uuidString] = index.isIncluded(target)
        }
        includedByID = next
    }

    private func stageSave(for device: IPodDevice) {
        let doc = document
        pendingWrite = (device, doc)
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            do { try await flush() }
            catch { log("[sync-selection] Couldn't save sync selection: \(error.localizedDescription)") }
        }
    }

    private actor SelectionWriter {
        func write(_ document: SyncSelectionDocument, to mountPoint: URL) throws {
            try SyncSelectionStore.write(document, to: mountPoint)
        }
    }
}
