import Foundation

/// Live runtime status of an external plug-in managed by `ExternalPlugin`.
public enum ExternalPluginProcessState: Sendable, Equatable {
    case stopped
    case starting
    case running
    case error(String)
}

/// One line emitted in the Developer Mode live log window.
public struct PluginLogEntry: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case stderr
        case log
        case error
        case rpc
    }

    public let id: UUID
    public let timestamp: Date
    public let kind: Kind
    public let text: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), kind: Kind, text: String) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.text = text
    }
}

/// App-side adapter for an out-of-process plug-in executable (`PLG-4`).
///
/// Conforms to all plug-in role protocols so the core engine can drive internal and external
/// implementations interchangeably. Concurrent operations share one running process; when the
/// last active operation finishes (and no persistent share lease is held), `shutdown` is sent.
public final class ExternalPlugin: @unchecked Sendable, PlaylistSource, Resolver, Downloader, ShareProvider, MetadataLookupProvider, LyricsLookupProvider {
    public let id: String
    public let name: String
    public let manifest: PluginManifest
    public let rootURL: URL
    public let executableURL: URL?

    private let session: PluginSession

    public init(
        manifest: PluginManifest,
        rootURL: URL,
        executableURL: URL?,
        hostInfo: PluginHostInfo = .current(),
        paths: PluginPaths,
        settingsProvider: @escaping @Sendable () async -> [String: JSONValue],
        onStateChanged: (@Sendable (ExternalPluginProcessState, PluginStatusUpdate?) -> Void)? = nil,
        onLogLine: (@Sendable (PluginLogEntry) -> Void)? = nil,
        onAccountStatus: (@Sendable (PluginAccountStatus) -> Void)? = nil
    ) {
        self.id = manifest.id
        self.name = manifest.name
        self.manifest = manifest
        self.rootURL = rootURL
        self.executableURL = executableURL
        self.session = PluginSession(
            id: manifest.id,
            manifest: manifest,
            rootURL: rootURL,
            executableURL: executableURL,
            hostInfo: hostInfo,
            paths: paths,
            settingsProvider: settingsProvider,
            onStateChanged: onStateChanged,
            onLogLine: onLogLine,
            onAccountStatus: onAccountStatus
        )
    }

    // MARK: - Lifecycle & Control

    public func currentState() async -> ExternalPluginProcessState {
        await session.processState
    }

    public func isRunning() async -> Bool {
        await session.isProcessRunning
    }

    public func setShareLease(_ active: Bool) async {
        await session.setShareLease(active)
    }

    public func setRPCLoggingEnabled(_ enabled: Bool) async {
        await session.setRPCLoggingEnabled(enabled)
    }

    public func notifySettingsChanged(_ settings: [String: JSONValue]) async {
        await session.sendSettingsChanged(settings)
    }

    public func restart() async {
        await session.restart()
    }

    public func shutdown(timeoutSeconds: Double = 5.0) async {
        await session.shutdown(timeoutSeconds: timeoutSeconds)
    }

    public func initializeOnly() async throws -> PluginInitializeResult {
        try await session.withLease {
            try await session.getInitializeResult()
        }
    }

    // MARK: - Accounts & Actions

