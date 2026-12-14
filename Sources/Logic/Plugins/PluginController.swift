import Foundation
import LibraryKit
import MediaKit
import PluginKit
import SubscriptionKit

/// The plug-ins on the iPod: finding them, turning them on and running them. What they declare has
/// its own place: `settings`, `accounts`, `downloads`; `installer` adds and removes them, and
/// `logs` shows what they write in Developer Mode.
///
/// Event-driven only: no timer, no polling. Disk work runs off the main actor.
@MainActor
public final class PluginController {
    public let settings: PluginSettings
    public let accounts: ServiceAccounts
    public let downloads: DownloadPreferences
    public let installer: PluginInstaller
    public let logs: PluginLogs
    public var didChange: ChangeSignal { installed.didChange }

    public private(set) var developerMode = false
    /// The services that can make a playlist, for the menus.
    public private(set) var playlistCommands: [PluginPlaylistCommand] = []

    /// What is shared with others may change: a plug-in that shares was turned on, off or set up.
    var onSharingChanged: () -> Void = {}

    private let installed = InstalledPlugins()
    private var runtimeStates: [String: ExternalPluginProcessState] = [:]
    private var runtimeStatuses: [String: PluginStatusUpdate] = [:]
    private var discovery: Task<Void, Never>?
    private var isStarted = false

    init() {
        settings = PluginSettings(plugins: installed)
        accounts = ServiceAccounts(plugins: installed)
        downloads = DownloadPreferences(plugins: installed)
        installer = PluginInstaller(plugins: installed)
        logs = PluginLogs(plugins: installed)
        settings.onSharingChanged = { [unowned self] in onSharingChanged() }
        installer.onChanged = { [unowned self] in discover() }
    }

    // MARK: The open library

    /// Finds the plug-ins of this library. They keep running when the same library is read again.
    func open(_ store: PortableLibraryStore) {
        if installed.registry == nil || installed.store?.data.url != store.data.url {
            installed.registry = makeRegistry(for: store)
            isStarted = false
        }
        installed.store = store
        discover()
    }

    private func makeRegistry(for store: PortableLibraryStore) -> PluginRegistry {
        let root = store.data.url.deletingLastPathComponent().deletingLastPathComponent()
        let registry = PluginRegistry(iPodRoot: root, appVersion: "0.1", onIPod: true, ffmpegPath: FFmpeg.binaryPath())
        registry.onLogEntry = { [weak self] id, entry in Task { @MainActor in self?.logs.add(entry, to: id) } }
        registry.onRuntimeStateChanged = { [weak self] id, state, status in Task { @MainActor in self?.show(state, status, of: id) } }
        registry.onAccountStatusChanged = { [weak self] id, status in Task { @MainActor in self?.accounts.received(status, from: id) } }
        return registry
    }

    private func show(_ state: ExternalPluginProcessState, _ status: PluginStatusUpdate?, of id: String) {
        runtimeStates[id] = state
        if let status { runtimeStatuses[id] = status } else if case .stopped = state { runtimeStatuses[id] = nil }
        didChange.send()
    }

    /// Looks again at what is on the disk.
    private func discover() {
        guard let store = installed.store, let registry = installed.registry else { return }
        discovery?.cancel()
        discovery = Task {
            let (preferences, host, found, settings, names) = await Task.detached(priority: .utility) {
                let host = store.currentHost()
                registry.setHostConfiguration(unpackedFolders: host?.unpackedPlugins ?? [], folderOverrides: host?.pluginFolders ?? [:])
                let found = registry.discover()
                return (store.data.read(PortableSettings.self, from: "settings.json"), host, found,
                        PluginSettings.read(found, registry: registry, host: host), ServiceAccounts.readNames(found, registry: registry))
            }.value
            guard !Task.isCancelled else { return }
            let state = registry.currentState()
            installed.all = found
            installed.enabled = Set(state.enabledIDs)
            developerMode = state.developerMode
            playlistCommands = PluginPlaylistCommand.commands(manifests: installed.inUse.compactMap(\.manifest))
            self.settings.show(settings)
            accounts.show(names: names)
            downloads.showFolder(of: host)
            for warning in settings.warnings { logs.add(PluginLogEntry(kind: .log, text: "[warning] \(warning.message)"), to: warning.pluginID) }
            if !isStarted {
                isStarted = true
                downloads.show(preferences)
                for plugin in installed.inUse where plugin.isEnabledEligible && isEnabled(plugin.id) { startSharing(plugin) }
                accounts.renewAll()
            }
            didChange.send()
        }
    }

