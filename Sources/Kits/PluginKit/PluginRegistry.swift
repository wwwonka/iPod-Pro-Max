import Foundation

// MARK: - Persistent Registry State (Persistent Data/plugins.json)

public struct PluginsStateFile: Codable, Sendable, Equatable {
    public var version: Int = 1
    public var enabledIDs: [String] = []
    public var resolverOrder: [String] = ["soulseek", "yt-dlp"]
    public var consents: [String: [String]] = [:]
    public var developerMode: Bool = false

    public init(
        version: Int = 1,
        enabledIDs: [String] = [],
        resolverOrder: [String] = ["soulseek", "yt-dlp"],
        consents: [String: [String]] = [:],
        developerMode: Bool = false
    ) {
        self.version = version
        self.enabledIDs = enabledIDs
        self.resolverOrder = resolverOrder
        self.consents = consents
        self.developerMode = developerMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        enabledIDs = try c.decodeIfPresent([String].self, forKey: .enabledIDs) ?? []
        resolverOrder = try c.decodeIfPresent([String].self, forKey: .resolverOrder) ?? ["soulseek", "yt-dlp"]
        consents = try c.decodeIfPresent([String: [String]].self, forKey: .consents) ?? [:]
        developerMode = try c.decodeIfPresent(Bool.self, forKey: .developerMode) ?? false
    }

    public func hasConsent(pluginID: String, type: PluginConsentType) -> Bool {
        consents[pluginID]?.contains(type.rawValue) ?? false
    }

    public mutating func grantConsent(pluginID: String, type: PluginConsentType) {
        var list = consents[pluginID] ?? []
        if !list.contains(type.rawValue) {
            list.append(type.rawValue)
            consents[pluginID] = list
        }
    }
}

public final class PluginRegistry: @unchecked Sendable {
    public let iPodRoot: URL
    public let pluginsDir: URL
    public let persistentDataDir: URL
    public let pluginsStateURL: URL
    public let appVersion: String
    public let onIPod: Bool
    public let ffmpegPath: String?

    private let lock = NSLock()
    private var state = PluginsStateFile()
    private var discovered: [DiscoveredPlugin] = []
    private var runtimes: [String: ExternalPlugin] = [:]
    private var unpackedFolders: [String] = []
    private var folderOverridesByPlugin: [String: [String: String]] = [:]

    public var onLogEntry: (@Sendable (String, PluginLogEntry) -> Void)?
    public var onRuntimeStateChanged: (@Sendable (String, ExternalPluginProcessState, PluginStatusUpdate?) -> Void)?
    public var onAccountStatusChanged: (@Sendable (String, PluginAccountStatus) -> Void)?

    public init(
        iPodRoot: URL,
        appVersion: String = "0.1",
        onIPod: Bool = true,
        ffmpegPath: String? = nil
    ) {
        self.iPodRoot = iPodRoot
        let appDir = iPodRoot.appendingPathComponent("iPod Pro Max", isDirectory: true)
        self.pluginsDir = appDir.appendingPathComponent("Plug-ins", isDirectory: true)
        self.persistentDataDir = appDir.appendingPathComponent("Persistent Data", isDirectory: true)
        self.pluginsStateURL = persistentDataDir.appendingPathComponent("plugins.json")
        self.appVersion = appVersion
        self.onIPod = onIPod
        self.ffmpegPath = ffmpegPath
    }

