#if APP_CHECKS
import AppLogic
import Foundation
import iPodKit
import LibraryKit
import SwiftCrossUI
#if canImport(AppKitBackend)
import AppKit
#endif

/// What the app runs instead of its normal launch when an `IPPM_*` variable asks for it. Compiled in
/// development builds only (`APP_CHECKS` in Package.swift). Each function says whether it took over.
extension ContentView {
    /// Checks that need no library; most end the process themselves.
    func runStandaloneChecks() async -> Bool {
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
            return true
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
        return false
    }

    /// Another library in place of the user's: a preview, or the bench library.
    func runWithReplacedLibrary() async -> Bool {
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
            return true
        }
        if ProcessInfo.processInfo.environment["IPPM_BENCH_VIEWS"] == nil, ProcessInfo.processInfo.environment["IPPM_BENCH"] != nil {
            library = await Library.load(arguments: CommandLine.arguments, log: log)
            LaunchReadiness.shared.mark(.library)
            await benchSidebar()
            return true
        }
        return false
    }

    /// Runs once the user's own library shows.
    func runChecksOnLoadedLibrary() async -> Bool {
        if ProcessInfo.processInfo.environment["IPPM_BENCH_VIEWS"] != nil {
            await benchLoadedViews()
            return true
        }
        if ProcessInfo.processInfo.environment["IPPM_CHECK_PREF_EXIT"] != nil {
            await checkPreferencesOnExit()
            return true
        }
        return false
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
}
#endif
