#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import MacTheme
import SwiftCrossUI

@MainActor func playTracksInOrder(_ rows: [TrackRow], onPlay: (TrackRow, [TrackRow]) -> Void) {
    if let first = AppModel.shared.playback.first(of: rows, shuffled: false) { onPlay(first, rows) }
}

@MainActor func shuffleTracks(_ rows: [TrackRow], onPlay: (TrackRow, [TrackRow]) -> Void) {
    if let first = AppModel.shared.playback.first(of: rows, shuffled: true) { onPlay(first, rows) }
}

// Shared row views still use this name.
typealias PageMetrics = AlbumPageStyle

@MainActor
final class PageBackButtonMac: SectionBarButtonMac {
    private let glyph = NSImageView()

    init(label: String) {
        super.init(width: AlbumPageStyle.backSize)
        glyph.image = systemSymbol("chevron.left", pointSize: 13)
        glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        setAccessibilityElement(true)
        setAccessibilityLabel(label)
        toolTip = label
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }

    override func updateTint() {
        glyph.contentTintColor = hovered ? .labelColor : .secondaryLabelColor
    }
}

@MainActor struct PageNavigationBackButtonMac: NSViewRepresentable {
    var onBack: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBack: onBack) }
    func makeNSView(context: Context) -> PageBackButtonMac {
        let button = PageBackButtonMac(label: AlbumPageText.back)
        button.target = context.coordinator
        button.action = #selector(Coordinator.clicked(_:))
        RevealMac.play(.row, on: button)
        return button
    }
    func updateNSView(_ button: PageBackButtonMac, context: Context) {
        context.coordinator.onBack = onBack
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PageBackButtonMac, context: Context) -> ViewSize {
        ViewSize(AlbumPageStyle.backSize, AlbumPageStyle.backSize)
    }

    @MainActor final class Coordinator: NSObject {
        var onBack: () -> Void
        init(onBack: @escaping () -> Void) { self.onBack = onBack }
        @objc func clicked(_ sender: NSButton) { onBack() }
    }
}

enum AlbumPageBackGesture {
    @discardableResult
    static func handle(deltaX: CGFloat, onBack: () -> Void) -> Bool {
        guard deltaX < 0 else { return false }
        onBack()
        return true
    }
}

/// The scrolling content: the album's header, then its songs, as one page.
@MainActor private final class PageContent: NSView {
    override var isFlipped: Bool { true }
}

@MainActor final class AlbumPageScrollView: NSScrollView {
    var onBackGesture: () -> Void = {}

    override func swipe(with event: NSEvent) {
        if AlbumPageBackGesture.handle(deltaX: event.deltaX, onBack: onBackGesture) { return }
        super.swipe(with: event)
    }
}

/// The Album page: opened from a cover in the grid, over the grid (which stays as it was underneath,
/// scroll position included, and takes no clicks, scrolls or drags while the page is open).
/// The whole page scrolls; the back button stays. `AlbumPageTransition` animates it in and out.
@MainActor final class AlbumPageView: NSView {
    var onBack: () -> Void = {}
    var onCancel: () -> Void = {}
    var onCollectionMenu: ((NSMenu) -> Void)?
    /// The whole playlist's download button, left of the others.
    var downloadPhase: () -> DownloadPhase? = { nil }
    var onDownload: (() -> Void)? {
        didSet { header.onDownload = onDownload }
    }
    var onRefresh: (() -> Void)? {
        didSet { header.onRefresh = onRefresh; needsLayout = true }
    }
    var onEdit: (() -> Void)? {
        didSet { header.onEdit = onEdit; needsLayout = true }
    }
    var emptyState: EmptyStateContent {
        get { emptyView.content }
        set { emptyView.content = newValue }
    }
    private var isEmptyCollection: Bool { album?.rows.isEmpty == true }
    let controls = SectionControlsMac()
    var albumDetail = AlbumDetail()
    private lazy var controlsBar = TranslucentPageHeaderBar(scrollView: scroll)

    func dismissFilterIfNeeded() -> Bool {
        guard controls.isOpen || !controls.field.stringValue.isEmpty else { return false }
        controls.dismissFilter()
        return true
    }