    public func currentState() -> PluginsStateFile {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    public func allPlugins() -> [DiscoveredPlugin] {
        lock.lock(); defer { lock.unlock() }
        return discovered
    }

    public func activePlugin(id: String) -> DiscoveredPlugin? {
        lock.lock(); defer { lock.unlock() }
        return discovered.first { $0.id == id && !$0.overriddenByUnpacked }
    }

    public func runtime(for pluginID: String) -> ExternalPlugin? {
        lock.lock(); defer { lock.unlock() }
        return runtimes[pluginID]
    }

    public func settingsStore(for pluginID: String) -> PluginSettingsStore {
        PluginSettingsStore(persistentDataDir: persistentDataDir, pluginID: pluginID)
    }

    public func setHostConfiguration(
        unpackedFolders: [String],
        folderOverrides: [String: [String: String]]
    ) {
        lock.lock()
        self.unpackedFolders = unpackedFolders
        self.folderOverridesByPlugin = folderOverrides
        lock.unlock()
    }

    public func folderOverrides(for pluginID: String) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return folderOverridesByPlugin[pluginID] ?? [:]
    }

    /// Reads `plugins.json` (with `.bak` fallback; resets to all-disabled on double corruption)
    /// and scans `Plug-ins/` + unpacked folders on disk. Call off the main actor.
    @discardableResult
    public func discover(platform: PluginPlatform = .current) -> [DiscoveredPlugin] {
        let loadedState = SafeStorage.readWithBackup(PluginsStateFile.self, from: pluginsStateURL) ?? PluginsStateFile()

        lock.lock()
        let unpacked = self.unpackedFolders
        lock.unlock()

        let all = PluginDiscovery.scan(installedAt: pluginsDir, unpacked: unpacked, platform: platform)
        var newRuntimes: [String: ExternalPlugin] = [:]
        for plugin in all where !plugin.overriddenByUnpacked {
            guard let manifest = plugin.manifest, case .available = plugin.availability else { continue }
            if let existing = runtimes[plugin.id],
               existing.rootURL == plugin.rootURL,
               existing.manifest == manifest,
               existing.executableURL == plugin.executableURL {
                newRuntimes[plugin.id] = existing
            } else {
                newRuntimes[plugin.id] = makeRuntime(for: plugin, manifest: manifest)
            }
        }

        // Keep resolverOrder synced with available resolver plug-ins while preserving disabled spots
        var updatedState = loadedState
        for plugin in all where !plugin.overriddenByUnpacked {
            if let roles = plugin.manifest?.knownRoles, roles.contains(.resolver),
               !updatedState.resolverOrder.contains(plugin.id) {
                updatedState.resolverOrder.append(plugin.id)
            }
        }

        lock.lock()
        self.state = updatedState
        self.discovered = all
        self.runtimes = newRuntimes
        lock.unlock()

        for plugin in all {
            for w in plugin.warnings {
                onLogEntry?(plugin.id, PluginLogEntry(kind: .log, text: "[warning] \(w)"))
            }
            if let badgeErr = plugin.badgeError {
                onLogEntry?(plugin.id, PluginLogEntry(kind: .error, text: "Invalid badge SVG: \(badgeErr)"))
            }
        }
        return all
    }

    /// The settings a plug-in is given: the user's and, when they allow it, the session of the
    /// account it borrows. Reads the disk.
    public func settings(for manifest: PluginManifest) -> [String: JSONValue] {
        settingsStore(for: manifest.id).settingsForRuntime(
            manifest: manifest,
            folderOverrides: folderOverrides(for: manifest.id),
            accountStore: accountStore()
        ) { [weak self] warning in
            self?.onLogEntry?(manifest.id, PluginLogEntry(kind: .log, text: "[warning] \(warning)"))
        }
    }

