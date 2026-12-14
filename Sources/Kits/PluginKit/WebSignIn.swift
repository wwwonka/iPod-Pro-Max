import Foundation

/// A platform web session speaks the same keyed fields as a plug-in's login command.
/// Implementations own cookie seeding, session conversion and refresh/retry sequencing.
@MainActor
public protocol WebSignIn: AnyObject {
    var savedSecretKeys: [String] { get }
    func restoredLoginFields(savedSecrets: [String: String]) -> [String: String]
    func needsAccountNameResolution(_ raw: String?) -> Bool
    func interactiveLoginFields() async throws -> [String: String]
    /// Seeds submitted or imported fields; returns whether to refresh before completing login.
    func seedLoginFields(_ fields: [String: String]) async -> Bool
    func refreshedLoginFields(savedSecrets: [String: String], preferredPlaylistID: String?) async -> WebSignInRefresh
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
        savedSecrets: [String: String],
        preferredPlaylistID: String?,
        login: ([String: String]) async -> Bool,
        expired: () -> Void
    ) async -> Bool {
        switch await signIn.refreshedLoginFields(savedSecrets: savedSecrets, preferredPlaylistID: preferredPlaylistID) {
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
