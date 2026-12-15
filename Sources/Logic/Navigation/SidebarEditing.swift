import Foundation

public enum SidebarEditing {
    public enum PlaylistAction {
        case addMusicFolder, separator, newPlaylist, newFolder, newSubscription, importFromAccount

        public var title: String {
            switch self {
            case .addMusicFolder: "Add New Music local folder"
            case .separator: ""
            case .newPlaylist: "New Playlist"
            case .newFolder: "New Playlist Folder"
            case .newSubscription: "New Subscription…"
            case .importFromAccount: "Import Playlists from Account…"
            }
        }
    }

    public static let playlistsTitle = "Playlists"
    public static let loadFailed = "Playlist couldn’t be loaded"
    public static let syncFailed = "Sync failed"
    public static let add = "Add"
    public static let addPlaylist = "Add Playlist"
    public static let addPlaylistOrMusicFolder = "Add Playlist or Music Folder"

    public static func canAdd(to section: SidebarItem) -> Bool {
        switch section {
        case .music, .podcasts, .audiobooks, .videos: true
        default: false
        }
    }

    public static func playlistActions(includeMusicFolder: Bool) -> [PlaylistAction] {
        let prefix: [PlaylistAction] = includeMusicFolder ? [.addMusicFolder, .separator] : []
        return prefix + [.newPlaylist, .newFolder, .newSubscription, .importFromAccount]
    }

    public static func insertionIndex(_ proposed: Int?, count: Int) -> Int {
        proposed.map { max(0, min(count, $0)) } ?? count
    }

    public static func renamedTitle(_ input: String, committing: Bool) -> String? {
        guard committing else { return nil }
        let title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}
