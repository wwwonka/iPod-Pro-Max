import Foundation
import PluginKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Manages InnerTube requests, bootstrap config retries, thumbnail uploads, and YouTube Music sign-in state.
actor InnerTubeClient {
    private let transport: any HTTPTransport
    private let tokenManager: YTMusicTokenManager
    private var config = InnerTube.Config()
    private var runtimeContext: (any PluginRuntimeContext)?
    private var apiChangedReported = false

    init(transport: any HTTPTransport) {
        self.transport = transport
        self.tokenManager = YTMusicTokenManager(transport: transport)
    }

    var clientVersion: String { config.clientVersion }

    // MARK: - Lifecycle & Context

    func configure(params: PluginInitializeParams, context: any PluginRuntimeContext) async {
        self.runtimeContext = context
        self.config = InnerTube.Config.from(initializeConfig: params.config)
        await tokenManager.configureStorage(dataDirectory: params.paths.data)
        await tokenManager.configure(
            userAgent: config.userAgent,
            defaultClientVersion: config.clientVersion,
            log: { level, msg in
                await context.log(level, msg)
            },
            onAPIChanged: { [weak self] msg in
                await self?.markAPIChanged(msg)
            }
        )
        let acc = await tokenManager.currentAccountStatus()
        await context.reportAccountStatus(acc)
    }

    func log(_ level: PluginLogLevel, _ message: String) async {
        await runtimeContext?.log(level, message)
    }

    func clearAPIChangedIfNeeded() async {
        guard apiChangedReported else { return }
        apiChangedReported = false
        await runtimeContext?.reportStatus(.ready, message: nil)
    }

    private func markAPIChanged(_ msg: String) async {
        apiChangedReported = true
        await runtimeContext?.reportStatus(.error, message: msg)
    }

    // MARK: - Account & Session

    func login(fields: [String: String]) async throws -> PluginAccountStatus {
        let rawCookie = fields["cookie"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var displayName = fields["displayName"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let authUser = fields["authUser"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let delegatedSessionID = fields["delegatedSessionID"]?.trimmingCharacters(in: .whitespacesAndNewlines)

        // When invoked via Sign In button without fields, request the interactive browser/WebView flow.
        if rawCookie.isEmpty {
            return PluginAccountStatus(
                status: "waiting",
                openURL: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F"
            )
        }

        let parsed = YTMusicCookieHelper.parseCookies(rawCookie)
        guard YTMusicCookieHelper.hasAuthCookie(parsed) else {
            throw PluginError(
                code: .unauthorized,
                message: "Cookie header does not contain YouTube Music authentication cookies (SAPISID / __Secure-3PAPISID)."
            )
        }

        let previousSession = await tokenManager.currentUserSession()
        let resolvedAuthUser: String = {
            if let authUser, !authUser.isEmpty { return authUser }
            if let prev = previousSession?.authUser, !prev.isEmpty { return prev }
            return "0"
        }()
        let resolvedDelegated = (delegatedSessionID?.isEmpty == false)
            ? delegatedSessionID
            : previousSession?.delegatedSessionID
        if Self.needsAccountNameResolution(displayName),
           let prevName = previousSession?.displayName,
           !Self.needsAccountNameResolution(prevName) {
            displayName = prevName
        }

        let candidate = YTMusicUserSession(
            cookieHeader: rawCookie,
            displayName: displayName,
            authUser: resolvedAuthUser,
            delegatedSessionID: resolvedDelegated
        )
        if Self.needsAccountNameResolution(displayName),
           let fetched = await fetchAccountDisplayName(session: candidate),
           !fetched.isEmpty {
            displayName = fetched
        }

        let resolvedSession = YTMusicUserSession(
            cookieHeader: rawCookie,
            displayName: (displayName?.isEmpty == false) ? displayName : "YouTube Music Web",
            authUser: resolvedAuthUser,
            delegatedSessionID: resolvedDelegated
        )
        await tokenManager.setUserSession(resolvedSession)
        await tokenManager.invalidateClientConfig()
        let st = await tokenManager.currentAccountStatus()
        await runtimeContext?.reportAccountStatus(st)
        return st
    }

    func logout() async -> PluginAccountStatus {
        await tokenManager.clearUserSession()
        await tokenManager.invalidateClientConfig()
        let st = PluginAccountStatus(status: "signedOut")
        await runtimeContext?.reportAccountStatus(st)
        return st
    }

    func status() async -> PluginAccountStatus {
        if var cur = await tokenManager.currentUserSession(),
           cur.isSignedIn,
           Self.needsAccountNameResolution(cur.displayName),
           let fetched = await fetchAccountDisplayName(session: cur),
           !fetched.isEmpty {
            cur.displayName = fetched
            await tokenManager.setUserSession(cur)
        }
        return await tokenManager.currentAccountStatus()
    }

    func currentSession() async -> YTMusicUserSession? {
        await tokenManager.currentUserSession()
    }

    func requireSession() async throws -> YTMusicUserSession {
        try await tokenManager.requireUserSession()
    }

    func clientConfig(forceRefresh: Bool = false) async throws -> InnerTubeClientConfig {
        if forceRefresh {
            await tokenManager.invalidateClientConfig()
        }
        return try await tokenManager.getClientConfig(forceRefresh: forceRefresh)
    }

    private static func needsAccountNameResolution(_ raw: String?) -> Bool {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty || trimmed == "YouTube Music Web" || trimmed == "Account"
    }

    private func fetchAccountDisplayName(session: YTMusicUserSession) async -> String? {
        guard let clientCfg = try? await tokenManager.getClientConfig(),
              let req = InnerTube.makeAPIRequest(
                endpoint: "account/account_menu",
                payload: ["deviceTheme": "DEVICE_THEME_SELECTED"],
                clientConfig: clientCfg,
                userAgent: config.userAgent,
                session: session
              ),
              let resp = try? await transport.send(req),
              resp.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: resp.body)) else {
            return nil
        }
        return YTMusicBrowseParser.extractAccountDisplayName(from: json)
    }

    // MARK: - Requests & Retries

    func postAPI(
        endpoint: String,
        payload: [String: Any],
        clientConfig: InnerTubeClientConfig,
        session: YTMusicUserSession?,
        allowAnonymousRetryOnConfig: Bool
    ) async throws -> (data: Data, clientConfig: InnerTubeClientConfig) {
        var activeConfig = clientConfig
        var didRefreshConfig = false
        for attempt in 0..<3 {
            try Task.checkCancellation()
            guard let req = InnerTube.makeAPIRequest(
                endpoint: endpoint,
                payload: payload,
                clientConfig: activeConfig,
                userAgent: config.userAgent,
                session: session
            ) else {
                throw PluginError(code: .internal, message: "Failed to build YouTube Music request for \(endpoint).")
            }

            let response = try await transport.send(req)
            if (200..<300).contains(response.statusCode) {
                return (response.body, activeConfig)
            }

            if response.statusCode == 429 {
                let retryAfter = min(30, max(1, response.headerValue("Retry-After").flatMap(Int.init) ?? 2))
                if attempt < 2 {
                    try await Task.sleep(nanoseconds: UInt64(retryAfter) * 1_000_000_000)
                    continue
                }
                throw PluginError(code: .rateLimited, message: "YouTube Music is limiting requests.", retryAfterSeconds: retryAfter)
            }

            if response.statusCode == 401 || response.statusCode == 403 {
                if allowAnonymousRetryOnConfig && !didRefreshConfig {
                    didRefreshConfig = true
                    await tokenManager.invalidateClientConfig()
                    activeConfig = try await tokenManager.getClientConfig(forceRefresh: true)
                    continue
                }
                if response.statusCode == 401 {
                    throw PluginError(code: .unauthorized, message: "YouTube Music session expired.")
                }
                throw PluginError(
                    code: .unsupported,
                    message: "Only playlists that you own can be modified on YouTube Music."
                )
            }

            if response.statusCode == 404 {
                throw PluginError(code: .notFound, message: "This playlist doesn't exist or is private.")
            }

            throw PluginError(code: .network, message: "YouTube Music \(endpoint) returned HTTP \(response.statusCode).")
        }
        throw PluginError(code: .network, message: "YouTube Music \(endpoint) failed after retries.")
    }

    func fetchBrowseHTML(
        path: String,
        cookieHeader: String,
        authUser: String?,
        delegatedSessionID: String?
    ) async -> String? {
        let htmlReq = InnerTube.makeBrowsePageRequest(
            path: path,
            userAgent: config.userAgent,
            cookieHeader: cookieHeader,
            authUser: authUser,
            delegatedSessionID: delegatedSessionID
        )
        guard let htmlResp = try? await transport.send(htmlReq),
              (200..<300).contains(htmlResp.statusCode),
              let html = String(data: htmlResp.body, encoding: .utf8) else {
            return nil
        }
        return html
    }

    func uploadCustomThumbnail(
        jpegData: Data,
        clientConfig: InnerTubeClientConfig,
        session: YTMusicUserSession
    ) async throws -> String {
        guard let startReq = InnerTube.makeUploadStartRequest(
            byteCount: jpegData.count,
            clientConfig: clientConfig,
            userAgent: config.userAgent,
            session: session
        ) else {
            throw PluginError(code: .internal, message: "Failed to construct YouTube Music upload request.")
        }

        let startResp = try await transport.send(startReq)
        if startResp.statusCode == 403 {
            throw PluginError(
                code: .unsupported,
                message: "YouTube requires verifying your phone number before adding custom playlist covers (youtube.com/verify)."
            )
        }
        try checkWriteHTTPStatus(startResp, operation: "uploading playlist cover")
        guard let uploadURLString = startResp.headerValue("X-Goog-Upload-URL"),
              let uploadSessionURL = URL(string: uploadURLString) else {
            throw PluginError(
                code: .unsupported,
                message: "YouTube Music rejected custom cover upload. Verify your phone number on YouTube first (youtube.com/verify), then try again."
            )
        }

        let finalizeReq = InnerTube.makeUploadFinalizeRequest(
            uploadSessionURL: uploadSessionURL,
            jpegData: jpegData,
            userAgent: config.userAgent,
            session: session
        )
        let finalizeResp = try await transport.send(finalizeReq)
        if finalizeResp.statusCode == 403 {
            throw PluginError(
                code: .unsupported,
                message: "YouTube requires verifying your phone number before adding custom playlist covers (youtube.com/verify)."
            )
        }
        try checkWriteHTTPStatus(finalizeResp, operation: "finalizing playlist cover")

        guard let finalizeJSON = (try? JSONSerialization.jsonObject(with: finalizeResp.body)) as? [String: Any],
              let blobID = (finalizeJSON["encryptedBlobId"] as? String)
                ?? (finalizeJSON["playlistScottyEncryptedBlobId"] as? String),
              !blobID.isEmpty else {
            throw PluginError(code: .apiChanged, message: "YouTube Music did not return a cover blob identifier.")
        }
        return blobID
    }

    private func checkWriteHTTPStatus(_ response: HTTPResponseData, operation: String) throws {
        if (200..<300).contains(response.statusCode) { return }
        if response.statusCode == 401 {
            throw PluginError(code: .unauthorized, message: "YouTube Music session expired while \(operation).")
        }
        if response.statusCode == 403 {
            throw PluginError(code: .unsupported, message: "Permission denied while \(operation) on YouTube Music.")
        }
        if response.statusCode == 429 {
            let retry = min(30, max(1, response.headerValue("Retry-After").flatMap(Int.init) ?? 15))
            throw PluginError(code: .rateLimited, message: "YouTube Music is limiting requests.", retryAfterSeconds: retry)
        }
        throw PluginError(code: .network, message: "YouTube Music returned HTTP \(response.statusCode) while \(operation).")
    }
}
