import Foundation

/// Menus, labels, and activity cancellation for the player LCD.
public enum PlayerLCDMenu {
    public static let trackActionsLabel = "Track actions"
    public static let cancelActivityLabel = "Cancel or dismiss activity"
    public static let cancelLabel = "Cancel"
    public static let previousViewLabel = "Previous LCD view"
    public static let nextViewLabel = "Next LCD view"
    public static let clockLabel = "Remaining or total time"
    public static let revealLabel = "Show playing track in library"
    public static let nowPlayingLabel = "Now Playing"

    public enum Action: Equatable, Sendable {
        case mode(PlayerLCDMode), activity(String), reveal, info, favorite, rate(Double)
    }

    public struct Item: Equatable, Sendable {
        public let title: String
        public let action: Action?
        public var enabled = true
        public var checked = false
        public var children: [Item] = []
    }

    public static func modes(mode: PlayerLCDMode, hasTrack: Bool, activities: PlayerActivityList) -> [Item] {
        var items = PlayerLCDMode.allCases.map {
            Item(title: $0.rawValue.capitalized, action: .mode($0), enabled: hasTrack,
                 checked: activities.selected == nil && mode == $0)
        }
        if !activities.items.isEmpty { items.append(Item(title: "", action: nil)) }
        items += activities.items.map { Item(title: $0.title, action: .activity($0.id), checked: activities.selectedID == $0.id) }
        return items
    }

    public static func track(hasTrack: Bool, canReveal: Bool, favorite: Bool?, spoken: Bool, rate: Double) -> [Item] {
        var items = [Item(title: "Show in Library", action: .reveal, enabled: canReveal)]
        guard hasTrack else { return items }
        items.append(Item(title: "Track Info…", action: .info, enabled: canReveal))
        if let favorite {
            items.append(Item(title: favorite ? "Remove Favorite" : "Favorite", action: .favorite, checked: favorite))
        }
        if spoken {
            items.append(Item(title: "Playback Speed", action: nil, children: [0.75, 1.0, 1.25, 1.5, 2.0].map {
                Item(title: "\($0)×", action: .rate($0), checked: rate == $0)
            }))
        }
        return items
    }

    public enum Cancellation: Equatable, Sendable { case dismiss, cancel, confirm }

    public static func cancellation(_ activity: PlayerActivity) -> Cancellation {
        activity.state != .running ? .dismiss : activity.kind == .sync ? .confirm : .cancel
    }

    public static let cancelSync = Question(title: "Cancel iPod synchronization?", detail: "",
                                            action: "Cancel Synchronization", cancel: "Keep Synchronizing")
}
