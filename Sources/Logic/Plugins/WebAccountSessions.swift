import Foundation
import PluginKit

/// Ephemeral authenticated session tokens extracted on-demand from an OS WebView for Spotify Web.
package struct SpotifyWebAuthSession: Sendable {
    private let spDC: String?
    private let accessToken: String
    private let clientToken: String?
    private let expiresAtMs: Int64
    private let displayName: String?
    private let pathfinderHashes: [String: String]
    package static let fieldPolicy = WebSignInFields(
        sessionKey: "sp_dc", savedSecretKeys: ["sp_dc", "displayName", "username", "clientToken"],
        transientAccountKeys: ["accessToken", "expiresAtMs", "pathfinderHashesJSON"],
        placeholderNames: ["Account", "Spotify Web", "YouTube Music Web"],
        resolvesOpaqueNames: true
    )

    package init(
        spDC: String?, accessToken: String, clientToken: String?, expiresAtMs: Int64,
        displayName: String?, pathfinderHashes: [String: String] = [:]
    ) {
        self.spDC = spDC
        self.accessToken = accessToken
        self.clientToken = clientToken
        self.expiresAtMs = expiresAtMs
        self.displayName = displayName
        self.pathfinderHashes = pathfinderHashes
    }

    package var loginFields: [String: String] {
        var fields: [String: String] = [
            "accessToken": self.accessToken,
            "expiresAtMs": String(self.expiresAtMs),
        ]
        if let spDC = self.spDC, !spDC.isEmpty {
            fields["sp_dc"] = spDC
        }
        if let clientToken = self.clientToken, !clientToken.isEmpty {
            fields["clientToken"] = clientToken
        }
        if let displayName = self.displayName, !displayName.isEmpty {
            fields["displayName"] = displayName
        }
        if !self.pathfinderHashes.isEmpty,
           let data = try? JSONEncoder().encode(self.pathfinderHashes),
           let jsonStr = String(data: data, encoding: .utf8) {
            fields["pathfinderHashesJSON"] = jsonStr
        }
        return fields
    }
}

/// Ephemeral authenticated cookie session extracted on-demand from an OS WebView for YouTube Music.
package struct YouTubeMusicWebAuthSession: Sendable {
    private let cookieHeader: String
    private let displayName: String?
    private let authUser: String?
    private let delegatedSessionID: String?
    package static let fieldPolicy = WebSignInFields(
        sessionKey: "cookie", savedSecretKeys: ["cookie", "authUser", "delegatedSessionID", "displayName"],
        transientAccountKeys: [],
        placeholderNames: ["Account", "Spotify Web", "YouTube Music Web"],
        resolvesOpaqueNames: false
    )

    package init(cookieHeader: String, displayName: String?, authUser: String?, delegatedSessionID: String? = nil) {
        self.cookieHeader = cookieHeader
        self.displayName = displayName
        self.authUser = authUser
        self.delegatedSessionID = delegatedSessionID
    }

    package var loginFields: [String: String] {
        var fields: [String: String] = ["cookie": self.cookieHeader]
        if let displayName = self.displayName, !displayName.isEmpty {
            fields["displayName"] = displayName
        }
        if let authUser = self.authUser, !authUser.isEmpty {
            fields["authUser"] = authUser
        }
        if let delegated = self.delegatedSessionID, !delegated.isEmpty {
            fields["delegatedSessionID"] = delegated
        }
        return fields
    }
}
