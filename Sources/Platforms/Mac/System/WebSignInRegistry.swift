import PluginKit

/// Platform assembly is the only place that maps plug-in IDs to native web sessions.
@MainActor
enum WebSignInRegistry {
    private struct Registration {
        let pluginID: String
        let fieldPolicy: WebSignInFields
        let cookieService: BrowserCookieService
        let makeSignIn: @MainActor () -> (any WebSignIn)?
    }

    private static let registrations: [Registration] = [
        Registration(pluginID: "spotify", fieldPolicy: SpotifyWebAuthSession.fieldPolicy, cookieService: .spotify, makeSignIn: {
            #if canImport(WebKit) && canImport(AppKitBackend)
            SpotifyWebBridge.shared
            #else
            nil
            #endif
        }),
        Registration(pluginID: "youtube-music", fieldPolicy: YouTubeMusicWebAuthSession.fieldPolicy, cookieService: .youtubeMusic, makeSignIn: {
            #if canImport(WebKit) && canImport(AppKitBackend)
            YouTubeMusicWebBridge.shared
            #else
            nil
            #endif
        }),
    ]

    // Reserved transient fields were excluded for every account before the seam, including
    // manual-cookie sign-in on platforms without a web view. Keep that persistence policy.
    private static let transientAccountKeys = registrations.reduce(into: Set<String>()) {
        $0.formUnion($1.fieldPolicy.transientAccountKeys)
    }

    static var pluginIDs: [String] {
        #if canImport(WebKit) && canImport(AppKitBackend)
        registrations.map(\.pluginID)
        #else
        []
        #endif
    }

    static func signIn(for pluginID: String) -> (any WebSignIn)? {
        registrations.first { $0.pluginID == pluginID }?.makeSignIn()
    }

    static func fieldPolicy(for pluginID: String) -> WebSignInFields? {
        registrations.first { $0.pluginID == pluginID }?.fieldPolicy
    }

    static func persistentAccountFields(_ fields: [String: String]) -> [String: String] {
        fields.filter { !transientAccountKeys.contains($0.key) }
    }

    static func cookieService(for pluginID: String) -> BrowserCookieService? {
        registrations.first { $0.pluginID == pluginID }?.cookieService
    }
}
