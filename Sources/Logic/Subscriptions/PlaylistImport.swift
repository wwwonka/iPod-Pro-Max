import Foundation
import PluginKit

/// Picking which of the user's own playlists to subscribe to, at the services with an account.
/// Their playlists are listed as soon as they can be: service turned on, then signed in.
@MainActor
public final class PlaylistImport {
    public let didChange = ChangeSignal()

    /// What to show for `service`.
    public enum Page {
        case noService
        /// Turned off; what the user accepts by turning it on, if anything.
        case disabled(DiscoveredPlugin, consent: String?)
        case signIn(DiscoveredPlugin)
        case loading
        case message(String)
        case playlists([Row])
    }

    public struct Row: Equatable {
        public let id: String
        public let title: String
        public let detail: String
        public let isSubscribed: Bool
        public let isSelected: Bool
    }

    public var search = "" { didSet { if search != oldValue { didChange.send() } } }
    public var likedAsFavorites = true { didSet { didChange.send() } }
    public var keepsUnofficialOut = true { didSet { didChange.send() } }
    public var offersUnofficialFilter: Bool { service?.manifest?.identifiesUnofficialTracks == true }
    public private(set) var isImporting = false
    public private(set) var problem: String?

    private let plugins: PluginController
    private let subscriptions: SubscriptionController
    private var chosenID: String?
    private var selected: Set<String> = []
    private var loading: [String: Task<Void, Never>] = [:]
    private var refused: Set<String> = []
    /// Where each account was when its playlists were last asked for, so they are asked for once.
    private var asked: [String: Account] = [:]
    private var observations: [ChangeObservation] = []

    private enum Account { case signedOut, signingIn, signedIn }

    init(plugins: PluginController, subscriptions: SubscriptionController) {
        self.plugins = plugins
        self.subscriptions = subscriptions
    }

    /// Starts listing. Making one does nothing by itself.
    public func open() {
        observations = [plugins.didChange.observe { [weak self] in self?.update() },
                        subscriptions.playlists.didChange.observe { [weak self] in self?.didChange.send() }]
        update()
    }

    // MARK: The service

    public var services: [DiscoveredPlugin] {
        plugins.plugins.filter {
            !$0.overriddenByUnpacked && $0.isEnabledEligible
                && $0.manifest?.knownRoles.contains(.playlistSource) == true && $0.manifest?.accountSettingDefinition != nil
        }
    }

    /// The one chosen; until then, the first that is ready.
    public var service: DiscoveredPlugin? {
        let services = services
        return services.first { $0.id == chosenID }
            ?? services.first { plugins.isEnabled($0.id) && plugins.accounts.isSignedIn($0.id) }
            ?? services.first
    }

    public var serviceName: String { service.map(name(of:)) ?? "Account" }

    public func name(of service: DiscoveredPlugin) -> String { service.manifest?.serviceName ?? service.name }

    public func choose(_ service: DiscoveredPlugin) {
        guard self.service?.id != service.id else { return }
        chosenID = service.id
        asked[service.id] = nil
        problem = nil
        update()
    }

    public var isLoading: Bool { service.map { loading[$0.id] != nil } ?? false }
    public var canRefresh: Bool { !isLoading && !isImporting && service.map { plugins.isEnabled($0.id) } == true }

    public func refresh() {
        guard canRefresh, let service else { return }
        load(service)
        didChange.send()
    }

    private func account(of service: DiscoveredPlugin) -> Account {
        switch plugins.accounts[service.id].phase {
        case .signedIn: return .signedIn
        case .signedOut: return .signedOut
        case .signingIn, .waitingForBrowser: return .signingIn
        }
    }

    private func update() {
        defer { didChange.send() }
        guard let service else { return }
        // Stays on the same one when another becomes ready.
        chosenID = service.id
        guard plugins.isEnabled(service.id) else {
            asked[service.id] = nil
            refused.remove(service.id)
            return
        }
        let account = account(of: service)
        guard asked[service.id] != account else { return }
        asked[service.id] = account
        if account == .signingIn {
            loading.removeValue(forKey: service.id)?.cancel()
            refused.insert(service.id)
        } else if subscriptions.accountPlaylists[service.id] == nil || refused.contains(service.id) {
            load(service)
        }
    }

