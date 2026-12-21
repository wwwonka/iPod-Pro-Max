/// What an empty page says: a symbol, a title and one sentence. Each platform only draws it.
public struct EmptyStateContent: Equatable, Sendable {
    public var icon: String
    public var title: String
    public var message: String

    public init(icon: String, title: String, message: String) {
        self.icon = icon
        self.title = title
        self.message = message
    }
}

/// The three kinds of playlist a Collection page shows, and what each says when it is empty.
public enum PlaylistKind: CaseIterable, Sendable {
    case folder, subscribed, standard

    /// A folder is a folder first, even if it also carries a subscription.
    public init(isFolder: Bool, isSubscribed: Bool) {
        self = isFolder ? .folder : isSubscribed ? .subscribed : .standard
    }

    /// `search` is the query that hides every song of a playlist that has some; nil when the
    /// playlist itself is empty.
    public func emptyState(search: String?) -> EmptyStateContent {
        guard let search else { return emptyState }
        return EmptyStateContent(icon: "magnifyingglass", title: "No Results",
                                 message: "No songs in this \(self == .folder ? "folder" : "playlist") match “\(search)”.")
    }

    public var emptyState: EmptyStateContent {
        switch self {
        case .folder:
            return EmptyStateContent(icon: "folder", title: "Empty Playlist Folder",
                                     message: "Drag playlists onto this folder in the sidebar to organize them.")
        case .subscribed:
            return EmptyStateContent(icon: "music.note.list", title: "Empty Subscribed Playlist",
                                     message: "This subscribed playlist currently has no tracks.")
        case .standard:
            return EmptyStateContent(icon: "music.note.list", title: "Empty Playlist",
                                     message: "Drag songs onto this playlist or use Add to Playlist to add music.")
        }
    }
}

extension EmptyStateContent {
    /// A search or a section's filter found nothing.
    public static func noResults(_ subject: String, _ query: String) -> EmptyStateContent {
        EmptyStateContent(icon: "magnifyingglass", title: "No Results", message: "No \(subject) match “\(query)”.")
    }
}
