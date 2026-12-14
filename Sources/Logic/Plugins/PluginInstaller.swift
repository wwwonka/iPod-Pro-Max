import Foundation
import PluginKit

/// Adds and removes plug-ins: `.ippmplugin` packages, reviewed by the user first, and the unpacked
/// folders of Developer Mode (`PLG-13`, `PLG-14`).
@MainActor
public final class PluginInstaller {
    /// The package the user is asked about.
    public private(set) var review: PluginInstallReview?
    public private(set) var isInstalling = false
    public private(set) var problem: String?
    /// The Settings window shows the review instead of the main one.
    public var isReviewedInSettings = false

    /// The plug-ins on disk changed.
    var onChanged: () -> Void = {}

    private let plugins: InstalledPlugins

    init(plugins: InstalledPlugins) { self.plugins = plugins }

    // MARK: Packages

    /// Checks a package, then shows what it is in `review`.
    public func open(_ package: URL) {
        Task {
            let checked = await Task.detached(priority: .userInitiated) { Result { try PluginPackage.verify(packageURL: package) } }.value
            let running = await (try? checked.get()).flatMap { plugins.runtime($0.manifest.id) }?.isRunning() ?? false
            review = PluginSetup.reviewInstall(fileURL: package, verification: checked, installedPlugins: plugins.all, isInUse: running)
            plugins.didChange.send()
        }
    }

    public func confirm() {
        guard let package = review?.verified, let registry = plugins.registry else {
            review = nil
            plugins.didChange.send()
            return
        }
        isInstalling = true
        problem = nil
        plugins.didChange.send()
        Task {
            let failure: Error?
            do { _ = try await registry.install(package: package); failure = nil } catch { failure = error }
            isInstalling = false
            problem = failure?.localizedDescription
            if failure == nil { review = nil }
            plugins.didChange.send()
            if failure == nil { onChanged() }
        }
    }

    public func cancel() {
        guard !isInstalling else { return }
        review = nil
        problem = nil
        plugins.didChange.send()
    }

    public func uninstall(_ pluginID: String, deletingSettings: Bool) {
        Task {
            try? await plugins.registry?.uninstall(pluginID: pluginID, deleteSettings: deletingSettings)
            onChanged()
        }
    }

    // MARK: Unpacked folders

    public func loadUnpacked(_ folder: URL) {
        let path = folder.path
        Task {
            await plugins.updateHost { host in
                if host.unpackedPlugins?.contains(path) != true { host.unpackedPlugins = (host.unpackedPlugins ?? []) + [path] }
            }.value
            onChanged()
        }
    }

    public func reloadUnpacked(_ plugin: DiscoveredPlugin) {
        Task {
            await plugins.runtime(plugin.id)?.shutdown(timeoutSeconds: 2)
            onChanged()
        }
    }

    public func removeUnpacked(_ plugin: DiscoveredPlugin) {
        let path = plugin.rootURL.path
        Task {
            await plugins.runtime(plugin.id)?.shutdown(timeoutSeconds: 2)
            await plugins.updateHost { host in
                let left = (host.unpackedPlugins ?? []).filter { $0 != path }
                host.unpackedPlugins = left.isEmpty ? nil : left
            }.value
            onChanged()
        }
    }
}
