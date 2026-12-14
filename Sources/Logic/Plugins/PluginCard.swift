import PluginKit

/// What Settings shows of a plug-in (`PLG-8`): whether it is on, how it is doing and its settings.
public struct PluginCard {
    public var plugin: DiscoveredPlugin
    public var isOn: Bool
    public var isDimmed: Bool
    /// The plug-in is starting or working.
    public var isRunning: Bool
    public var problem: String?
    /// It stopped by itself: the user may start it again.
    public var canRestart: Bool
    /// What there is to say about it, one line each.
    public var notices: [String]
    /// What it is doing and sharing, after the problem.
    public var activity: [String]
    public var settings: [PluginSettingDefinition]
    public var showsLog: Bool
}

extension PluginController {
    /// The plug-ins of Settings › Advanced. Those with an account are in Settings › Accounts
    /// (ADR-008), except copies being developed.
    public var advancedPlugins: [DiscoveredPlugin] {
        plugins.filter { $0.isUnpacked || $0.overriddenByUnpacked || $0.manifest?.account == nil }
    }

    /// `sharing` says what is shared with others now.
    public func card(of plugin: DiscoveredPlugin, sharing: String) -> PluginCard {
        let isOn = isEnabled(plugin.id) && plugin.isEnabledEligible
        let (state, status) = runtime(of: plugin.id)
        var unavailable: String?, problem: String?, crash: String?
        if case .unavailable(let reason) = plugin.availability { unavailable = reason }
        if case .error(let message) = plugin.availability { problem = message }
        if case .error(let message) = state { crash = message }

        var said = status?.message.flatMap { $0.isEmpty ? nil : $0 }
        if status?.state == .error {
            problem = problem ?? crash ?? said
            said = nil
        }
        var activity: [String] = []
        if isOn, let said { activity.append(said) }
        if isOn, plugin.manifest?.knownRoles.contains(.share) == true { activity.append(sharing) }

        return PluginCard(
            plugin: plugin, isOn: isOn,
            isDimmed: unavailable != nil || (!isOn && !plugin.overriddenByUnpacked),
            isRunning: state == .starting || state == .running,
            problem: problem ?? crash, canRestart: crash != nil,
            notices: plugin.overriddenByUnpacked ? ["Overridden by unpacked plug-in"] : unavailable.map { [$0] } ?? [],
            activity: activity, settings: isOn ? settings.shown(of: plugin) : [],
            showsLog: plugin.isUnpacked || developerMode)
    }

    /// Songs of YouTube can be downloaded.
    public var canDownloadFromYouTube: Bool { isEnabled("yt-dlp") && plugin("yt-dlp")?.isEnabledEligible == true }

    // MARK: What to ask first

    /// Nil when the user has nothing to accept.
    public func questionBeforeEnabling(_ plugin: DiscoveredPlugin) -> Question? {
        needsConsent(for: plugin).map {
            Question(title: $0.alertTitle(pluginName: plugin.name),
                     detail: $0.alertMessage(pluginName: plugin.name, serviceName: plugin.manifest?.serviceName), action: "Enable")
        }
    }

    /// Nil when the plug-in is doing nothing.
    public func questionBeforeDisabling(_ plugin: DiscoveredPlugin) async -> Question? {
        await isRunning(plugin.id) ? Question(title: "\(plugin.name) is in use. Disable it anyway?", detail: "", action: "Disable") : nil
    }

    /// The alternative deletes the settings too.
    public func questionBeforeRemoving(_ plugin: DiscoveredPlugin) -> Question {
        Question(title: "Remove “\(plugin.name)”?", detail: "Do you also want to delete its settings and account data from this iPod?",
                 action: "Keep Settings", alternative: "Delete Settings Too")
    }

    /// The alternative deletes the account's data too.
    public func questionBeforeRemovingPlugins(of account: DiscoveredAccount) -> Question {
        Question(title: "Remove community plug-in for “\(account.name)”?",
                 detail: "Do you also want to remove its stored account data from this iPod?",
                 action: "Keep Account Data", alternative: "Delete Data Too")
    }

    public func questionBeforeNewIdentity(for plugin: DiscoveredPlugin) -> Question {
        Question(title: "Generate a new automatic identity for \(plugin.name)?", detail: "", action: "New Identity")
    }
}