    func showControls(scope: SectionScope, options: CollectionOptions, count: Int,
                      onText: @escaping (String) -> Void, onChoice: @escaping (AlbumBrowserMenu.Choice) -> Void) {
        let counter = SectionCounter.shown(count, .songs, query: options.query, favoritesOnly: options.favoritesOnly)
        controls.show(.init(scope: scope, counter: counter, text: options.text, resetRevision: options.filterRevision, onText: onText))
        controls.menuButton.options.favoritesOnly = options.favoritesOnly
        controls.menuButton.trackItems = { options.menu(playlist: scope.isPlaylist) }
        controls.menuButton.onChoice = onChoice
    }

    private func refreshAlbum() {
        guard let sourceAlbum = albumDetail.source else { return }
        show(sourceAlbum, image: cover.image, folder: table.folder, onPlay: onPlay,
             onToggleFavorite: table.onToggleFavorite)
    }
    weak var animationClock: CALayer?
    var transitionGeneration = 0
    var transitionMarkers: [CALayer] = []
    var sourceLabels: [NSView] = []
    /// Space the toolbar covers at the top: the page starts below it.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }

    let header = AlbumPageHeaderView()
    var cover: NSImageView { header.cover }
    var coverShadow: NSView { header.coverShadow }
    let backButton = PageBackButtonMac(label: AlbumPageText.back)
    let scroll = AlbumPageScrollView()
    private let content = PageContent()
    let table = SongTable()
    let footer = NSTextField(labelWithString: "")
    let columnHeader = PlaylistColumnHeader()
    /// Between an album's header and its first song.
    private let rule = NSBox()
    /// Takes over under the toolbar once the header's buttons have scrolled away.
    private(set) lazy var compactHeader = CompactPageHeaderView(scrollView: scroll)
    private var compactThreshold: CGFloat = 0
    private let emptyView = PlaylistEmptyStateView()
    /// The song list, for the transitions.
    var songList: NSView { table }
    /// What covers the grid: a blur of it (faintly readable), a veil, then the cover's colours, all
    /// below the toolbar. They fade in with the opening and out on the way back.
    let backdrop = AlbumPageBackdrop()
    private var scrollObserver: NSObjectProtocol?
    private(set) var album: AlbumInfo?
    private var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// Songs that have already made their entrance: scrolling back doesn't replay it.
    private var shownRows = Set<Int>()
    /// After the opening, songs scrolled into view make the same entrance.
    var animatesNewRows = false {
        didSet { if animatesNewRows { scheduleVisibleSongs() } }
    }
    private var revealScheduled = false

    /// Everything of the header that fades in once the cover is on its way.
    var headingViews: [NSView] { [controls] + header.headingViews }
    var transportViews: [NSView] { header.transportViews }
    var overflowView: NSView { header.overflowView }
    var coverFrame: NSRect { header.convert(header.coverFrame, to: self) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func swipe(with event: NSEvent) {
        if AlbumPageBackGesture.handle(deltaX: event.deltaX, onBack: onBack) { return }
        super.swipe(with: event)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(backdrop)
        header.onPlay = { [weak self] in
            guard let self, let album = self.album else { return }
            playTracksInOrder(album.rows, onPlay: self.onPlay)
        }
        header.onShuffle = { [weak self] in
            guard let self, let album = self.album else { return }
            shuffleTracks(album.rows, onPlay: self.onPlay)
        }
        header.onMore = { [weak self] anchor in
            guard let self else { return }
            let menu = self.collectionMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
        }
        rule.boxType = .custom
        rule.borderWidth = 0
        rule.fillColor = NSColor.labelColor.withAlphaComponent(CompactHeaderStyle.ruleOpacity)
        footer.font = .systemFont(ofSize: AlbumPageStyle.footerSize, weight: .semibold)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        emptyView.isHidden = true
        for view in [header, rule, table, footer, emptyView] as [NSView] { content.addSubview(view) }
        table.onRowAdded = { [weak self] view, row in self?.rowAdded(view, row) }
        table.onBackGesture = { [weak self] in self?.onBack() }
        scroll.onBackGesture = { [weak self] in self?.onBack() }
        table.dismissFilter = { [weak self] in self?.dismissFilterIfNeeded() ?? false }
        table.onCancel = { [weak self] in self?.onCancel() }
        table.onScrolledToRow = { [weak self] row in self?.uncover(row) }
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCompactHeader(); self?.table.refreshHover(); self?.scheduleVisibleSongs() }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        ContentReflectionView.register(scroll, includesToolbar: true)
        backButton.target = self; backButton.action = #selector(goBack)
        controlsBar.isHidden = true
        addSubview(controlsBar)
        addSubview(backButton)
        compactHeader.onBack = { [weak self] in self?.onBack() }
        compactHeader.onPlay = { [weak self] in self?.header.onPlay() }
        compactHeader.onShuffle = { [weak self] in self?.header.onShuffle() }
        compactHeader.onMore = { [weak self] anchor in self?.header.onMore(anchor) }
        addSubview(compactHeader)
        controls.panelRadius = CGFloat(floatingPanelRadius)
        addSubview(controls)
        AppModel.shared.appearance.didChange.observe(self) { [weak self] in self?.table.refreshFavorites() }
        backdrop.refreshAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }

