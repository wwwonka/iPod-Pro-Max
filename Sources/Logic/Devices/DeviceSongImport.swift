import Foundation
import iPodKit
import LibraryKit
import MediaKit

/// Copies songs from an iPod into the Music folder and the library. The iPod is only read. One
/// import at a time per iPod; progress and result show on the player.
@MainActor
public final class DeviceSongImport {
    public typealias Song = OnDeviceMusicService.OnDeviceTrack

    /// The iPods being read.
    public private(set) var running: Set<String> = [] { didSet { didChange.send() } }
    public let didChange = ChangeSignal()
    /// The library now holds the songs that could be imported from this iPod.
    public var onImported: (IPodDevice, [LibraryTrack]) -> Void = { _, _ in }

    private let session: LibrarySession
    private let settings: SettingsController
    private let activity: PlayerActivityController

    public init(session: LibrarySession, settings: SettingsController, activity: PlayerActivityController) {
        self.session = session
        self.settings = settings
        self.activity = activity
    }

    /// Why the import can't start, in the user's words; nil when it can.
    private func refusal(_ songs: [Song], _ device: IPodDevice) -> String? {
        if songs.isEmpty { return "Select songs on this iPod to import." }
        if running.contains(device.id) { return "An import from \(device.displayName) is already in progress." }
        if session.loaded == nil { return "Open a music library before importing songs." }
        if musicRoot == nil { return "Add a Music folder in Settings before importing songs from an iPod." }
        return nil
    }

    private var musicRoot: URL? {
        settings.sources.first { $0.kind == SourceKind.music.rawValue }.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    public func start(_ songs: [Song], from device: IPodDevice) {
        if let refusal = refusal(songs, device) { return activity.notice(refusal) }
        guard let loaded = session.loaded, let musicRoot else { return }
        let id = "ipod-import-" + device.id
        running.insert(device.id)
        activity.begin(id, kind: .importing, title: "Importing from \(device.displayName)")
        let keepOrganized = settings.keepMusicFoldersOrganized
        let report = progressReport(on: id)
        Task {
            let result = await OnDeviceMusicService.importTracks(
                songs, musicRoot: musicRoot, keepOrganized: keepOrganized,
                existingTracks: loaded.cache.tracks, artworkDir: loaded.store.artwork, progress: report)
            await add(result.imported, from: device)
            running.remove(device.id)
            onImported(device, session.loaded?.cache.tracks ?? loaded.cache.tracks)
            finish(id, result, device)
        }
    }

    private func add(_ imported: [LibraryTrack], from device: IPodDevice) async {
        guard !imported.isEmpty else { return }
        await withCheckedContinuation { continuation in
            session.write("Import songs from \(device.displayName)", completion: { _ in continuation.resume() }) { cache, _ in
                func standard(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }
                let known = Set(cache.tracks.map { standard($0.path) })
                cache.tracks += imported.filter { !known.contains(standard($0.path)) }
            }
        }
    }

    private func finish(_ id: String, _ result: OnDeviceMusicService.ImportResult, _ device: IPodDevice) {
        let count = result.imported.count
        guard count > 0 || (result.skippedExisting > 0 && result.failedCount == 0) else {
            return activity.finish(id, error: "Couldn't import songs from \(device.displayName).")
        }
        activity.finish(id)
        guard count > 0 else { return activity.notice("All selected songs are already in this library.") }
        var text = "Imported \(count) song\(count == 1 ? "" : "s") from \(device.displayName)"
        if result.skippedExisting > 0 { text += " (\(result.skippedExisting) already in library)" }
        if result.failedCount > 0 { text += " (\(result.failedCount) failed)" }
        activity.notice(text)
    }

    /// At most twice a second: the copies report from every core.
    private func progressReport(on id: String) -> @Sendable (OnDeviceMusicService.ImportProgress) -> Void {
        let lock = NSLock()
        nonisolated(unsafe) var last = ProcessInfo.processInfo.systemUptime
        return { [activity] progress in
            let now = ProcessInfo.processInfo.systemUptime
            lock.lock()
            let due = progress.completed >= progress.total || now - last >= 0.5
            if due { last = now }
            lock.unlock()
            guard due else { return }
            Task { @MainActor in
                activity.progress(id, detail: "Importing \(progress.completed)/\(progress.total): \(progress.currentTitle)",
                                  fraction: Double(progress.completed) / Double(max(1, progress.total)))
            }
        }
    }
}
