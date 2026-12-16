import AppLogic
import Foundation
import LibraryKit
#if canImport(AppKitBackend)
    import AppKit
#endif

extension ContentView {
    // MARK: Choosing folders

    func configureMusic() async {
        guard !model.sources.scanning, let folder = await chooseFolder("Choose Music Folder", button: "Use Folder") else { return }
        await model.sources.open(musicFolder: folder, refresh: true)
    }

    func configureAudiobooks() async {
        guard let folder = await chooseFolder("Choose Audiobooks Folder", button: "Use Folder") else { return }
        await model.sources.open(audiobooksFolder: folder, refresh: true)
    }

    func chooseAndAdd(_ kind: SourceKind, title: String) async {
        guard let folder = await chooseFolder(title, button: "Add Folder") else { return }
        await model.sources.add(kind, folder: folder)
    }

    private func chooseFolder(_ title: String, button: String) async -> URL? {
        await chooseFile(title: title, defaultButtonLabel: button, allowSelectingFiles: false, allowSelectingDirectories: true)
    }

    // MARK: The window as it was left

    #if canImport(AppKitBackend)
    func connectWindowChrome() {
        MacChrome.shared.installContainerMask()
        MacChrome.shared.onSidebarChange = { open in
            sidebarOpen = open
            if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.sidebarOpen = open } }
        }
        MacChrome.shared.onSidebarWidth = { points in
            sidebarPoints = points
            if settingsLoaded, let store = portableLibrary?.store { PortablePreferences.shared.change(in: store) { $0.sidebarWidth = Double(points) } }
        }
    }
    #endif

    /// Gives the window, its sidebar and its columns the sizes they had.
    func restoreWindow(_ settings: PortableSettings?, store: PortableLibraryStore) async {
        gridArtworkSizes = settings?.gridArtworkSizes ?? [:]
        listWidths = settings?.listWidths ?? [:]
        let width = settings?.sidebarWidth ?? sidebarWidth
        let open = settings?.sidebarOpen ?? true
        sidebarOpen = open
        let saveOpen = { (open: Bool) in PortablePreferences.shared.change(in: store) { $0.sidebarOpen = open } }
        let saveWidth = { (width: Double) in PortablePreferences.shared.change(in: store) { $0.sidebarWidth = width } }
        #if canImport(AppKitBackend)
        let savedFrame = await Task.detached(priority: .utility) { store.windowFrame() }.value
        if let savedFrame { MacChrome.shared.restoreWindowFrame(savedFrame) }
        let actualOpen = MacChrome.shared.restoreSidebar(open: open, width: width, onChange: saveWidth)
        if actualOpen != open { saveOpen(actualOpen) }
        #elseif canImport(GtkBackend)
        GtkChrome.shared.restoreSidebar(open: open, width: width, onOpen: saveOpen, onWidth: saveWidth)
        #elseif canImport(WinUIBackend)
        WinUIChrome.shared.restoreSidebar(open: open, width: width, onOpen: saveOpen, onWidth: saveWidth)
        #endif
        settingsLoaded = true
    }

    func saveWindowFrame() async throws {
        #if canImport(AppKitBackend)
        guard settingsLoaded, let store = portableLibrary?.store, let frame = MacChrome.shared.windowFrameToSave() else { return }
        try await Task.detached(priority: .utility) { try store.saveWindowFrame(frame) }.value
        #endif
    }
}