    func refreshDownloads() {
        table.refreshDownloads()
        header.refreshDownload(onDownload == nil ? nil : downloadPhase())
        if header.needsLayout { needsLayout = true }
    }

    func collectionMenu() -> NSMenu {
        let menu = table.collectionMenu()
        onCollectionMenu?(menu)
        return menu
    }

    /// A playlist opened from a tile covers its grid and leads back to it, like an album.
    private var overGrid = false
    var backInNavigationBar = false
    private var showsBack: Bool { !table.playlistMode || overGrid }
    private var showsDetailBack: Bool { showsBack && !backInNavigationBar }

    func configurePlaylist(_ context: TrackTable.Coordinator, overGrid: Bool = false, backInNavigationBar: Bool = false) {
        self.overGrid = overGrid
        self.backInNavigationBar = backInNavigationBar
        table.coordinator = context
        context.table = table
        table.registerForDraggedTypes([.string])
        if !table.playlistMode {
            table.playlistMode = true
            header.playlistMode = true
            content.addSubview(columnHeader)
            compactHeader.showColumns()
            rule.isHidden = true
            needsLayout = true
        }
        backButton.isHidden = !overGrid || backInNavigationBar || !compactHeader.isHidden
        backdrop.alphaValue = 1
        // Without a grid underneath to hide, the page sits on the content glass itself, like Artists.
        backdrop.gridBlur.isHidden = !overGrid
        backdrop.veil.isHidden = !overGrid
        backdrop.backgroundArtwork.alphaValue = backdrop.artworkOpacity
    }

    func setRefreshing(_ refreshing: Bool) {
        header.setRefreshing(refreshing)
    }

    func show(_ album: AlbumInfo, image: NSImage?, folder: URL?, onPlay: @escaping (TrackRow, [TrackRow]) -> Void,
              onToggleFavorite: (([String], Bool) -> Void)? = nil) {
        let sameAlbum = self.album?.id == album.id
        var album = album
        if !table.playlistMode {
            let detail = albumDetail.show(album)
            album = detail.album
            if let empty = detail.options.emptyState { emptyState = empty }
            showControls(scope: .album(album.id), options: detail.options, count: album.rows.count,
                         onText: { [weak self] in self?.albumDetail.filter($0); self?.refreshAlbum() },
                         onChoice: { [weak self] in self?.albumDetail.choose($0); self?.refreshAlbum() })
        }
        self.album = album; self.onPlay = onPlay
        table.folder = folder; table.onPlay = onPlay; table.onToggleFavorite = onToggleFavorite
        let words = AlbumPageText(album)
        header.show(album, words: words, image: image, sameAlbum: sameAlbum)
        table.show(album.rows)
        let empty = isEmptyCollection
        rule.isHidden = table.playlistMode || empty
        for view: NSView in [footer, table] { view.isHidden = empty }
        header.setPlayHidden(empty)
        emptyView.isHidden = !empty
        footer.stringValue = words.footer
        compactHeader.configure(title: album.title, subtitle: album.sourcePluginID == nil ? album.artist : words.artist,
                                tint: header.tint, showsBack: showsDetailBack, fillsMore: table.playlistMode,
                                showsTransport: !empty)
        backButton.isHidden = !showsDetailBack || !compactHeader.isHidden
        if !sameAlbum {
            backdrop.showArtwork(album, folder: folder)
            // Another album or playlist starts from the top, without the compact header.
            setCompactShown(false)
            scrollTo(offset: 0)
        }
        columnHeader.isHidden = empty || !compactHeader.isHidden
        needsLayout = true
    }

    /// How far the page is scrolled from its top.
    private var scrollOffset: CGFloat { scroll.contentView.bounds.minY + scroll.contentInsets.top }

