import Foundation

/// A platform web session speaks the same keyed fields as a plug-in's login command.
/// Implementations own cookie seeding, session conversion and refresh/retry sequencing.
@MainActor
public protocol WebSignIn: AnyObject {
    var fieldPolicy: WebSignInFields { get }
    func interactiveLoginFields() async throws -> [String: String]
    /// Seeds submitted or imported fields; returns whether to refresh before completing login.
    func seedLoginFields(_ fields: [String: String]) async -> Bool
    func refreshedLoginFields(savedSecret: (String) -> String?, preferredPlaylistID: String?) async -> WebSignInRefresh
    func cancelInteractiveSignIn()
    func signOut() async
}

public enum WebSignInRefresh: Equatable, Sendable {
    case authenticated([String: String])
    case expired
    case unavailable
}

/// Commits renewed credentials only on success and reports expiry only when the bridge detects it.
public enum WebSignInFlow {
    @MainActor
    public static func refresh(
        _ signIn: any WebSignIn,
        savedSecret: (String) -> String?,
        preferredPlaylistID: String?,
        login: ([String: String]) async -> Bool,
        expired: () -> Void
    ) async -> Bool {
        switch await signIn.refreshedLoginFields(savedSecret: savedSecret, preferredPlaylistID: preferredPlaylistID) {
        case .authenticated(let fields): return await login(fields)
        case .expired: expired(); return false
        case .unavailable: return false
        }
    }
}

/// Cookie renewal strategy used by web bridges, independent of the web view and secret store.
/// The caller supplies operations so no credentials or platform state are owned by this module.
public enum WebSessionRenewal {
    @MainActor
    public static func renew(
        savedCookie: String?,
        retrySavedCookieAfterLiveFailure: Bool,
        hasLiveCookies: () async -> Bool,
        seed: (String) async -> Void,
        refresh: () async -> WebSignInRefresh
    ) async -> WebSignInRefresh {
        let hadLiveCookies = await hasLiveCookies()
        if !hadLiveCookies, let savedCookie, !savedCookie.isEmpty {
            await seed(savedCookie)
        }
        let result = await refresh()
        if case .authenticated = result { return result }
        if retrySavedCookieAfterLiveFailure, hadLiveCookies,
           let savedCookie, !savedCookie.isEmpty {
            await seed(savedCookie)
            return await refresh()
        }
        return result
    }
}

/// Keyed login-field policy shared by real bridges and test doubles. Secret reads are lazy:
/// missing primary credentials never trigger reads for secondary fields.
public struct WebSignInFields: Sendable {
    public let savedSecretKeys: [String]
    public let transientAccountKeys: Set<String>
    private let sessionKey: String
    private let placeholderNames: Set<String>
    private let resolvesOpaqueNames: Bool

    public init(sessionKey: String, savedSecretKeys: [String], transientAccountKeys: Set<String> = [], placeholderNames: Set<String>, resolvesOpaqueNames: Bool = false) {
        self.sessionKey = sessionKey
        self.savedSecretKeys = savedSecretKeys
        self.transientAccountKeys = transientAccountKeys
        self.placeholderNames = placeholderNames
        self.resolvesOpaqueNames = resolvesOpaqueNames
    }

    public func restoredLoginFields(savedSecret: (String) -> String?) -> [String: String] {
        guard let session = savedSecret(sessionKey) else { return [:] }
        var fields = [sessionKey: session]
        for key in savedSecretKeys where key != sessionKey {
            fields[key] = savedSecret(key)
        }
        return fields
    }

    public func needsAccountNameResolution(_ raw: String?) -> Bool {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || placeholderNames.contains(trimmed) { return true }
        return resolvesOpaqueNames && trimmed.count >= 20
            && trimmed.allSatisfy { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }
    }
}
