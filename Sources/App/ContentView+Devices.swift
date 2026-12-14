import AppLogic
import DeviceKit
import Foundation
import iPodKit
import LibraryKit
import MediaKit
import SwiftCrossUI

extension ContentView {
    func ipod(named name: String) -> IPodDevice? {
        ipods.first { $0.id == name }
    }

    func syncDevice(_ device: IPodDevice) {
        guard let loaded = portableLibrary else {
            PlayerActivityController.shared.notice("Open a music library before syncing.")
            return
        }
        guard device.supportLevel != .unsupported else {
            PlayerActivityController.shared.notice("This iPod's database signature is not supported yet.")
            return
        }
        Task {
            try? await SyncSelectionController.shared.flush()
            let options = DeviceDataFolder(mountPoint: device.mountPoint).read(DeviceOptions.self, from: DeviceOptions.fileName) ?? DeviceOptions()
            let (doc, manual) = (try? await SyncSelectionController.shared.selectionState(for: device)) ?? (SyncSelectionDocument(), options.isManualSyncSelection)
            let photoSelection = loaded.store.loadPhotoSelection()
            MusicTransfer.shared.enqueueFullSync(
                device: device,
                loaded: loaded,
                options: options,
                shows: PodcastController.shared.shows,
                syncSelection: doc,
                manualSyncSelection: manual,
                photoSelection: photoSelection
            )
        }
    }

    func playDeviceTrack(_ row: TrackRow, displayed: [TrackRow], artworkFolder: URL?, deviceID: String) {
        PlaybackController.shared.artworkFolder = artworkFolder
        PlaybackController.shared.start(row, in: displayed)
        PlayerDisplayController.shared.registerSource(displayed.map(\.id)) { _ in
            selection = .device(deviceID)
        }
    }

    func importSongsFromDevice(_ tracks: [OnDeviceMusicService.OnDeviceTrack], device: IPodDevice) {
        guard !tracks.isEmpty else {
            PlayerActivityController.shared.notice("Select songs on this iPod to import.")
            return
        }
        guard !importingFromDeviceIDs.contains(device.id) else {
            PlayerActivityController.shared.notice("An import from \(device.displayName) is already in progress.")
            return
        }
        guard let loaded = portableLibrary else {
            PlayerActivityController.shared.notice("Open a music library before importing songs.")
            return
        }
        guard let primaryMusicSource = SettingsController.shared.sources.first(where: { $0.kind == "music" }) else {
            PlayerActivityController.shared.notice("Add a Music folder in Settings before importing songs from an iPod.")
            return
        }

        let musicRoot = URL(fileURLWithPath: primaryMusicSource.path, isDirectory: true)
        let keepOrganized = SettingsController.shared.keepMusicFoldersOrganized
        let existingTracks = loaded.cache.tracks
        let artworkDir = loaded.store.artwork
        let activityID = "ipod-import-" + device.id
        let deviceName = device.displayName

        importingFromDeviceIDs.insert(device.id)
        PlayerActivityController.shared.begin(activityID, kind: .importing, title: "Importing from \(deviceName)")

        let reportLock = NSLock()
        nonisolated(unsafe) var lastReportAt = ProcessInfo.processInfo.systemUptime

        Task {
            let result = await OnDeviceMusicService.importTracks(
                tracks,
                musicRoot: musicRoot,
                keepOrganized: keepOrganized,
                existingTracks: existingTracks,
                artworkDir: artworkDir
            ) { progress in
                let now = ProcessInfo.processInfo.systemUptime
                reportLock.lock()
                let shouldEmit = progress.completed >= progress.total || (now - lastReportAt) >= 0.5
                if shouldEmit { lastReportAt = now }
                reportLock.unlock()
                guard shouldEmit else { return }
                let fraction = Double(progress.completed) / Double(max(1, progress.total))
                let detail = "Importing \(progress.completed)/\(progress.total): \(progress.currentTitle)"
                Task { @MainActor in
                    PlayerActivityController.shared.progress(activityID, detail: detail, fraction: fraction)
                }
            }

            if !result.imported.isEmpty {
                await withCheckedContinuation { continuation in
                    session.write("Import songs from \(deviceName)", scope: .full, completion: { _ in
                        continuation.resume()
                    }) { cache, _ in
                        let existingPaths = Set(cache.tracks.map {
                            URL(fileURLWithPath: $0.path).standardizedFileURL.path
                        })
                        for track in result.imported {
                            let stdPath = URL(fileURLWithPath: track.path).standardizedFileURL.path
                            if !existingPaths.contains(stdPath) {
                                cache.tracks.append(track)
                            }
                        }
                    }
                }
            }

            importingFromDeviceIDs.remove(device.id)
            _ = DevicePageCache.shared.refreshMusicMembership(
                for: device,
                libraryTracks: session.loaded?.cache.tracks ?? existingTracks
            )
            contentRevision += 1

            let count = result.imported.count
            if count > 0 {
                PlayerActivityController.shared.finish(activityID)
                var suffix = "Imported \(count) song\(count == 1 ? "" : "s") from \(deviceName)"
                if result.skippedExisting > 0 {
                    suffix += " (\(result.skippedExisting) already in library)"
                }
                if result.failedCount > 0 {
                    suffix += " (\(result.failedCount) failed)"
                }
                PlayerActivityController.shared.notice(suffix)
            } else if result.skippedExisting > 0 && result.failedCount == 0 {
                PlayerActivityController.shared.finish(activityID)
                PlayerActivityController.shared.notice("All selected songs are already in this library.")
            } else {
                PlayerActivityController.shared.finish(
                    activityID,
                    error: "Couldn't import songs from \(deviceName)."
                )
            }
        }
    }

    /// The sidebar's eject buttons and the iPod page's Eject. The volume watcher then removes the
    /// iPod from the sidebar.
    func eject(_ item: SidebarItem) {
        guard case .device(let name) = item, let device = ipod(named: name) else { return }
        guard MusicTransfer.shared.beginEject(device) else {
            transferStatus = "Cancel or finish the transfer before ejecting."
            return
        }
        log("[app] ejecting \(name)")
        Task {
            defer { MusicTransfer.shared.endEject(device) }
            do {
                try await flushPreferences()
                try await Ejector.eject(device)
            } catch {
                ejectError = "Couldn't eject \(name): \(error.localizedDescription)"
            }
        }
    }
}
