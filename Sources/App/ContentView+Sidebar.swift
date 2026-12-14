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
            Sidebar(devices: Binding(get: { devices.ids }, set: { _ in }), library: Binding(get: { session.library }, set: { session.library = $0 }), selection: shownPage, busyDevices: Binding(get: { devices.busy }, set: { _ in }), rememberedPage: navigation.lastPage(of:), sidebarOrder: navigation.sidebarOrder, hiddenSidebarEntries: navigation.hiddenEntries, editingPlaylistID: model.playlists.naming, subscriptionRevision: subscriptions.playlists.revision, onEject: { $0.deviceID.map(devices.eject) },
                onAdd: { media in
                    switch media {
                    case .music: Task { await configureMusic() }
                    case .podcasts: navigation.isAddingPodcast.toggle()
                    case .audiobooks: Task { await configureAudiobooks() }
                    case .videos:
                        model.playlists.createVideoPlaylist()
                    default: break
                    }
                },
                onReorder: { navigation.reorder($0, to: $1) },
                onToggleEntry: { navigation.toggleEntry($0) },
                onAddMusicFolder: { AppCommands.addMusicFolder?() },
                onCreatePlaylist: { model.playlists.create(isFolder: $0) },
                onNewSubscription: { AppCommands.newSubscription?("") },
                onImportRemotePlaylists: { AppCommands.importRemotePlaylists?() },
                onNewRemotePlaylist: { AppCommands.newRemotePlaylist?($0) },
                onRenamePlaylist: { session.renamePlaylist($0, to: $1) },
                onDeletePlaylist: { model.playlists.delete($0) },
                onRefreshSubscription: { id in subscriptions.refresh(id) },
                onStopSubscription: { id in subscriptions.stop(id) },
                onAddTracksToPlaylist: { session.addTracks($0, toPlaylist: $1) },
                onAddTracksToFavorites: { session.setFavorite(true, ids: $0) },
                onUnsubscribePlaylist: { model.playlists.unsubscribe($0) },
                onMovePlaylistToFolder: { session.movePlaylist($0, toFolder: $1, atIndex: $2) },
                onSendPlaylistToDevice: { model.playlists.send($0, to: $1) },
                onClearEditing: { model.playlists.stopNaming() })
            #else
            Sidebar(devices: Binding(get: { devices.ids }, set: { _ in }), library: Binding(get: { session.library }, set: { session.library = $0 }), selection: shownPage, busyDevices: Binding(get: { devices.busy }, set: { _ in }), onEject: { $0.deviceID.map(devices.eject) },
                onAdd: { media in
                    switch media {
                    case .music: Task { await configureMusic() }
                    case .podcasts: navigation.isAddingPodcast.toggle()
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
