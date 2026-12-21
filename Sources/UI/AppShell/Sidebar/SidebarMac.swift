#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import SwiftCrossUI

/// On macOS the sidebar is a real source-list NSOutlineView, like the one SwiftUI's
/// `List(.sidebar)` makes: row height, fonts and icon size follow the "Sidebar icon size"
/// setting, icons take the accent color, and selection looks native. Clicks don't go through
/// SwiftCrossUI's layout, which keeps them cheap. It takes whatever width the split view gives
/// it (zero once hidden); during a slide the list keeps the open width, pinned to the right edge
/// and clipped, so the rows slide with the divider instead of squeezing.
struct Sidebar: NSViewRepresentable {
    // Bindings, not values: SwiftCrossUI hands a native view's updates the values it was
    // created with, so the playlists loaded later never showed.
    @Binding var devices: [String]
    @Binding var library: Library?
    @Binding var selection: SidebarItem
    @Binding var busyDevices: Set<String>
    /// The page a section opens on (the one it was left on), for a swipe's peek.
    var rememberedPage: (SidebarItem) -> SidebarItem = { $0 }
    var sidebarOrder: [String: [String]] = [:]
    var hiddenSidebarEntries: [String]? = nil
    var editingPlaylistID: String? = nil
    var subscriptionRevision: Int = 0
    var onEject: (SidebarItem) -> Void = { _ in }
    /// The "+" at the main section's header: adds to that library (a folder, a podcast…).
    var onAdd: (SidebarItem) -> Void = { _ in }
    var onReorder: (String, [SidebarItem]) -> Void = { _, _ in }
    /// Edit Sidebar: shows or hides a Library entry by its persistent name.
    var onToggleEntry: (String) -> Void = { _ in }
    var onAddMusicFolder: () -> Void = {}
    var onCreatePlaylist: (Bool) -> Void = { _ in }
    var onNewSubscription: () -> Void = {}
    var onImportRemotePlaylists: () -> Void = {}
    var onNewRemotePlaylist: (String) -> Void = { _ in }
    var onRenamePlaylist: (String, String) -> Void = { _, _ in }
    var onDeletePlaylist: (String) -> Void = { _ in }
    var onRefreshSubscription: (String) -> Void = { _ in }
    var onStopSubscription: (String) -> Void = { _ in }
    var onAddTracksToPlaylist: ([String], String) -> Void = { _, _ in }
    var onAddTracksToFavorites: ([String]) -> Void = { _ in }
    var onUnsubscribePlaylist: (String) -> Void = { _ in }
    var onMovePlaylistToFolder: (String, String?, Int?) -> Void = { _, _, _ in }
    var onSendPlaylistToDevice: (String, String) -> Void = { _, _ in }
    var onClearEditing: () -> Void = {}

    private var playlists: [PlaylistInfo] { library?.playlists ?? [] }
    private var videoPlaylists: [PlaylistInfo] { library?.videoPlaylists ?? [] }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The list itself: the sidebar's, or the one a swipe peeks at (a section beside it).
    static func makeList(coordinator: Coordinator) -> PinnedScrollView {
        let outline = MusicDropOutlineView()
        outline.coordinator = coordinator
        if #available(macOS 11, *) { outline.style = .sourceList }
        outline.headerView = nil
        // The outline view's own drop frame (a rounded rectangle around the whole row, larger than
        // the highlight) would show underneath: the row draws the one and only feedback, in the accent color.
        outline.draggingDestinationFeedbackStyle = .none
        // The system draws a source list's selection itself and never calls the rows' `drawSelection`: the
        // rows draw it (neutral gray, or the accent color under a drag) so one shape is ever on screen.
        outline.selectionHighlightStyle = .none
        outline.pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepDrag)
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.dataSource = coordinator
        outline.delegate = coordinator
        outline.registerForDraggedTypes([.string])

