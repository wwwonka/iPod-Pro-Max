import Foundation
import iPodKit
import LibraryKit
import MediaKit
import PluginKit
import SubscriptionKit

/// Tells the plug-ins that share music, such as Soulseek, which songs the user offers: those of the
/// library and of the connected iPod (`SUB-17`). Edits are grouped, at most one list every 30 seconds.
@MainActor
public final class LibrarySharing {
    /// What is shared now, in words.
    public private(set) var summary = "Not sharing" {
        didSet { if summary != oldValue { didChange.send() } }
    }
    public let didChange = ChangeSignal()

    private let plugins: PluginController
    private var store: PortableLibraryStore?
    private var tracks: [LibraryTrack] = []
    private var device: IPodDevice?
    private var lastSent = Date.distantPast
    private var waiting: Task<Void, Never>?
    private var isSending = false

    init(plugins: PluginController) { self.plugins = plugins }

    func open(_ store: PortableLibraryStore, tracks: [LibraryTrack], device: IPodDevice?) {
        self.store = store
        (self.tracks, self.device) = (tracks, device)
        send(now: lastSent == .distantPast)
    }

    func update(tracks: [LibraryTrack], device: IPodDevice?) {
        (self.tracks, self.device) = (tracks, device)
        send(now: false)
    }

    /// A plug-in started or stopped sharing.
    func sharingChanged() { send(now: true) }

    func stop() async {
        waiting?.cancel()
        waiting = nil
        for plugin in plugins.sharers { try? await plugin.stop() }
        summary = "Not sharing"
    }

    private func send(now: Bool) {
        waiting?.cancel()
        let receivers = plugins.sharing
        guard let store, !receivers.isEmpty else {
            summary = "Not sharing"
            return
        }
        let delay = now ? 0 : max(0, 30 - Date().timeIntervalSince(lastSent))
        waiting = Task { [tracks, device] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, !isSending else { return }
            isSending = true
            defer { isSending = false }
            let offered = await Task.detached(priority: .utility) {
                ShareIndexBuilder.build(store: store, tracks: tracks, connectedDevice: device)
            }.value
            guard !Task.isCancelled else { return }
            lastSent = Date()
            summary = offered.summary
            for plugin in receivers { try? await plugin.setIndex(entries: offered.entries, uploadSlots: offered.uploadSlots) }
        }
    }
}
