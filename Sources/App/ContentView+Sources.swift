import AppLogic
import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
    func configureMusic() async {
        guard !scanning else { return }
        guard let folder = await chooseFile(title: "Choose Music Folder", defaultButtonLabel: "Use Folder",
            allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
        await loadPortable(folder: folder, refresh: true)
    }

    /// The show picked in the list, or the first one.
    var currentShow: PodcastShow? {
        let controller = PodcastController.shared
        return selectedShowID.flatMap { controller.show(id: $0) } ?? controller.shows.first
    }

    func configureAudiobooks() async {
        guard let folder = await chooseFile(title: "Choose Audiobooks Folder", defaultButtonLabel: "Use Folder",
            allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
        await loadPortable(audiobooksFolder: folder, refresh: true)
    }

    func chooseAndAdd(_ kind: SourceKind, title: String) async {
        guard let folder = await chooseFile(title: title, defaultButtonLabel: "Add Folder",
            allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
        await addSource(kind: kind.rawValue, folder: folder)
    }

    /// A folder picked in Settings: kept with this computer's sources, then the library is rescanned
    /// for the kinds that feed it (music, audiobooks) or the photo list refreshed.
    @discardableResult func addSource(kind: String, folder: URL) async -> Bool {
        guard let kind = SourceKind(rawValue: kind) else { return false }
        var success = false
        do { try await session.exclusive {
            guard let store = portableLibrary?.store else { throw PortableLoading.LoadingError.noRoot }
            try await Task.detached(priority: .utility) { _ = try store.addSource(kind: kind, path: folder.path) }.value
            try await refreshAfterSourceChange(kind, store: store)
            success = true
        } } catch { transferStatus = "Couldn't add folder: \(error.localizedDescription)" }
        return success
    }

    @discardableResult func removeSource(id: Foundation.UUID) async -> Bool {
        var success = false
        do { try await session.exclusive {
            guard let store = portableLibrary?.store else { throw PortableLoading.LoadingError.noRoot }
            let source = try await Task.detached(priority: .utility) { () throws -> KnownSource? in
                let source = try store.data.readChecked(KnownHosts.self, from: "known_hosts.json")?.hosts.first { $0.id == store.hostID }?.sources.first { $0.id == id }
                guard source != nil else { return nil }
                try store.removeSource(id: id)
                return source
            }.value
            if let source { try await refreshAfterSourceChange(source.kind, store: store, removedPath: source.path); success = true }
        } } catch { transferStatus = "Couldn't remove folder: \(error.localizedDescription)" }
        return success
    }

    private func refreshAfterSourceChange(_ kind: SourceKind, store: PortableLibraryStore, removedPath: String? = nil) async throws {
        switch kind {
        case .music, .audiobooks:
            try await loadPortableLocked(refresh: true, removedKind: removedPath == nil ? nil : kind, removedSourcePath: removedPath)
        case .photos: _ = await PhotoInventory.shared.load(store, refresh: true)
        case .games: _ = await GameCatalog.shared.load(store, refresh: true)
        default: break
        }
        SettingsController.shared.attach(store)
    }

    func addPhotosFolder() async {
        guard let url = await chooseFile(title: "Choose a Folder of Pictures", defaultButtonLabel: "Add Folder",
                allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
        await addSource(kind: SourceKind.photos.rawValue, folder: url)
    }

    func loadPortable(folder: URL? = nil, audiobooksFolder: URL? = nil, refresh: Bool, removedKind: SourceKind? = nil) async {
        do { try await session.exclusive {
            try await loadPortableLocked(folder: folder, audiobooksFolder: audiobooksFolder, refresh: refresh, removedKind: removedKind)
        } } catch { transferStatus = "Couldn't load library: \(error.localizedDescription)" }
    }

    private func loadPortableLocked(folder: URL? = nil, audiobooksFolder: URL? = nil, refresh: Bool, removedKind: SourceKind? = nil, removedSourcePath: String? = nil) async throws {
        scanning = true
        defer { scanning = false }
        do {
            var configuredFolder = folder
            if configuredFolder == nil, let i = CommandLine.arguments.firstIndex(of: "--music-folder"), i + 1 < CommandLine.arguments.count {
                configuredFolder = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            }
            let loaded = try await PortableLoading.load(folder: configuredFolder, audiobooksFolder: audiobooksFolder, refresh: refresh, removedKind: removedKind, removedSourcePath: removedSourcePath)
            let indexed = await Task.detached(priority: .userInitiated) { Library.portable(loaded.cache, source: loaded.store.hostFolder.url.path, artworkFolder: loaded.store.artwork) }.value
            session.install(loaded, indexed: indexed)
            SyncSelectionController.shared.updateLibrary(loaded)
            SettingsController.shared.attach(loaded.store)
            #if canImport(AppKitBackend)
            configureMetadataEditor()
            #endif
            await ArtistPhotoController.shared.load(store: loaded.store)
            applyArtistPhotos()
            if ProcessInfo.processInfo.environment["IPPM_BENCH_VIEWS"] == nil {
                ArtistPhotoController.shared.fetchMissing(indexed.artists.map(\.id))
            }
            let books = await Task.detached(priority: .userInitiated) {
                AudiobookEntry.books(from: loaded.cache.tracks.filter(\.isAudiobook))
            }.value
            audiobooks = books
            audiobookRows = AudiobookEntry.rows(books)
            if !podcastsLoaded {
                podcastsLoaded = true
                await PhotoChoices.shared.load(store: loaded.store)
                PhotoChoices.shared.onError = { transferStatus = $0 }
                await PodcastController.shared.load(store: loaded.store)
            }
            if !subscriptionsLoaded {
                subscriptionsLoaded = true
                SubscriptionController.shared.attach(
                    store: loaded.store,
                    tracksProvider: { [self] in portableLibrary?.cache.tracks ?? [] },
                    playlistsProvider: { [self] in portableLibrary?.cache.playlists ?? [] },
                    libraryMutator: { [self] mutation in
                        session.write("subscription", apply: mutation)
                    },
                    onSelectPlaylist: { [self] pid in
                        navigationSelection.wrappedValue = .playlist(pid)
                    }
                )
            }
            ShareController.shared.attach(
                store: loaded.store,
                tracks: loaded.cache.tracks,
                connectedDevice: ipods.first
            )
            if !settingsLoaded {
                let settings = await Task.detached(priority: .utility) { loaded.store.data.read(PortableSettings.self, from: "settings.json") }.value
                gridArtworkSizes = settings?.gridArtworkSizes ?? [:]
                mode = MusicMode(rawValue: settings?.musicViewMode ?? "") ?? .allSongs
                sectionTabs = settings?.sectionTabs ?? [:]
                sidebarOrder = settings?.sidebarOrder ?? [:]
                hiddenSidebarEntries = settings?.hiddenSidebarEntries
                listWidths = settings?.listWidths ?? [:]
                if let name = selection.persistentName, let other = SidebarEntries.replacement(for: name, hidden: hiddenSidebarEntries), let item = SidebarItem(persistentName: other) { selection = item }
                if let name = settings?.lastTab, let item = SidebarItem(persistentName: name), let key = item.media?.persistentName, sectionTabs[key] == nil {
                    sectionTabs[key] = name
                    PortablePreferences.shared.stageSectionTab(name, section: key, store: loaded.store)
                }
                // The page shown last time (a deleted playlist falls back to Music).
                // A launch with an iPod opens on its page, not on the page shown last time.
                if !launchedOnDevice, let name = settings?.lastTab, let item = SidebarItem(persistentName: name) {
                    if case .playlist(let id) = item, !(library?.playlists.contains { $0.id == id } ?? false) {
                        selection = .music
                    } else if case .videoPlaylist(let id) = item, !(library?.videoPlaylists.contains { $0.id == id } ?? false) {
                        selection = .videos
                    } else if item == .artists {
                        selection = .music; mode = .byArtist
                    } else {
                        selection = item
                        if item == .music { mode = .allSongs }
                    }
                }
                let store = loaded.store
                let width = settings?.sidebarWidth ?? sidebarWidth
                let open = settings?.sidebarOpen ?? true
                sidebarOpen = open
                #if canImport(AppKitBackend)
                let savedFrame = await Task.detached(priority: .utility) { store.windowFrame() }.value
                if let savedFrame { MacChrome.shared.restoreWindowFrame(savedFrame) }
                let actualOpen = MacChrome.shared.restoreSidebar(open: open, width: width) { width in
                    PortablePreferences.shared.stageSidebarWidth(width, store: store)
                }
                if actualOpen != open { PortablePreferences.shared.stageSidebarOpen(actualOpen, store: store) }
                #elseif canImport(GtkBackend)
                GtkChrome.shared.restoreSidebar(open: open, width: width,
                    onOpen: { PortablePreferences.shared.stageSidebarOpen($0, store: store) },
                    onWidth: { PortablePreferences.shared.stageSidebarWidth($0, store: store) })
                #elseif canImport(WinUIBackend)
                WinUIChrome.shared.restoreSidebar(open: open, width: width,
                    onOpen: { PortablePreferences.shared.stageSidebarOpen($0, store: store) },
                    onWidth: { PortablePreferences.shared.stageSidebarWidth($0, store: store) })
                #endif
                settingsLoaded = true
            }
            if !loaded.configured { transferStatus = "Choose your music folder with +." }
        } catch {
            if library == nil { library = Library.portable(PortableLibraryCache(), source: "") }
            transferStatus = error.localizedDescription
            throw error
        }
    }
}
