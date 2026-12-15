import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Spotify plugin entry point delegating PluginKit capabilities to specialized modules.
public actor SpotifySource: PlaylistReorderable, PlaylistEditable, PlaylistBrowsable, PluginConfigurable, PluginAccountHandling {
    private let client: SpotifyClient
    private let tokenManager: TokenManager
    private let hashes: PathfinderHashes
    private let account: SpotifyAccount
    private let reader: SpotifyPlaylistReader
    private let browser: SpotifyLibraryBrowser
    private let editor: SpotifyPlaylistEditor
    private var config = Pathfinder.Config()

    public init(transport: any HTTPTransport = URLSessionTransport()) {
        let tm = TokenManager(transport: transport)
        let client = SpotifyClient(transport: transport, tokenManager: tm)
        let hashes = PathfinderHashes(transport: transport)
        let account = SpotifyAccount(client: client, tokenManager: tm, hashes: hashes)
        let reader = SpotifyPlaylistReader(client: client, tokenManager: tm, hashes: hashes)
        let search = SpotifyTrackSearch(client: client, tokenManager: tm, hashes: hashes)
        self.tokenManager = tm
        self.client = client
        self.hashes = hashes
        self.account = account
        self.reader = reader
        self.browser = SpotifyLibraryBrowser(
            client: client,
            tokenManager: tm,
            hashes: hashes,
            account: account,
            reader: reader
        )
        self.editor = SpotifyPlaylistEditor(
            client: client,
            tokenManager: tm,
            hashes: hashes,
            account: account,
            search: search
        )
    }

    // MARK: - PluginConfigurable

    public func initialize(params: PluginInitializeParams, context: any PluginRuntimeContext) async throws {
        self.config = Pathfinder.Config.from(initializeConfig: params.config)
        await client.configure(userAgent: config.userAgent, context: context)
        await hashes.configure(dataDirectory: params.paths.data, userAgent: config.userAgent)
        await tokenManager.configureStorage(dataDirectory: params.paths.data)
        await tokenManager.configure(
            userAgent: config.userAgent,
            log: { level, msg in
                await context.log(level, msg)
            },
            onAPIChanged: { [client] msg in
                await client.markAPIChanged(msg)
            }
        )
        let acc = await tokenManager.currentAccountStatus()
        await context.reportAccountStatus(acc)
    }

    public func settingsChanged(_ settings: [String: JSONValue]) async {
        // No extra configurable settings beyond account session.
    }

    // MARK: - PluginAccountHandling

    public func login(key: String, fields: [String: String]) async throws -> PluginAccountStatus {
        try await account.login(key: key, fields: fields, userAgent: config.userAgent)
    }

    public func logout() async throws -> PluginAccountStatus {
        await account.logout()
    }

    public func status() async throws -> PluginAccountStatus {
        await account.status(userAgent: config.userAgent)
    }

    // MARK: - PlaylistReorderable

    public func reorder(request: PlaylistReorderRequest) async throws {
        try await editor.reorder(request: request, config: config)
    }

    // MARK: - PlaylistEditable

    public func addTracks(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult {
        try await editor.addTracks(request: request, config: config)
    }

    public func removeTracks(request: PlaylistRemoveTracksRequest) async throws {
        try await editor.removeTracks(request: request, config: config)
    }

    public func renamePlaylist(request: PlaylistRenameRequest) async throws {
        try await editor.renamePlaylist(request: request, config: config)
    }

    public func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws {
        try await editor.setPlaylistDescription(request: request, config: config)
    }

    public func createPlaylist(request: PlaylistCreateRequest) async throws -> PlaylistCreateResult {
        try await editor.createPlaylist(request: request, config: config)
    }

    public func setPlaylistArtwork(request: PlaylistArtworkRequest) async throws {
        try await editor.setPlaylistArtwork(request: request, config: config)
    }

    // MARK: - PlaylistBrowsable

    public func listUserPlaylists() async throws -> [RemotePlaylistSummary] {
        try await browser.listUserPlaylists(config: config)
    }

    // MARK: - PlaylistSource

    public func fetch(url: URL) async throws -> PlaylistFetchResult {
        try Task.checkCancellation()

        // Support offline conformance suite (`ipodpromax plugin test Plugins/Spotify --offline`).
        if let offline = try await handleOfflineOrCancelModeIfActive(requestedURL: url) {
            return offline
        }

        let target = try SpotifyURL.parse(url.absoluteString)
        return try await reader.fetch(target: target, config: config)
    }

    // MARK: - Conformance Offline / Cancellation Support (`SPO-10`, `PLG-15`)

    private func handleOfflineOrCancelModeIfActive(requestedURL: URL) async throws -> PlaylistFetchResult? {
        let env = ProcessInfo.processInfo.environment
        if env["IPPM_PLUGIN_TEST_CANCEL"] == "1" {
            for _ in 0..<50 {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }

        if env["IPPM_PLUGIN_OFFLINE"] == "1",
           let fixturePath = env["IPPM_PLUGIN_FIXTURES"],
           !fixturePath.isEmpty {
            _ = try SpotifyURL.parse(requestedURL.absoluteString)
            let data = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
            let fixtures = try JSONDecoder().decode(PluginTestFixtures.self, from: data)
            if let result = fixtures.playlistSource?.offlineResponse {
                return result
            }
        }
        return nil
    }
}
