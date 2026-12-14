import Foundation

/// One drag of a sidebar row, platform-neutral: what the pointer may target, the live order of the
/// dragged row's group, and what releasing it does. Each backend (AppKit, GTK, WinUI) resolves the
/// pointer to a `Target` with its own geometry (helped by `SidebarRules`), feeds it to `hover`, then
/// draws `slots`, `target` and the insertion line; `finish` gives the one command to apply.
public struct SidebarDragSession: Sendable {
    /// What is under the pointer, as the backend sees it. The session refuses what the dragged row
    /// cannot do (a folder never enters another folder, only playlists go to an iPod).
    public enum Target: Equatable, Sendable {
        case none
        /// An iPod in the media rail.
        case device(String)
        /// A folder row, other than the dragged one.
        case folder(String)
        /// An insertion point between a folder's children.
        case folderGap(folderID: String, index: Int)
        /// The nearest slot of the dragged row's own group (in the current, dragged order).
        case group(slot: Int)
        /// An insertion point among the top-level playlists, leaving a folder.
        case topLevelGap(Int)
    }

    /// The dragged playlist or folder, nil for other rows (Music, Videos…).
    public let playlistID: String?
    /// The dragged row is a playlist that can change folder (not a folder itself).
    public let movable: Bool
    /// The dragged row's index in its group when the drag began.
    public let start: Int
    /// The group's rows in their live order, as original indices.
    public private(set) var slots: [Int]
    /// The accepted target; `.none` when the pointer is nowhere useful.
    public private(set) var target: Target = .none
    private let folders: Set<Int>

    /// `count` rows in the group, the dragged one at `start`; `folders` are the original indices
    /// of the group's folder rows (a playlist never takes a folder's slot).
    public init(count: Int, start: Int, playlistID: String?, movable: Bool, folders: Set<Int> = []) {
        self.start = start; self.playlistID = playlistID; self.movable = movable; self.folders = folders
        slots = Array(0..<count)
        target = .group(slot: start)
    }

    /// Where the dragged row sits now in `slots`.
    public var current: Int { slots.firstIndex(of: start) ?? start }
    /// The group shows its original order (nothing to animate back).
    public var inOriginalOrder: Bool { slots == Array(0..<slots.count) }

    /// Applies the pointer's new target. Returns true when `slots` changed, so the backend animates
    /// the group's rows. Any target outside the group puts the group back in its original order.
    @discardableResult
    public mutating func hover(_ proposed: Target) -> Bool {
        let accepted: Target
        switch proposed {
        case .device: accepted = playlistID != nil ? proposed : .none
        case .folder, .folderGap, .topLevelGap: accepted = movable ? proposed : .none
        case .group, .none: accepted = proposed
        }
        target = accepted
        guard case .group(let slot) = accepted else { return restoreOrder() }
        guard slots.indices.contains(slot), slot != current,
              !(movable && folders.contains(slots[slot])) else { return false }
        slots.insert(slots.remove(at: current), at: slot)
        return true
    }

    /// The command for a release (`cancelled` by Escape). A drop that does nothing returns `.none`.
    public func finish(cancelled: Bool = false) -> SidebarRules.Drop {
        guard !cancelled else { return .none }
        switch target {
        case .none: return .none
        case .device(let id): return playlistID.map { .sendToDevice(playlistID: $0, deviceID: id) } ?? .none
        case .folder(let folder): return playlistID.map { .moveToFolder(playlistID: $0, folderID: folder, index: nil) } ?? .none
        case .folderGap(let folder, let index): return playlistID.map { .moveToFolder(playlistID: $0, folderID: folder, index: index) } ?? .none
        case .topLevelGap(let index): return playlistID.map { .moveToFolder(playlistID: $0, folderID: nil, index: index) } ?? .none
        case .group: return current != start ? .reorder(from: start, to: current) : .none
        }
    }

    /// Applies a `.reorder` drop to the group's children (any backend's node list).
    public static func apply<T>(_ drop: SidebarRules.Drop, to children: inout [T]) {
        guard case .reorder(let from, let to) = drop, children.indices.contains(from), children.indices.contains(to) else { return }
        children.insert(children.remove(at: from), at: to)
    }

    private mutating func restoreOrder() -> Bool {
        guard !inOriginalOrder else { return false }
        slots = Array(0..<slots.count)
        return true
    }
}
