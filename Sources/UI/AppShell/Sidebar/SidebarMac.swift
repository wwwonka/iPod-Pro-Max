#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit
import MediaKit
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
    var onNewSpotifyPlaylist: () -> Void = {}
    var onNewYouTubeMusicPlaylist: () -> Void = {}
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

    private var playlists: [Playlist] { library?.playlists ?? [] }
    private var videoPlaylists: [Playlist] { library?.videoPlaylists ?? [] }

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
        ListAppearance.shared.observe(context.coordinator) { [weak coordinator = context.coordinator] in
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
        if case .device = selection { MacChrome.shared.setSidebarAvailable(false) } else { MacChrome.shared.setSidebarAvailable(true) }
        coordinator.onEject = onEject
        coordinator.onAdd = onAdd
        coordinator.onReorder = onReorder
        coordinator.onToggleEntry = onToggleEntry
        coordinator.hiddenEntries = hiddenSidebarEntries
        coordinator.onAddMusicFolder = onAddMusicFolder
        coordinator.onCreatePlaylist = onCreatePlaylist
        coordinator.onNewSubscription = onNewSubscription
        coordinator.onImportRemotePlaylists = onImportRemotePlaylists
        coordinator.onNewSpotifyPlaylist = onNewSpotifyPlaylist
        coordinator.onNewYouTubeMusicPlaylist = onNewYouTubeMusicPlaylist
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
        if let media = selection.media { coordinator.media = media }
        let deviceKey: [String] = devices.map { $0 + (ConnectedDeviceTitles.names[$0] ?? "") }
        let playlistKey: [String] = (playlists + videoPlaylists).map {
            let isSubSync = $0.subscriptionID != nil && SubscriptionController.shared.isSyncing(playlistID: $0.id)
            let hasErr = ($0.subscriptionID != nil && !(SubscriptionController.shared.subscription(forPlaylistID: $0.id)?.lastError ?? "").isEmpty)
            return $0.id + $0.name + ($0.isFolder ? "F" : "P") + ($0.parentID ?? "") + ($0.subscriptionID ?? "") + (isSubSync ? "S" : "") + (hasErr ? "E" : "")
        }
        let orderKey: [String] = sidebarOrder.keys.sorted().flatMap { ["#", $0] + (sidebarOrder[$0] ?? []) }
        let key: [String] = deviceKey + ["|"] + playlistKey + ["|", coordinator.media.title] + orderKey + ["|"] + (hiddenSidebarEntries ?? ["default"])
        if key != coordinator.key && !coordinator.isReordering {
            coordinator.key = key
            if coordinator.skipNextReload {
                coordinator.skipNextReload = false
            } else {
                coordinator.sections = Self.sections(devices: devices, playlists: playlists, videoPlaylists: videoPlaylists, media: coordinator.media, sidebarOrder: sidebarOrder, hiddenEntries: hiddenSidebarEntries)
                outline.reloadData()
                outline.expandItem(nil, expandChildren: true)
                (scroll as? PinnedScrollView)?.sectionDidReload()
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
    private static func sections(devices: [String], playlists: [Playlist], videoPlaylists: [Playlist], media: SidebarItem, sidebarOrder: [String: [String]], hiddenEntries: [String]?) -> [Node] {
        // The iPods live at the rail's bottom, not in this list.
        let nodes = sidebarSections(devices: devices, playlists: playlists, videoPlaylists: videoPlaylists, media: media, sidebarOrder: sidebarOrder, hiddenEntries: hiddenEntries).filter { $0.title != "iPods" }.map { section in
            Node(title: section.title, children: section.rows.map(makeNode))
        }
        nodes.first?.isMain = true
        return nodes
    }

    /// Scroll view that keeps its pinned width during sidebar open/close animations so
    /// `NSSplitViewResizingDelegate.carry` cannot stretch it when the pane nears full width.
    final class PinnedScrollView: NSScrollView {
        var allowsFrameWidthMutation = false
        /// Builds the list of another section, for a swipe to show beside this one.
        var makePeek: ((SidebarItem) -> PinnedScrollView?)?
        /// A peek list owns its coordinator (the outline only holds it weakly).
        var peekCoordinator: Sidebar.Coordinator?
        private let sectionSwipe = SidebarSectionSwipe()

        /// The list now shows the section a swipe switched to.
        func sectionDidReload() { sectionSwipe.listDidReload(self) }

        /// A peek list sends its scrolling to the sidebar's list, whose swipe moves both.
        weak var scrollOwner: PinnedScrollView?

        override func scrollWheel(with event: NSEvent) {
            if let scrollOwner { scrollOwner.scrollWheel(with: event); return }
            if sectionSwipe.handle(event, in: self) { return }
            super.scrollWheel(with: event)
        }

        override func setFrameSize(_ newSize: NSSize) {
            guard allowsFrameWidthMutation || !MacChrome.shared.isAnimatingSidebar else {
                super.setFrameSize(NSSize(width: frame.width, height: newSize.height))
                return
            }
            super.setFrameSize(newSize)
        }
    }

    /// Holds the list, filling it. The sidebar's glass card is drawn behind it by the column.
    final class SlidingContainer: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            // Clip horizontally while letting rows travel into the toolbar above us.
            clipsToBounds = false
            wantsLayer = true
            // The dark glass behind makes the list dark in either appearance.
            appearance = NSAppearance(named: .darkAqua)
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Tells the window chrome which view to slide.
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            if superview != nil { MainActor.assumeIsolated { MacChrome.shared.sidebarAnchor = self } }
        }

        private var resizeObserver: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { MainActor.assumeIsolated { MacChrome.shared.sidebarHierarchyDidChange() } }
            // The list's reach under the toolbar follows the window's size, not only this view's.
            resizeObserver = MainActor.assumeIsolated {
                watchWindowGeometry(of: self) { [weak self] in
                    guard let self else { return }
                    self.resizeSubviews(withOldSize: self.bounds.size)
                }
            }
        }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            defer { ContentReflectionView.refreshToolbarMask() }
            for dots in subviews where dots is SidebarPageDots {
                dots.setFrameOrigin(NSPoint(x: ((bounds.width - dots.frame.width) / 2).rounded(), y: dots.frame.minY))
            }
            let width = max(bounds.width, MacChrome.shared.pinnedSidebarContentWidth ?? 0)
            guard let scroll = subviews.first else { return }
            let reach = toolbarReach(of: self)
            let mask = (layer?.mask as? CAShapeLayer) ?? CAShapeLayer()
            mask.path = CGPath(rect: CGRect(x: 0, y: isFlipped ? -reach.extend : 0,
                                           width: bounds.width, height: bounds.height + reach.extend), transform: nil)
            layer?.mask = mask
            let target = NSRect(x: 0, y: isFlipped ? -reach.extend : 0, width: width, height: bounds.height + reach.extend)
            if let list = scroll as? NSScrollView, list.contentInsets.top != reach.inset {
                let atTop = list.contentView.bounds.minY <= -list.contentInsets.top + 0.5
                list.contentInsets = NSEdgeInsets(top: reach.inset, left: 0, bottom: 0, right: 0)
                list.scrollerInsets = .init() // contentInsets already offsets the scroller below the toolbar.
                if atTop { list.contentView.scroll(to: NSPoint(x: 0, y: -reach.inset)); list.reflectScrolledClipView(list.contentView) }
            }
            if scroll.frame != target {
                let pinned = scroll as? PinnedScrollView
                pinned?.allowsFrameWidthMutation = true
                scroll.frame = target
                pinned?.allowsFrameWidthMutation = false
                scroll.layoutSubtreeIfNeeded()
                if let outline = (scroll as? NSScrollView)?.documentView as? NSOutlineView {
                    outline.sizeLastColumnToFit()
                    outline.tile()
                    outline.layoutSubtreeIfNeeded()
                    outline.enumerateAvailableRowViews { rowView, _ in
                        rowView.needsDisplay = true
                    }
                }
            }
        }
    }

    final class Node: NSObject {
        let title: String
        var icon: String?
        let item: SidebarItem?
        let ejectable: Bool
        let isFolder: Bool
        var children: [Node]
        var subscriptionID: String?
        var sourcePluginID: String?
        var isSyncing: Bool
        var hasError: Bool
        var errorTooltip: String?
        /// The library's own section, at the top: it can't be collapsed, and has a "+" instead.
        var isMain = false

        init(
            title: String,
            icon: String? = nil,
            item: SidebarItem? = nil,
            ejectable: Bool = false,
            isFolder: Bool = false,
            children: [Node] = [],
            subscriptionID: String? = nil,
            sourcePluginID: String? = nil,
            isSyncing: Bool = false,
            hasError: Bool = false,
            errorTooltip: String? = nil
        ) {
            self.title = title
            self.icon = icon
            self.item = item
            self.ejectable = ejectable
            self.isFolder = isFolder
            self.children = children
            self.subscriptionID = subscriptionID
            self.sourcePluginID = sourcePluginID
            self.isSyncing = isSyncing
            self.hasError = hasError
            self.errorTooltip = errorTooltip
        }

        var isGroup: Bool { icon == nil }
    }

    /// An icon the sidebar's vibrancy leaves alone, so its accent color isn't washed out.
    final class FlatImageView: NSImageView {
        override var allowsVibrancy: Bool { false }
    }

    /// Icons in the accent color, white on the selected row, gray when dimmed: what SwiftUI's
    /// sidebar `Label` does.
    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private final class RenameTextView: NSTextView {
        private let localUndoManager = UndoManager()
        override var undoManager: UndoManager? { localUndoManager }

        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
            needsDisplay = true
            alignInsertionIndicator()
        }

        override func layout() {
            super.layout()
            alignInsertionIndicator()
        }

        override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
            super.updateInsertionPointStateAndRestartTimer(restartFlag)
            alignInsertionIndicator()
        }

        private func alignInsertionIndicator() {
            for subview in subviews where NSStringFromClass(type(of: subview)).contains("InsertionIndicator") {
                var f = subview.frame
                let pad = max(0, (f.width - 2.0) / 2.0)
                if f.minX <= textContainerInset.width + 0.5 {
                    f.origin.x = 0.5 - pad
                } else if f.maxX >= bounds.maxX - textContainerInset.width - 0.5 {
                    f.origin.x = max(0.5 - pad, bounds.maxX - 2.5 - pad)
                }
                if f != subview.frame {
                    subview.frame = f
                }
            }
        }

        override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            let sel = selectedRange()
            let len = (string as NSString).length
            guard len > 0, sel.length > 0 else { return }

            NSColor.selectedTextBackgroundColor.setFill()
            if sel.length == len {
                bounds.fill()
                return
            }

            guard let lm = layoutManager, let tc = textContainer else { return }
            let glyphRange = lm.glyphRange(forCharacterRange: sel, actualCharacterRange: nil)
            let origin = textContainerOrigin
            let insetX = textContainerInset.width
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: glyphRange,
                in: tc
            ) { enclosingRect, _ in
                var r = enclosingRect.offsetBy(dx: origin.x, dy: origin.y)
                if r.minX <= origin.x + 0.5 {
                    let delta = r.minX
                    r.origin.x = 0
                    r.size.width += delta
                }
                if r.maxX >= self.bounds.maxX - insetX - 0.5 {
                    r.size.width = self.bounds.maxX - r.minX
                }
                r.fill()
            }
        }
    }

    final class SidebarCell: NSTableCellView, NSTextViewDelegate {
        private var emphasisObservers: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            emphasisObservers.forEach(NotificationCenter.default.removeObserver); emphasisObservers.removeAll()
            if let window {
                for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, MacWindowLifecycle.visualActivationDidChange] {
                    emphasisObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.updateTextEmphasis() }
                    })
                }
            }
            updateTextEmphasis()
        }
        private func updateTextEmphasis() {
            let opacity: CGFloat = MacWindowLifecycle.shared.isWindowVisuallyActive(window) ? 1 : 0.45
            textField?.alphaValue = opacity; headerLabel?.alphaValue = opacity
        }
        deinit { emphasisObservers.forEach(NotificationCenter.default.removeObserver) }

        var dimmed = false { didSet { updateTint() } }
        var forceBlackIcon = false { didSet { updateTint() } }
        var customIcon: NSImage? { didSet { updateTint() } }
        /// iPod rows only.
        var ejectButton: EjectButton?
        /// Subscribed playlist activity/error indicators.
        var syncSpinner: NSProgressIndicator?
        var errorIndicator: NSImageView?
        /// A section's name: big and white, in a label of its own. The source list restyles the
        /// text field of a group row as a small gray caption, whatever is set on it.
        var headerLabel: NSTextField?
        /// The main section's "+".
        var plusButton: NSButton?
        var keepPlusVisible = false
        var onPlus: () -> Void = {}
        var onRenameCommit: ((String) -> Void)?
        private var preEditTitle = ""
        private var renameBox: NSView?
        private var renameScrollView: NSScrollView?
        private var renameTextView: NSTextView?
        @objc func plusClicked(_ sender: NSButton) { onPlus() }

        func beginInlineEdit() {
            guard let textField, let outline = enclosingOutlineView, renameBox == nil else { return }
            preEditTitle = textField.stringValue
            let font = textField.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)

            let box = NSView(frame: .zero)
            box.wantsLayer = true
            box.layer?.cornerRadius = 5
            box.layer?.borderWidth = 0
            box.layer?.backgroundColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(0.5).cgColor

            let innerBox = NSView(frame: .zero)
            innerBox.wantsLayer = true
            innerBox.layer?.cornerRadius = 0
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            innerBox.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            innerBox.autoresizingMask = [.width, .height]

            let borderOverlay = PassthroughView(frame: .zero)
            borderOverlay.wantsLayer = true
            borderOverlay.layer?.cornerRadius = 0
            borderOverlay.layer?.borderWidth = 1.0 / max(1.0, outline.window?.backingScaleFactor ?? 2.0)
            borderOverlay.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.15)).cgColor
            borderOverlay.layer?.backgroundColor = NSColor.clear.cgColor
            borderOverlay.autoresizingMask = [.width, .height]

            let scroll = NSScrollView(frame: .zero)
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.verticalScroller?.controlSize = .small
            scroll.autoresizingMask = [.width, .height]

            let textView = RenameTextView(frame: .zero)
            textView.string = preEditTitle
            textView.font = font
            textView.drawsBackground = false
            textView.textColor = .labelColor
            textView.insertionPointColor = .controlAccentColor
            textView.selectedTextAttributes = [
                .backgroundColor: NSColor.clear,
                .foregroundColor: NSColor.labelColor,
            ]
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = true
            textView.isEditable = true
            textView.isSelectable = true
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.textContainerInset = NSSize(width: 2, height: 0)
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = false
            textView.delegate = self

            scroll.documentView = textView
            innerBox.addSubview(scroll)
            innerBox.addSubview(borderOverlay, positioned: .below, relativeTo: scroll)
            box.addSubview(innerBox)

            renameBox = box
            renameScrollView = scroll
            renameTextView = textView

            textField.isHidden = true
            outline.addSubview(box, positioned: .above, relativeTo: nil)
            resizeRenameBox(scrollToSelection: false)
            outline.window?.makeKey()
            outline.window?.makeFirstResponder(textView)
            textView.selectAll(nil)
            textView.scroll(.zero)
        }

        private func resizeRenameBox(scrollToSelection: Bool = true) {
            guard let box = renameBox,
                  let scroll = renameScrollView,
                  let textView = renameTextView,
                  let textField,
                  let outline = enclosingOutlineView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }

            let labelTitleRect = textField.cell?.titleRect(forBounds: textField.bounds) ?? textField.bounds
            let labelTextInOutline = outline.convert(textField.convert(labelTitleRect, to: self), from: self)
            let maxScrollWidth = max(44, outline.bounds.maxX - labelTextInOutline.minX - 20)

            textContainer.containerSize = NSSize(width: max(10, maxScrollWidth - 4), height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: textContainer)
            let glyphCount = layoutManager.numberOfGlyphs
            let used = glyphCount > 0
                ? layoutManager.boundingRect(forGlyphRange: NSRange(location: 0, length: glyphCount), in: textContainer)
                : .zero
            let font = textView.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let lineHeight = ceil(layoutManager.defaultLineHeight(for: font))
            let maxScrollHeight = lineHeight * 3

            let scrollW = min(maxScrollWidth, max(6, ceil(used.width) + 4))
            let contentH = max(lineHeight, ceil(used.height))
            let scrollH = min(maxScrollHeight, contentH)
            scroll.hasVerticalScroller = contentH > maxScrollHeight
            scroll.scrollerStyle = .overlay
            scroll.verticalScroller?.controlSize = .mini

            let originX = labelTextInOutline.minX - 3
            let originY = labelTextInOutline.minY - 3
            box.frame = NSRect(x: originX, y: originY, width: scrollW + 6, height: scrollH + 6)
            if let inner = box.subviews.first {
                inner.frame = box.bounds.insetBy(dx: 3, dy: 3)
                scroll.frame = inner.bounds
                inner.subviews.last?.frame = inner.bounds
            }
            textView.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(scrollH, contentH))
            if scrollToSelection {
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }

        func textDidChange(_ notification: Notification) {
            resizeRenameBox()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let outline = enclosingOutlineView
                finishInlineEdit(commit: true)
                if let outline { outline.window?.makeFirstResponder(outline) }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                let outline = enclosingOutlineView
                finishInlineEdit(commit: false)
                if let outline { outline.window?.makeFirstResponder(outline) }
                return true
            }
            return false
        }

        private var enclosingOutlineView: NSOutlineView? {
            var v: NSView? = superview
            while let current = v {
                if let outline = current as? NSOutlineView { return outline }
                v = current.superview
            }
            return nil
        }

        func textDidEndEditing(_ notification: Notification) {
            finishInlineEdit(commit: true)
        }

        var isEditingInline: Bool { renameBox != nil }

        func ensureSyncIndicators() {
            if syncSpinner == nil {
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.isDisplayedWhenStopped = false
                spinner.isHidden = true
                spinner.translatesAutoresizingMaskIntoConstraints = false
                addSubview(spinner)
                NSLayoutConstraint.activate([
                    spinner.widthAnchor.constraint(equalToConstant: 14),
                    spinner.heightAnchor.constraint(equalToConstant: 14),
                    spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
                    spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                ])
                syncSpinner = spinner
            }
            if errorIndicator == nil {
                let img = NSImageView()
                // Grey like the sidebar's other symbols: one tint, no yellow multicolor fill.
                var warning = systemSymbol("exclamationmark.triangle.fill", description: "Playlist couldn’t be loaded", pointSize: 12)
                if #available(macOS 13, *) { warning = warning?.withSymbolConfiguration(.preferringMonochrome()) }
                warning?.isTemplate = true
                img.image = warning
                img.contentTintColor = .secondaryLabelColor
                img.isHidden = true
                img.translatesAutoresizingMaskIntoConstraints = false
                addSubview(img)
                NSLayoutConstraint.activate([
                    img.widthAnchor.constraint(equalToConstant: 14),
                    img.heightAnchor.constraint(equalToConstant: 14),
                    img.centerYAnchor.constraint(equalTo: centerYAnchor),
                    img.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                ])
                errorIndicator = img
            }
        }

        func finishInlineEdit(commit: Bool) {
            guard let box = renameBox, let textView = renameTextView, let textField else { return }
            let edited = textView.string
            renameBox = nil
            renameScrollView = nil
            renameTextView = nil
            box.removeFromSuperview()
            textField.isHidden = false
            let trimmed = edited.trimmingCharacters(in: .whitespacesAndNewlines)
            if commit && !trimmed.isEmpty {
                textField.stringValue = trimmed
                onRenameCommit?(trimmed)
            } else {
                textField.stringValue = preEditTitle
            }
        }

        // The "+" shows while the pointer is on the section's header, fading in and out.
        private var headerTracking: NSTrackingArea?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let headerTracking { removeTrackingArea(headerTracking) }
            guard plusButton != nil else { return }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area)
            headerTracking = area
        }
        override func mouseEntered(with event: NSEvent) {
            guard !MacChrome.shared.isAnimatingSidebar else { return }
            fadePlus(to: 1)
        }
        override func mouseExited(with event: NSEvent) {
            guard !keepPlusVisible else { return }
            fadePlus(to: 0)
        }
        func fadePlus(to alpha: CGFloat, duration: TimeInterval? = nil) {
            guard let plus = plusButton, !plus.isHidden else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration ?? (alpha == 0 ? 0.3 : 0.2)
                context.timingFunction = CAMediaTimingFunction(name: alpha == 0 ? .easeIn : .easeOut)
                plus.animator().alphaValue = alpha
            }
        }
        /// A reused cell starts without the "+".
        func resetPlus() { plusButton?.alphaValue = 0 }

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet {
                updateTint()
                ejectButton?.onAccent = backgroundStyle == .emphasized
            }
        }

        func updateTint() {
            let color: NSColor =
                forceBlackIcon ? .black
                : dimmed ? .secondaryLabelColor
                : backgroundStyle == .emphasized ? .alternateSelectedControlTextColor
                : .controlAccentColor
            imageView?.contentTintColor = color
            if let customIcon {
                imageView?.image = Self.colored(customIcon, color: color)
                return
            }
            // The source list overrides a template image's tint with its own gray, so the symbol
            // carries its color itself (a palette configuration the list can't restyle).
            if #available(macOS 12, *), let image = imageView?.image,
               let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) {
                imageView?.image = tinted
            }
        }

        private static func colored(_ source: NSImage, color: NSColor) -> NSImage {
            let result = NSImage(size: source.size, flipped: false) { rect in
                source.draw(in: rect)
                color.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            result.accessibilityDescription = source.accessibilityDescription
            result.alignmentRect = source.alignmentRect
            return result
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateTint()
        }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var sections: [Node] = []
        var key: [String] = []
        var media: SidebarItem = .music
        var onSelect: (SidebarItem) -> Void = { _ in }
        var onEject: (SidebarItem) -> Void = { _ in }
        var onAdd: (SidebarItem) -> Void = { _ in }
        var onReorder: (String, [SidebarItem]) -> Void = { _, _ in }
        var onToggleEntry: (String) -> Void = { _ in }
        var hiddenEntries: [String]?
        var onAddMusicFolder: () -> Void = {}
        var onCreatePlaylist: (Bool) -> Void = { _ in }
        var onNewSubscription: () -> Void = {}
        var onImportRemotePlaylists: () -> Void = {}
        var onNewSpotifyPlaylist: () -> Void = {}
        var onNewYouTubeMusicPlaylist: () -> Void = {}
        var onRenamePlaylist: (String, String) -> Void = { _, _ in }
        var onDeletePlaylist: (String) -> Void = { _ in }
        var onRefreshSubscription: (String) -> Void = { _ in }
        var onStopSubscription: (String) -> Void = { _ in }
        var onAddTracksToPlaylist: ([String], String) -> Void = { _, _ in }
        var onAddTracksToFavorites: ([String]) -> Void = { _ in }
        var onUnsubscribePlaylist: (String) -> Void = { _ in }
        var onMovePlaylistToFolder: (String, String?, Int?) -> Void = { _, _, _ in }
    var onSendPlaylistToDevice: (String, String) -> Void = { _, _ in }
        var isReordering = false
        var skipNextReload = false
        weak var outline: NSOutlineView?
        /// Libraries that have something to add.
        private static let addable: Set<SidebarItem> = [.music, .podcasts, .audiobooks, .videos]
        var isSyncingSelection = false

        func findNode(for target: SidebarItem) -> Node? {
            func search(_ nodes: [Node]) -> Node? {
                for n in nodes {
                    if n.item == target { return n }
                    if let found = search(n.children) { return found }
                }
                return nil
            }
            return search(sections)
        }

        @MainActor func showPlaylistsMenu(from button: NSButton, in cell: SidebarCell, includeAddMusicFolder: Bool) {
            cell.keepPlusVisible = true
            let menu = NSMenu()
            if includeAddMusicFolder {
                let addFolder = NSMenuItem(title: "Add New Music local folder", action: #selector(menuAddMusicFolder), keyEquivalent: "")
                addFolder.target = self
                menu.addItem(addFolder)
                menu.addItem(.separator())
            }
            let newPlaylist = NSMenuItem(title: "New Playlist", action: #selector(menuNewPlaylist), keyEquivalent: "")
            newPlaylist.target = self
            let newFolder = NSMenuItem(title: "New Playlist Folder", action: #selector(menuNewPlaylistFolder), keyEquivalent: "")
            newFolder.target = self
            let newSub = NSMenuItem(title: "New Subscription…", action: #selector(menuNewSubscription), keyEquivalent: "")
            newSub.target = self
            let importPlaylists = NSMenuItem(title: "Import Playlists from Account…", action: #selector(menuImportRemotePlaylists), keyEquivalent: "")
            importPlaylists.target = self
            let newSpotify = NSMenuItem(title: "New Spotify Playlist…", action: #selector(menuNewSpotifyPlaylist), keyEquivalent: "")
            newSpotify.target = self
            let newYTMusic = NSMenuItem(title: "New YouTube Music Playlist…", action: #selector(menuNewYouTubeMusicPlaylist), keyEquivalent: "")
            newYTMusic.target = self
            menu.addItem(newPlaylist)
            menu.addItem(newFolder)
            menu.addItem(newSub)
            menu.addItem(importPlaylists)
            menu.addItem(newSpotify)
            menu.addItem(newYTMusic)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
            cell.keepPlusVisible = false
            if let window = cell.window {
                let pt = cell.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if !cell.bounds.contains(pt) {
                    cell.fadePlus(to: 0)
                }
            } else {
                cell.fadePlus(to: 0)
            }
        }
        @objc private func menuAddMusicFolder() { onAddMusicFolder() }
        @objc private func menuNewPlaylist() { onCreatePlaylist(false) }
        @objc private func menuNewPlaylistFolder() { onCreatePlaylist(true) }
        @objc private func menuNewSubscription() { onNewSubscription() }
        @objc private func menuImportRemotePlaylists() { onImportRemotePlaylists() }
        @objc private func menuNewSpotifyPlaylist() { onNewSpotifyPlaylist() }
        @objc private func menuNewYouTubeMusicPlaylist() { onNewYouTubeMusicPlaylist() }

        @MainActor func refreshFavoriteIcon() {
            let iconName = ListAppearance.shared.favoriteIcon == .heart ? "heart" : "star"
            for section in sections {
                for child in section.children where child.item == .favorites {
                    child.icon = iconName
                }
            }
            guard let outline else { return }
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.item == .favorites,
                      let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else { continue }
                let image = systemSymbol(iconName)
                cell.customIcon = nil
                cell.imageView?.image = image
                cell.updateTint()
                cell.needsDisplay = true
            }
            outline.needsDisplay = true
        }

        @MainActor func commitReorder(group: Node, in outline: NSOutlineView) {
            let items = group.children.compactMap(\.item)
            let selected = outline.selectedRow >= 0 ? (outline.item(atRow: outline.selectedRow) as? Node)?.item : nil
            outline.reloadData()
            outline.expandItem(nil, expandChildren: true)
            if let selected { select(selected, in: outline) }
            onReorder(group.isFolder ? "Playlists" : group.title, items)
        }

        /// Updates `sections` and reloads `outline` synchronously on drop so folder moves feel instant.
        func applyLocalFolderMove(playlistID: String, toFolder folderID: String?, atIndex insertIndex: Int?, in outline: NSOutlineView) {
            guard let playlistsSection = sections.first(where: { $0.title == "Playlists" }) else { return }
            let prevSelected = outline.selectedRow >= 0 ? (outline.item(atRow: outline.selectedRow) as? Node)?.item : nil
            var movedNode: Node?
            if let topIdx = playlistsSection.children.firstIndex(where: {
                if case .playlist(let id) = $0.item { return id == playlistID }
                return false
            }) {
                movedNode = playlistsSection.children.remove(at: topIdx)
            } else {
                for folder in playlistsSection.children where folder.isFolder {
                    if let subIdx = folder.children.firstIndex(where: {
                        if case .playlist(let id) = $0.item { return id == playlistID }
                        return false
                    }) {
                        movedNode = folder.children.remove(at: subIdx)
                        break
                    }
                }
            }
            guard let movedNode else { return }
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            if let folderID, let targetFolder = playlistsSection.children.first(where: {
                if case .playlist(let id) = $0.item, $0.isFolder { return id == folderID }
                return false
            }) {
                let idx = insertIndex.map { max(0, min(targetFolder.children.count, $0)) } ?? targetFolder.children.count
                targetFolder.children.insert(movedNode, at: idx)
                outline.reloadData()
                outline.expandItem(targetFolder)
            } else {
                let idx = insertIndex.map { max(0, min(playlistsSection.children.count, $0)) } ?? playlistsSection.children.count
                playlistsSection.children.insert(movedNode, at: idx)
                outline.reloadData()
            }
            if let prevSelected {
                select(prevSelected, in: outline)
            }
            NSAnimationContext.endGrouping()
            skipNextReload = true
        }

        // Drops are decided by `MusicDropOutlineView` itself (it answers the drag events, see there): the
        // table's own validate/accept path is what draws the frame we don't want.

        private var busyDevices: Set<String> = []
        func updateActivity(_ devices: Set<String>, in outline: NSOutlineView) {
            busyDevices = devices
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node,
                      case .device(let id) = node.item,
                      let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else { continue }
                cell.ejectButton?.isBusy = devices.contains(id)
            }
        }
        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            NeutralSidebarRow()
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? sections.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? sections[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let node = item as? Node else { return false }
            return node.isGroup || node.isFolder
        }

        /// The library's own section stays open, with no disclosure arrow.
        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            (item as? Node)?.isMain != true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
            (item as? Node)?.isMain != true
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            (item as? Node)?.isGroup ?? false
        }

        func outlineViewItemWillCollapse(_ notification: Notification) {
            endInlineEditAndDeselect(in: notification.object as? NSOutlineView)
        }

        func outlineViewItemWillExpand(_ notification: Notification) {
            endInlineEditAndDeselect(in: notification.object as? NSOutlineView)
        }

        private func endInlineEditAndDeselect(in outline: NSOutlineView?) {
            guard let outline else { return }
            var ended = false
            outline.enumerateAvailableRowViews { rowView, _ in
                if let cell = rowView.view(atColumn: 0) as? SidebarCell, cell.isEditingInline {
                    cell.finishInlineEdit(commit: true)
                    ended = true
                }
            }
            if ended {
                outline.window?.makeFirstResponder(outline)
            }
        }

        /// Room for the big section name; a sub-section's native caption takes less.
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            guard let node = item as? Node, node.isGroup else { return max(outlineView.rowHeight, SidebarMetrics.rowHeight) }
            return node.isMain ? 38 : SidebarMetrics.subHeaderHeight
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? Node)?.item != nil
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            // The library's own section has a big title; any other group (Playlists) is a native
            // source-list header: a small gray caption the system draws and collapses.
            let id = NSUserInterfaceItemIdentifier(node.isMain ? "HeaderCell" : node.isGroup ? "SubHeaderCell" : node.ejectable ? "DeviceCell" : "DataCell")
            let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
                ?? Self.makeCell(id, group: node.isGroup, main: node.isMain, ejectable: node.ejectable)
            if let eject = (cell as? SidebarCell)?.ejectButton, let item = node.item {
                eject.action = { [weak self] in self?.onEject(item) }
                if case .device(let id) = item { eject.isBusy = busyDevices.contains(id) }
            }
            cell.textField?.stringValue = node.isMain ? "" : node.title
            if node.isMain { (cell as? SidebarCell)?.headerLabel?.stringValue = node.title }
            if let plus = (cell as? SidebarCell)?.plusButton, let sidebarCell = cell as? SidebarCell {
                let showMainPlus = node.isMain && Self.addable.contains(media)
                let showPlaylistsPlus = node.isGroup && !node.isMain && node.title == "Playlists"
                plus.isHidden = !(showMainPlus || showPlaylistsPlus)
                sidebarCell.resetPlus()
                if showPlaylistsPlus {
                    sidebarCell.onPlus = { [weak self, weak plus, weak sidebarCell] in
                        guard let self, let plus, let sidebarCell else { return }
                        self.showPlaylistsMenu(from: plus, in: sidebarCell, includeAddMusicFolder: false)
                    }
                } else if node.isMain && media == .music {
                    sidebarCell.onPlus = { [weak self, weak plus, weak sidebarCell] in
                        guard let self, let plus, let sidebarCell else { return }
                        self.showPlaylistsMenu(from: plus, in: sidebarCell, includeAddMusicFolder: true)
                    }
                } else {
                    let target = media
                    sidebarCell.onPlus = { [weak self] in self?.onAdd(target) }
                }
            }
            if case .playlist(let id) = node.item {
                (cell as? SidebarCell)?.onRenameCommit = { [weak self] name in
                    self?.onRenamePlaylist(id, name)
                }
            } else {
                (cell as? SidebarCell)?.onRenameCommit = nil
            }
            if node.subscriptionID != nil {
                let badge = node.sourcePluginID.flatMap { pid in
                    PluginController.shared.plugins.first(where: { $0.id == pid })?.badgeSVG
                }
                // The row style's symbol size, like "clock" for Recently Added (11/13/15 pt).
                let rowSymbolSize: Double
                switch outlineView.effectiveRowSizeStyle {
                case .small: rowSymbolSize = 11
                case .large: rowSymbolSize = 15
                default: rowSymbolSize = 13
                }
                let composite = subscriptionSidebarSymbol(
                    pluginID: node.sourcePluginID,
                    parsedBadge: badge,
                    description: node.title,
                    pointSize: rowSymbolSize
                )
                (cell as? SidebarCell)?.customIcon = composite
                cell.imageView?.image = composite
            } else if let icon = node.icon {
                let image = systemSymbol(icon, pointSize: nil)
                // AppKit automatically substitutes filled variants in source lists. Keep the
                // TV Shows glyph on the explicitly requested outline `tv`, selected or not.
                (cell as? SidebarCell)?.customIcon = customSymbols[icon] != nil || icon == "tv" || icon == "microphone.dynamic.on.stand" ? image : nil
                cell.imageView?.image = image
            }
            if let sidebarCell = cell as? SidebarCell {
                if node.isSyncing {
                    sidebarCell.ensureSyncIndicators()
                    sidebarCell.syncSpinner?.isHidden = false
                    sidebarCell.syncSpinner?.startAnimation(nil)
                    sidebarCell.errorIndicator?.isHidden = true
                } else if node.hasError {
                    sidebarCell.ensureSyncIndicators()
                    sidebarCell.syncSpinner?.stopAnimation(nil)
                    sidebarCell.syncSpinner?.isHidden = true
                    sidebarCell.errorIndicator?.isHidden = false
                    sidebarCell.errorIndicator?.toolTip = node.errorTooltip ?? "Sync failed"
                } else {
                    sidebarCell.syncSpinner?.stopAnimation(nil)
                    sidebarCell.syncSpinner?.isHidden = true
                    sidebarCell.errorIndicator?.isHidden = true
                }
            }
            // Placeholder rows ("No iPod connected", "New Playlist…") are dimmed, as in SwiftUI.
            let dimmed = !node.isGroup && node.item == nil
            if !node.isGroup {
                cell.textField?.textColor = dimmed ? .secondaryLabelColor : nil
                cell.textField?.lineBreakMode = MacChrome.shared.isAnimatingSidebar ? .byClipping : .byTruncatingTail
            }
            (cell as? SidebarCell)?.dimmed = dimmed
            (cell as? SidebarCell)?.updateTint()
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            if let outline = notification.object as? NSOutlineView {
                outline.window?.invalidateCursorRects(for: outline)
            }
            guard !isSyncingSelection, let outline = notification.object as? NSOutlineView,
                  let item = (outline.item(atRow: outline.selectedRow) as? Node)?.item
            else { return }
            onSelect(item)
        }

        var suppressedSelectionItem: SidebarItem?

        func select(_ selection: SidebarItem, in outline: NSOutlineView) {
            if let suppressed = suppressedSelectionItem {
                if selection == suppressed { return }
                suppressedSelectionItem = nil
            }
            let row = findNode(for: selection).map { outline.row(forItem: $0) } ?? -1
            guard row >= 0, row != outline.selectedRow else { return }
            isSyncingSelection = true
            outline.selectRowIndexes([row], byExtendingSelection: false)
            isSyncingSelection = false
        }

        /// Source-list cells: NSTableCellView sizes the text and icon for the row size style.
        private static func makeCell(_ id: NSUserInterfaceItemIdentifier, group: Bool, main: Bool, ejectable: Bool) -> NSTableCellView {
            let cell = SidebarCell()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = group ? .byClipping : .byTruncatingTail
            text.usesSingleLineMode = true
            text.maximumNumberOfLines = 1
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            // Whatever ties a title to the row's right edge gives way first. While the sidebar slides open
            // or shut the row gets narrower than its icon and title together: with every constraint
            // required, Auto Layout broke the icon's width instead (22 pt down to 3), and the glyph,
            // centered in that frame, drifted left. The title is what shrinks; the icon never moves.
            func yielding(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
                constraint.priority = NSLayoutConstraint.Priority(999)
                return constraint
            }
            var constraints: [NSLayoutConstraint] = group && !main
                ? [text.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2)]
                : [text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)]
            if ejectable {
                let eject = EjectButton()
                eject.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(eject)
                cell.ejectButton = eject
                typealias M = SidebarMetrics
                constraints += [
                    eject.widthAnchor.constraint(equalToConstant: M.ejectSize),
                    eject.heightAnchor.constraint(equalToConstant: M.ejectSize),
                    eject.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    eject.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -M.ejectTrailing),
                    yielding(text.trailingAnchor.constraint(lessThanOrEqualTo: eject.leadingAnchor, constant: -2)),
                ]
            } else if !group {
                constraints.append(yielding(text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2)))
            } else {
                constraints.append(yielding(text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4)))
            }
            if group && !main {
                // A sub-section's caption lines up with the rows' icons, as in the Finder.
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: SidebarMetrics.subHeaderTextX))
                let plus = NSButton(image: systemSymbol("plus.circle", description: "Add Playlist", pointSize: 14) ?? NSImage(), target: nil, action: nil)
                plus.isBordered = false
                plus.contentTintColor = .secondaryLabelColor
                plus.toolTip = "Add Playlist or Music Folder"
                plus.isHidden = true
                plus.target = cell
                plus.action = #selector(SidebarCell.plusClicked(_:))
                plus.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(plus)
                cell.plusButton = plus
                constraints += [
                    plus.widthAnchor.constraint(equalToConstant: 22),
                    plus.heightAnchor.constraint(equalToConstant: 22),
                    plus.centerYAnchor.constraint(equalTo: text.centerYAnchor),
                    plus.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                ]
            } else if group {
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
                let label = NSTextField(labelWithString: "")
                label.font = .systemFont(ofSize: SidebarMetrics.titleFontSize, weight: .bold)
                label.textColor = .white
                label.lineBreakMode = .byClipping
                label.usesSingleLineMode = true
                label.maximumNumberOfLines = 1
                label.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(label)
                cell.headerLabel = label
                let plus = NSButton(image: systemSymbol("plus.circle", description: "Add", pointSize: 15) ?? NSImage(), target: nil, action: nil)
                plus.isBordered = false
                plus.contentTintColor = .secondaryLabelColor
                plus.toolTip = "Add"
                plus.isHidden = true
                plus.target = cell
                plus.action = #selector(SidebarCell.plusClicked(_:))
                plus.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(plus)
                cell.plusButton = plus
                constraints += [
                    plus.widthAnchor.constraint(equalToConstant: 24),
                    plus.heightAnchor.constraint(equalToConstant: 24),
                    plus.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: -SidebarMetrics.headerLift),
                    plus.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                ]
                constraints += [
                    label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    // The first title is centered on the rail's top icon (the iPod's): measured, the
                    // text sat 2.75 pt lower than it.
                    label.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: -SidebarMetrics.headerLift),
                    yielding(label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -24)),
                ]
            } else {
                let image = FlatImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                image.setContentCompressionResistancePriority(.required, for: .horizontal)
                image.setContentHuggingPriority(.required, for: .horizontal)
                cell.addSubview(image)
                cell.imageView = image
                // Fixed-width icon column, so every title starts at the same x.
                image.imageAlignment = .alignCenter
                constraints += [
                    image.widthAnchor.constraint(equalToConstant: 22),
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                ]
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }
    }
}
#endif
