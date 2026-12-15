/// Selects the artwork used for a subscribed playlist.
public enum SubscriptionBadgeStyle: Equatable, Sendable {
    case spotify, youtubeMusic, composite

    public init(pluginID: String?) {
        switch pluginID {
        case "spotify": self = .spotify
        case "youtube-music": self = .youtubeMusic
        default: self = .composite
        }
    }
}
