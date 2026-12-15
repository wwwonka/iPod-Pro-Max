import AppLogic
import Testing

struct SubscriptionBadgeStyleTests {
    @Test func usesDistinctBuiltInBadgesAndKeepsTheGenericFallback() {
        #expect(SubscriptionBadgeStyle(pluginID: "spotify") == .spotify)
        #expect(SubscriptionBadgeStyle(pluginID: "youtube-music") == .youtubeMusic)
        #expect(SubscriptionBadgeStyle(pluginID: "YouTube-Music") == .composite)
        #expect(SubscriptionBadgeStyle(pluginID: "local-playlists") == .composite)
        #expect(SubscriptionBadgeStyle(pluginID: nil) == .composite)
    }
}
