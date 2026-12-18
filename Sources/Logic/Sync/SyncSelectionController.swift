import Foundation
import iPodKit
import LibraryKit

/// The library revision and each iPod's selection change independently. Row queries join
/// their immutable indexes without touching the disk or walking the library.
@MainActor
public final class SyncSelectionController {
    public let didChange = ChangeSignal()
    public private(set) var activeDevice: IPodDevice?
    public var isConnected: Bool { activeDevice != nil }
    public var isManual: Bool { active?.index.manual ?? false }

    private struct State: Sendable {
        var document: SyncSelectionDocument
        var options: DeviceOptions
        var index: SyncSelectionRules.Index

        init(_ document: SyncSelectionDocument, _ options: DeviceOptions) {
            self.document = document
            self.options = options
            index = .init(document: document, manual: options.isManualSyncSelection)
        }
    }

    private let options: DevicePageCache
    private var states: [IPodDevice: State] = [:]
    private var active: State? { activeDevice.flatMap { states[$0] } }
    // Offline edits belong to this host library. Replay only explicit choices so
    // connecting a manually configured iPod never replaces its other selections.
    private var offline: [UUID: Bool] = [:]
    private var lastIndex: SyncSelectionRules.Index?
    private var store: PortableLibraryStore?
    private var libraryFolder: URL? { store?.hostFolder.url }
    private var catalog: SyncSelectionCatalog?
    private(set) var preparation: Task<SyncSelectionCatalog, Never>?
    private var revision = 0
    private var operations: Task<Void, Never>?
    private var pending: [IPodDevice: UUID] = [:]
    private var saveTask: Task<Void, Never>?
    private let writer = SelectionWriter()

    init(options: DevicePageCache) { self.options = options }

    public func updateLibrary(_ loaded: LoadedPortableLibrary?) {
        revision &+= 1
        // Keep the last published checks while reindexing this host's library only.
        let folder = loaded?.store.hostFolder.url
        if libraryFolder != folder {
            catalog = nil
            lastIndex = nil
            let nextStore = loaded?.store
            let device = activeDevice
            enqueue {
                self.offline = [:]
                guard let nextStore else { return }
                self.offline = try await self.writer.readOffline(nextStore)
                if let device, let preparation = self.preparation, self.libraryFolder == folder {
                    try await self.applyOffline(to: device, store: nextStore, preparation: preparation)
                }
                self.didChange.send()
            }
        }
        store = loaded?.store
        guard let loaded else {
            preparation = nil
            didChange.send()
            return
        }
        let token = revision
        preparation = Task { [weak self] in
            let result = await SyncSelectionCatalog.prepare(tracks: loaded.cache.tracks, store: loaded.store)
            if let self, self.revision == token {
                self.catalog = result
                self.didChange.send()
            }
            return result
        }
    }

    public func setConnectedDevices(_ devices: [IPodDevice], preferredDeviceID: String? = nil) {
        let next = devices.first { $0.id == preferredDeviceID }
            ?? devices.first { $0 == activeDevice } ?? devices.first
        let previous = activeDevice
        if next == nil, let previous { lastIndex = states[previous]?.index }
        activeDevice = next
        let store = store, preparation = preparation
        // Keep edits ordered with disconnect/reconnect, even if a drop is still preparing.
        enqueue {
            if next == nil, let previous, self.libraryFolder == store?.hostFolder.url {
                self.lastIndex = self.states[previous]?.index
                if self.activeDevice == nil { self.didChange.send() }
            }
            for device in self.states.keys where !devices.contains(device) {
                self.states[device] = nil
                self.pending[device] = nil
            }
            if let next, self.states[next] == nil || !self.offline.isEmpty {
                _ = try await self.load(next)
                if let store, let preparation {
                    try await self.applyOffline(to: next, store: store, preparation: preparation)
                }
                if self.activeDevice == next { self.didChange.send() }
            }
        }
        if previous != next { didChange.send() }
    }

