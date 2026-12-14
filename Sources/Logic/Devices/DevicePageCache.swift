import Foundation
import iPodKit
import LibraryKit
import MediaKit
import DeviceKit

/// Connection-scoped page data and pending preferences survive navigation without disk work.
@MainActor
public final class DevicePageCache {
    static var deviceArtworkCacheRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ippm-device-artwork", isDirectory: true)
    }
    public struct Snapshot: Sendable {
        public var contents: DeviceContentsSummary
        public var options: DeviceOptions
        public var nameInputRules: DeviceNameInputRules = .general
    }
    /// An iPod left: drop what the OS side keeps about it.
    public var onForget: ((IPodDevice) -> Void)?
    /// What an iPod holds changed: its free space may have too.
    var onInvalidated: (IPodDevice) -> Void = { _ in }
    var onOptionsChanged: (DeviceOptions, IPodDevice) -> Void = { _, _ in }
    private var lastKnown: [IPodDevice: Snapshot] = [:]
    private let snapshots = DeviceSnapshotCache<Snapshot>()
    private let musicSnapshots = DeviceSnapshotCache<OnDeviceMusicService.Snapshot>()
    private var pending: [IPodDevice: DeviceOptions] = [:]
    private var writes: [IPodDevice: Task<Void, Never>] = [:]
    private let writer = OptionsWriter()

    public var readCount: Int { snapshots.readCount }

    public func cached(for device: IPodDevice) -> Snapshot? { snapshots.cached(for: device) ?? lastKnown[device] }
    public func load(_ device: IPodDevice) async -> Snapshot? {
        guard var value = await snapshots.load(for: device, using: { dev in
            var snapshot = Snapshot(contents: DeviceContentsSummary.read(from: dev), options:
                DeviceDataFolder(mountPoint: dev.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions())
            snapshot.nameInputRules = VolumeRenamer.inputRules(for: dev)
            return snapshot
        }) else { return nil }
        if let options = pending[device] {
            value.options = options
            snapshots.store(value, for: device)
        }
        lastKnown[device] = value
        return value
    }
    public func prefetch(_ devices: [IPodDevice]) async {
        let workers = max(1, ProcessInfo.processInfo.activeProcessorCount)
        await withTaskGroup(of: Void.self) { group in
            var iterator = devices.makeIterator()
            func next() {
                guard let device = iterator.next() else { return }
                group.addTask { _ = await self.load(device) }
            }
            for _ in 0..<min(workers, devices.count) { next() }
            for await _ in group { next() }
        }
    }
    func cachedMusic(for device: IPodDevice) -> OnDeviceMusicService.Snapshot? {
        musicSnapshots.cached(for: device)
    }

    public func loadMusic(for device: IPodDevice, libraryTracks: [LibraryTrack]) async -> OnDeviceMusicService.Snapshot? {
        if let existing = musicSnapshots.cached(for: device) {
            let refreshed = OnDeviceMusicService.Snapshot(
                tracks: OnDeviceMusicService.recomputingMembership(
                    existing.tracks,
                    device: device,
                    libraryTracks: libraryTracks
                ),
                artworkFolder: existing.artworkFolder
            )
            musicSnapshots.store(refreshed, for: device)
            return refreshed
        }
        let cacheRoot = Self.deviceArtworkCacheRoot
        return await musicSnapshots.load(for: device) { dev in
            (try? OnDeviceMusicService.loadSnapshot(
                device: dev,
                libraryTracks: libraryTracks,
                artworkCacheRoot: cacheRoot
            )) ?? OnDeviceMusicService.Snapshot(tracks: [], artworkFolder: nil)
        }
    }

    public func refreshMusicMembership(for device: IPodDevice, libraryTracks: [LibraryTrack]) -> OnDeviceMusicService.Snapshot? {
        guard let existing = musicSnapshots.cached(for: device) else { return nil }
        let refreshed = OnDeviceMusicService.Snapshot(
            tracks: OnDeviceMusicService.recomputingMembership(
                existing.tracks,
                device: device,
                libraryTracks: libraryTracks
            ),
            artworkFolder: existing.artworkFolder
        )
        musicSnapshots.store(refreshed, for: device)
        return refreshed
    }

    public func invalidate(_ device: IPodDevice) {
        snapshots.invalidate(device)
        musicSnapshots.invalidate(device)
        onInvalidated(device)
    }
    public func forget(_ device: IPodDevice) {
        invalidate(device)
        onForget?(device)
        lastKnown[device] = nil
        writes.removeValue(forKey: device)?.cancel()
        pending[device] = nil
    }
    func renamed(_ device: IPodDevice, to name: String) {
        guard var value = cached(for: device) else { return }
        value.contents.name = name
        lastKnown[device] = value
        if snapshots.cached(for: device) != nil { snapshots.store(value, for: device) }
    }
    public func stage(_ options: DeviceOptions, for device: IPodDevice) {
        onOptionsChanged(options, device)
        if var value = cached(for: device) {
            value.options = options
            lastKnown[device] = value
            if snapshots.cached(for: device) != nil { snapshots.store(value, for: device) }
        }
        pending[device] = options
        writes[device]?.cancel()
        writes[device] = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            do { try await flush(device) }
            catch { log("[app] Couldn't save iPod options: \(error.localizedDescription)") }
        }
    }
    func flush(_ device: IPodDevice) async throws {
        guard let value = pending[device] else { return }
        try await writer.write(value, to: DeviceDataFolder(mountPoint: device.mountPoint))
        if pending[device] == value { pending[device] = nil }
    }
    public func flushAll() async throws {
        for device in Array(pending.keys) { try await flush(device) }
    }
    private actor OptionsWriter {
        func write(_ value: DeviceOptions, to folder: DeviceDataFolder) throws {
            try folder.requireAvailableStorage()
            try folder.write(value, to: DeviceOptions.fileName)
        }
    }
}