    private func load(_ service: DiscoveredPlugin) {
        loading[service.id]?.cancel()
        refused.remove(service.id)
        problem = nil
        loading[service.id] = Task { [weak self, subscriptions] in
            var failure: Error?
            do { _ = try await subscriptions.loadAccountPlaylists(at: service.id) } catch { failure = error }
            guard !Task.isCancelled, let self else { return }
            self.loading[service.id] = nil
            switch failure {
            case nil, is CancellationError: break
            case SubscribeError.unauthorized?: self.refused.insert(service.id)
            case let error?: if self.service?.id == service.id { self.problem = error.localizedDescription }
            }
            self.didChange.send()
        }
    }

    // MARK: Its playlists

    public var page: Page {
        guard let service else { return .noService }
        guard plugins.isEnabled(service.id) else {
            let consent = plugins.needsConsent(for: service)?.alertMessage(pluginName: service.name, serviceName: serviceName)
            return .disabled(service, consent: consent)
        }
        let playlists = playlists
        if isLoading, playlists.isEmpty { return .loading }
        if refused.contains(service.id) { return .signIn(service) }
        if playlists.isEmpty { return .message("No playlists found in your \(serviceName) account.") }
        let subscribed = subscribed
        let rows = found.map { playlist in
            Row(id: playlist.id, title: playlist.title, detail: Self.detail(playlist, isSubscribed: subscribed.contains(playlist.id)),
                isSubscribed: subscribed.contains(playlist.id), isSelected: selected.contains(playlist.id))
        }
        return rows.isEmpty ? .message("No playlists match your filter.") : .playlists(rows)
    }

    private var playlists: [RemotePlaylistSummary] {
        guard let service, plugins.isEnabled(service.id), !refused.contains(service.id) else { return [] }
        return subscriptions.accountPlaylists[service.id] ?? []
    }

    private var subscribed: Set<String> { service.map { subscriptions.subscribedIDs(at: $0.id) } ?? [] }

    private var found: [RemotePlaylistSummary] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return playlists }
        return playlists.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.owner?.localizedCaseInsensitiveContains(query) == true
        }
    }

    private static func detail(_ playlist: RemotePlaylistSummary, isSubscribed: Bool) -> String {
        let owner = playlist.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts = [playlist.isLikedSongs ? "Liked Songs" : playlist.isOwned == true ? "By you" : owner]
        if let count = playlist.trackCount { parts.append(count == 1 ? "1 song" : "\(count) songs") }
        if isSubscribed { parts.append("Already in library") }
        return parts.filter { !$0.isEmpty }.joined(separator: " • ")
    }

    // MARK: Choosing

    private var chosen: [RemotePlaylistSummary] {
        let subscribed = subscribed
        return playlists.filter { selected.contains($0.id) && !subscribed.contains($0.id) }
    }

    public var selectedCount: Int { chosen.count }
    public var offersFavorites: Bool { found.contains(where: \.isLikedSongs) || chosen.contains(where: \.isLikedSongs) }

    public func toggle(_ id: String) {
        if selected.remove(id) == nil { selected.insert(id) }
        didChange.send()
    }

    private var choices: [String] {
        let subscribed = subscribed
        return found.map(\.id).filter { !subscribed.contains($0) }
    }

    /// Nil when there is nothing to choose.
    public var isAllSelected: Bool? { choices.isEmpty ? nil : selected.isSuperset(of: choices) }

    public func toggleAll() {
        if isAllSelected == true { selected.subtract(choices) } else { selected.formUnion(choices) }
        didChange.send()
    }

    // MARK: Importing

    /// Said once done, when nothing can find the songs.
    public var notice: String? { plugins.downloadSources.isEmpty ? Self.noDownloadSource(after: "Playlists Imported") : nil }

    static func noDownloadSource(after done: String) -> String {
        "\(done)\n\nNo download source is currently enabled. Missing tracks will remain as unavailable placeholders until you enable a download source in Settings › Advanced."
    }

    /// Subscribes to the chosen playlists. True when all of them were; otherwise `problem` says why.
    public func start() async -> Bool {
        let chosen = chosen
        guard let service, !chosen.isEmpty, !isImporting else { return false }
        isImporting = true
        problem = nil
        didChange.send()
        defer { isImporting = false; didChange.send() }
        do {
            let result = try await subscriptions.importPlaylists(chosen, from: service, likedAsFavorites: likedAsFavorites,
                                                                 keepingUnofficialOut: keepsUnofficialOut)
            selected.subtract(chosen.map(\.id))
            guard let first = result.failed.first else { return true }
            problem = result.importedCount == 0 ? first.error
                : "Imported \(result.importedCount) playlist(s). Could not import: \(result.failed.map(\.title).joined(separator: ", ")) (\(first.error))."
        } catch {
            problem = error.localizedDescription
        }
        return false
    }
}
