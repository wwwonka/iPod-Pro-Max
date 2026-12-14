import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
    var sidebarColumn: some View {
        VStack(spacing: 0) {
            #if canImport(AppKitBackend)
            Sidebar(devices: Binding(get: { devices.ids }, set: { _ in }), library: Binding(get: { session.library }, set: { session.library = $0 }), selection: shownPage, busyDevices: Binding(get: { devices.busy }, set: { _ in }), rememberedPage: navigation.lastPage(of:), sidebarOrder: navigation.sidebarOrder, hiddenSidebarEntries: navigation.hiddenEntries, editingPlaylistID: editingPlaylistID, subscriptionRevision: subscriptionRevision, onEject: { $0.deviceID.map(devices.eject) },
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
                onReorder: { navigation.reorder($0, to: $1) },
                onToggleEntry: { navigation.toggleEntry($0) },
                onAddMusicFolder: { AppCommands.addMusicFolder?() },
                onCreatePlaylist: { isFolder in createNewPlaylist(isFolder: isFolder) },
                onNewSubscription: { AppCommands.newSubscription?() },
                onImportRemotePlaylists: { AppCommands.importRemotePlaylists?() },
                onNewRemotePlaylist: { AppCommands.newRemotePlaylist?($0) },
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
            Sidebar(devices: Binding(get: { devices.ids }, set: { _ in }), library: Binding(get: { session.library }, set: { session.library = $0 }), selection: shownPage, busyDevices: Binding(get: { devices.busy }, set: { _ in }), onEject: { $0.deviceID.map(devices.eject) },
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

    var railSelection: Binding<SidebarItem> { Binding(get: { page }, set: { navigation.open(section: $0) }) }
    private var shownPage: Binding<SidebarItem> { Binding(get: { page }, set: { navigation.go(to: $0) }) }
}
