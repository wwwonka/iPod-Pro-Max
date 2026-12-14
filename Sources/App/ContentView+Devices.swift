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
            navigation.show(.device(deviceID))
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
