import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// PlaylistSource (+ authenticated reordering / editing / browsing) implementation for YouTube Music over InnerTube (`WEB_REMIX`).
public actor YouTubeMusicSource: PlaylistReorderable, PlaylistEditable, PlaylistBrowsable, PluginConfigurable, PluginAccountHandling {
    private let client: InnerTubeClient
    private let reader: YTMusicBrowseReader
    private let editor: YTMusicPlaylistEditor

    public init(transport: any HTTPTransport = URLSessionTransport()) {
        let client = InnerTubeClient(transport: transport)
        let reader = YTMusicBrowseReader(client: client)
        self.client = client
        self.reader = reader
        self.editor = YTMusicPlaylistEditor(client: client, reader: reader)
    }

    // MARK: - PluginConfigurable

    public func initialize(params: PluginInitializeParams, context: any PluginRuntimeContext) async throws {
        await client.configure(params: params, context: context)
    }

    public func settingsChanged(_ settings: [String: JSONValue]) async {
        // Account session updates arrive through `account/login` and `account/logout`.
    }

    // MARK: - PluginAccountHandling

    public func login(key: String, fields: [String: String]) async throws -> PluginAccountStatus {
        try await client.login(fields: fields)
    }

    public func logout() async throws -> PluginAccountStatus {
        await client.logout()
    }

    public func status() async throws -> PluginAccountStatus {
        await client.status()
    }

    // MARK: - PlaylistSource

    public func fetch(url: URL) async throws -> PlaylistFetchResult {
        try await reader.fetchPlaylist(url: url)
    }

    // MARK: - PlaylistReorderable

    public func reorder(request: PlaylistReorderRequest) async throws {
        try await editor.reorder(request: request)
    }

    // MARK: - PlaylistEditable

    public func addTracks(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult {
        try await editor.addTracks(request: request)
    }

    public func removeTracks(request: PlaylistRemoveTracksRequest) async throws {
        try await editor.removeTracks(request: request)
    }

    public func renamePlaylist(request: PlaylistRenameRequest) async throws {
        try await editor.renamePlaylist(request: request)
    }

    public func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws {
        try await editor.setPlaylistDescription(request: request)
    }

    public func createPlaylist(request: PlaylistCreateRequest) async throws -> PlaylistCreateResult {
        try await editor.createPlaylist(request: request)
    }

    public func setPlaylistArtwork(request: PlaylistArtworkRequest) async throws {
        try await editor.setPlaylistArtwork(request: request)
    }

    // MARK: - PlaylistBrowsable

    public func listUserPlaylists() async throws -> [RemotePlaylistSummary] {
        try await reader.listUserPlaylists()
    }
}
