import Foundation
import PluginKit

/// Subscribing to a playlist from its address (`SUB-1`), turning its plug-in on if needed.
@MainActor
public final class NewSubscription {
    public let didChange = ChangeSignal()

    public enum Status {
        case waiting
        case found(DiscoveredPlugin, String)
        case unsupported
    }

    public var address: String {
        didSet {
            guard address != oldValue else { return }
            if plugin?.id != asking?.id { asking = nil }
            didChange.send()
        }
    }
    /// Keep unofficial songs out of the library; shown when `offersUnofficialFilter`.
    public var keepsUnofficialOut = true { didSet { didChange.send() } }
    public var offersUnofficialFilter: Bool { plugin?.manifest?.identifiesUnofficialTracks == true }
    public private(set) var isWorking = false
    public private(set) var problem: String?
    /// The plug-in to turn on, while the user is asked.
    private var asking: DiscoveredPlugin?

    private let plugins: PluginController
    private let subscriptions: SubscriptionController

    init(at address: String, plugins: PluginController, subscriptions: SubscriptionController) {
        self.address = address
        self.plugins = plugins
        self.subscriptions = subscriptions
    }

    private var plugin: DiscoveredPlugin? { subscriptions.source(at: address)?.plugin }

    public var status: Status {
        if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .waiting }
        guard let plugin else { return .unsupported }
        return .found(plugin, plugins.isEnabled(plugin.id) ? "Will subscribe using \(plugin.name)" : "Will enable \(plugin.name) and subscribe")
    }

    /// Asked before the plug-in is turned on. Answer with `confirm` or `goBack`.
    public var question: Question? {
        guard let asking else { return nil }
        let consent = plugins.needsConsent(for: asking)
        return Question(
            title: consent?.alertTitle(pluginName: asking.name) ?? "Enable \(asking.name)?",
            detail: consent?.alertMessage(pluginName: asking.name, serviceName: asking.manifest?.serviceName)
                ?? "\(asking.name) needs to be enabled to subscribe to playlists from this URL.",
            action: "Enable & Subscribe", cancel: "Back")
    }

    public var canSubscribe: Bool { !isWorking && asking == nil && plugin != nil }

    /// True once subscribed. Otherwise `question` or `problem` says what is missing.
    public func subscribe() async -> Bool {
        guard canSubscribe, let plugin else { return false }
        problem = nil
        if plugin.isEnabledEligible, !plugins.isEnabled(plugin.id) {
            asking = plugin
            didChange.send()
            return false
        }
        isWorking = true
        didChange.send()
        defer { isWorking = false; didChange.send() }
        do {
            try await subscriptions.subscribe(to: address, with: plugin, keepingUnofficialOut: keepsUnofficialOut)
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    public func confirm() async -> Bool {
        guard let plugin = asking else { return false }
        plugins.enable(plugin)
        asking = nil
        guard plugins.isEnabled(plugin.id) else {
            problem = "Could not start \(plugin.name) plug-in."
            didChange.send()
            return false
        }
        return await subscribe()
    }

    /// Said once subscribed, when nothing can find the songs.
    public var notice: String? { plugins.downloadSources.isEmpty ? PlaylistImport.noDownloadSource(after: "Playlist Subscribed") : nil }

    public func goBack() {
        asking = nil
        didChange.send()
    }
}
