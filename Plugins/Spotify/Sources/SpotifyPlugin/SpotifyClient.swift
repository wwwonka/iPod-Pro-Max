import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Spotify HTTP client handling authorization headers, 401 refresh, 429 rate-limit retries, and error reporting.
actor SpotifyClient {
    let transport: any HTTPTransport
    private let tokenManager: TokenManager
    private(set) var userAgent: String
    private var runtimeContext: (any PluginRuntimeContext)?
    private var apiChangedReported = false

    init(
        transport: any HTTPTransport,
        tokenManager: TokenManager,
        userAgent: String = TokenManager.defaultUserAgent
    ) {
        self.transport = transport
        self.tokenManager = tokenManager
        self.userAgent = userAgent
    }

    func configure(userAgent: String, context: any PluginRuntimeContext) {
        self.userAgent = userAgent
        self.runtimeContext = context
    }

    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        try await transport.send(request)
    }

    nonisolated static func authorizedRequest(
        url: URL,
        token: String,
        clientToken: String? = nil,
        userAgent: String,
        method: String = "GET",
        contentType: String? = nil,
        body: Data? = nil
    ) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: 20)
        if method != "GET" {
            req.httpMethod = method
        }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let clientToken, !clientToken.isEmpty {
            req.setValue(clientToken, forHTTPHeaderField: "client-token")
        }
        req.setValue("WebPlayer", forHTTPHeaderField: "app-platform")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("https://open.spotify.com", forHTTPHeaderField: "Origin")
        req.setValue("https://open.spotify.com/", forHTTPHeaderField: "Referer")
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        req.httpBody = body
        return req
    }

    func authorizedRequest(
        url: URL,
        token: String,
        clientToken: String? = nil,
        method: String = "GET",
        contentType: String? = nil,
        body: Data? = nil
    ) -> URLRequest {
        Self.authorizedRequest(
            url: url,
            token: token,
            clientToken: clientToken,
            userAgent: userAgent,
            method: method,
            contentType: contentType,
            body: body
        )
    }

    /// Executes an authorized Pathfinder GET with one 401 token refresh and up to three 429 retries (`SPO-6`, `SPO-8`).
    func pathfinderGet(url: URL, preferredBootstrapID: String?) async throws -> [String: Any] {
        var didRefresh401 = false
        var rateLimitAttempts = 0

        while true {
            try Task.checkCancellation()
            let auth = try await tokenManager.getPreferredAuth(preferredPlaylistID: preferredBootstrapID)
            let request = authorizedRequest(url: url, token: auth.accessToken, clientToken: auth.clientToken)
            let response = try await transport.send(request)

            switch Pathfinder.classifyResponse(response) {
            case .success(let data):
                if apiChangedReported {
                    apiChangedReported = false
                    await runtimeContext?.reportStatus(.ready, message: nil)
                }
                return data

            case .unauthorized:
                guard !didRefresh401 else {
                    throw PluginError(code: .unauthorized, message: "Spotify rejected the refreshed anonymous token (HTTP 401).")
                }
                didRefresh401 = true
                await tokenManager.invalidate(isUserToken: auth.isUserToken)
                continue

            case .rateLimited(let retryAfter):
                rateLimitAttempts += 1
                if rateLimitAttempts > 3 {
                    throw PluginError(
                        code: .rateLimited,
                        message: "Spotify rate-limited requests (HTTP 429).",
                        retryAfterSeconds: retryAfter
                    )
                }
                await runtimeContext?.log(.warning, "Spotify rate-limited (HTTP 429); retrying in \(retryAfter)s.")
                try await Task.sleep(nanoseconds: UInt64(retryAfter) * 1_000_000_000)
                continue

            case .error(let err, let isAPIChanged, let detail):
                await runtimeContext?.log(.error, detail)
                if isAPIChanged {
                    await markAPIChanged(err.message)
                }
                throw err
            }
        }
    }

    func handleWriteErrors(response: HTTPResponseData, operation: String) async throws {
        if response.statusCode == 401 {
            await tokenManager.invalidate(isUserToken: true)
            throw PluginError(code: .unauthorized, message: "Spotify session expired.")
        }
        if response.statusCode == 403 {
            throw PluginError(code: .unsupported, message: "Only playlists that you own can be modified on Spotify.")
        }
        if response.statusCode == 429 {
            throw Self.rateLimitError(from: response, operation: operation)
        }
    }

    func markAPIChanged(_ message: String) async {
        apiChangedReported = true
        await runtimeContext?.reportStatus(.error, message: message)
    }

    func log(_ level: PluginLogLevel, _ message: String) async {
        await runtimeContext?.log(level, message)
    }

    func logWarnings(_ warnings: [String]) async {
        for msg in warnings {
            await runtimeContext?.log(.warning, msg)
        }
    }

    func reportAccountStatus(_ status: PluginAccountStatus) async {
        await runtimeContext?.reportAccountStatus(status)
    }

    static func rateLimitError(from response: HTTPResponseData, operation: String) -> PluginError {
        let raw = response.headerValue("Retry-After").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 5
        let clamped = min(max(raw, 1), 30)
        return PluginError(
            code: .rateLimited,
            message: "Spotify rate-limited \(operation) (HTTP 429). Please wait a moment and try again.",
            retryAfterSeconds: clamped
        )
    }
}