    private func makeRuntime(for plugin: DiscoveredPlugin, manifest: PluginManifest) -> ExternalPlugin {
        let store = settingsStore(for: plugin.id)
        let hostCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let cacheDir = hostCaches.appendingPathComponent("iPodProMax/Plug-ins/\(plugin.id)", isDirectory: true)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("iPodProMax/Plug-ins/\(plugin.id)", isDirectory: true)
        let paths = PluginPaths(
            data: store.dataDirURL.path,
            cache: cacheDir.path,
            temp: tempDir.path,
            ffmpeg: ffmpegPath
        )

        return ExternalPlugin(
            manifest: manifest,
            rootURL: plugin.rootURL,
            executableURL: plugin.executableURL,
            hostInfo: .current(appVersion: appVersion, onIPod: onIPod),
            paths: paths,
            settingsProvider: { [weak self] in
                guard let self else { return [:] }
                return self.settings(for: manifest)
            },
            onStateChanged: { [weak self] procState, status in
                self?.onRuntimeStateChanged?(plugin.id, procState, status)
            },
            onLogLine: { [weak self] entry in
                self?.onLogEntry?(plugin.id, entry)
            },
            onAccountStatus: { [weak self] accStatus in
                if let name = accStatus.displayName {
                    try? store.setCachedAccountDisplayName(name)
                } else if accStatus.status == "signedOut" {
                    try? store.setCachedAccountDisplayName(nil)
                }
                self?.onAccountStatusChanged?(plugin.id, accStatus)
            }
        )
    }

    public static func inspectPluginFolder(
        _ folderURL: URL,
        isUnpacked: Bool,
        platform: PluginPlatform = .current
    ) -> DiscoveredPlugin {
        PluginDiscovery.inspect(folderURL, isUnpacked: isUnpacked, platform: platform)
    }

    // MARK: - Enable / Consent / Resolver Order

    public func isEnabled(_ pluginID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return state.enabledIDs.contains(pluginID)
    }

    public func needsConsent(for plugin: DiscoveredPlugin) -> PluginConsentType? {
        guard let consent = plugin.manifest?.requiresConsent else { return nil }
        lock.lock(); defer { lock.unlock() }
        return state.hasConsent(pluginID: plugin.id, type: consent) ? nil : consent
    }

    public func grantConsentAndEnable(pluginID: String, type: PluginConsentType) throws {
        try mutateState { s in
            s.grantConsent(pluginID: pluginID, type: type)
            if !s.enabledIDs.contains(pluginID) {
                s.enabledIDs.append(pluginID)
            }
        }
    }

    public func setEnabled(_ enabled: Bool, pluginID: String) throws {
        try mutateState { s in
            if enabled {
                if !s.enabledIDs.contains(pluginID) {
                    s.enabledIDs.append(pluginID)
                }
            } else {
                s.enabledIDs.removeAll { $0 == pluginID }
            }
        }
    }

    public func setDeveloperMode(_ enabled: Bool) throws {
        try mutateState { s in
            s.developerMode = enabled
        }
    }

    /// Enabled plug-ins that implement `resolver`, sorted according to `resolverOrder`.
    public func orderedEnabledResolvers() -> [DiscoveredPlugin] {
        lock.lock()
        let currentState = self.state
        let currentPlugins = self.discovered
        lock.unlock()

        let activeResolvers = currentPlugins.filter { plugin in
            !plugin.overriddenByUnpacked
                && plugin.isEnabledEligible
                && currentState.enabledIDs.contains(plugin.id)
                && (plugin.manifest?.knownRoles.contains(.resolver) ?? false)
        }
        var byID = Dictionary(uniqueKeysWithValues: activeResolvers.map { ($0.id, $0) })
        var ordered: [DiscoveredPlugin] = []
        for id in currentState.resolverOrder {
            if let match = byID.removeValue(forKey: id) {
                ordered.append(match)
            }
        }
        for plugin in activeResolvers where byID[plugin.id] != nil {
            ordered.append(plugin)
        }
        return ordered
    }

    /// Updates the order of currently enabled resolvers while keeping disabled resolvers' slots intact.
    public func reorderEnabledResolvers(_ newEnabledOrder: [String]) throws {
        try mutateState { s in
            let enabledSet = Set(newEnabledOrder)
            var result: [String] = []
            var queue = newEnabledOrder
            for existing in s.resolverOrder {
                if enabledSet.contains(existing) {
                    if !queue.isEmpty {
                        result.append(queue.removeFirst())
                    }
                } else {
                    result.append(existing)
                }
            }
            for remaining in queue where !result.contains(remaining) {
                result.append(remaining)
            }
            s.resolverOrder = result
        }
    }

