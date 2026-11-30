import Foundation
import iPodKit
import MediaKit

/// One event-driven queue per connected device. No timer or idle work.
@MainActor
final class MusicTransfer {
    static let shared = MusicTransfer()
    var beforeTransfer: (IPodDevice) async throws -> Void = { _ in }
    var acceptingDrops = true
    var onActivityChanged: (Set<String>) -> Void = { _ in }
    var runningDeviceIDs: Set<String> { Set(tasks.keys).union(editing) }
    var onStatus: (String) -> Void = { _ in }
    var onFinished: () -> Void = {}
    var onDeviceFinished: (IPodDevice) -> Void = { _ in }
    var onDrop: ([String], String) -> Bool = { _, _ in false }
    private var ejecting: Set<String> = []
    func beginEject(_ device: IPodDevice) -> Bool {
        guard !isRunning(device), !ejecting.contains(device.id) else { return false }
        ejecting.insert(device.id); return true
    }
    func endEject(_ device: IPodDevice) { ejecting.remove(device.id) }
    /// A direct edit of the iPod (deleting songs from its Music tab) holds the device: no transfer
    /// starts while it runs, and drops made meanwhile wait and start once it ends.
    private var editing: Set<String> = []
    func beginEdit(_ device: IPodDevice) -> Bool {
        guard !isRunning(device), !ejecting.contains(device.id), !editing.contains(device.id) else { return false }
        editing.insert(device.id); onActivityChanged(runningDeviceIDs); return true
    }
    func endEdit(_ device: IPodDevice) {
        editing.remove(device.id); onActivityChanged(runningDeviceIDs)
        if queues[device.id]?.isEmpty == false || podcastJobs[device.id] != nil || photoJobs[device.id] != nil { start(device) }
    }
    private var queues: [String: [UUID: LibraryTrack]] = [:]
    private var loadedByDevice: [String: LoadedPortableLibrary] = [:]
    private var photoJobs: [String: (PhotoSelection, LoadedPortableLibrary)] = [:]
    private var podcastJobs: [String: ([PodcastShow], LoadedPortableLibrary)] = [:]
    var onPodcastResult: (SyncResult) -> Void = { _ in }
    private var tasks: [String: Task<Void, Never>] = [:]
    private var engines: [String: Task<SyncResult, Error>] = [:]
    private var cancelled = Set<String>()
    /// Per device, for the LCD count: songs copied by earlier runs of the current transfer, the
    /// songs of the run in progress, and its latest progress.
    private var copiedBefore: [String: Int] = [:]
    private var runningBatch: [String: Set<UUID>] = [:]
    private var lastProgress: [String: SyncProgress] = [:]
    /// The engine run whose progress the LCD shows; hops from an earlier run are dropped.
    private var progressRun: [String: UUID] = [:]
    func finishActiveTransfers() async {
        for task in Array(tasks.values) { await task.value }
    }
    func isRunning(_ device: IPodDevice) -> Bool { tasks[device.id] != nil }
    func cancel(_ device: IPodDevice) {
        cancelled.insert(device.id); queues[device.id] = nil
        tasks[device.id]?.cancel(); engines[device.id]?.cancel()
    }
    func enqueue(ids: [UUID], device: IPodDevice, loaded: LoadedPortableLibrary) {
        guard acceptingDrops else { onStatus("Finishing current operations before closing…"); return }
        guard device.supportLevel != .unsupported else {
            onStatus("This iPod's database signature is not supported yet.")
            return
        }
        guard !ejecting.contains(device.id) else { onStatus("This iPod is being ejected."); return }
        let selected = Set(ids)
        loadedByDevice[device.id] = loaded
        // A chapter stands for its whole book: the iPod gets one merged file, so a partial selection
        // would be a partial book.
        let books = Set(loaded.cache.tracks.filter { selected.contains($0.id) && $0.isAudiobook }.map { "\($0.album ?? "")\u{1}\($0.artist ?? "")" })
        for track in loaded.cache.tracks where track.kind != .video
            && (selected.contains(track.id) || (track.isAudiobook && books.contains("\(track.album ?? "")\u{1}\(track.artist ?? "")"))) {
            guard runningBatch[device.id]?.contains(track.id) != true else { continue }
            queues[device.id, default: [:]][track.id] = track
        }
        start(device)
        publishProgress(device) // A drop during a transfer grows the total at once.
    }

