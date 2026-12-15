import AppLogic
import PluginKit

extension WebSignInServices {
    /// The only place that maps plug-ins to this OS's web views and browsers.
    static let platform = WebSignInServices([
        WebSignInService(pluginID: "spotify", fieldPolicy: SpotifyWebAuthSession.fieldPolicy, signIn: {
            #if canImport(WebKit) && canImport(AppKitBackend)
            SpotifyWebBridge.shared
            #else
            nil
            #endif
        }, browserSessions: BrowserCookieImporter.sessions(for: .spotify)),
        WebSignInService(pluginID: "youtube-music", fieldPolicy: YouTubeMusicWebAuthSession.fieldPolicy, signIn: {
            #if canImport(WebKit) && canImport(AppKitBackend)
            YouTubeMusicWebBridge.shared
            #else
            nil
            #endif
        }, browserSessions: BrowserCookieImporter.sessions(for: .youtubeMusic)),
    ])
}