    private func scrollTo(offset: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func updateCompactHeader() {
        let maxOffset = content.frame.height - scroll.contentView.bounds.height + scroll.contentInsets.top
        setCompactShown(!isEmptyCollection && CompactHeaderStyle.isVisible(
            offset: scrollOffset, threshold: compactThreshold, maxOffset: maxOffset, wasVisible: !compactHeader.isHidden))
        placeControls()
        updateScrollerInsets()
    }

    /// One field across both layouts keeps the field editor and pending keystrokes alive.
    private func placeControls() {
        let width = controls.intrinsicContentSize.width
        let compact = !compactHeader.isHidden
        let frame = compact ? compactHeader.controlsFrame(preferred: width) : AlbumPageHeaderLayout.controlsFrame(width: bounds.width, preferred: width)
        let target = frame.offsetBy(dx: 0, dy: topInset)
        if controls.frame != target { controls.frame = target }
        // A pinned plate separates the controls from the title and actions as they scroll underneath.
        let hidePlate = compact || scrollOffset <= 0
        if controlsBar.isHidden != hidePlate { controlsBar.isHidden = hidePlate }
        let corner = !compact
        if controls.inTopRightPanelCorner != corner { controls.inTopRightPanelCorner = corner }
    }

    /// The native scroller's track: under the compact header while it shows, under the top band
    /// otherwise, down to the panel's bottom right (the panel's mask rounds it). `contentInsets` already offsets it below the toolbar.
    private func updateScrollerInsets() {
        let top = compactHeader.isHidden ? CGFloat(ScrollerTrackStyle.topBand) : compactHeader.barHeight
        let insets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: CGFloat(ScrollerTrackStyle.edgeInset))
        if !NSEdgeInsetsEqual(scroll.scrollerInsets, insets) { scroll.scrollerInsets = insets }
    }

    /// Views change only when the state does.
    private func setCompactShown(_ shown: Bool) {
        guard shown == compactHeader.isHidden else { return }
        compactHeader.setShown(shown)
        columnHeader.isHidden = shown || isEmptyCollection
        backButton.isHidden = !showsDetailBack || shown
    }

