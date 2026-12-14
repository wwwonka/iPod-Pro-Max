import AppLogic
import Foundation
import iPodKit
import LibraryKit
import MediaKit
import PluginKit
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import UniformTypeIdentifiers

    let nativeSplitProbe = ProcessInfo.processInfo.environment["IPPM_LEGACY_SPLIT"] == nil
#endif

private final class AppearanceObserverToken {}

struct ContentView: View {
    @Environment(\.chooseFile) var chooseFile
    @Environment(\.openWindow) private var openWindow
    @Environment(\.presentAlert) var presentAlert
    /// The library and its edits (see `LibrarySession`); the view only reads and forwards.
    @State private var watchedModel = Watched(AppModel.shared, \.didChange)
    var model: AppModel { watchedModel.value }
    var session: LibrarySession { model.session }
    var navigation: AppNavigation { model.navigation }
    /// The page shown.
    var page: SidebarItem { navigation.page }
    var portableLibrary: LoadedPortableLibrary? { session.loaded }
    var library: Library? {
        get { session.library }
        nonmutating set { session.library = newValue }
    }
    var devices: ConnectedDevices { model.devices }
    @State var settingsLoaded = false
    @State var didBenchDevices = false
    @State var podcastRevision = 0
    @State var addingPodcast = false
    @State var podcastRows = PodcastRowsCache()
    @State var problem: String?
    /// Followed from the system on Linux (GTK doesn't tell SwiftCrossUI); AppKit handles macOS.
    @State var colorScheme: ColorScheme = .light
    @State var playerVisible = false
    /// macOS: the sidebar card is open, so the content leaves it room.
    @State var sidebarOpen = true
    /// Cover width of each grid page, by `GridSection.key`.
    @State var gridArtworkSizes: [String: Double] = [:]
    @State var sidebarPoints = Int(sidebarWidth)
    /// Widths of the list columns beside the content (artists, podcast shows), resized by their edge.
    /// Width of each list column beside the content, by page (`listWidthKey`), kept in settings.json.
    @State var listWidths: [String: Double] = [:]
    @State var editingPlaylistID: String? = nil
    @State private var appearanceRevision = 0
    @State private var pluginSheetRevision = 0
    @State var subscriptionRevision = 0
    @State private var playbackRevealRevision = 0
    private struct RemotePlaylistTarget: Equatable {
        var pluginID: String
        var serviceName: String
    }

    @State private var newSubscriptionVisible = false
    @State private var importRemotePlaylistsVisible = false
    @State private var newRemotePlaylistTarget: RemotePlaylistTarget? = nil
    @State private var newSubscriptionInitialURL = ""
    @State private var subscriptionNotice: String?
    private let appearanceToken = AppearanceObserverToken()
    @State var playlistEditorVisible = false
    @State var playlistEditorName = ""

    private var floatingPlayerBottomPadding: Int {
        #if canImport(AppKitBackend)
        return 0
        #else
        return playerVisible ? 124 : 0
        #endif
    }

