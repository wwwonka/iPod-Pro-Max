import PluginKit

/// Platform assembly is the only place that maps plug-in IDs to native web sessions.
@MainActor
enum WebSignInRegistry {
    static var pluginIDs: [String] {
        #if canImport(WebKit) && canImport(AppKitBackend)
        ["spotify", "youtube-music"]
        #else
        []
        #endif
    }

    static func signIn(for pluginID: String) -> (any WebSignIn)? {
        #if canImport(WebKit) && canImport(AppKitBackend)
        switch pluginID {
        case "spotify": SpotifyWebBridge.shared
        case "youtube-music": YouTubeMusicWebBridge.shared
        default: nil
        }
        #else
        nil
        #endif
    }

    static func savedSecretKeys(for pluginID: String) -> [String] {
        cookieService(for: pluginID)?.savedSecretKeys ?? []
    }

    static func cookieService(for pluginID: String) -> BrowserCookieService? {
        switch pluginID {
        case "spotify": .spotify
        case "youtube-music": .youtubeMusic
        default: nil
        }
    }
}
