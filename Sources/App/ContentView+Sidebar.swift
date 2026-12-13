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
    var sidebarColumn: some View {
        VStack(spacing: 0) {
            #if canImport(AppKitBackend)
            Sidebar(devices: $devices, library: Binding(get: { session.library }, set: { session.library = $0 }), selection: navigationSelection, busyDevices: $busyDevices, rememberedPage: rememberedPage(of:), sidebarOrder: sidebarOrder, hiddenSidebarEntries: hiddenSidebarEntries, editingPlaylistID: editingPlaylistID, subscriptionRevision: subscriptionRevision, onEject: eject,
                onAdd: { media in
                    switch media {
                    case .music: Task { await configureMusic() }
                    case .podcasts: addingPodcast.toggle()
                    case .audiobooks: Task { await configureAudiobooks() }
                    case .videos:
                        createVideoPlaylist()
                    default: break
                    }
                },
                onReorder: { section, items in
                    reorderSidebarSection(section, items: items)
                },
                onToggleEntry: { toggleSidebarEntry($0) },
                onAddMusicFolder: { AppCommands.addMusicFolder?() },
                onCreatePlaylist: { isFolder in createNewPlaylist(isFolder: isFolder) },
                onNewSubscription: { AppCommands.newSubscription?() },
                onImportRemotePlaylists: { AppCommands.importRemotePlaylists?() },
                onNewSpotifyPlaylist: { AppCommands.newSpotifyPlaylist?() },
                onNewYouTubeMusicPlaylist: { AppCommands.newYouTubeMusicPlaylist?() },
                onRenamePlaylist: { id, name in renamePlaylist(id, to: name) },
                onDeletePlaylist: { id in deletePlaylist(id) },
                onRefreshSubscription: { id in SubscriptionController.shared.refresh(playlistID: id) },
                onStopSubscription: { id in SubscriptionController.shared.stop(playlistID: id) },
                onAddTracksToPlaylist: { ids, playlistID in addTracksToPlaylist(ids, playlistID) },
                onAddTracksToFavorites: { ids in setFavorite(true, ids: ids) },
                onUnsubscribePlaylist: { id in unsubscribePlaylist(id) },
                onMovePlaylistToFolder: { id, folderID, index in movePlaylist(id, toFolder: folderID, atIndex: index) },
                onSendPlaylistToDevice: { id, device in sendPlaylist(id, toDevice: device) },
                onClearEditing: { editingPlaylistID = nil })
            #else
            Sidebar(devices: $devices, library: Binding(get: { session.library }, set: { session.library = $0 }), selection: navigationSelection, busyDevices: $busyDevices, onEject: eject,
                onAdd: { media in
                    switch media {
                    case .music: Task { await configureMusic() }
                    case .podcasts: addingPodcast.toggle()
                    case .audiobooks: Task { await configureAudiobooks() }
                    case .videos: break
                    default: break
                    }
                })
            #endif
        }
        #if canImport(AppKitBackend)
        // Dark glass in the main view's shape: below the top band, flush with the window's bottom.
        .background(SidebarGlass())
        .padding(.top, Int(titleBarHeight))
        .padding(.bottom, floatingPanelMargin)
        #else
        .background(GlassSurface())
        #endif
    }

    private func reorderSidebarSection(_ section: String, items: [SidebarItem]) {
        if section == "Playlists" {
            session.reorderPlaylists(items.compactMap { item -> String? in
                if case .device(let id) = item {
                SyncSelectionController.shared.setConnectedDevices(ipods, preferredDeviceID: id)
            }
            if case .playlist(let id) = item { return id }
                return nil
            })
        } else if section == "Video Playlists" {
            session.reorderVideoPlaylists(items.compactMap { item -> String? in
                if case .videoPlaylist(let id) = item { return id }
                return nil
            })
        } else {
            sidebarOrder[section] = items.compactMap(\.persistentName)
            if let store = portableLibrary?.store {
                PortablePreferences.shared.stageSidebarOrder(sidebarOrder, store: store)
            }
        }
    }

    /// Edit Sidebar: shows or hides one Library entry, leaving its page if it was open.
    private func toggleSidebarEntry(_ name: String) {
        let hidden = SidebarEntries.toggling(name, hidden: hiddenSidebarEntries)
        hiddenSidebarEntries = hidden
        if let current = selection.persistentName, let other = SidebarEntries.replacement(for: current, hidden: hidden),
           let item = SidebarItem(persistentName: other) {
            selection = item
        }
        if let store = portableLibrary?.store {
            PortablePreferences.shared.stageHiddenSidebarEntries(hidden, store: store)
        }
    }

    var isDevicePage: Bool {
        if case .device = selection { return true }
        return false
    }

    private func validPage(_ item: SidebarItem) -> SidebarItem {
        if case .playlist(let id) = item, !(library?.playlists.contains { $0.id == id } ?? false) { return .music }
        if case .videoPlaylist(let id) = item, !(library?.videoPlaylists.contains { $0.id == id } ?? false) { return .videos }
        return item
    }

    /// The page a section opens on: the one the user left it on.
    private func rememberedPage(of section: SidebarItem) -> SidebarItem {
        guard let key = section.persistentName else { return section }
        let saved = sectionTabs[key].flatMap { SidebarItem(persistentName: $0) }
        return saved?.media == section ? validPage(saved!) : section
    }

    var railSelection: Binding<SidebarItem> {
        Binding(get: { navigationSelection.wrappedValue }, set: { item in
            guard let section = item.media, section.persistentName != nil else {
                navigationSelection.wrappedValue = item; return
            }
            navigationSelection.wrappedValue = rememberedPage(of: section)
        })
    }

    var navigationSelection: Binding<SidebarItem> {
        Binding(get: { selection == .music && mode == .byArtist ? .artists : selection }, set: { item in
            let current = selection == .music && mode == .byArtist ? SidebarItem.artists : selection
            if item == current {
                if item.isAlbumGrid && selectedAlbumID != nil { selectedAlbumID = nil }
                if item == .allPlaylists { playlistGridFolder = nil }
                return
            }
            selectedAlbumID = nil
            playlistGridFolder = nil
            selectedSongIDs = []
            if item == .artists {
                selection = .music
                mode = .byArtist
                if selectedArtists.isEmpty { selectedArtists = [NamedGroup.allArtistsID] }
            }
            else { selection = item; if item == .music { mode = .allSongs } }
            if case .device(let id) = item {
                SyncSelectionController.shared.setConnectedDevices(ipods, preferredDeviceID: id)
            }
            if case .playlist(let id) = item {
                SubscriptionController.shared.onPlaylistSelected(id)
            }
            if settingsLoaded, let store = portableLibrary?.store, let mode {
                PortablePreferences.shared.stageMusicMode(mode.rawValue, store: store)
                if let tab = item.persistentName, let section = item.media?.persistentName {
                    sectionTabs[section] = tab
                    PortablePreferences.shared.stageLastTab(tab, store: store)
                    PortablePreferences.shared.stageSectionTab(tab, section: section, store: store)
                }
            }
        })
    }
}