    var body: some View {
        let _ = appearanceRevision
        let _ = subscriptionRevision
        let _ = playbackRevealRevision
        let currentTableRows = library.flatMap { tableRows($0) }
        #if canImport(AppKitBackend)
        // Before the layout of this pass, so the sidebar and the page change in the same frame.
        let _: Void = MacChrome.shared.setSidebarAvailable(!navigation.isDevicePage)
        let _: Void = devices.all.forEach { MacVolumeIconLoader.shared.prewarm($0.mountPoint) }
        let _: Void = PlayerDisplayController.shared.setIdleDevices(devices.all, selectedID: page.deviceID)
        let _: Void = MacChrome.shared.setPlaybackSelection(rows: currentTableRows ?? [], selectedIDs: navigation.selectedSongs, onStart: { model.play($0, in: $1) })
        #endif
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    MediaRail(selection: railSelection, devices: devices.ids,
                              animateDeviceChanges: devices.settled,
                              mountPoints: Dictionary(devices.all.map { ($0.id, $0.mountPoint) }, uniquingKeysWith: { a, _ in a }),
                              onEject: { devices.eject($0) })
                    #if canImport(AppKitBackend)
                    if nativeSplitProbe {
                        // SwiftCrossUI's own NSSplitView, as on Linux and Windows (IPPM_LEGACY_SPLIT=1: the old overlay).
                        NavigationSplitView {
                            sidebarColumn
                        } detail: {
                            // Always fills its pane (SwiftCrossUI centres a smaller one), and bounds the sidebar's width.
                            detailView(tableRows: currentTableRows).frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    } else {
                        // The main view keeps its place; the sidebar floats over its left side.
                        ZStack(alignment: .topLeading) {
                            detailView(tableRows: currentTableRows)
                            sidebarColumn.frame(width: sidebarPoints)
                        }
                    }
                    #else
                    NavigationSplitView {
                        sidebarColumn
                    } detail: {
                        detailView(tableRows: currentTableRows)
                    }
                    #endif
                }.padding(.bottom, floatingPlayerBottomPadding)
                #if !canImport(AppKitBackend)
                if playerVisible { PlayerDock() }
                #endif
            }
            if drawsWindowControls {
                WindowControls()
            }
        }
        .windowChrome(colorScheme: $colorScheme)
        .followingSystemColorScheme(colorScheme)
        .pluginPackageDropTarget()

        .task {
            PluginController.shared.observe("main-window") { pluginSheetRevision += 1 }
            ListAppearance.shared.observe(appearanceToken) { appearanceRevision += 1 }
            // With a library open the menu adds a folder (as Settings does); the first one sets it up.
            AppCommands.addMusicFolder = { Task {
                if portableLibrary == nil { await configureMusic() }
                else { await chooseAndAdd(.music, title: "Choose Music Folder") }
            } }
            AppCommands.addAudiobooksFolder = { Task {
                if portableLibrary == nil { await configureAudiobooks() }
                else { await chooseAndAdd(.audiobooks, title: "Choose Audiobooks Folder") }
            } }
            AppCommands.addPhotosFolder = { Task { await chooseAndAdd(.photos, title: "Choose a Folder of Pictures") } }
            PlaybackController.shared.host.didEnqueue = { rows in recordPlaybackSource(rows) }
            AppCommands.openSettings = { openWindow(id: "settings") }
            AppCommands.createPlaylist = { isFolder in createNewPlaylist(isFolder: isFolder) }
            AppCommands.newSubscription = {
                newSubscriptionInitialURL = ""
                newSubscriptionVisible = true
            }
            AppCommands.importRemotePlaylists = {
                importRemotePlaylistsVisible = true
            }
            AppCommands.newRemotePlaylist = { pluginID in
                newRemotePlaylistTarget = RemotePlaylistTarget(pluginID: pluginID, serviceName: PluginController.shared.serviceName(for: pluginID))
            }
            AppCommands.newSubscriptionWithURL = { url in
                newSubscriptionInitialURL = url
                newSubscriptionVisible = true
            }
            AppCommands.openPlaylistByID = { id in
                navigation.go(to: .playlist(id))
            }
            AppCommands.addSource = { kind, folder in Task { await model.sources.add(kind, folder: folder) } }
            AppCommands.removeSource = { id in Task { await model.sources.remove(id) } }
            #if canImport(AppKitBackend)
            connectSongCommands()
            MacChrome.shared.installContainerMask()
            MacChrome.shared.onSidebarChange = { open in
                sidebarOpen = open
                if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.sidebarOpen = open } }
            }
            MacChrome.shared.onSidebarWidth = { points in
                sidebarPoints = points
                if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.sidebarWidth = Double(points) } }
            }
            #endif
            #if APP_CHECKS
            if await runStandaloneChecks() { return }
            #endif
            #if !canImport(AppKitBackend)
            PlaybackController.shared.host.presenceChanged = { visible in
                if visible { playerVisible = true }
                else {
                    Task {
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        if PlaybackController.shared.track == nil { playerVisible = false }
                    }
                }
            }
            #endif
            await TemporaryCacheController.shared.startup()
            devices.onProblem = { problem = $0 }
            model.onFirstOpen = { await restoreWindow($0, store: $1) }
            model.saveWindow = { try await saveWindowFrame() }
            SubscriptionController.shared.observe("main") {
                subscriptionRevision += 1
                if let msg = SubscriptionController.shared.corruptSubscriptionsNotice {
                    SubscriptionController.shared.dismissCorruptNotice()
                    problem = msg
                }
            }
            #if canImport(AppKitBackend)
            installSubscriptionPasteMonitor()
            #endif
            PodcastController.shared.onChange = { podcastRevision += 1 }
            #if APP_CHECKS
            if await runWithReplacedLibrary() { return }
            #endif
            await model.sources.open(refresh: false)
            LaunchReadiness.shared.mark(.library)
            #if APP_CHECKS
            if await runChecksOnLoadedLibrary() { return }
            #endif
            await model.sources.open(refresh: true)
        }
        .task {
            devices.onLaunch = { device in
                // The page opens on this iPod with its snapshot and icon ready before anything appears.
                Task {
                    #if canImport(AppKitBackend)
                    if let device { MacLaunchTransition.shared.setIcon(await MacVolumeIconLoader.shared.image(for: device)) }
                    else { MacLaunchTransition.shared.setIcon(nil) }
                    #endif
                    if let device { _ = await DevicePageCache.shared.load(device) }
                    LaunchReadiness.shared.mark(.device)
                }
            }
            await devices.watch()
        }
        #if APP_CHECKS
        .task(id: deviceBenchmarkReady) {
            guard deviceBenchmarkReady, !didBenchDevices else { return }
            didBenchDevices = true
            await benchDevicePages()
        }
        #endif
        .sheet(isPresented: $playlistEditorVisible) {
            VStack(alignment: .leading, spacing: 16) {
                Text("New Playlist").font(.system(size: 18, weight: .semibold))
                TextField("Playlist name", text: $playlistEditorName)
                HStack {
                    Button("Cancel") { playlistEditorVisible = false }
                    Spacer()
                    Button("Create") {
                        let name = playlistEditorName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty {
                            session.createPlaylist(base: name, uniqueName: false)
                            playlistEditorVisible = false
                        }
                    }
                }
            }.padding(24).frame(width: 340)
        }
        .alert($problem) {}
        .alert($subscriptionNotice) {}
        .alert(
            Binding(
                get: {
                    let _ = subscriptionRevision
                    return SubscriptionController.shared.pendingCoverVerificationMessage
                },
                set: { newValue in
                    if newValue == nil {
                        SubscriptionController.shared.dismissCoverVerificationAlert()
                    }
                }
            )
        ) {
            Button(SubscriptionController.shared.pendingCoverVerificationActionLabel ?? "Verify…") {
                if let url = SubscriptionController.shared.pendingCoverVerificationURL {
                    _ = SafeStorage.openURL(url)
                }
                SubscriptionController.shared.dismissCoverVerificationAlert()
            }
            Button("OK") {
                SubscriptionController.shared.dismissCoverVerificationAlert()
            }
        }
        .sheet(
            isPresented: Binding(
                get: {
                    let _ = pluginSheetRevision
                    return PluginController.shared.pendingInstall != nil && !PluginController.shared.settingsPluginsTabActive
                },
                set: { if !$0 { PluginController.shared.cancelInstall() } }
            )
        ) {
            PluginInstallSheet()
        }
        .sheet(isPresented: $newSubscriptionVisible) {
            NewSubscriptionSheet(
                isPresented: $newSubscriptionVisible,
                urlText: $newSubscriptionInitialURL,
                pluginRevision: pluginSheetRevision,
                onNoDownloadSource: {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        subscriptionNotice = "Playlist Subscribed\n\nNo download source is currently enabled. Missing tracks will remain as unavailable placeholders until you enable a download source in Settings › Advanced."
                    }
                }
            )
        }
        .sheet(isPresented: $importRemotePlaylistsVisible) {
            ImportRemotePlaylistsSheet(
                isPresented: $importRemotePlaylistsVisible,
                pluginRevision: pluginSheetRevision,
                subscriptionRevision: subscriptionRevision,
                onNoDownloadSource: {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        subscriptionNotice = "Playlists Imported\n\nNo download source is currently enabled. Missing tracks will remain as unavailable placeholders until you enable a download source in Settings › Advanced."
                    }
                }
            )
        }
        .sheet(
            isPresented: Binding(
                get: { newRemotePlaylistTarget != nil },
                set: { if !$0 { newRemotePlaylistTarget = nil } }
            )
        ) {
            if let target = newRemotePlaylistTarget {
                NewRemotePlaylistSheet(
                    isPresented: Binding(
                        get: { newRemotePlaylistTarget != nil },
                        set: { if !$0 { newRemotePlaylistTarget = nil } }
                    ),
                    pluginID: target.pluginID,
                    serviceName: target.serviceName,
                    pluginRevision: pluginSheetRevision
                )
            }
        }
    }

    private func recordPlaybackSource(_ rows: [TrackRow]) {
        #if canImport(AppKitBackend)
        let origin = navigation.place
        PlayerDisplayController.shared.registerSource(rows.map(\.id)) { id in
            guard PlayerDisplayController.shared.canReveal(id) else { return }
            navigation.go(backTo: origin, selecting: id)
            if origin.page.media == .podcasts { addingPodcast = false }
            search = ""
            NativePlaybackReveal.request(id, kind: origin.page.isAlbumGrid ? .album : library?.browse(for: origin.page) != nil ? .artist : .table)
            playbackRevealRevision &+= 1
        }
        #endif
    }

    @State var search = ""
    @State var artistSelection = ArtistSelectionCache()

    @State var searchCache = SearchCache()
}
