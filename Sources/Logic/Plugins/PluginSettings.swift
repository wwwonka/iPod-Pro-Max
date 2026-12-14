import Foundation
import LibraryKit
import PluginKit

/// The settings each plug-in declares in its manifest: their values, saved on the iPod and sent to
/// the plug-in while it runs, and its action buttons (`PLG-7`). Folders belong to this computer.
@MainActor
public final class PluginSettings {
    public struct ActionState: Equatable {
        public var running = false
        public var message: String?
        public var isError = false
    }

    var onSharingChanged: () -> Void = {}

    private let plugins: InstalledPlugins
    private var values: [String: [String: JSONValue]] = [:]
    private var folders: [String: [String: String]] = [:]
    private var missingFolders: Set<String> = []
    private var actions: [String: ActionState] = [:]
    private var waiting: [String: Task<Void, Never>] = [:]
    private var saving: Task<Void, Never>?

    init(plugins: InstalledPlugins) { self.plugins = plugins }

    private static func key(_ setting: PluginSettingDefinition, _ pluginID: String) -> String { "\(pluginID)::\(setting.key)" }

    // MARK: Reading

    public subscript(pluginID: String) -> [String: JSONValue] { values[pluginID] ?? [:] }

    /// The settings to show now: some only appear for a given value of another.
    public func shown(of plugin: DiscoveredPlugin) -> [PluginSettingDefinition] {
        let all = plugin.manifest?.settings ?? []
        guard let files = plugins.files(plugin.id) else { return all }
        return all.filter { files.isVisible($0, values: self[plugin.id]) }
    }

    /// What to show for this setting.
    public func value(of setting: PluginSettingDefinition, of pluginID: String) -> PluginSettingValue {
        let saved = self[pluginID][setting.key], key = Self.key(setting, pluginID)
        switch setting.type {
        case .bool: return .toggle(saved?.boolValue ?? setting.defaultValue?.boolValue ?? false)
        case .string: return .text(saved?.stringValue ?? setting.defaultValue?.stringValue ?? "")
        case .secret: return .secret(saved?.stringValue ?? "")
        case .int: return .number(setting.number(saved))
        case .enum: return .choice(setting.choice(saved), of: setting.options ?? [])
        case .orderedList: return .order(setting.order(saved))
        case .folder:
            return .folder(.init(path: saved?.stringValue.flatMap { $0.isEmpty ? nil : $0 }, isMissing: missingFolders.contains(key),
                                 canReset: setting.defaultValue != nil))
        case .account: return .account
        case .action: return .action(actions[key] ?? ActionState())
        case .note: return .note(setting.text ?? setting.label ?? "")
        }
    }

    /// Plug-ins that can share the library do, unless told otherwise.
    func shares(_ pluginID: String) -> Bool { self[pluginID]["share"]?.boolValue ?? true }

    // MARK: Changing

    /// The nearest number allowed, for what the user typed or a step from the number shown.
    public func set(_ number: Int, for setting: PluginSettingDefinition, of pluginID: String, now: Bool) {
        set(.int(setting.allowed(number)), for: setting, of: pluginID, now: now)
    }

    /// Moves an item of an ordered list.
    public func move(_ setting: PluginSettingDefinition, of pluginID: String, from index: Int, to destination: Int) {
        let order = setting.order(self[pluginID][setting.key]).map(\.value)
        guard let moved = PluginSetup.movedResolverOrder(order, from: index, to: destination) else { return }
        set(.array(moved.map { .string($0) }), for: setting, of: pluginID, now: true)
    }

