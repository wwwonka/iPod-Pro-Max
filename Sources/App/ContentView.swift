import AppLogic
import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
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
    @State var session = LibrarySession()
    var portableLibrary: LoadedPortableLibrary? { session.loaded }
    var library: Library? {
        get { session.library }
        nonmutating set { session.library = newValue }
    }
    var playlistSaving: Bool { session.saving }
    @State var busyDevices: Set<String> = []
    @State var importingFromDeviceIDs: Set<String> = []
    @State var transferStatus = ""
    @State var scanning = false
    @State var selectedSongIDs: [String] = []
    @State var settingsLoaded = false
    @State var didBenchDevices = false
    @State var contentRevision = 0
    @State var podcastRevision = 0
    @State var podcastsLoaded = false
    @State var audiobooks: [AudiobookEntry] = []
    @State var audiobookRows: [TrackRow] = []
    @State var selectedShowID: Foundation.UUID?
    @State var addingPodcast = false
    @State var podcastRows = PodcastRowsCache()
    @State var ipods: [IPodDevice] = []
    /// The iPods' names, for the sidebar.
    @State var devices: [String] = []
    @State var ejectError: String?
    @State var selection: SidebarItem = .music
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
    @State var sectionTabs: [String: String] = [:]
    @State var sidebarOrder: [String: [String]] = [:]
    /// Library entries hidden with Edit Sidebar; nil keeps the defaults (`SidebarEntries`).
    @State var hiddenSidebarEntries: [String]? = nil
    @State var editingPlaylistID: String? = nil
    @State private var appearanceRevision = 0
    @State private var pluginSheetRevision = 0
    @State var subscriptionRevision = 0
    @State private var playbackRevealRevision = 0
    @State var subscriptionsLoaded = false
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
    @State var selectedAlbumID: String?
    /// The folder open in the All Playlists grid; nil at its top level.
    @State var playlistGridFolder: String?
    @State var playlistEditorVisible = false
    @State var playlistEditorName = ""
    @State var didReceiveInitialDevices = false
    /// The launch found an iPod, whose page opens first (the last page shown is not restored over it).
    @State var launchedOnDevice = false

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
        let _: Void = MacChrome.shared.setSidebarAvailable(!isDevicePage)
        let _: Void = ipods.forEach { MacVolumeIconLoader.shared.prewarm($0.mountPoint) }
        let _: Void = PlayerDisplayController.shared.setIdleDevices(ipods, selectedID: { if case .device(let id) = selection { return id }; return nil }())
        let _: Void = MacChrome.shared.setPlaybackSelection(rows: currentTableRows ?? [], selectedIDs: selectedSongIDs, onStart: { row, rows in if let library { startPlayback(row, displayed: rows, library: library) } })
        #endif
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    MediaRail(selection: railSelection, devices: devices,
                              animateDeviceChanges: didReceiveInitialDevices,
                              mountPoints: Dictionary(ipods.map { ($0.id, $0.mountPoint) }, uniquingKeysWith: { a, _ in a }),
                              onEject: { eject(.device($0)) })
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
            AppCommands.addPhotosFolder = { Task { await addPhotosFolder() } }
            PlaybackController.shared.host.didReset = { PlayerDisplayController.shared.clearSources() }
            PlaybackController.shared.host.didEnqueue = { rows in recordPlaybackSource(rows) }
            PlaybackController.shared.host.startSelection = { row, rows in if let library { startPlayback(row, displayed: rows, library: library) } }
            PlayerDisplayController.shared.canReveal = { id in
                library?.trackIDs.contains(id) == true || audiobookRows.contains(where: { $0.id == id }) || PodcastController.shared.episodeIDs.contains(UUID(uuidString: id) ?? UUID())
            }
            PlayerDisplayController.shared.favoriteValue = { id in
                library?.allRows.first { $0.id == id }.map { ListAppearance.shared.isFavorite($0) }
            }
            PlayerDisplayController.shared.onFavorite = { id, favorite in setFavorite(favorite, ids: [id]) }
            PlaybackController.shared.host.rows = { ids in
                let wanted = Set(ids)
                let candidates = (library?.allRows ?? []) + audiobookRows + PodcastController.shared.shows.flatMap { show in
                    show.episodes.compactMap { episode -> TrackRow? in
                        guard let path = episode.localPath else { return nil }
                        return TrackRow(id: episode.id.uuidString, title: episode.title, artist: show.author ?? show.title, album: show.title, number: "", year: "", duration: "", path: path, playbackKind: .podcast, artworkKey: show.artworkKey)
                    }
                }
                let byID = Dictionary(candidates.filter { wanted.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                return ids.compactMap { byID[$0] }
            }
            AppCommands.openSettings = { openWindow(id: "settings") }
            AppCommands.createPlaylist = { isFolder in createNewPlaylist(isFolder: isFolder) }
            AppCommands.newSubscription = {
                newSubscriptionInitialURL = ""
                newSubscriptionVisible = true
            }
            AppCommands.importRemotePlaylists = {
                importRemotePlaylistsVisible = true
            }
            AppCommands.newSpotifyPlaylist = {
                newRemotePlaylistTarget = RemotePlaylistTarget(pluginID: "spotify", serviceName: "Spotify")
            }
            AppCommands.newYouTubeMusicPlaylist = {
                newRemotePlaylistTarget = RemotePlaylistTarget(pluginID: "youtube-music", serviceName: "YouTube Music")
            }
            AppCommands.newSubscriptionWithURL = { url in
                newSubscriptionInitialURL = url
                newSubscriptionVisible = true
            }
            AppCommands.openPlaylistByID = { id in
                navigationSelection.wrappedValue = .playlist(id)
            }
            AppCommands.addSource = { kind, folder in Task { await addSource(kind: kind, folder: folder) } }
            AppCommands.removeSource = { id in Task { await removeSource(id: id) } }
            #if canImport(AppKitBackend)
            MacChrome.shared.installContainerMask()
            MacChrome.shared.onSidebarChange = { open in
                sidebarOpen = open
                if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.stageSidebarOpen(open, store: store) }
            }
            MacChrome.shared.onSidebarWidth = { points in
                sidebarPoints = points
                if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.stageSidebarWidth(Double(points), store: store) }
            }
            #endif
            if let path = ProcessInfo.processInfo.environment["IPPM_CHECK_ANALYSIS"] {
                let passed = await checkDerivedAudio(path); flushLog(); exit(passed ? 0 : 1)
            }
            if let path = ProcessInfo.processInfo.environment["IPPM_CHECK_AUDIO"] {
                let passed = await checkPlatformAudio(path)
                logQueue.sync {}
                exit(passed ? 0 : 1)
            }
            #if canImport(AppKitBackend)
            // The sidebar's state machine alone (open, close, drag, restore), against the real split view.
            if ProcessInfo.processInfo.environment["IPPM_CHECK_ALBUM_PAGE"] != nil {
                checkNativeAlbumGrid()
                checkNativeAlbumPage()
                checkAlbumArtworkSurface()
                checkToolbarScrollerGeometry()
                await checkAlbumFlightMaskGeometry()
                checkBrowseGroupTransition()
                checkAlbumTransitionClock()
                checkDetachedAlbumEntranceClock()
                await checkAlbumTransitionReplay()
                checkAlbumSelectionGestures()
                await checkAlbumDeferredRows()
                flushLog(); exit(0)
            }
            if ProcessInfo.processInfo.environment["IPPM_CHECK_SIDEBAR"] != nil {
                await checkNativeSidebarPersistence()
                exit(0)
            }
            if ProcessInfo.processInfo.environment["IPPM_CHECK_SCROLL"] != nil {
                checkSongListScrollPerformance()
                flushLog(); exit(0)
            }
            #endif
            if ProcessInfo.processInfo.environment["IPPM_SETTINGS_SNAPSHOT"] != nil { AppCommands.openSettings?() }
            if let mode = ProcessInfo.processInfo.environment["IPPM_PLAYER_PREVIEW"], let path = ProcessInfo.processInfo.environment["IPPM_PLAYER_FIXTURE"] {
                library = Library.portable(PortableLibraryCache(tracks: []), source: "Player preview")
                settingsLoaded = true
                #if canImport(AppKitBackend)
                _ = MacChrome.shared.restoreSidebar(open: true, width: 210, onChange: { _ in })
                #endif
                await previewPlayerLCD(mode, path: path)
                return
            }
            #if canImport(AppKitBackend)
            if ProcessInfo.processInfo.environment["IPPM_CHECK_LCD_POINTER"] != nil {
                PlayerLCDContent().checkScrollRouting()
                flushLog(); exit(0)
            }
            #endif
            if ProcessInfo.processInfo.environment["IPPM_CHECK_PLAYER"] != nil {
                checkPlaybackController()
                #if canImport(AppKitBackend)
                MacChrome.shared.checkPlayerToolbarLayout()
                await checkPlayerDisplayOwnership()
                guard await ToolbarPlaybackButton.checkHoverFeedback() else { flushLog(); exit(2) }
                checkMacMediaSession()
                #endif
                await checkPlayerActivityDeadlines()
                flushLog()
                exit(0)
            }
            #if canImport(AppKitBackend)
            if ProcessInfo.processInfo.environment["IPPM_CHECK_DEVICE_RESIZE"] != nil {
                guard let root = PortableRoot.url,
                      let device = await Task.detached(operation: { IPodDevice.detect(volume: root, simulated: true) }).value else {
                    preconditionFailure("Resize check requires a simulated portable root")
                }
                library = Library.portable(PortableLibraryCache(tracks: []), source: "Resize check")
                settingsLoaded = true
                _ = await DevicePageCache.shared.load(device)
                ipods = [device]; devices = [device.id]; selection = .device(device.id)
                _ = await mainThreadIdle()
                checkDevicePageResize()
                flushLog(); exit(0)
            }
            if ProcessInfo.processInfo.environment["IPPM_CHECK_DEVICE_NAMING"] != nil {
                await checkDeviceNamingUI()
                flushLog()
                exit(0)
            }
            #endif
            if ProcessInfo.processInfo.environment["IPPM_CHECK_INTERACTIONS"] != nil {
                #if canImport(AppKitBackend)
                await checkNativeMusicInteractions()
                exit(0)
                #elseif canImport(GtkBackend)
                checkGtkAlbumGrid()
                exit(0)
                #endif
            }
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
            ApplicationLifecycle.shared.onError = { transferStatus = $0 }
            session.onError = { transferStatus = $0 }
            session.onReindexed = {
                applyArtistPhotos()
                ShareController.shared.update(tracks: portableLibrary?.cache.tracks ?? [], connectedDevice: ipods.first)
                SyncSelectionController.shared.updateLibrary(portableLibrary)
                #if canImport(AppKitBackend)
                configureMetadataEditor()
                #endif
            }
            ApplicationLifecycle.shared.savePreferences = { try await flushPreferences() }
            ApplicationLifecycle.shared.beforeExit = {
                MusicTransfer.shared.acceptingDrops = false
                defer { MusicTransfer.shared.acceptingDrops = true }
                try await flushPreferences()
                await SubscriptionController.shared.finishAndCheckpointBeforeQuit()
                await ShareController.shared.shutdown()
                await MusicTransfer.shared.finishActiveTransfers()
                await PluginController.shared.registry?.shutdownAll(timeoutSeconds: 2.0)
                try await flushPreferences()
                await PlaybackController.shared.prepareForExit()
                await TemporaryCacheController.shared.exitCleanup()
            }
            SubscriptionController.shared.observe("main") {
                subscriptionRevision += 1
                if let msg = SubscriptionController.shared.corruptSubscriptionsNotice {
                    SubscriptionController.shared.dismissCorruptNotice()
                    ejectError = msg
                }
            }
            #if canImport(AppKitBackend)
            installSubscriptionPasteMonitor()
            #endif
            MusicTransfer.shared.beforeTransfer = { _ in try await flushPreferences() }
            MusicTransfer.shared.onPodcastResult = { PodcastController.shared.apply($0) }
            PodcastController.shared.onChange = { podcastRevision += 1 }
            ArtistPhotoController.shared.onChange = { applyArtistPhotos() }
            PodcastController.shared.onError = { transferStatus = $0 }
            PodcastController.shared.onStatus = { transferStatus = $0 }
            MusicTransfer.shared.onActivityChanged = { busyDevices = $0 }
            MusicTransfer.shared.onStatus = { transferStatus = $0 }
            MusicTransfer.shared.onDeviceFinished = { device in
                DevicePageCache.shared.invalidate(device)
                contentRevision += 1
            }
            MusicTransfer.shared.onDrop = { ids, name in
                guard let device = ipod(named: name), let loaded = portableLibrary else { return false }
                // What is dragged is songs, audiobook chapters or podcast episodes: all rows of the same table.
                let dropped = ids.compactMap(UUID.init(uuidString:))
                let episodes = Set(dropped).intersection(PodcastController.shared.episodeIDs)
                let tracks = dropped.filter { !episodes.contains($0) }
                if !tracks.isEmpty { MusicTransfer.shared.enqueue(ids: tracks, device: device, loaded: loaded) }
                if !episodes.isEmpty {
                    Task {
                        let shows = await PodcastController.shared.shows(forDropped: episodes)
                        if shows.isEmpty { transferStatus = "None of those episodes could be downloaded." }
                        else { MusicTransfer.shared.enqueuePodcasts(shows: shows, device: device, loaded: loaded) }
                    }
                }
                return true
            }
            if ProcessInfo.processInfo.environment["IPPM_PREVIEW_LIBRARY"] != nil {
                var preview = await Library.load(arguments: CommandLine.arguments, log: log)
                if let path = ProcessInfo.processInfo.environment["IPPM_PREVIEW_ARTWORK"] {
                    preview.artworkFolder = URL(fileURLWithPath: path)
                }
                library = preview
                #if canImport(AppKitBackend)
                configureMetadataEditor()
                #endif
                if let page = ProcessInfo.processInfo.environment["IPPM_PREVIEW_PAGE"],
                   let item = SidebarItem(persistentName: page) {
                    if item == .artists {
                        selection = .music
                        mode = .byArtist
                        if let first = preview.artists.first?.id { selectedArtists = [first] }
                    } else {
                        selection = item
                        if item == .music { mode = .allSongs }
                    }
                }
                LaunchReadiness.shared.mark(.library)
                return
            }
            if ProcessInfo.processInfo.environment["IPPM_BENCH_VIEWS"] != nil {
                await loadPortable(refresh: false)
                LaunchReadiness.shared.mark(.library)
                await benchLoadedViews()
            } else if ProcessInfo.processInfo.environment["IPPM_BENCH"] != nil {
                library = await Library.load(arguments: CommandLine.arguments, log: log)
                LaunchReadiness.shared.mark(.library)
                await benchSidebar()
            } else {
                await loadPortable(refresh: false)
                LaunchReadiness.shared.mark(.library)
                if ProcessInfo.processInfo.environment["IPPM_CHECK_PREF_EXIT"] != nil {
                    await checkPreferencesOnExit()
                    return
                }
                await loadPortable(refresh: true)
            }
        }
        .task {
            await watchIPods { found in
                let isInitialDiscovery = !didReceiveInitialDevices
                let names = found.map(\.id)
                ConnectedDeviceTitles.names = Dictionary(found.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
                if names != devices { log("[app] iPods: \(names.isEmpty ? "none" : names.joined(separator: ", "))") }
                // As in the app: show an iPod as it's plugged in; back to Music when the shown one leaves.
                let additions = found.filter { d in !ipods.contains { $0.id == d.id && $0.mountPoint == d.mountPoint } }
                let added = additions.first
                if !additions.isEmpty { Task { await DevicePageCache.shared.prefetch(additions) } }
                for removed in ipods where !found.contains(where: { $0.id == removed.id && $0.mountPoint == removed.mountPoint }) {
                    MusicTransfer.shared.cancel(removed)
                    DevicePageCache.shared.forget(removed)
                }
                ipods = found
                devices = names
                let preferredDeviceID: String? = { if case .device(let id) = selection { return id }; return nil }()
                SyncSelectionController.shared.setConnectedDevices(found, preferredDeviceID: preferredDeviceID)
                if let tracks = portableLibrary?.cache.tracks {
                    ShareController.shared.update(tracks: tracks, connectedDevice: found.first)
                }
                if let added {
                    // `IPPM_SELECT_MUSIC=1`: stays on Music, to look at its page and sidebar.
                    selection = ProcessInfo.processInfo.environment["IPPM_SELECT_MUSIC"] != nil ? .music : .device(added.id)
                } else if case .device(let name) = selection, !names.contains(name) {
                    selection = .music
                }
                if isInitialDiscovery {
                    // The iPod the app was launched from, else the one the first page shows: the
                    // page opens on it, with its snapshot and icon ready before anything appears.
                    let launchRoot = PortableRoot.url.map(FileOps.canonicalPath)
                    let launchDevice = found.first { launchRoot == FileOps.canonicalPath($0.mountPoint) } ?? added
                    // `IPPM_SELECT_MUSIC=1` keeps Music, to look at its page.
                    let opensOnDevice = launchDevice != nil && ProcessInfo.processInfo.environment["IPPM_SELECT_MUSIC"] == nil
                    launchedOnDevice = opensOnDevice
                    if opensOnDevice, let launchDevice { selection = .device(launchDevice.id) }
                    Task {
                        #if canImport(AppKitBackend)
                        if let launchDevice {
                            let icon = await MacVolumeIconLoader.shared.image(for: launchDevice)
                            MacLaunchTransition.shared.setIcon(icon)
                        } else {
                            MacLaunchTransition.shared.setIcon(nil)
                        }
                        #endif
                        if let launchDevice { _ = await DevicePageCache.shared.load(launchDevice) }
                        LaunchReadiness.shared.mark(.device)
                    }
                    // Let the first device list commit without motion. Later mount notifications animate.
                    DispatchQueue.main.async { didReceiveInitialDevices = true }
                }
            }
        }
        .task(id: deviceBenchmarkReady) {
            guard deviceBenchmarkReady, !didBenchDevices else { return }
            didBenchDevices = true
            await benchDevicePages()
        }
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
        .alert($ejectError) {}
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
            Button("Verify on YouTube…") {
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

    func startPlayback(_ row: TrackRow, displayed: [TrackRow], library: Library) {
        PlayerArtwork.folder = library.artworkFolder
        PlaybackController.shared.start(row, in: displayed)
    }

    private func recordPlaybackSource(_ rows: [TrackRow]) {
        #if canImport(AppKitBackend)
        let origin = selection, originMode = mode, album = selectedAlbumID, artists = selectedArtists, shelves = browseSelections, show = selectedShowID
        PlayerDisplayController.shared.registerSource(rows.map(\.id)) { id in
            guard PlayerDisplayController.shared.canReveal(id) else { return }
            selection = origin; mode = originMode; selectedAlbumID = album; selectedArtists = artists; browseSelections = shelves
            if origin == .podcasts || origin == .recentPodcasts { selectedShowID = show; addingPodcast = false }
            search = ""; selectedSongIDs = [id]
            NativePlaybackReveal.request(id, kind: origin.isAlbumGrid ? .album : (origin == .music && originMode == .byArtist) || origin.albumShelf != nil ? .artist : .table)
            playbackRevealRevision &+= 1
        }
        #endif
    }

    /// Opt-in integration check: stage changes and close in the same event turn, before debounce.
    private func checkPreferencesOnExit() async {
        guard let loaded = portableLibrary,
              let device = await Task.detached(priority: .utility, operation: { PortableRoot.simulatedIPod(besides: []) }).value,
              device.sysInfo["pszSerialNumber"] == "TEST0000000" else { log("FAIL: exit check requires a simulated iPod"); return }
        mode = .byArtist
        PortablePreferences.shared.stageMusicMode(MusicMode.byArtist.rawValue, store: loaded.store)
        var options = DeviceOptions()
        options.syncPodcasts = false; options.useAlbumArtistForGrouping = false
        DevicePageCache.shared.stage(options, for: device)
        log("[check] preferences staged; closing before debounce")
        #if canImport(AppKitBackend)
            NSApplication.shared.terminate(nil)
        #else
            performWindowAction(.close)
        #endif
    }

    func flushPreferences() async throws {
        try await session.flush()
        #if canImport(AppKitBackend)
        if settingsLoaded, let store = portableLibrary?.store, let frame = MacChrome.shared.windowFrameToSave() {
            try await Task.detached(priority: .utility) { try store.saveWindowFrame(frame) }.value
        }
        #endif
        if settingsLoaded, let store = portableLibrary?.store, let mode {
            PortablePreferences.shared.stageMusicMode(mode.rawValue, store: store)
            if let tab = navigationSelection.wrappedValue.persistentName, let section = navigationSelection.wrappedValue.media?.persistentName {
                PortablePreferences.shared.stageLastTab(tab, store: store)
                PortablePreferences.shared.stageSectionTab(tab, section: section, store: store)
            }
        }
        try await PortablePreferences.shared.flush()
        try await PodcastController.shared.flush()
        await PhotoChoices.shared.flush()
        try await SyncSelectionController.shared.flush()
        try await DevicePageCache.shared.flushAll()
    }

    /// Puts the Deezer photos on the artists: a new array, so the artist list reloads.
    func applyArtistPhotos() {
        guard var current = library else { return }
        current.artists = current.artists.map { artist in
            var artist = artist
            artist.photo = ArtistPhotoController.shared.url(for: artist.id) ?? artist.cover
            return artist
        }
        current.shelfBrowse = current.shelfBrowse.mapValues { $0.withPhotos { ArtistPhotoController.shared.url(for: $0.id) ?? $0.cover } }
        library = current
    }

    @State var mode: MusicMode? = .allSongs
    @State var search = ""
    @State var selectedArtists: Set<String> = [NamedGroup.allArtistsID]
    /// The selected group of each other Browse view (Soundtracks, Classical), by page name.
    @State var browseSelections: [String: Set<String>] = [:]
    @State var artistSelection = ArtistSelectionCache()

    @State var searchCache = SearchCache()
}