    /// A row scrolled to (revealed, or reached with the arrows) doesn't stay under the compact header.
    private func uncover(_ row: Int) {
        guard row >= 0, row < table.numberOfRows else { return }
        updateCompactHeader()
        guard !compactHeader.isHidden,
              let offset = CompactHeaderStyle.offsetRevealing(
                rowTop: content.convert(table.rect(ofRow: row), from: table).minY,
                offset: scrollOffset, covered: compactHeader.barHeight) else { return }
        scrollTo(offset: offset)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        backdrop.refreshAppearance()
        header.refreshPlaceholderIfNeeded()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        backdrop.frame = NSRect(x: 0, y: topInset, width: bounds.width, height: max(0, bounds.height - topInset))
        backdrop.layoutSubtreeIfNeeded()
        backButton.frame = NSRect(x: AlbumPageStyle.backInset, y: topInset + AlbumPageStyle.backInset, width: AlbumPageStyle.backSize, height: AlbumPageStyle.backSize)
        if scroll.frame != bounds { scroll.frame = bounds }
        if scroll.contentInsets.top != topInset {
            scroll.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        scroll.layoutSubtreeIfNeeded()
        layoutContent()
        controlsBar.frame = NSRect(x: 0, y: topInset, width: scroll.contentView.bounds.width,
                                   height: TranslucentPageHeaderBar.height)
        compactHeader.frame = NSRect(x: 0, y: topInset, width: scroll.contentView.bounds.width, height: compactHeader.barHeight)
        updateCompactHeader()
        scheduleVisibleSongs()
        ContentReflectionView.refreshToolbarMask()
    }

    private func layoutContent() {
        let width = scroll.contentView.bounds.width
        let headerHeight = header.fit(width: width)
        var listTop = headerHeight + AlbumPageStyle.listGap
        if table.playlistMode {
            columnHeader.frame = NSRect(x: 0, y: listTop, width: width, height: AlbumPageStyle.headerHeight)
            listTop += AlbumPageStyle.headerHeight + AlbumPageStyle.columnHeaderGap
        } else {
            rule.frame = NSRect(x: AlbumPageStyle.margin, y: headerHeight + (AlbumPageStyle.listGap / 2).rounded(),
                                width: max(0, width - AlbumPageStyle.margin - AlbumPageStyle.rightMargin), height: CompactHeaderStyle.ruleHeight)
        }
        compactThreshold = CompactHeaderStyle.threshold(buttonsBottom: header.actionsBottom,
                                                        columnsTop: table.playlistMode ? columnHeader.frame.minY : nil)
        let listHeight = CGFloat(table.numberOfRows) * AlbumPageStyle.rowHeight
        table.tableColumns.first?.width = width
        table.frame = NSRect(x: 0, y: listTop, width: width, height: listHeight)
        // A little more room after the last song in playlists before "45 SONGS, 3 HOURS".
        let footerTop = listTop + listHeight + (table.playlistMode ? AlbumPageStyle.playlistFooterGap : AlbumPageStyle.albumFooterGap)
        let footerHeight = ceil(footer.intrinsicContentSize.height)
        footer.frame = NSRect(x: AlbumPageStyle.margin, y: footerTop, width: max(0, width - AlbumPageStyle.margin - AlbumPageStyle.rightMargin), height: footerHeight)
        if isEmptyCollection {
            emptyView.place(width: width, topMin: headerHeight, availableHeight: scroll.contentView.bounds.height - topInset - headerHeight)
        }
        // An empty collection is just its header and its message, with the page's margin below.
        let contentBottom = isEmptyCollection ? emptyView.frame.maxY + AlbumPageStyle.bottomPadding : footerTop + footerHeight + AlbumPageStyle.bottomPadding
        let height = max(contentBottom, scroll.contentView.bounds.height - topInset)
        let size = NSSize(width: width, height: height)
        if content.frame.size != size { content.setFrameSize(size) }
    }

    @discardableResult func revealTrack(_ id: String) -> Bool {
        var index = table.rows.firstIndex(where: { $0.id == id })
        if index == nil, !table.playlistMode, albumDetail.revealHiddenTrack(id) {
            refreshAlbum()
            index = table.rows.firstIndex(where: { $0.id == id })
        }
        guard let index else { return false }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        table.window?.makeFirstResponder(table)
        layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        table.scrollRowToVisible(index)
        return true
    }

    /// Resolve geometry after AppKit lays out its scroll view. Never leave a row's model
    /// opacity at zero: only finite presentation animations may hide an entering row.
    func visibleSongEntries() -> [(Int, SongCard)] {
        layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        let visible = table.convert(scroll.contentView.bounds, from: scroll.contentView).intersection(table.bounds)
        guard !visible.isEmpty else { return [] }
        let range = table.rows(in: visible)
        guard range.location != NSNotFound, range.length > 0 else { return [] }
        var result: [(Int, SongCard)] = []
        for index in range.location..<min(table.numberOfRows, NSMaxRange(range)) {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true) as? SongCell else { continue }
            cell.entranceContent.alphaValue = 1
            cell.entranceContent.text.alphaValue = 1
            result.append((index, cell.entranceContent))
        }
        return result
    }
    func visibleSongRows() -> [NSView] {
        let entries = visibleSongEntries()
        shownRows.formUnion(entries.map { $0.0 })
        return entries.map { $0.1 }
    }
    private func rowAdded(_ view: NSTableRowView, _ row: Int) {
        if let content = (view as? SongRowView)?.cell?.entranceContent {
            content.alphaValue = 1
            content.text.alphaValue = 1
        }
        if animatesNewRows { scheduleVisibleSongs() }
    }
    private func scheduleVisibleSongs() {
        guard animatesNewRows, !revealScheduled else { return }
        revealScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.revealScheduled = false
            guard self.animatesNewRows else { return }
            let entries = self.visibleSongEntries()
            for (row, view) in entries where !self.shownRows.contains(row) {
                self.shownRows.insert(row)
                AlbumPageTransition.enter(view, delay: 0, clock: self.animationClock)
            }
        }
    }

    // The grid underneath takes nothing while the page is open: no clicks, scrolls or drags.
    override func mouseDown(with event: NSEvent) {
        guard !header.coverFrame.contains(header.convert(event.locationInWindow, from: nil)) else { return }
        table.focusAndClearSelection()
    }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) { scroll.scrollWheel(with: event) }
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func keyDown(with event: NSEvent) {
        if PageFocusMemory.keyCode(event, is: 123), table.selectedColumn == 0 {
            PageFocusMemory.leaveContentLeft(event, in: window, atLeftEdge: true)
            return
        }
        if event.keyCode == 53 { table.handleEscape(); return }  // Escape
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { table.handleEscape() }

    @objc private func goBack() { onBack() }
}
#endif
