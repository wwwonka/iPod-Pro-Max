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

/// What this computer offers to sign in to one service.
public struct WebSignInService: Sendable {
    public let pluginID: String
    public let fieldPolicy: WebSignInFields
    /// The sign-in window; nil where the OS has no web view.
    public let signIn: @MainActor @Sendable () -> (any WebSignIn)?
    /// Finds the browsers signed in to this service, or says why there is none. Reads the disk: call
    /// it off the main actor. Nil where browsers cannot be read.
    public let browserSessions: (@Sendable () throws -> [BrowserSession])?

    public init(pluginID: String, fieldPolicy: WebSignInFields,
                signIn: @escaping @MainActor @Sendable () -> (any WebSignIn)?,
                browserSessions: (@Sendable () throws -> [BrowserSession])?) {
        self.pluginID = pluginID
        self.fieldPolicy = fieldPolicy
        self.signIn = signIn
        self.browserSessions = browserSessions
    }
}

/// A browser profile on this computer signed in to a service.
public struct BrowserSession: Identifiable, Sendable {
    public let id: String
    public let title: String
    /// The fields of the plug-in's login command. May ask for a keychain permission: call it off the main actor.
    public let loginFields: @Sendable () throws -> [String: String]

    public init(id: String, title: String, loginFields: @escaping @Sendable () throws -> [String: String]) {
        self.id = id
        self.title = title
        self.loginFields = loginFields
    }
}

/// The web sign-ins of this computer, by plug-in. The platform fills it at launch.
public struct WebSignInServices: Sendable {
    private let services: [WebSignInService]
    private let transientAccountKeys: Set<String>

    public init(_ services: [WebSignInService] = []) {
        self.services = services
        transientAccountKeys = services.reduce(into: []) { $0.formUnion($1.fieldPolicy.transientAccountKeys) }
    }

    public var pluginIDs: [String] { services.map(\.pluginID) }

    public subscript(pluginID: String) -> WebSignInService? { services.first { $0.pluginID == pluginID } }

    @MainActor public func signIn(for pluginID: String) -> (any WebSignIn)? { self[pluginID]?.signIn() }

    /// Session tokens are never saved with an account, whichever service they come from.
    public func persistentAccountFields(_ fields: [String: String]) -> [String: String] {
        fields.filter { !transientAccountKeys.contains($0.key) }
    }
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