        let scroll = PinnedScrollView()
        scroll.documentView = outline
        scroll.drawsBackground = false
        // Nothing opaque or light between the list and the dark glass behind it.
        scroll.contentView.drawsBackground = false
        scroll.backgroundColor = .clear
        outline.backgroundColor = .clear
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Reaches up behind the toolbar with a matching inset (set as it is laid out), so rows
        // scrolled past the top pass under the bar's blur.
        scroll.automaticallyAdjustsContentInsets = false
        return scroll
    }

    func makeNSView(context: Context) -> NSView {
        let scroll = Self.makeList(coordinator: context.coordinator)
        context.coordinator.outline = scroll.documentView as? NSOutlineView
        ContentReflectionView.register(scroll)
        AppModel.shared.appearance.didChange.observe(context.coordinator) { [weak coordinator = context.coordinator] in
            coordinator?.refreshFavoriteIcon()
        }
        let container = SlidingContainer()
        container.addSubview(scroll)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let scroll = container.subviews.first as? NSScrollView,
              let outline = scroll.documentView as? NSOutlineView else { return }
        let coordinator = context.coordinator
        coordinator.onSelect = { item in selection = item }
        // An iPod's page has no sidebar: it goes with the page, in this same update pass.
        if case .device = selection {
            SectionTitleRollMac.cancel()
            MacChrome.shared.setSidebarAvailable(false)
        } else {
            MacChrome.shared.setSidebarAvailable(true)
        }
        coordinator.onEject = onEject
        coordinator.onAdd = onAdd
        coordinator.onReorder = onReorder
        coordinator.onToggleEntry = onToggleEntry
        coordinator.hiddenEntries = hiddenSidebarEntries
        coordinator.onAddMusicFolder = onAddMusicFolder
        coordinator.onCreatePlaylist = onCreatePlaylist
        coordinator.onNewSubscription = onNewSubscription
        coordinator.onImportRemotePlaylists = onImportRemotePlaylists
        coordinator.onNewRemotePlaylist = onNewRemotePlaylist
        coordinator.onRenamePlaylist = onRenamePlaylist
        coordinator.onDeletePlaylist = onDeletePlaylist
        coordinator.onRefreshSubscription = onRefreshSubscription
        coordinator.onStopSubscription = onStopSubscription
        coordinator.onAddTracksToPlaylist = onAddTracksToPlaylist
        coordinator.onAddTracksToFavorites = onAddTracksToFavorites
        coordinator.onUnsubscribePlaylist = onUnsubscribePlaylist
        coordinator.onMovePlaylistToFolder = onMovePlaylistToFolder
        coordinator.onSendPlaylistToDevice = onSendPlaylistToDevice
        // An iPod's page keeps the list of the section the user came from.
        let media = selection.media ?? coordinator.media
        let deviceKey: [String] = devices.map { $0 + (ConnectedDeviceTitles.names[$0] ?? "") }
        let playlistKey: [String] = (playlists + videoPlaylists).map {
            let isSubSync = $0.subscriptionID != nil && AppModel.shared.subscriptions.playlists.isSyncing($0.id)
            let hasErr = ($0.subscriptionID != nil && !(AppModel.shared.subscriptions.playlists[$0.id]?.lastError ?? "").isEmpty)
            return $0.id + $0.name + ($0.isFolder ? "F" : "P") + ($0.parentID ?? "") + ($0.subscriptionID ?? "") + (isSubSync ? "S" : "") + (hasErr ? "E" : "")
        }
        let orderKey: [String] = sidebarOrder.keys.sorted().flatMap { ["#", $0] + (sidebarOrder[$0] ?? []) }
        let key: [String] = deviceKey + ["|"] + playlistKey + ["|", media.title] + orderKey + ["|"] + (hiddenSidebarEntries ?? ["default"])
        if coordinator.needsReload(key: key, media: media) {
            let sections = Self.sections(devices: devices, playlists: playlists, videoPlaylists: videoPlaylists, media: media, sidebarOrder: sidebarOrder, hiddenEntries: hiddenSidebarEntries)
            Self.reload(outline, with: sections, coordinator: coordinator) {
                (scroll as? PinnedScrollView)?.sectionDidReload(media)
            }
        }
        // A swipe peeks at a neighbouring section: a second list built from the same data.
        PageFocusMemory.shared.show(selection, in: outline.window)
        (scroll as? PinnedScrollView)?.makePeek = { [devices, playlists, videoPlaylists, sidebarOrder, hiddenSidebarEntries, rememberedPage] media in
            let peek = Coordinator()
            peek.media = media
            peek.hiddenEntries = hiddenSidebarEntries
            peek.sections = Self.sections(devices: devices, playlists: playlists, videoPlaylists: videoPlaylists, media: media, sidebarOrder: sidebarOrder, hiddenEntries: hiddenSidebarEntries)
            let list = Self.makeList(coordinator: peek)
            list.peekCoordinator = peek
            if let outline = list.documentView as? NSOutlineView {
                peek.outline = outline
                outline.reloadData()
                outline.expandItem(nil, expandChildren: true)
                // The page the section was left on, as it will be once selected (Artists is Music's "by artist" page).
                peek.select(rememberedPage(media), in: outline)
            }
            return list
        }
        coordinator.select(selection, in: outline)
        coordinator.updateActivity(busyDevices, in: outline)
        if let editID = editingPlaylistID,
           let node = coordinator.findNode(for: .playlist(editID)) {
            onClearEditing()
            DispatchQueue.main.async { [weak outline] in
                guard let outline else { return }
                let row = outline.row(forItem: node)
                guard row >= 0 else { return }
                outline.scrollRowToVisible(row)
                if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell {
                    cell.beginInlineEdit()
                }
            }
        }
    }

    /// Rebuilds the rows (the header cell too): the title shown before goes into the roll.
    static func reload(_ outline: NSOutlineView, with sections: [Node], coordinator: Coordinator, didReload: () -> Void) {
        let oldTitle = SectionTitleRollMac.headerLabel(in: outline)?.stringValue
        coordinator.sections = sections
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        didReload()
        SectionTitleRollMac.roll(from: oldTitle, in: outline)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? sidebarWidth, proposal.height ?? 400)
    }

    /// Group rows are what NSOutlineView collapses: on hover they show a chevron at the right,
    /// and the section slides closed or open.
    private static func makeNode(_ row: SidebarSection.Row) -> Node {
        Node(
            title: row.title,
            icon: row.icon,
            item: row.item,
            ejectable: row.ejectable,
            isFolder: row.isFolder,
            children: row.children.map(makeNode),
            subscriptionID: row.subscriptionID,
            sourcePluginID: row.sourcePluginID,
            isSyncing: row.isSyncing,
            hasError: row.hasError,
            errorTooltip: row.errorTooltip
        )
    }
    static func sections(devices: [String], playlists: [PlaylistInfo], videoPlaylists: [PlaylistInfo], media: SidebarItem, sidebarOrder: [String: [String]], hiddenEntries: [String]?) -> [Node] {
        // The iPods live at the rail's bottom, not in this list.
        let nodes = sidebarSections(
            devices: devices, playlists: playlists, videoPlaylists: videoPlaylists, media: media,
            sidebarOrder: sidebarOrder, hiddenEntries: hiddenEntries,
            favoriteIcon: AppModel.shared.appearance.favoriteIcon.rawValue,
            subscription: AppModel.shared.subscriptions.playlists.sidebarInfo(for:)
        ).filter { $0.title != "iPods" }.map { section in
            Node(title: section.title, children: section.rows.map(makeNode))
        }
        nodes.first?.isMain = true
        return nodes
    }
}
#endif