    /// Shown at once. Typing waits for a pause before it is saved (`now: false`).
    public func set(_ value: JSONValue, for setting: PluginSettingDefinition, of pluginID: String, now: Bool) {
        values[pluginID, default: [:]][setting.key] = value
        plugins.didChange.send()
        if setting.key == "share" { onSharingChanged() }

        let key = Self.key(setting, pluginID)
        waiting[key]?.cancel()
        if now { return save(value, for: setting, of: pluginID) }
        waiting[key] = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            waiting[key] = nil
            save(value, for: setting, of: pluginID)
        }
    }

    private func save(_ value: JSONValue, for setting: PluginSettingDefinition, of pluginID: String) {
        guard let files = plugins.files(pluginID) else { return }
        if setting.isFolder, let path = value.stringValue {
            folders[pluginID, default: [:]][setting.key] = path
            let key = Self.key(setting, pluginID)
            if isMissingFolder(path) { missingFolders.insert(key) } else { missingFolders.remove(key) }
            plugins.updateHost { host in
                var all = host.pluginFolders ?? [:]
                all[pluginID, default: [:]][setting.key] = path
                host.pluginFolders = all
            }
        } else {
            // One after the other: each change rewrites the whole file.
            saving = Task.detached(priority: .utility) { [saving] in
                await saving?.value
                var saved = setting.isSecret ? files.loadSecretsDict() : files.loadSettingsDict()
                saved[setting.key] = value
                try? setting.isSecret ? files.saveSecretsDict(saved) : files.saveSettingsDict(saved)
            }
        }
        tell(pluginID)
    }

    public func resetFolder(_ setting: PluginSettingDefinition, of pluginID: String) {
        guard let files = plugins.files(pluginID) else { return }
        folders[pluginID]?[setting.key] = nil
        missingFolders.remove(Self.key(setting, pluginID))
        values[pluginID, default: [:]][setting.key] = files.resolveFolderValue(def: setting, override: nil).map(JSONValue.string)
        plugins.didChange.send()
        plugins.updateHost { host in
            host.pluginFolders?[pluginID]?[setting.key] = nil
            if host.pluginFolders?[pluginID]?.isEmpty == true { host.pluginFolders?[pluginID] = nil }
            if host.pluginFolders?.isEmpty == true { host.pluginFolders = nil }
        }
        tell(pluginID)
    }

    /// Sends the plug-in its settings as they are now.
    private func tell(_ pluginID: String) {
        guard let registry = plugins.registry, let manifest = plugins[pluginID]?.manifest, let runtime = plugins.runtime(pluginID) else { return }
        registry.setHostConfiguration(unpackedFolders: plugins.all.filter(\.isUnpacked).map(\.rootURL.path), folderOverrides: folders)
        let settings = registry.settingsStore(for: pluginID).resolvedSettings(for: manifest, folderOverrides: folders[pluginID] ?? [:])
        Task { await runtime.notifySettingsChanged(settings) }
    }

    public func run(_ setting: PluginSettingDefinition, of pluginID: String) {
        guard let runtime = plugins.runtime(pluginID) else { return }
        let key = Self.key(setting, pluginID)
        actions[key] = ActionState(running: true)
        plugins.didChange.send()
        Task {
            do { actions[key] = ActionState(message: try await runtime.performAction(key: setting.key).message) }
            catch { actions[key] = ActionState(message: error.localizedDescription, isError: true) }
            plugins.didChange.send()
        }
    }

    // MARK: Reading the disk

    struct Saved: Sendable {
        fileprivate var values: [String: [String: JSONValue]] = [:]
        fileprivate var folders: [String: [String: String]] = [:]
        fileprivate var missingFolders: Set<String> = []
        /// Values of the wrong kind, replaced by the default one, as (plug-in, message).
        var warnings: [(pluginID: String, message: String)] = []
    }

    /// Reads every plug-in's settings. Call it off the main actor.
    nonisolated static func read(_ found: [DiscoveredPlugin], registry: PluginRegistry, host: KnownHost?) -> Saved {
        var saved = Saved()
        for plugin in found where !plugin.overriddenByUnpacked {
            guard let manifest = plugin.manifest else { continue }
            let files = registry.settingsStore(for: plugin.id), folders = host?.pluginFolders?[plugin.id] ?? [:]
            let settings = files.loadSettingsDict(), secrets = files.loadSecretsDict()
            var values: [String: JSONValue] = [:]
            for setting in manifest.settings ?? [] {
                if setting.isFolder {
                    if let path = folders[setting.key], !path.isEmpty {
                        values[setting.key] = .string(path)
                        if isMissingFolder(path) { saved.missingFolders.insert("\(plugin.id)::\(setting.key)") }
                    } else {
                        values[setting.key] = files.resolveFolderValue(def: setting, override: nil).map(JSONValue.string)
                    }
                } else if !setting.isDisplayOnly {
                    let raw = setting.isSecret ? secrets[setting.key] : settings[setting.key]
                    let valid = raw.flatMap { files.validateValue($0, for: setting) }
                    if raw != nil, valid == nil { saved.warnings.append((plugin.id, "Setting '\(setting.key)' has unexpected type; using default.")) }
                    values[setting.key] = valid ?? files.defaultValue(for: setting)
                }
            }
            saved.values[plugin.id] = values
            saved.folders[plugin.id] = folders
        }
        return saved
    }

    func show(_ saved: Saved) {
        values = saved.values
        folders = saved.folders
        missingFolders = saved.missingFolders
    }
}
