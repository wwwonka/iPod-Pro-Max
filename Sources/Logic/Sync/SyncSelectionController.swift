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
        catalog = nil
        preparation = nil
        guard let loaded else { didChange.send(); return }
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
        activeDevice = next
        // Keep edits ordered with disconnect/reconnect, even if a drop is still preparing.
        enqueue {
            for device in self.states.keys where !devices.contains(device) {
                self.states[device] = nil
                self.pending[device] = nil
            }
            if let next, self.states[next] == nil {
                _ = try await self.load(next)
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
        guard let active, let catalog, let id = UUID(uuidString: trackID) else { return !isManual }
        return catalog.isIncluded(id, in: active.index)
    }

    public func state(forTrackIDs ids: [String]) -> SyncSelectionState {
        guard let first = ids.first else { return isManual ? .none : .all }
        let included = isIncluded(trackID: first)
        if ids.dropFirst().contains(where: { isIncluded(trackID: $0) != included }) { return .partial }
        return included ? .all : .none
    }

    public func setIncluded(_ included: Bool, trackIDs: [String]) {
        guard let device = activeDevice else { return }
        edit(included, ids: trackIDs.compactMap(UUID.init(uuidString:)), device: device)
    }

    func toggle(trackIDs: [String]) {
        setIncluded(state(forTrackIDs: trackIDs) != .all, trackIDs: trackIDs)
    }

    func markIncludedFromDrop(trackIDs: [UUID], for device: IPodDevice) {
        edit(true, ids: trackIDs, device: device)
    }

    private func edit(_ included: Bool, ids: [UUID], device: IPodDevice) {
        guard let preparation, !ids.isEmpty else { return }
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
        }
    }

    public func resetToAutomatic(for device: IPodDevice) {
        enqueue {
            var options = try await self.load(device).options
            options.manualSyncSelection = false
            self.stage(State(SyncSelectionDocument(), options), for: device)
        }
    }

    /// Snapshot the same library revision that the caller captured with its track list.
    func selectionState(for device: IPodDevice, preparation: Task<SyncSelectionCatalog, Never>) async throws
        -> (SyncSelectionCatalog, SyncSelectionRules.Index) {
        await operations?.value
        let state = try await load(device)
        return (await preparation.value, state.index)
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
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            do { try await flush() }
            catch { log("[sync-selection] Couldn't save sync selection: \(error.localizedDescription)") }
        }
    }

    public func flush() async throws {
        await operations?.value
        saveTask?.cancel()
        saveTask = nil
        for (device, token) in pending {
            guard let state = states[device] else { continue }
            try await writer.write(state.document, to: device.mountPoint)
            if pending[device] == token { pending[device] = nil }
        }
    }

    private actor SelectionWriter {
        func write(_ document: SyncSelectionDocument, to mountPoint: URL) throws {
            try SyncSelectionStore.write(document, to: mountPoint)
        }
    }
}