    // MARK: Finding one

    public var plugins: [DiscoveredPlugin] { installed.all }

    /// The plug-in in use under this id: an unpacked copy replaces the installed one.
    public func plugin(_ id: String) -> DiscoveredPlugin? { installed[id] }

    public func serviceName(for pluginID: String) -> String {
        plugin(pluginID)?.manifest?.serviceDisplayName ?? pluginID.replacingOccurrences(of: "-", with: " ").capitalized
    }

    /// What finds songs to download, in the order they are tried.
    public var downloadSources: [DiscoveredPlugin] { installed.registry?.orderedEnabledResolvers() ?? [] }

    public func moveDownloadSource(from index: Int, to destination: Int) {
        guard let order = PluginSetup.movedResolverOrder(downloadSources.map(\.id), from: index, to: destination),
              (try? installed.registry?.reorderEnabledResolvers(order)) != nil else { return }
        didChange.send()
    }

    var lyricsProviders: [any LyricsLookupProvider] {
        installed.all.filter { isEnabled($0.id) && $0.manifest?.knownRoles.contains(.lyricsProvider) == true }
            .compactMap { installed.runtime($0.id) }
    }

    // MARK: On and off

    public func isEnabled(_ pluginID: String) -> Bool { installed.enabled.contains(pluginID) }

    /// What the user must accept before this plug-in is turned on.
    public func needsConsent(for plugin: DiscoveredPlugin) -> PluginConsentType? { installed.registry?.needsConsent(for: plugin) }

    /// Turns a plug-in on. The user accepted what `needsConsent` says, if anything.
    public func enable(_ plugin: DiscoveredPlugin) {
        guard let registry = installed.registry else { return }
        do {
            if let consent = needsConsent(for: plugin) { try registry.grantConsentAndEnable(pluginID: plugin.id, type: consent) }
            else { try registry.setEnabled(true, pluginID: plugin.id) }
            installed.enabled.insert(plugin.id)
            startSharing(plugin) { [weak self] in self?.onSharingChanged() }
            didChange.send()
        } catch {
            logs.add(error, to: plugin.id)
        }
    }

    public func disable(_ pluginID: String) async {
        guard let registry = installed.registry else { return }
        if let runtime = installed.runtime(pluginID) {
            await runtime.setShareLease(false)
            await runtime.shutdown(timeoutSeconds: 2)
        }
        do {
            try registry.setEnabled(false, pluginID: pluginID)
            installed.enabled.remove(pluginID)
            didChange.send()
            onSharingChanged()
        } catch {
            logs.add(error, to: pluginID)
        }
    }

    public func setDeveloperMode(_ enabled: Bool) {
        guard let registry = installed.registry, (try? registry.setDeveloperMode(enabled)) != nil else { return }
        developerMode = enabled
        didChange.send()
    }

    // MARK: Running

    /// What the plug-in is doing, and the last thing it said of it.
    public func runtime(of pluginID: String) -> (state: ExternalPluginProcessState, status: PluginStatusUpdate?) {
        (runtimeStates[pluginID] ?? .stopped, runtimeStatuses[pluginID])
    }

    public func isRunning(_ pluginID: String) async -> Bool { await installed.runtime(pluginID)?.isRunning() ?? false }

    public func restart(_ pluginID: String) async {
        await installed.runtime(pluginID)?.restart()
        show(.stopped, nil, of: pluginID)
    }

    func shutdown() async { await installed.registry?.shutdownAll(timeoutSeconds: 2) }

