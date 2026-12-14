#if canImport(AppKit)
import AppKit
import AppLogic
import PluginKit

/// Adds "Settings…" ⌘, to the application menu, under "About". The backend rebuilds the whole menu bar
/// whenever the scene refreshes, so the item is put back each time the main menu is replaced.
@MainActor
final class AppMenuMac: NSObject, NSMenuItemValidation {
    static let shared = AppMenuMac()
    private var observation: NSKeyValueObservation?
    private var pluginObservation: ChangeObservation?
    private var windowObserver: NSObjectProtocol?
    private var playlistCommands: [PluginPlaylistCommand] = []

    func install() {
        guard observation == nil else { return }
        observation = NSApplication.shared.observe(\.mainMenu, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateMenus() }
        }
        pluginObservation = AppModel.shared.plugins.didChange.observe { [weak self] in
            guard let self else { return }
            let commands = AppModel.shared.plugins.playlistCommands
            guard self.playlistCommands != commands else { return }
            self.playlistCommands = commands
            self.addFileMenuItems()
        }
        windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.addFileMenuItems()
                self?.addViewMenu()
                self?.addTrackMenu()
            }
        }
    }

    private func updateMenus() {
        addPlaybackMenu()
        addSettingsItem()
        addFileMenuItems()
        addViewMenu()
        addTrackMenu()
    }

    private func addPlaybackMenu() {
        guard let menu = NSApp.mainMenu, !menu.items.contains(where: { $0.title == "Controls" }) else { return }
        let root = NSMenuItem(title: "Controls", action: nil, keyEquivalent: "")
        let controls = NSMenu(title: "Controls")
        for (title, action) in [("Play/Pause", #selector(playPause)), ("Previous", #selector(previousTrack)), ("Next", #selector(nextTrack)), ("Stop", #selector(stopPlayback)), ("Shuffle", #selector(shufflePlayback)), ("Repeat", #selector(repeatPlayback))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; controls.addItem(item)
        }
        root.submenu = controls; menu.addItem(root)
    }
    @objc private func playPause() {
        if AppModel.shared.playback.track == nil { MacChrome.shared.startSelectionPlayback() }
        else { AppModel.shared.playback.requestTransportAnimation(); AppModel.shared.playback.toggle() }
    }
    @objc private func previousTrack() { AppModel.shared.playback.previous() }
    @objc private func nextTrack() { AppModel.shared.playback.next() }
    @objc private func stopPlayback() { AppModel.shared.playback.close() }
    @objc private func shufflePlayback() { AppModel.shared.playback.toggleShuffle() }
    @objc private func repeatPlayback() { AppModel.shared.playback.cycleRepeat() }

    private func addFileMenuItems() {
        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = mainMenu.items.first(where: { $0.title == "File" || $0.submenu?.title == "File" })?.submenu else { return }
        if !fileMenu.items.contains(where: { $0.action == #selector(newPlaylist(_:)) }) {
            let playlistItem = NSMenuItem(title: "New Playlist", action: #selector(newPlaylist(_:)), keyEquivalent: "n")
            playlistItem.keyEquivalentModifierMask = [.command]
            playlistItem.target = self
            let folderItem = NSMenuItem(title: "New Folder", action: #selector(newPlaylistFolder(_:)), keyEquivalent: "N")
            folderItem.keyEquivalentModifierMask = [.command, .shift]
            folderItem.target = self
            let subscriptionItem = NSMenuItem(title: "New Subscription…", action: #selector(newSubscription(_:)), keyEquivalent: "n")
            subscriptionItem.keyEquivalentModifierMask = [.command, .option]
            subscriptionItem.target = self
            let importPlaylistsItem = NSMenuItem(title: "Import Playlists from Account…", action: #selector(importRemotePlaylists(_:)), keyEquivalent: "")
            importPlaylistsItem.target = self
            fileMenu.insertItem(playlistItem, at: 0)
            fileMenu.insertItem(folderItem, at: 1)
            fileMenu.insertItem(subscriptionItem, at: 2)
            fileMenu.insertItem(importPlaylistsItem, at: 3)
            if fileMenu.items.count > 4 {
                fileMenu.insertItem(.separator(), at: 4)
            }
        }
        for item in fileMenu.items where item.action == #selector(newRemotePlaylist(_:)) {
            fileMenu.removeItem(item)
        }
        for (offset, command) in AppModel.shared.plugins.playlistCommands.enumerated() {
            let item = NSMenuItem(title: command.title, action: #selector(newRemotePlaylist(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.pluginID
            fileMenu.insertItem(item, at: 4 + offset)
        }
    }

    private func addTrackMenu() {
        guard let mainMenu = NSApp.mainMenu,
              !mainMenu.items.contains(where: { $0.title == "Track" || $0.submenu?.title == "Track" }) else { return }

        let root = NSMenuItem(title: "Track", action: nil, keyEquivalent: "")
        let trackMenu = NSMenu(title: "Track")

        let infoItem = NSMenuItem(title: "Get Info", action: #selector(openTrackInfo(_:)), keyEquivalent: "i")
        infoItem.keyEquivalentModifierMask = [.command]
        infoItem.target = self
        trackMenu.addItem(infoItem)

        let fetchItem = NSMenuItem(title: "Fetch Metadata & Album Art", action: #selector(fetchTrackMetadata(_:)), keyEquivalent: "")
        fetchItem.target = self
        trackMenu.addItem(fetchItem)

        trackMenu.addItem(.separator())

        let favItem = NSMenuItem(title: "Favorite", action: #selector(toggleTrackFavorite(_:)), keyEquivalent: "")
        favItem.target = self
        trackMenu.addItem(favItem)

        trackMenu.addItem(.separator())

        let playNextItem = NSMenuItem(title: "Play Next", action: #selector(playNextSelected(_:)), keyEquivalent: "")
        playNextItem.target = self
        trackMenu.addItem(playNextItem)

        let queueItem = NSMenuItem(title: "Add to Queue", action: #selector(addToQueueSelected(_:)), keyEquivalent: "")
        queueItem.target = self
        trackMenu.addItem(queueItem)

        trackMenu.addItem(.separator())

        let revealItem = NSMenuItem(title: "Show in Finder", action: #selector(revealTrackInFinder(_:)), keyEquivalent: "r")
        revealItem.keyEquivalentModifierMask = [.command, .shift]
        revealItem.target = self
        trackMenu.addItem(revealItem)

        root.submenu = trackMenu
        let insertIndex: Int
        if let editIdx = mainMenu.items.firstIndex(where: { $0.title == "Edit" || $0.submenu?.title == "Edit" }) {
            insertIndex = editIdx + 1
        } else if let viewIdx = mainMenu.items.firstIndex(where: { $0.title == "View" || $0.submenu?.title == "View" }) {
            insertIndex = viewIdx
        } else if let controlsIdx = mainMenu.items.firstIndex(where: { $0.title == "Controls" }) {
            insertIndex = controlsIdx
        } else {
            insertIndex = mainMenu.items.count
        }
        mainMenu.insertItem(root, at: insertIndex)
    }

    private func addSettingsItem() {
        guard let menu = NSApp.mainMenu?.items.first?.submenu else { return }
        // The backend names the items after the process ("iPodProMaxApp").
        let process = ProcessInfo.processInfo.processName
        for item in menu.items where item.title.hasSuffix(process) {
            item.title = item.title.replacingOccurrences(of: process, with: "iPod Pro Max")
        }
        guard
              !menu.items.contains(where: { $0.action == #selector(openSettings(_:)) }),
              let about = menu.items.firstIndex(where: { $0.title.hasPrefix("About") }) else { return }
        let item = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        item.target = self
        menu.insertItem(.separator(), at: about + 1)
        menu.insertItem(item, at: about + 2)
    }

    private func addViewMenu() {
        guard let mainMenu = NSApp.mainMenu,
              let viewMenu = mainMenu.items.first(where: { $0.title == "View" || $0.submenu?.title == "View" })?.submenu,
              !viewMenu.items.contains(where: { $0.action == #selector(toggleSidebar(_:)) }) else { return }
        let sidebarItem = NSMenuItem(
            title: MacChrome.shared.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar",
            action: #selector(toggleSidebar(_:)),
            keyEquivalent: "s"
        )
        sidebarItem.keyEquivalentModifierMask = [.command, .control]
        sidebarItem.target = self
        viewMenu.insertItem(sidebarItem, at: 0)
        if viewMenu.items.count > 1 {
            viewMenu.insertItem(.separator(), at: 1)
        }
    }

    @objc private func openSettings(_ sender: Any?) { AppCommands.openSettings?() }
    @objc private func openTrackInfo(_ sender: Any?) { AppCommands.openTrackInfo?() }
    @objc private func fetchTrackMetadata(_ sender: Any?) { AppModel.shared.selected.fillMissingMetadata() }
    @objc private func toggleTrackFavorite(_ sender: Any?) { AppModel.shared.selected.toggleFavorite() }
    @objc private func playNextSelected(_ sender: Any?) { AppModel.shared.selected.enqueue(next: true) }
    @objc private func addToQueueSelected(_ sender: Any?) { AppModel.shared.selected.enqueue(next: false) }
    @objc private func revealTrackInFinder(_ sender: Any?) {
        let files = AppModel.shared.selected.files
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }
    @objc private func toggleSidebar(_ sender: Any?) { MacChrome.shared.toggleSidebar() }
    @objc private func newPlaylist(_ sender: Any?) { AppModel.shared.playlists.create(isFolder: false) }
    @objc private func newPlaylistFolder(_ sender: Any?) { AppModel.shared.playlists.create(isFolder: true) }
    @objc private func newSubscription(_ sender: Any?) { AppCommands.newSubscription?("") }
    @objc private func importRemotePlaylists(_ sender: Any?) { AppCommands.importRemotePlaylists?() }
    @objc private func newRemotePlaylist(_ sender: NSMenuItem) {
        guard let pluginID = sender.representedObject as? String else { return }
        AppCommands.newRemotePlaylist?(pluginID)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let playback = AppModel.shared.playback
        if item.action == #selector(playPause) { item.title = playback.playing ? "Pause" : "Play"; return playback.track != nil || MacChrome.shared.canStartSelectionPlayback }
        if item.action == #selector(shufflePlayback) { item.state = playback.shuffled ? .on : .off; return true }
        if item.action == #selector(repeatPlayback) { item.title = "Repeat: " + (playback.repeatMode == .off ? "Off" : playback.repeatMode == .one ? "One" : "All"); return true }
        if item.action == #selector(nextTrack) || item.action == #selector(previousTrack) || item.action == #selector(stopPlayback) { return playback.track != nil }
        if item.action == #selector(openSettings(_:)) {
            return AppCommands.openSettings != nil
        }
        if item.action == #selector(openTrackInfo(_:)) {
            return AppCommands.canOpenTrackInfo?() ?? false
        }
        if item.action == #selector(fetchTrackMetadata(_:)) {
            return AppCommands.canOpenTrackInfo?() ?? false
        }
        if item.action == #selector(toggleTrackFavorite(_:)) {
            item.state = AppModel.shared.selected.areFavorites ? .on : .off
            return AppCommands.canOpenTrackInfo?() ?? false
        }
        if item.action == #selector(playNextSelected(_:)) || item.action == #selector(addToQueueSelected(_:)) {
            return AppModel.shared.selected.canPlay
        }
        if item.action == #selector(revealTrackInFinder(_:)) {
            return AppModel.shared.selected.canPlay
        }
        if item.action == #selector(newPlaylist(_:)) || item.action == #selector(newPlaylistFolder(_:)) {
            return AppModel.shared.session.loaded != nil
        }
        if item.action == #selector(newSubscription(_:)) {
            return AppCommands.newSubscription != nil
        }
        if item.action == #selector(importRemotePlaylists(_:)) {
            return AppCommands.importRemotePlaylists != nil
        }
        if item.action == #selector(newRemotePlaylist(_:)) {
            return AppCommands.newRemotePlaylist != nil
        }
        if item.action == #selector(toggleSidebar(_:)) {
            item.title = MacChrome.shared.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar"
            return MacChrome.shared.isSidebarAvailable
        }
        return true
    }
}
#endif
