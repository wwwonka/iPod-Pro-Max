import Foundation
import iPodKit

/// What the sidebar shows of a subscribed playlist, besides its name.
public struct SidebarSubscription {
    public var sourcePluginID: String?
    public var isSyncing = false
    public var error: String?

    public init(sourcePluginID: String? = nil, isSyncing: Bool = false, error: String? = nil) {
        self.sourcePluginID = sourcePluginID
        self.isSyncing = isSyncing
        self.error = error
    }
}

/// The sidebar's sections for a library section (`media`), the same on every platform: which rows,
/// in the order the user chose, without the ones they hid. `subscription` is only asked about
/// subscribed playlists.
@MainActor
public func sidebarSections(devices: [String], playlists: [PlaylistInfo], videoPlaylists: [PlaylistInfo] = [],
                     media: SidebarItem = .music, sidebarOrder: [String: [String]] = [:],
                     hiddenEntries: [String]? = nil, favoriteIcon: String = "heart",
                     subscription: (PlaylistInfo) -> SidebarSubscription = { _ in .init() }) -> [SidebarSection] {
    if media == .podcasts {
        let rows = [SidebarItem.recentPodcasts, .podcasts].map {
            SidebarSection.Row(title: $0 == .podcasts ? "All Podcasts" : $0.title, icon: $0.icon, item: $0)
        }
        return [SidebarSection(title: "Podcasts", rows: orderedSidebarRows(rows, order: sidebarOrder["Podcasts"]))]
    }
    if media == .videos {
        let videoRows = [SidebarItem.movies, .tvShows, .webVideos, .musicVideos].map {
            SidebarSection.Row(title: $0.title, icon: $0.icon, item: $0)
        }
        return [
            SidebarSection(title: "Videos", rows: orderedSidebarRows(videoRows, order: sidebarOrder["Videos"])),
            SidebarSection(title: "Video Playlists", rows: videoPlaylists.map {
                .init(title: $0.name, icon: "film.stack", item: .videoPlaylist($0.id))
            }),
        ]
    }
    // Another library section: its own header and its pages, no playlists (those are music's).
    if media != .music {
        return [SidebarSection(title: media.title, rows: [.init(title: "All \(media.title)", icon: media.icon, item: media)])]
    }
    let musicRows = SidebarEntries.visible(hidden: hiddenEntries).compactMap(SidebarItem.init(persistentName:)).map {
        // The rail shows Apple Music's own icon for Music; the list names the section's songs.
        let icon = $0 == .music ? "music.note" : ($0 == .favorites ? favoriteIcon : $0.icon)
        return SidebarSection.Row(title: $0.title, icon: icon, item: $0)
    }
    let folderIDs = Set(playlists.filter(\.isFolder).map(\.id))
    let childrenByParent = Dictionary(grouping: playlists.filter { $0.parentID != nil && folderIDs.contains($0.parentID!) }) { $0.parentID! }
    let topPlaylists = playlists.filter { $0.parentID == nil || !folderIDs.contains($0.parentID!) }
    func makePlaylistRow(_ p: PlaylistInfo) -> SidebarSection.Row {
        let sub = p.isSubscribed ? subscription(p) : nil
        return SidebarSection.Row(
            title: p.name,
            icon: p.isFolder ? "folder" : (sub != nil ? "playlist-lines" : "music.note.list"),
            item: .playlist(p.id),
            isFolder: p.isFolder,
            subscriptionID: p.subscriptionID,
            sourcePluginID: sub?.sourcePluginID,
            isSyncing: sub?.isSyncing ?? false,
            hasError: !(sub?.error ?? "").isEmpty,
            errorTooltip: sub?.error
        )
    }
    let playlistRows: [SidebarSection.Row] = topPlaylists.map { p in
        var row = makePlaylistRow(p)
        row.children = (childrenByParent[p.id] ?? []).map(makePlaylistRow)
        return row
    }
    return [
        SidebarSection(
            title: "iPods",
            rows: devices.isEmpty
                ? [.init(title: "No iPod connected", icon: "ipod", item: nil)]
                : devices.map { .init(title: ConnectedDeviceTitles.names[$0] ?? "iPod", icon: "ipod", item: .device($0), ejectable: true) }),
        SidebarSection(title: "Music", rows: orderedSidebarRows(musicRows, order: sidebarOrder["Music"])),
        SidebarSection(
            title: "Playlists",
            // "All Playlists" always heads the section; the playlists keep their own order below.
            rows: [.init(title: SidebarItem.allPlaylists.title, icon: SidebarItem.allPlaylists.icon, item: .allPlaylists)]
                + orderedSidebarRows(playlistRows, order: sidebarOrder["Playlists"]?.filter { $0 != "allPlaylists" })),
    ]
}