    /// Downloaded podcast episodes, chosen by each show's "keep the latest" rule, copied once.
    func enqueuePodcasts(shows: [PodcastShow], device: IPodDevice, loaded: LoadedPortableLibrary) {
        guard acceptingDrops else { onStatus("Finishing current operations before closing…"); return }
        guard device.supportLevel != .unsupported else {
            onStatus("This iPod's database signature is not supported yet.")
            return
        }
        guard device.supportsPodcasts else { onStatus("This iPod's firmware has no Podcasts menu."); return }
        guard !ejecting.contains(device.id) else { onStatus("This iPod is being ejected."); return }
        // Several drops while one is running add up.
        podcastJobs[device.id] = ((podcastJobs[device.id]?.0 ?? []) + shows, loaded)
        start(device)
    }

    /// This computer's chosen photos (folders, and the Photos app on a Mac) become the iPod's Photos menu.
    func enqueuePhotos(device: IPodDevice, loaded: LoadedPortableLibrary, selection: PhotoSelection) {
        guard acceptingDrops else { onStatus("Finishing current operations before closing…"); return }
        guard device.supportLevel != .unsupported else {
            onStatus("This iPod's database signature is not supported yet.")
            return
        }
        guard device.generation.supportsPhotos else { onStatus("This iPod has no color screen for photos."); return }
        guard !ejecting.contains(device.id) else { onStatus("This iPod is being ejected."); return }
        if DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)?.syncPhotos == false {
            onStatus("Photos are turned off for this iPod (iPod page › Sync photos).")
            return
        }
        photoJobs[device.id] = (selection, loaded)
        start(device)
    }

    private func publishProgress(_ device: IPodDevice) {
        guard let p = lastProgress[device.id] else { return }
        let text = TransferProgressText.detail(p, done: copiedBefore[device.id] ?? 0, queued: queues[device.id]?.count ?? 0)
        onStatus(text)
        PlayerActivityController.shared.progress("sync-" + device.id, detail: text, fraction: p.fraction)
    }

    private func start(_ device: IPodDevice) {
        guard tasks[device.id] == nil, !editing.contains(device.id) else { return }
        copiedBefore[device.id] = 0; lastProgress[device.id] = nil; runningBatch[device.id] = nil
        cancelled.remove(device.id)
        let activityID = "sync-" + device.id
        PlayerActivityController.shared.begin(activityID, kind: .sync, title: "Synchronizing \(device.displayName)", cancel: { [weak self] in self?.cancel(device) })
        tasks[device.id] = Task {
            var changed = false
            var failures: [String] = []
            defer { copiedBefore[device.id] = nil; runningBatch[device.id] = nil; lastProgress[device.id] = nil; tasks[device.id] = nil; engines[device.id] = nil; queues[device.id] = nil; podcastJobs[device.id] = nil; photoJobs[device.id] = nil; onActivityChanged(runningDeviceIDs); if changed { onDeviceFinished(device) }; onFinished() }
            while !Task.isCancelled {
                var job = "Songs"
                do {
                    if let pending = queues.removeValue(forKey: device.id), !pending.isEmpty {
                        let loaded = loadedByDevice[device.id]
                        guard let loaded else { break }
                        let tracks = Array(pending.values).sorted { $0.id.uuidString < $1.id.uuidString }
                        runningBatch[device.id] = Set(pending.keys)
                        defer { runningBatch[device.id] = nil }
                        onStatus("Preparing \(tracks.count) songs…")
                        let grouping = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName)?.useAlbumArtistForGrouping ?? true
                        if let result = try await transfer(device, prepare: {
                            try await PortableMusicTransfer.prepare(tracks: tracks, device: device, store: loaded.store, albumArtistGrouping: grouping)
                        }) {
                            changed = changed || result.added > 0; failures.append(contentsOf: result.failed)
                            // What this run handled, so the next run keeps counting from there.
                            copiedBefore[device.id, default: 0] += result.added + result.failed.count
                        }
                    } else if let (shows, loaded) = podcastJobs.removeValue(forKey: device.id) {
                        job = "Podcasts"
                        onStatus("Preparing podcast episodes…")
                        if let result = try await transfer(device, prepare: {
                            try PortablePodcastTransfer.prepare(shows: shows, device: device, store: loaded.store)
                        }) {
                            changed = changed || result.added > 0
                            failures.append(contentsOf: result.failed)
                            onPodcastResult(result)
                        }
                    } else if let (selection, loaded) = photoJobs.removeValue(forKey: device.id) {
                        job = "Photos"
                        onStatus("Preparing photos…")
                        if let result = try await transfer(device, prepare: {
                            try PortablePhotoTransfer.prepare(device: device, store: loaded.store,
                                library: PortablePhotoTransfer.library(store: loaded.store), selection: selection)
                        }) { changed = changed || result.photosWritten > 0; failures.append(contentsOf: result.failed) }
                    } else { break }
                } catch {
                    if Task.isCancelled || cancelled.contains(device.id) {
                        onStatus("Transfer cancelled")
                        queues[device.id] = nil; podcastJobs[device.id] = nil; photoJobs[device.id] = nil
                        break
                    }
                    // The failed job is already off its queue: the others still run.
                    failures.append("\(job): \(error.localizedDescription)")
                }
            }
            PlayerActivityController.shared.finish(activityID, error: failures.isEmpty || cancelled.contains(device.id) ? nil : failures.joined(separator: " · "), cancelled: cancelled.contains(device.id))
            if !failures.isEmpty, !cancelled.contains(device.id) { onStatus("Transfer failed: " + failures.joined(separator: " · ")) }
        }
        onActivityChanged(runningDeviceIDs)
    }

    /// One engine run, shared by music and podcasts: nil when everything was already on the iPod.
    private func transfer(_ device: IPodDevice, prepare: @escaping @Sendable () async throws -> PortableMusicTransfer.Prepared) async throws -> SyncResult? {
        try await beforeTransfer(device)
        let preparation = Task.detached(priority: .userInitiated) { try await prepare() }
        let prepared = try await withTaskCancellationHandler(operation: { try await preparation.value }, onCancel: { preparation.cancel() })
        guard !Task.isCancelled else { throw CancellationError() }
        if !prepared.alwaysRuns && prepared.request.tracks.isEmpty && prepared.request.shows.allSatisfy({ $0.episodes.isEmpty }) {
            onStatus("\(prepared.reused) already on iPod")
            return nil
        }
        let handler = onStatus
        let run = UUID()
        progressRun[device.id] = run
        defer { progressRun[device.id] = nil; lastProgress[device.id] = nil }
        let gate = TransferProgressGate()
        let engine = SyncEngine(request: prepared.request) { progress in
            guard gate.shouldPublish() else { return }
            Task { @MainActor [weak self] in
                guard let self else { handler("\(progress.phase): \(progress.detail)"); return }
                guard self.progressRun[device.id] == run else { return }
                self.lastProgress[device.id] = progress
                self.publishProgress(device)
            }
        }
        let task = Task.detached(priority: .userInitiated) { try await engine.run() }
        engines[device.id] = task
        let result = try await task.value
        engines[device.id] = nil
        try await Task.detached(priority: .utility) {
            // Pending entries are written before copy; only confirmed files are committed.
            let db = try device.readDatabase()
            let valid = Set(db.tracks.filter { $0.fileURL(mountPoint: device.mountPoint).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }.map(\.dbid))
            var manifest = prepared.manifest
            manifest.tracks.removeAll { !valid.contains($0.dbid) }
            try DeviceDataFolder(mountPoint: device.mountPoint).write(manifest, to: "manifest.json")
        }.value
        if prepared.alwaysRuns {
            onStatus("\(result.photosWritten) photos on the iPod\(result.failed.isEmpty ? "" : " · " + result.failed.joined(separator: "; "))")
            return result
        }
        onStatus("\(result.added) added · \(prepared.reused) already on iPod\(result.failed.isEmpty ? "" : " · \(result.failed.count) failed: \(result.failed.joined(separator: "; "))")")
        return result
    }
}

private final class TransferProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func shouldPublish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard now.timeIntervalSince(last) >= 0.5 else { return false }
        last = now; return true
    }
}