    func optionsChanged(_ options: DeviceOptions, of device: IPodDevice) {
        guard states[device]?.options != options else { return }
        enqueue {
            guard var state = self.states[device] else { return }
            if state.index.manual == options.isManualSyncSelection {
                state.options = options
                self.states[device] = state
                return
            }
            let document = state.document
            let updated = await Task.detached { State(document, options) }.value
            self.states[device] = updated
            if self.activeDevice == device { self.didChange.send() }
        }
    }

    public func isIncluded(trackID: String) -> Bool {
        guard let id = UUID(uuidString: trackID) else { return !isManual }
        if activeDevice == nil, let choice = offline[id] { return choice }
        guard let index = activeDevice == nil ? lastIndex : active?.index, let catalog else { return !isManual }
        return catalog.isIncluded(id, in: index)
    }

    public func state(forTrackIDs ids: [String]) -> SyncSelectionState {
        guard let first = ids.first else { return isManual ? .none : .all }
        let included = isIncluded(trackID: first)
        if ids.dropFirst().contains(where: { isIncluded(trackID: $0) != included }) { return .partial }
        return included ? .all : .none
    }

    public func setIncluded(_ included: Bool, trackIDs: [String]) {
        let ids = trackIDs.compactMap(UUID.init(uuidString:))
        guard !ids.isEmpty else { return }
        if let device = activeDevice {
            edit(included, ids: ids, device: device)
        } else if let store {
            enqueue {
                for id in ids { self.offline[id] = included }
                self.didChange.send()
                await self.writer.stageOffline(self.offline, store)
                self.scheduleSave()
            }
        }
    }

    func toggle(trackIDs: [String]) {
        setIncluded(state(forTrackIDs: trackIDs) != .all, trackIDs: trackIDs)
    }

    func markIncludedFromDrop(trackIDs: [UUID], for device: IPodDevice) {
        edit(true, ids: trackIDs, device: device)
    }

    private func edit(_ included: Bool, ids: [UUID], device: IPodDevice) {
        guard let preparation, !ids.isEmpty else { return }
        let replayStore = device == activeDevice ? store : nil
        enqueue {
            let state = try await self.load(device)
            let catalog = await preparation.value
            let updated = await Task.detached(priority: .userInitiated) { () -> State? in
                var document = state.document, options = state.options
                var manual = state.index.manual
                catalog.setIncluded(included, ids: ids, document: &document, manual: &manual)
                guard document != state.document || manual != state.index.manual else { return nil }
                options.manualSyncSelection = manual
                return State(document, options)
            }.value
            if let updated { self.stage(updated, for: device) }
            // A failed replay may still be pending. A newer connected edit wins
            // even when it merely confirms the value already stored on the iPod.
            if let replayStore, ids.contains(where: { self.offline[$0] != nil }) {
                for id in ids { self.offline[id] = nil }
                await self.writer.stageOffline(self.offline, replayStore)
                self.scheduleSave()
                try await self.writer.flushOffline(for: replayStore.hostFolder.url)
            }
        }
    }

    private func applyOffline(to device: IPodDevice, store: PortableLibraryStore,
                              preparation: Task<SyncSelectionCatalog, Never>) async throws {
        guard !offline.isEmpty else { return }
        let choices = offline
        let state = try await load(device)
        let catalog = await preparation.value
        let updated = await Task.detached(priority: .userInitiated) {
            var document = state.document, options = state.options, manual = state.index.manual
            for included in [false, true] {
                let ids = choices.compactMap { $0.value == included ? $0.key : nil }
                catalog.setIncluded(included, ids: ids, document: &document, manual: &manual)
            }
            options.manualSyncSelection = manual
            return State(document, options)
        }.value
        // Consume the host's changes only after both device files are durable.
        stage(updated, for: device)
        let token = pending[device]
        try await writer.write(updated.document, to: device.mountPoint)
        try await options.flush(device)
        if pending[device] == token { pending[device] = nil }
        offline = [:]
        await writer.stageOffline([:], store)
        try await writer.flushOffline(for: store.hostFolder.url)
    }

