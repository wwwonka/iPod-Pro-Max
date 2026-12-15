import Foundation

/// Interprets the events produced by Spotify's existing page observer.
package struct SpotifyWebSessionCapture {
    private var accessToken: String?
    private var clientToken: String?
    private var displayName: String?
    private var expiresAtMs: Int64 = 0
    private var hashes: [String: String] = [:]
    private var isAnonymous = true
    private var sawHeaderToken = false

    package init() {}

    package var authenticatedAccessToken: String? { isAnonymous ? nil : accessToken }
    package var hasDisplayName: Bool { displayName != nil }
    package var hasClientToken: Bool { clientToken != nil }
    package var hasLibraryHash: Bool { hashes["libraryV3"] != nil }

    @discardableResult
    package mutating func record(message: Any, hasSessionCookie: Bool) -> Bool {
        guard let body = message as? [String: Any], let kind = body["kind"] as? String else { return false }
        switch kind {
        case "apiToken":
            recordPage(
                accessToken: body["accessToken"] as? String,
                expiresAtMs: (body["expiresAtMs"] as? NSNumber)?.int64Value ?? 0,
                isAnonymous: (body["isAnonymous"] as? Bool) ?? true,
                username: nil
            )
        case "headerToken":
            if let token = body["accessToken"] as? String, !token.isEmpty {
                accessToken = token
                sawHeaderToken = true
                if hasSessionCookie { confirmSessionCookie() }
            }
            recordClientToken(body)
        case "clientToken":
            recordClientToken(body)
        case "username":
            if let username = (body["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !username.isEmpty {
                displayName = username
            }
        case "queryHash":
            if let operation = body["operationName"] as? String, !operation.isEmpty,
               let hash = body["sha256Hash"] as? String, !hash.isEmpty {
                hashes[operation] = hash
            }
        default:
            break
        }
        return true
    }

    package mutating func recordPage(accessToken: String?, expiresAtMs: Int64, isAnonymous: Bool, username: String?) {
        if let accessToken, !accessToken.isEmpty, !isAnonymous {
            self.accessToken = accessToken
            self.isAnonymous = false
            if expiresAtMs > 0 { self.expiresAtMs = expiresAtMs }
        }
        if let username, !username.isEmpty { displayName = username }
    }

    package mutating func confirmSessionCookie() {
        if sawHeaderToken { isAnonymous = false }
    }

    package func session(cookie: String?, accessToken: String) -> SpotifyWebAuthSession {
        SpotifyWebAuthSession(
            spDC: cookie, accessToken: accessToken, clientToken: clientToken,
            expiresAtMs: expiresAtMs, displayName: displayName, pathfinderHashes: hashes
        )
    }

    private mutating func recordClientToken(_ body: [String: Any]) {
        if let token = body["clientToken"] as? String, !token.isEmpty { clientToken = token }
    }
}
