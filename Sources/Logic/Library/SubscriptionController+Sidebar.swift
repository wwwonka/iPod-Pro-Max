import AppLogic
import Foundation
import MediaKit
import SubscriptionKit

extension SubscriptionController {
    /// What the sidebar shows of a subscribed playlist. The plug-in is remembered between launches,
    /// so its icon is there before the subscriptions are read.
    func sidebarInfo(for playlist: PlaylistInfo) -> SidebarSubscription {
        let entry = subscription(forPlaylistID: playlist.id)
            ?? playlist.subscriptionID.flatMap(UUID.init(uuidString:)).flatMap { subscription(id: $0) }
        return SidebarSubscription(sourcePluginID: entry?.sourcePluginID ?? Self.rememberedPluginID(forPlaylistID: playlist.id),
                                   isSyncing: isSyncing(playlistID: playlist.id), error: entry?.lastError)
    }
}
