import Foundation
import LibraryKit
import MediaKit

/// State behind the Settings window, shared with the main window (a separate scene has no access to
/// `ContentView`'s state). Event-driven only: the main window attaches the open iPod's store, the
/// view re-renders on `onChange`; disk reads run off the main actor and writes go through
/// `PortablePreferences` (staged, flushed ~500 ms later).
@MainActor
public final class SettingsController {
    public static let shared = SettingsController()

    public private(set) var syncArtwork = true
    public private(set) var keepMusicFoldersOrganized = false
    public private(set) var canUndoOrganization = false
    public struct Source: Hashable {
        public var id: UUID
        public var kind: String
        public var path: String
    }
    /// Folders the library is built from.
    public internal(set) var sources: [Source] = []
    public var onChange: () -> Void = {}
    public var onSetKeepMusicFoldersOrganized: ((Bool) -> Void)?
    public var onUndoOrganization: (() -> Void)?

    private var store: PortableLibraryStore?
    private var loadTask: Task<Void, Never>?

    /// Called when the main window opens a library (or re-reads it after a folder was added).
    public func attach(_ store: PortableLibraryStore?) {
        self.store = store
        PluginController.shared.attach(store)
        loadTask?.cancel()
        guard let store else {
            sources = []
            keepMusicFoldersOrganized = false
            canUndoOrganization = false
            onChange()
            return
        }
        loadTask = Task {
            let (settings, hosts, moveLog) = await Task.detached(priority: .utility) {
                (store.data.read(PortableSettings.self, from: "settings.json"),
                 store.data.read(KnownHosts.self, from: "known_hosts.json"),
                 LibraryOrganizer.loadMoveLog(hostFolder: store.hostFolder.url))
            }.value
            guard !Task.isCancelled else { return }
            syncArtwork = settings?.syncArtwork ?? true
            let currentHost = hosts?.hosts.first { $0.id == store.hostID }
            keepMusicFoldersOrganized = currentHost?.isMusicFolderOrganized ?? false
            canUndoOrganization = !moveLog.entries.isEmpty
            PlayerDisplayController.shared.load(settings, store: store)
            TemporaryCacheController.shared.load(settings, store: store)
            ListAppearance.shared.load(settings, store: store)
            sources = currentHost?.sources.map { Source(id: $0.id, kind: $0.kind.rawValue, path: $0.path) } ?? []
            onChange()
        }
    }

    public var hasLibrary: Bool { store != nil }

    /// The icon of favorites, shared with every list through `ListAppearance`.
    public var favoriteIcon: FavoriteIcon { ListAppearance.shared.favoriteIcon }

    public func setFavoriteIcon(_ icon: FavoriteIcon) {
        guard icon != favoriteIcon else { return }
        ListAppearance.shared.setFavoriteIcon(icon)
        onChange()
    }

    public func setSyncArtwork(_ value: Bool) {
        guard let store, value != syncArtwork else { return }
        syncArtwork = value
        PortablePreferences.shared.change(in: store) { $0.syncArtwork = value }
        onChange()
    }

    public func setKeepMusicFoldersOrganized(_ value: Bool) {
        onSetKeepMusicFoldersOrganized?(value)
    }

    public func undoOrganization() {
        onUndoOrganization?()
    }

    public func updateOrganizationState(enabled: Bool, canUndo: Bool) {
        keepMusicFoldersOrganized = enabled
        canUndoOrganization = canUndo
        onChange()
    }
}