    public func login(key: String, fields: [String: String]) async throws -> PluginAccountStatus {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(AccountLoginParams(key: key, fields: fields))
            let result = try await session.call(method: "account/login", params: params)
            return try JsonRpcCodec.decodeValue(PluginAccountStatus.self, from: result)
        }
    }

    public func logout() async throws -> PluginAccountStatus {
        try await session.withLease {
            let result = try await session.call(method: "account/logout", params: .object([:]))
            return try JsonRpcCodec.decodeValue(PluginAccountStatus.self, from: result)
        }
    }

    public func accountStatus() async throws -> PluginAccountStatus {
        try await session.withLease {
            let result = try await session.call(method: "account/status", params: .object([:]))
            return try JsonRpcCodec.decodeValue(PluginAccountStatus.self, from: result)
        }
    }

    public func performAction(key: String) async throws -> PluginActionResult {
        try await session.withLease {
            let result = try await session.call(method: "action/\(key)", params: .object([:]))
            return try JsonRpcCodec.decodeValue(PluginActionResult.self, from: result)
        }
    }

    // MARK: - Role Protocols

    public func fetch(url: URL) async throws -> PlaylistFetchResult {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(SourceFetchParams(url: url.absoluteString))
            let result = try await session.call(method: "source/fetch", params: params)
            return try JsonRpcCodec.decodeValue(PlaylistFetchResult.self, from: result)
        }
    }

    public func reorderPlaylist(request: PlaylistReorderRequest) async throws {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            _ = try await session.call(method: "source/reorder", params: params)
        }
    }

    public func addTracksToPlaylist(request: PlaylistAddTracksRequest) async throws -> PlaylistAddTracksResult {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            let result = try await session.call(method: "source/addTracks", params: params)
            return try JsonRpcCodec.decodeValue(PlaylistAddTracksResult.self, from: result)
        }
    }

    public func renamePlaylist(request: PlaylistRenameRequest) async throws {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            _ = try await session.call(method: "source/rename", params: params)
        }
    }

    public func setPlaylistDescription(request: PlaylistDescriptionRequest) async throws {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            _ = try await session.call(method: "source/setDescription", params: params)
        }
    }

    public func removeTracksFromPlaylist(request: PlaylistRemoveTracksRequest) async throws {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            _ = try await session.call(method: "source/removeTracks", params: params)
        }
    }

    public func createPlaylist(request: PlaylistCreateRequest) async throws -> PlaylistCreateResult {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            let result = try await session.call(method: "source/createPlaylist", params: params)
            return try JsonRpcCodec.decodeValue(PlaylistCreateResult.self, from: result)
        }
    }

    public func setPlaylistArtwork(request: PlaylistArtworkRequest) async throws {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(request)
            _ = try await session.call(method: "source/setArtwork", params: params)
        }
    }

    public func listUserPlaylists() async throws -> [RemotePlaylistSummary] {
        try await session.withLease {
            let result = try await session.call(method: "source/listUserPlaylists", params: .object([:]))
            return try JsonRpcCodec.decodeValue(SourceListPlaylistsResult.self, from: result).playlists
        }
    }

    public func search(
        track: TrackRef,
        policy: QualityPolicy,
        onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(ResolverSearchParams(track: track, policy: policy))
            let result = try await session.call(
                method: "resolver/search",
                params: params,
                onPartialCandidates: onPartialCandidates
            )
            let decoded = try JsonRpcCodec.decodeValue(ResolverSearchResult.self, from: result)
            return decoded.candidates
        }
    }

    public func download(
        candidate: Candidate,
        destinationDir: URL,
        onProgress: @escaping @Sendable (PluginProgress) async -> Void
    ) async throws -> URL {
        guard candidate.resolver == id else {
            throw PluginError(
                code: .wrongResolver,
                message: "Candidate resolver '\(candidate.resolver)' does not match '\(id)'."
            )
        }
        return try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(
                DownloaderDownloadParams(candidate: candidate, destinationDir: destinationDir.path)
            )
            let result = try await session.call(
                method: "downloader/download",
                params: params,
                onProgress: onProgress
            )
            let decoded = try JsonRpcCodec.decodeValue(DownloaderDownloadResult.self, from: result)
            return URL(fileURLWithPath: decoded.path)
        }
    }

    public func setIndex(entries: [ShareIndexEntry], uploadSlots: Int) async throws {
        await session.setShareLease(true)
        try await session.withLease {
            let chunkSize = 5000
            if entries.isEmpty {
                let params = try JsonRpcCodec.encodeValue(
                    ShareSetIndexParams(part: 0, lastPart: true, entries: [], uploadSlots: uploadSlots)
                )
                _ = try await session.call(method: "share/setIndex", params: params)
                return
            }
            var index = 0
            var part = 0
            while index < entries.count {
                let end = min(index + chunkSize, entries.count)
                let slice = Array(entries[index..<end])
                let last = end >= entries.count
                let params = try JsonRpcCodec.encodeValue(
                    ShareSetIndexParams(part: part, lastPart: last, entries: slice, uploadSlots: uploadSlots)
                )
                _ = try await session.call(method: "share/setIndex", params: params)
                index = end
                part += 1
            }
        }
    }

    public func stop() async throws {
        await session.setShareLease(false)
        if await session.isProcessRunning {
            _ = try? await session.call(method: "share/stop", params: .object([:]))
        }
        await session.shutdownIfIdle()
    }

    public func search(query: MetadataQuery) async throws -> [MetadataMatch] {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(query)
            let result = try await session.call(method: "metadata/search", params: params)
            return try JsonRpcCodec.decodeValue(MetadataSearchResult.self, from: result).matches
        }
    }

    public func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? {
        try await session.withLease {
            let params = try JsonRpcCodec.encodeValue(query)
            let result = try await session.call(method: "lyrics/fetch", params: params)
            return try JsonRpcCodec.decodeValue(LyricsFetchResult.self, from: result).match
        }
    }
}

// MARK: - Session Actor
