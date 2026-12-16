#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import SwiftCrossUI

// The master group list: a native, virtualized list on each platform, like the track table.
// SwiftCrossUI's List made a view per item and asked for the height of all of them, which
// became the window's minimum height: switching modes resized the window to over 1,200 pt and
// kept it there.

private func makeDisplayedGroups(_ groups: [NamedGroup], allEntryTitle: String?) -> [NamedGroup] {
    guard let allEntryTitle, !groups.isEmpty else { return groups }
    let all = NamedGroup(
        id: NamedGroup.allArtistsID,
        count: groups.reduce(0) { $0 + $1.count },
        albumCount: groups.reduce(0) { $0 + $1.albumCount },
        displayName: allEntryTitle,
        isAllEntry: true
    )
    return [all] + groups
}

struct GroupList: NSViewRepresentable {
    var groups: [NamedGroup]
    var tracksByGroup: [String: [TrackRow]]
    var allEntryTitle: String? = nil
    var showsSyncCheckboxes = false
    var multipleSelection = true
    var artworkFolder: URL? = nil
    var playlists: [PlaylistInfo] = []
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    /// Set when the groups support a custom photo (menu, or a picture dropped on it).
    var onChoosePhoto: ((String) -> Void)? = nil
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    @Binding var selection: Set<String>

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> UnderToolbarHost {
        let table = GroupTable()
        table.coordinator = context.coordinator
        if #available(macOS 11, *) { table.style = .plain }
        table.headerView = nil
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.wantsLayer = true
        table.rowHeight = 46
        table.allowsMultipleSelection = multipleSelection
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("group")))
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClickedRow(_:))
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.registerForDraggedTypes([.fileURL])
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        let host = UnderToolbarHost(scroll)
        host.restingTopPadding = 5
        let backdrop = FrostedSurface(tier: .elevatedContent)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.frame = host.bounds
        host.addSubview(backdrop, positioned: .below, relativeTo: scroll)
        return host
    }

    func updateNSView(_ host: UnderToolbarHost, context: Context) {
        let scroll = host.scroll
        host.refresh()
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        coordinator.onSelect = { selection = $0 }
        coordinator.showsSyncCheckboxes = showsSyncCheckboxes
        coordinator.tracksByGroup = tracksByGroup
        coordinator.artworkFolder = artworkFolder
        coordinator.onPlay = onPlay
        coordinator.playlists = playlists
        coordinator.onAddToPlaylist = onAddToPlaylist
        coordinator.onChoosePhoto = onChoosePhoto
        if !coordinator.sourceGroups.sameStorage(as: groups) || coordinator.allEntryTitle != allEntryTitle {
            coordinator.sourceGroups = groups
            coordinator.allEntryTitle = allEntryTitle
            coordinator.groups = makeDisplayedGroups(groups, allEntryTitle: allEntryTitle)
            // Photos arrive while a group is selected: reloading must not look like the user deselecting it.
            coordinator.isSyncing = true
            table.reloadData()
            coordinator.isSyncing = false
        }
        let indexes = IndexSet(coordinator.groups.indices.filter { selection.contains(coordinator.groups[$0].id) })
        if table.selectedRowIndexes != indexes {
            coordinator.isSyncing = true
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            coordinator.lastSelectedIDs = selection
            coordinator.isSyncing = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: UnderToolbarHost, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 250, proposal.height ?? 400)
    }
}
#endif