    // MARK: Sharing

    private func canShare(_ plugin: DiscoveredPlugin) -> Bool { plugin.manifest?.knownRoles.contains(.share) == true }

    /// Keeps a plug-in that shares the library running, so that others can reach it.
    private func startSharing(_ plugin: DiscoveredPlugin, then started: @escaping () -> Void = {}) {
        guard canShare(plugin), settings.shares(plugin.id), let runtime = installed.runtime(plugin.id) else { return }
        Task {
            await runtime.setShareLease(true)
            _ = try? await runtime.initializeOnly()
            started()
        }
    }

    /// The plug-ins that share the library now.
    var sharing: [ExternalPlugin] {
        installed.all.filter { canShare($0) && isEnabled($0.id) && $0.isEnabledEligible && settings.shares($0.id) }
            .compactMap { installed.runtime($0.id) }
    }

    /// Every plug-in able to share, whether it does or not.
    var sharers: [ExternalPlugin] { installed.all.filter(canShare).compactMap { installed.runtime($0.id) } }

    // MARK: Accounts

    private func plugins(of account: DiscoveredAccount) -> [DiscoveredPlugin] {
        installed.inUse.filter { $0.manifest?.account?.id == account.id }
    }

    /// What to ask before connecting this account. Nil when its plug-ins were all accepted.
    public func questionBeforeConnecting(_ account: DiscoveredAccount) -> Question? {
        let pending = plugins(of: account).compactMap { plugin in needsConsent(for: plugin).map { (plugin, $0) } }
        return PluginSetup.consentPrompt(account: account, pending: pending).map { Question(title: $0.title, detail: $0.message, action: "Continue") }
    }

    public enum Connection { case signIn, browser }

    /// Turns on the account's plug-ins, then signs in. The user accepted `questionBeforeConnecting`, if any.
    public func connect(_ account: DiscoveredAccount, by connection: Connection) {
        for plugin in plugins(of: account) where plugin.isEnabledEligible && (!isEnabled(plugin.id) || needsConsent(for: plugin) != nil) { enable(plugin) }
        switch connection {
        case .signIn: accounts.signIn(account.primaryPluginID)
        case .browser: accounts.importFromBrowser(account.primaryPluginID)
        }
    }

    /// Removes the plug-ins the user added for this account. The app's own stay.
    public func removeAddedPlugins(of account: DiscoveredAccount, deletingData: Bool) {
        guard let registry = installed.registry else { return }
        let all = plugins(of: account)
        Task {
            for plugin in all where !plugin.isUnpacked && !PluginManifest.isBuiltIn(plugin.id) {
                try? await registry.uninstall(pluginID: plugin.id, deleteSettings: deletingData)
            }
            for plugin in all where plugin.isUnpacked { installer.removeUnpacked(plugin) }
            if deletingData, !all.contains(where: { PluginManifest.isBuiltIn($0.id) }) { accounts.forget(account) }
            discover()
        }
    }
}

extension PluginController: OnlineServices {
    public var isReady: Bool { installed.registry != nil }
    public var downloadQuality: QualityPolicy { downloads.quality }
    public var simultaneousDownloads: Int { downloads.simultaneousCount }

    public func plugin(forPlaylistAt address: String) -> DiscoveredPlugin? {
        installed.registry?.matchPlaylistSource(for: address, includeDisabled: true)
    }

    public func service(_ pluginID: String) -> (any OnlinePlaylistService)? { installed.runtime(pluginID) }

    public func makeDownloadHost() -> (any SubscriptionPluginHost)? {
        installed.registry.map { registry in
            RegistryPluginHost(registry: registry) { [weak self] in await self?.signInAgain(to: $0, forPlaylist: nil) ?? false }
        }
    }

    public func signInAgain(to pluginID: String, forPlaylist playlistID: String?) async -> Bool {
        if await accounts.renew(pluginID, forPlaylist: playlistID) { return true }
        accounts.markExpired(pluginID)
        return false
    }
}
