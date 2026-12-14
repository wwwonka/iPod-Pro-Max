import Foundation
import PluginKit
import SubscriptionKit

/// A playlist service that answers now: read its playlists, and edit those the user owns.
public protocol OnlinePlaylistService: Sendable {
    func fetch(url: URL) async throws -> PlaylistFetchResult
    func listUserPlaylists() async throws -> [RemotePlaylistSummary]
    func createPlaylist(request: PlaylistCreateRequest) async throws -> PlaylistCreateResult
    func addTracksToPlaylist(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult
    func removeTracksFromPlaylist(request: PlaylistRemoveTracksRequest) async throws
    func reorderPlaylist(request: PlaylistReorderRequest) async throws
    func renamePlaylist(request: PlaylistRenameRequest) async throws
    func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws
    func setPlaylistArtwork(request: PlaylistArtworkRequest) async throws
}

extension ExternalPlugin: OnlinePlaylistService {}

/// What subscriptions need from the plug-ins: which services are there, and a way to reach them.
@MainActor
public protocol OnlineServices: AnyObject {
    /// False until a library is open, since plug-ins keep their settings in it.
    var isReady: Bool { get }
    var downloadQuality: QualityPolicy { get }
    func plugin(_ id: String) -> DiscoveredPlugin?
    /// The plug-in that reads playlists at this address, even when it is turned off.
    func plugin(forPlaylistAt address: String) -> DiscoveredPlugin?
    func isEnabled(_ pluginID: String) -> Bool
    func serviceName(for pluginID: String) -> String
    func service(_ pluginID: String) -> (any OnlinePlaylistService)?
    /// What finds and downloads songs. Nil until `isReady`.
    func makeDownloadHost() -> (any SubscriptionPluginHost)?
    /// Renews a refused sign-in without asking the user; otherwise shows the account as signed out.
    func signInAgain(to pluginID: String, forPlaylist playlistID: String?) async -> Bool
}

public enum SubscribeError: LocalizedError {
    case noLibrary
    case unsupportedURL
    case pluginUnavailable(String)
    case pluginDisabled(DiscoveredPlugin)
    case unauthorized(String)
    case fetchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noLibrary: "Open or configure a library first."
        case .unsupportedURL: "Unsupported URL — add a service for this URL in Settings › Accounts."
        case .pluginUnavailable(let name): "\(name) plug-in is unavailable on this computer."
        case .pluginDisabled(let plugin): "\(plugin.name) is currently disabled."
        case .unauthorized(let name): "Sign in to \(name) in Settings › Accounts to browse your playlists."
        case .fetchFailed(let message): message
        }
    }

    /// The same failure in words for the user.
    init(_ error: Error) {
        self = .fetchFailed((error as? PluginError)?.message ?? error.localizedDescription)
    }
}

extension OnlineServices {
    /// This plug-in's service, or why it can't be used.
    func ready(_ plugin: DiscoveredPlugin) throws -> any OnlinePlaylistService {
        guard isReady else { throw SubscribeError.noLibrary }
        guard plugin.isEnabledEligible else { throw SubscribeError.pluginUnavailable(plugin.name) }
        guard isEnabled(plugin.id) else { throw SubscribeError.pluginDisabled(plugin) }
        guard let service = service(plugin.id) else { throw SubscribeError.fetchFailed("Could not start \(plugin.name) plug-in.") }
        return service
    }

    func ready(_ pluginID: String) throws -> (plugin: DiscoveredPlugin, service: any OnlinePlaylistService) {
        guard isReady else { throw SubscribeError.noLibrary }
        guard let plugin = plugin(pluginID), plugin.isEnabledEligible else {
            throw SubscribeError.pluginUnavailable(serviceName(for: pluginID))
        }
        return (plugin, try ready(plugin))
    }

    /// Runs a request, and once more if the sign-in was refused but could be renewed.
    func signedIn<T>(to pluginID: String, forPlaylist playlistID: String? = nil, _ request: () async throws -> T) async throws -> T {
        do {
            return try await request()
        } catch let error as PluginError where error.code == .unauthorized {
            guard await signInAgain(to: pluginID, forPlaylist: playlistID) else { throw error }
            return try await request()
        }
    }

    /// The service has editable descriptions, so its value wins, even when empty.
    func followsDescriptions(of pluginID: String) -> Bool {
        plugin(pluginID)?.manifest?.canEditPlaylistDescriptions == true
    }
}

extension PluginController: OnlineServices {
    public var isReady: Bool { registry != nil }

    public var downloadQuality: QualityPolicy {
        QualityPolicy(preferredFormats: preferredFormats, minimumBitrateKbps: minimumBitrateKbps, acceptYouTubeFallback: acceptYouTubeFallback)
    }

    public func plugin(_ id: String) -> DiscoveredPlugin? {
        plugins.first { $0.id == id && !$0.overriddenByUnpacked }
    }

    public func plugin(forPlaylistAt address: String) -> DiscoveredPlugin? {
        registry?.matchPlaylistSource(for: address, includeDisabled: true)
    }

    public func service(_ pluginID: String) -> (any OnlinePlaylistService)? { registry?.runtime(for: pluginID) }

    public func makeDownloadHost() -> (any SubscriptionPluginHost)? {
        registry.map { registry in
            RegistryPluginHost(registry: registry) { [weak self] in await self?.signInAgain(to: $0, forPlaylist: nil) ?? false }
        }
    }

    public func signInAgain(to pluginID: String, forPlaylist playlistID: String?) async -> Bool {
        if await refreshWebSessionIfPossible(pluginID: pluginID, preferredPlaylistID: playlistID) { return true }
        markAccountSessionExpired(pluginID: pluginID)
        return false
    }
}