    public func resetToAutomatic(for device: IPodDevice) {
        let replayStore = device == activeDevice ? store : nil
        enqueue {
            var options = try await self.load(device).options
            options.manualSyncSelection = false
            self.stage(State(SyncSelectionDocument(), options), for: device)
            // Choices still waiting to be replayed would turn the manual selection back on.
            if let replayStore, !self.offline.isEmpty {
                self.offline = [:]
                await self.writer.stageOffline([:], replayStore)
                self.scheduleSave()
                try await self.writer.flushOffline(for: replayStore.hostFolder.url)
            }
        }
    }

    /// Snapshot the same library revision that the caller captured with its track list.
    func selectionState(for device: IPodDevice, preparation: Task<SyncSelectionCatalog, Never>) async throws
        -> (SyncSelectionCatalog, SyncSelectionRules.Index) {
        let catalog = await preparation.value
        await drain()
        let state = try await load(device)
        return (catalog, state.index)
    }

    // MARK: Ordered edits and coalesced writes

    private func enqueue(_ action: @escaping @MainActor () async throws -> Void) {
        let previous = operations
        operations = Task {
            await previous?.value
            do { try await action() }
            catch { log("[sync-selection] \(error.localizedDescription)") }
        }
    }

    /// An edit may enqueue another edit through a change observer while we wait.
    private func drain() async {
        while let tail = operations {
            await tail.value
            if operations == tail { operations = nil }
        }
    }

    private func load(_ device: IPodDevice) async throws -> State {
        if let state = states[device] { return state }
        let cached = options.cached(for: device)?.options
        let state = try await Task.detached(priority: .userInitiated) {
            let document = try SyncSelectionStore.read(from: device.mountPoint)
            let options = cached ?? DeviceDataFolder(mountPoint: device.mountPoint)
                .read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions()
            return State(document, options)
        }.value
        if let newer = states[device] { return newer }
        states[device] = state
        return state
    }

    private func stage(_ state: State, for device: IPodDevice) {
        let changed = states[device]?.index.manual != state.index.manual
        states[device] = state
        pending[device] = UUID()
        if changed {
            var latest = options.cached(for: device)?.options ?? state.options
            latest.manualSyncSelection = state.index.manual
            options.stage(latest, for: device)
        }
        if activeDevice == device { didChange.send() }
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            // Each failure is logged by flush and stays pending for the next save.
            try? await flush()
        }
    }

    /// Transfers and ejection only depend on their destination. A global save attempts
    /// every pending write before reporting the first error to the caller.
    public func flush(for target: IPodDevice? = nil) async throws {
        await drain()
        if target == nil {
            saveTask?.cancel()
            saveTask = nil
        }
        var firstError: Error?
        if target == nil {
            do { try await writer.flushOffline() }
            catch {
                log("[sync-selection] Couldn't save offline selection: \(error.localizedDescription)")
                firstError = error
            }
        }
        for (device, token) in pending where target == nil || target == device {
            guard pending[device] == token, let state = states[device] else { continue }
            do {
                try await writer.write(state.document, to: device.mountPoint)
                if pending[device] == token { pending[device] = nil }
            } catch {
                log("[sync-selection] Couldn't save selection for \(device.id): \(error.localizedDescription)")
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    private actor SelectionWriter {
        private let offlineFile = "pending-sync-selection.json"

        private var pendingOffline: [URL: (PortableLibraryStore, [UUID: Bool])] = [:]

        func readOffline(_ store: PortableLibraryStore) throws -> [UUID: Bool] {
            if let pending = pendingOffline[store.hostFolder.url] { return pending.1 }
            return try store.hostFolder.readChecked([UUID: Bool].self, from: offlineFile) ?? [:]
        }

        func stageOffline(_ choices: [UUID: Bool], _ store: PortableLibraryStore) {
            pendingOffline[store.hostFolder.url] = (store, choices)
        }

        func flushOffline(for target: URL? = nil) throws {
            var firstError: Error?
            for (url, (store, choices)) in pendingOffline where target == nil || url == target {
                do {
                    try store.data.requireAvailableStorage()
                    try store.hostFolder.write(choices, to: offlineFile)
                    pendingOffline[url] = nil
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if let firstError { throw firstError }
        }

        func write(_ document: SyncSelectionDocument, to mountPoint: URL) throws {
            try SyncSelectionStore.write(document, to: mountPoint)
        }
    }
}