    /// Matches a pasted URL against `urlPatterns` of `playlistSource` plug-ins (without launching processes).
    /// Returns the first match in alphabetical order of `id` (logging a warning if multiple match).
    public func matchPlaylistSource(for urlString: String, includeDisabled: Bool = false) -> DiscoveredPlugin? {
        lock.lock()
        let enabledSet = Set(state.enabledIDs)
        let candidates = discovered.filter { plugin in
            guard !plugin.overriddenByUnpacked,
                  let manifest = plugin.manifest,
                  manifest.knownRoles.contains(.playlistSource) else { return false }
            if !includeDisabled && !enabledSet.contains(plugin.id) { return false }
            return manifest.matchesURL(urlString)
        }.sorted { $0.id < $1.id }
        lock.unlock()

        if candidates.count > 1 {
            onLogEntry?(candidates[0].id, PluginLogEntry(
                kind: .log,
                text: "[warning] Multiple playlistSource plug-ins match URL; using '\(candidates[0].id)'."
            ))
        }
        return candidates.first
    }

    public func mutateState(_ block: (inout PluginsStateFile) -> Void) throws {
        lock.lock()
        var copy = state
        block(&copy)
        lock.unlock()

        try SafeStorage.writeWithBackup(copy, to: pluginsStateURL)

        lock.lock()
        state = copy
        lock.unlock()
    }

    // MARK: - Package Installation & Removal (PLG-13)

    /// Installs or updates a verified `.ippmplugin` package atomically into `Plug-ins/<id>/`.
    public func install(
        package: VerifiedPluginPackage,
        platform: PluginPlatform = .current
    ) async throws -> DiscoveredPlugin {
        let id = package.manifest.id
        let installation = PluginInstallation(pluginsDir: pluginsDir, persistentDataDir: persistentDataDir)
        try installation.prepare(for: package)

        if let running = runtime(for: id) {
            await running.shutdown(timeoutSeconds: 5.0)
        }

        try installation.replace(with: package)

        let all = discover(platform: platform)
        guard let installed = all.first(where: { $0.id == id && !$0.isUnpacked }) else {
            throw PluginInstallError.io("Installed plug-in could not be loaded.")
        }
        return installed
    }

    public func uninstall(pluginID: String, deleteSettings: Bool, platform: PluginPlatform = .current) async throws {
        if let running = runtime(for: pluginID) {
            await running.shutdown(timeoutSeconds: 5.0)
        }
        let installation = PluginInstallation(pluginsDir: pluginsDir, persistentDataDir: persistentDataDir)
        try installation.remove(id: pluginID)
        try mutateState { s in
            s.enabledIDs.removeAll { $0 == pluginID }
            if deleteSettings {
                s.consents.removeValue(forKey: pluginID)
                s.resolverOrder.removeAll { $0 == pluginID }
            }
        }
        if deleteSettings {
            installation.removeSettings(id: pluginID)
        }
        _ = discover(platform: platform)
    }

    private func allRuntimes() -> [ExternalPlugin] {
        lock.lock(); defer { lock.unlock() }
        return Array(runtimes.values)
    }

    public func shutdownAll(timeoutSeconds: Double = 2.0) async {
        let all = allRuntimes()
        await withTaskGroup(of: Void.self) { group in
            for rt in all {
                group.addTask {
                    await rt.shutdown(timeoutSeconds: timeoutSeconds)
                }
            }
        }
    }

    public func accountStore() -> AccountStore {
        AccountStore(persistentDataDir: persistentDataDir)
    }

    public func discoveredAccounts() -> [DiscoveredAccount] {
        DiscoveredAccount.group(from: allPlugins())
    }

    public func plugins(forAccount accountID: String) -> [DiscoveredPlugin] {
        allPlugins().filter { plugin in
            !plugin.overriddenByUnpacked && plugin.manifest?.account?.id == accountID
        }
    }
}
