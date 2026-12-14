import AppLogic
import Foundation
import SwiftCrossUI
#if canImport(AppKitBackend)
    import AppKit
#endif

@main
struct IPodProMaxApp: App {
    /// Declared rather than looked up: SwiftCrossUI otherwise scans the binary for Swift Bundler's
    /// metadata at launch (byte by byte), and GTK would run as `com.example.SwiftCrossUIApp`.
    static var metadata: AppMetadata? {
        AppMetadata(identifier: appIdentifier, version: "0.1", additionalMetadata: [:])
    }

    init() {
        #if canImport(AppKitBackend)
        // First thing: the launch panel is up before anything loads.
        MainActor.assumeIsolated { MacChrome.shared.beginLaunch() }
        #endif
        MainActor.assumeIsolated { connectPlatform() }
        #if canImport(AppKitBackend)
        MainActor.assumeIsolated { AppMenuMac.shared.install() }
        #endif
    }

    /// Gives Logic what only this OS can do, before anything uses it.
    @MainActor private func connectPlatform() {
        AppModel.shared.plugins.accounts.webSignIns = .platform
        #if os(macOS)
        AppModel.shared.devices.renaming.requestApproval = DeviceRenameApprovalMac.requestApproval
        #endif
        #if canImport(AppKitBackend)
        AppModel.shared.devices.cache.onForget = { MacVolumeIconLoader.shared.remove($0.mountPoint) }
        #endif
    }

    private var initialWindowWidth: Int {
        #if canImport(AppKitBackend)
        return 1240
        #else
        return 1100
        #endif
    }

    var body: some Scene {
        WindowGroup("iPod Pro Max") {
            #if APP_CHECKS
            if let path = ProcessInfo.processInfo.environment["IPPM_CHECK_AUDIO"] {
                AudioCheckView(path: path)
            } else {
                ContentView()
            }
            #else
            ContentView()
            #endif
        }
        .defaultSize(width: initialWindowWidth, height: 700)
        .commands {
            // Merged into the system File menu by the backend.
            CommandMenu("File") {
                #if !canImport(AppKitBackend)
                // macOS has "Settings… ⌘," in the application menu (AppMenuMac) and "New Subscription… ⌥⌘N" in File menu.
                Button("Settings…") { AppCommands.openSettings?() }
                Button("New Subscription…") { AppCommands.newSubscription?("") }
                #endif
                Menu("Add to Library") {
                    Button("Local Music Folder…") { AppCommands.addMusicFolder?() }
                    Button("Local Audiobooks Folder…") { AppCommands.addAudiobooksFolder?() }
                    Menu("Local Videos Folder") {
                        // Video folders can't be imported yet.
                        Button("Movies…") {}.disabled(true)
                        Button("TV Shows…") {}.disabled(true)
                        Button("Music Videos…") {}.disabled(true)
                        Button("Web Videos…") {}.disabled(true)
                    }
                    Button("Local Photos Folder…") { AppCommands.addPhotosFolder?() }
                }
            }
        }

        // Opened on demand (⌘, / Settings…), never at launch.
        Window("Settings", id: "settings") {
            SettingsView()
        }
        .defaultSize(width: 520, height: 420)
        .windowResizability(.contentSize)

        Window("Plug-in Log", id: "plugin-log") {
            PluginLogWindowView()
        }
        .defaultSize(width: 680, height: 420)
    }
}
