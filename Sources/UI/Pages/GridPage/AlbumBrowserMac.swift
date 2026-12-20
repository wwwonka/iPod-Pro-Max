#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import SwiftCrossUI

struct AlbumBrowser: NSViewRepresentable {
    var albums: [AlbumInfo]
    var artworkFolder: URL?
    var query: String
    var kind: PageLayout.GridKind = .albums
    var onSelect: (String) -> Void
    var artworkSize: Double = AlbumArtworkStyle.defaultGridSize
    var onArtworkSize: (Double) -> Void = { _ in }
    var onArtworkCommit: (Double) -> Void = { _ in }
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var onToggleFavorite: (([String], Bool) -> Void)? = nil
    /// Cover height over width (games are 4:3).
    var artworkAspect: Double = 1
    /// When set, items don't expand: a click selects and a double-click calls this (games).
    var onOpen: ((String) -> Void)? = nil
    var browserOptions = AlbumBrowserOptions()
    var onBrowserOptionsChange: (AlbumBrowserOptions) -> Void = { _ in }
    /// The bar's counter and `Filter` field.
    var sectionControls: SectionControls? = nil
    var emptyCover: EmptyStateContent? = nil
    /// The albums with all their songs, when `albums` holds only the filtered ones: a page shows those.
    var makeAlbumDetail: @MainActor () -> AlbumDetail = { AlbumDetail() }
    var pageAlbums: [AlbumInfo]? = nil
    var contentIdentity: String? = nil
    var playlistPage: PlaylistPage? = nil
    var backInNavigationBar = false
    var albumDetailID: String? = nil
    var onOpenAlbum: (String?) -> Void = { _ in }
    var onCloseDetail: () -> Void = {}
    var registerBackInterceptor: ((@escaping () -> Bool) -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> UnderToolbarHost { Self.makeHost(coordinator: context.coordinator) }
    /// Every cover grid: the list under the toolbar, with the frosted bar and its sort button.
    static func makeHost(coordinator: Coordinator) -> UnderToolbarHost {
        let host = UnderToolbarHost(makeScroll(coordinator: coordinator))
        coordinator.host = host
        let controls = SectionControlsMac()
        controls.panelRadius = CGFloat(floatingPanelRadius)
        controls.menuButton.onChoice = { [weak coordinator] choice in
            coordinator?.handleMenuChoice(choice)
        }
        let headerBar = TranslucentPageHeaderBar(
            scrollView: host.scroll,
            trailingControl: controls
        )
        coordinator.sectionControls = controls
        let back = SectionBackButtonMac()
        back.onBack = { [weak coordinator] in
            guard let page = coordinator?.overlay.page, coordinator?.overlay.closingPage == false else { return }
            page.onBack()
        }
        headerBar.leadingControl = back
        coordinator.backButton = back
        coordinator.filterButton = controls.menuButton
        coordinator.headerBar = headerBar
        host.headerBar = headerBar
        host.onPlaceHeader = { [weak controls] atPanelTop in
            if controls?.inTopRightPanelCorner != atPanelTop { controls?.inTopRightPanelCorner = atPanelTop }
        }
        host.headerBarHeight = TranslucentPageHeaderBar.height
        host.onPlaceOverlay = { overlay, inset in (overlay as? AlbumPageView)?.topInset = inset }
        return host
    }
    static func makeScroll(coordinator: Coordinator) -> NSScrollView {
        let collection = AlbumCollectionView()
        collection.registerForDraggedTypes([.fileURL])
        collection.coordinator = coordinator
        collection.backgroundColors = [.clear]
        collection.isSelectable = true
        collection.setDraggingSourceOperationMask(.copy, forLocal: true)
        collection.dataSource = coordinator; collection.delegate = coordinator
        let layout = AlbumGridFlowLayout()
        layout.itemSize = NSSize(width: AlbumArtworkStyle.defaultGridSize, height: AlbumArtworkStyle.defaultGridSize + AlbumArtworkStyle.gridCaption)
        layout.minimumInteritemSpacing = max(0, AlbumArtworkStyle.gridGap - 0.01); layout.minimumLineSpacing = AlbumArtworkStyle.gridGap
        layout.sectionInset = NSEdgeInsets(top: AlbumArtworkStyle.gridMargin, left: AlbumArtworkStyle.gridMargin, bottom: AlbumArtworkStyle.gridMargin, right: AlbumArtworkStyle.gridMargin)
        collection.collectionViewLayout = layout
        // Assigning the first layout switches NSCollectionView out of legacy mode and clears registrations.
        collection.register(AlbumTile.self, forItemWithIdentifier: .init("album"))
        let scroll = AlbumScrollView(); scroll.documentView = collection
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        if let scrollObserver = coordinator.scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        coordinator.scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil
        ) { [weak coordinator, weak collection] _ in
            MainActor.assumeIsolated {
                guard let coordinator, let collection, !coordinator.zoomActive else { return }
                coordinator.revealEntering(in: collection)
                coordinator.prefetchCovers(around: collection)
            }
        }
        return scroll
    }
    func updateNSView(_ host: UnderToolbarHost, context: Context) { update(host, coordinator: context.coordinator) }
    func update(_ host: UnderToolbarHost, coordinator c: Coordinator) {
        let scroll = host.scroll
        host.refresh()
        if c.kind != kind { c.finishZoom(interrupted: true) }
        c.kind = kind
        c.onSelect = onSelect
        c.onOpen = onOpen; c.artworkAspect = artworkAspect
        c.onArtworkSize = onArtworkSize; c.onArtworkCommit = onArtworkCommit; c.onPlay = onPlay; c.onToggleFavorite = onToggleFavorite
        c.browserOptions = browserOptions
        c.onBrowserOptionsChange = onBrowserOptionsChange
        c.filterButton?.options = browserOptions
        c.filterButton?.coverSize = artworkSize
        c.filterButton?.kind = kind
        if let sectionControls { c.sectionControls?.show(sectionControls) }
        c.showEmpty(emptyCover, in: host)
        let full = pageAlbums ?? []
        let pagesChanged = !c.pageAlbums.sameStorage(as: full)
        c.makeAlbumDetail = makeAlbumDetail
        c.pageAlbums = full
        c.backInNavigationBar = backInNavigationBar
        let albumDetailClosed = c.albumDetailID != nil && albumDetailID == nil
        c.albumDetailID = albumDetailID
        c.onOpenAlbum = onOpenAlbum
        c.onCloseDetail = onCloseDetail
        guard let collection = scroll.documentView as? AlbumCollectionView else { return }
        registerBackInterceptor? { [weak c, weak collection] in
            guard let c, let collection, collection.window != nil, c.overlay.page != nil else { return false }
            if c.overlay.closingPage { return true }
            c.closePage(in: collection)
            return false
        }
        if c.overlay.page?.table.playlistMode == false {
            c.overlay.page?.setBackInNavigationBar(backInNavigationBar)
        }
        if albumDetailClosed, c.overlay.page?.table.playlistMode != true { c.closePage(in: collection) }
        defer { c.syncBackButton() }
        let pageChange = c.pageStates.change(
            to: contentIdentity,
            capturing: .init(origin: scroll.contentView.bounds.origin, selection: c.selection.ids)
        )
        let mounted = c.hasShownContent && collection.window != nil
        let changed = !c.source.sameStorage(as: albums) || c.query != query || c.folder != artworkFolder
        // An unrelated update must not restore the pre-gesture size over a live pinch.
        let sizeChanged = !c.zoomActive && abs(c.artworkSize - artworkSize) > 0.5
        // A song the filter hides changed: the open page shows it.
        if pagesChanged && !changed { c.refreshPage() }
        defer {
            c.showPlaylist(playlistPage, in: collection, animated: mounted, sameGrid: kind == .playlists && pageChange == nil)
            if kind == .albums, let id = NativePlaybackReveal.pendingAlbumID { c.revealPlaybackTrack(id, in: collection) }
        }
        guard changed || sizeChanged || pageChange != nil else { return }
        c.source = albums; c.query = query; c.folder = artworkFolder
        if !c.zoomActive { c.artworkSize = artworkSize }
        if changed { c.albums = query.isEmpty ? albums : c.filterAlbums(albums, query: query); c.refreshPage() }
        let firstContent = !c.hasShownContent && !albums.isEmpty
        if changed || sizeChanged { c.reflow(collection, reload: changed) }
        // Behind an open page the grid stays where the user left it.
        if changed && !c.zoomActive && c.overlay.page == nil {
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX,
                                                   y: -scroll.contentView.contentInsets.top))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if let pageChange {
            if let state = pageChange.restored {
                let validIDs = state.selection.intersection(Set(c.albums.map(\.id)))
                c.selection.set(validIDs)
                c.refreshSelectionRings(in: collection)
                scroll.contentView.scroll(to: state.origin)
            } else {
                c.setSelectedIDs([], in: collection)
                scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX,
                                                       y: -scroll.contentView.contentInsets.top))
            }
            scroll.reflectScrolledClipView(scroll.contentView)
            if pageChange.shouldAnimate {
                GridPageTransition.play(on: collection, reduceMotion: RevealMac.reducesMotion)
            }
        }
        // A grid opens at its top, whatever AppKit did to the origin while it was still empty.
        if firstContent {
            c.hasShownContent = true
            c.pinUnlessScrolled(collection)
        }
    }
    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSDraggingSource {
        var source: [AlbumInfo] = []
        private var search = IncrementalSearch.albums
        let pageStates = GridPageTransition.StateCache()

        func filterAlbums(_ albums: [AlbumInfo], query: String) -> [AlbumInfo] {
            search.filter(albums, query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var albums: [AlbumInfo] = [] {
            didSet {
                if let item = zoom.anchor?.item, oldValue.indices.contains(item) {
                    let id = oldValue[item].id
                    zoom.relocateAnchor(to: albums.firstIndex { $0.id == id })
                }
                let valid = Set(albums.map(\.id))
                selection.retain(valid)
            }
        }
        var query = ""
        var folder: URL?
        var kind: PageLayout.GridKind = .albums
        /// The unofficial songs option of a playlist tile, nil where it isn't offered.
        var unofficialOption: (String) -> CollectionContextMenu.UnofficialOption? = { tile in
            let subscriptions = AppModel.shared.subscriptions
            return subscriptions.keepsUnofficialOut(gridTile: tile).map { on in
                .init(on: on, set: { subscriptions.setKeepsUnofficialOut($0, gridTile: tile) })
            }
        }
        var onSelect: (String) -> Void = { _ in }
        var onOpen: ((String) -> Void)?
        var artworkAspect = 1.0
        var onArtworkSize: (Double) -> Void = { _ in }
        var onArtworkCommit: (Double) -> Void = { _ in }
        private var zoom = AlbumGridZoom()
        private var needsZoomPrefetch = false
        /// The pinch took hold of a cover that was still gliding: the first step glides it to the pointer.
        private var zoomRebases = false
        /// The latest size asked for, waiting for the next display refresh.
        private var stagedSize: Double?
        private var nextZoomStep: CFTimeInterval = 0
        var zoomActive: Bool { zoom.active }
        var interactionBlocked = false
        private let covers = AlbumGridArtwork()
        weak var collectionView: NSCollectionView?
        weak var host: UnderToolbarHost?
        var headerBar: TranslucentPageHeaderBar?
        var filterButton: AlbumFilterButtonMac?
        var sectionControls: SectionControlsMac?
        /// The bar's Back chevron: visible only while a page sits over this grid.
        var backButton: SectionBackButtonMac?
        @MainActor func syncBackButton() {
            let shown = backInNavigationBar && overlay.page != nil && !overlay.closingPage
            if backButton?.isHidden == shown { backButton?.isHidden = !shown }
        }
        /// The whole albums while the section filter hides songs; empty otherwise.
        var pageAlbums: [AlbumInfo] = [] {
            didSet { if !pageAlbums.sameStorage(as: oldValue) { pageAlbumsByID = nil } }
        }
        private var pageAlbumsByID: [String: AlbumInfo]?
        /// The album with all its songs: what its page shows, and what editing its details changes.
        func pageAlbum(_ album: AlbumInfo) -> AlbumInfo {
            guard !pageAlbums.isEmpty else { return album }
            let byID = pageAlbumsByID ?? Dictionary(pageAlbums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            pageAlbumsByID = byID
            return byID[album.id] ?? album
        }
        @MainActor func showEmpty(_ content: EmptyStateContent?, in host: UnderToolbarHost) {
            guard let content else { host.emptyCover = nil; return }
            let cover = host.emptyCover as? GridEmptyCover ?? GridEmptyCover()
            cover.content = content
            host.emptyCover = cover
        }
        var browserOptions = AlbumBrowserOptions()
        var onBrowserOptionsChange: (AlbumBrowserOptions) -> Void = { _ in }
        private lazy var backgroundMenuTarget = AlbumFilterMenuTarget { [weak self] choice in
            self?.handleMenuChoice(choice)
        }
        @MainActor func handleMenuChoice(_ choice: AlbumBrowserMenu.Choice) {
            if case .coverSize(let size) = choice {
                onArtworkSize(size)
                onArtworkCommit(size)
                return
            }
            var next = browserOptions
            if AlbumBrowserMenu.apply(choice, to: &next) {
                onBrowserOptionsChange(next)
            }
        }
        @MainActor func backgroundMenu() -> NSMenu {
            backgroundMenuTarget.buildMenu(kind: kind, options: browserOptions, coverSize: artworkSize)
        }
        let overlay = AlbumPageOverlay()
        var makeAlbumDetail: @MainActor () -> AlbumDetail = { AlbumDetail() }
        /// What fills the open page when it is a playlist's.
        private var playlist: PlaylistPage.Coordinator?
        var albumDetailID: String?
        var selection = AlbumSelection()
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onToggleFavorite: (([String], Bool) -> Void)?
        var artworkSize = AlbumArtworkStyle.defaultGridSize
        var selectedIndex: Int? { overlay.selectedID.flatMap { id in albums.firstIndex { $0.id == id } } }
        var columns = 0
        /// The arrangement now laid out.
        private var grid: AlbumGridLayout?
        var reducesMotion: () -> Bool = { RevealMac.reducesMotion }
        /// The window's edge or the sidebar is being dragged, or the sidebar is sliding.
        lazy var resizesLive: () -> Bool = { [weak self] in
            // AppKit tells the view itself for both drags, the window's edge and a split view's divider.
            self?.collectionView?.inLiveResize == true || MacChrome.shared.isAnimatingSidebar
        }
        private var awaitsResizeEnd = false
        private var draggedTileIDs: Set<String> = []
        private var revealedAlbumIDs: Set<String> = []
        private var scrollRevealArmed = false
        private var revealGeneration = 0
        /// When the running column-change animation ends; 0 when none runs.
        private var wrapEnd: CFTimeInterval = 0
        /// `userScrolls` of a grid resting at the top when the slide started; nil otherwise.
        private var wrapPinnedAt: Int?
        var hasShownContent = false
        var backInNavigationBar = false
        var onOpenAlbum: (String?) -> Void = { _ in }
        var onCloseDetail: () -> Void = {}
        /// Pins the grid now and after AppKit's deferred layout, unless the user scrolls meanwhile.
        @MainActor func pinUnlessScrolled(_ collection: NSCollectionView) {
            guard let scroll = collection.enclosingScrollView as? AlbumScrollView else { return }
            let scrolls = scroll.userScrolls
            scroll.pinToTop()
            DispatchQueue.main.async { [weak self, weak scroll] in
                guard let self, let scroll, !self.zoomActive, scroll.userScrolls == scrolls else { return }
                scroll.pinToTop()
            }
        }
        var isWrapping: Bool { CACurrentMediaTime() < wrapEnd }
        private weak var hoveredTile: AlbumTile?
        private var playbackSubscription: ChangeObservation?
        private var currentPlayingTrackID: String?
        private var isPlaybackPlaying = false
        override init() {
            super.init()
            currentPlayingTrackID = AppModel.shared.playback.track?.id
            isPlaybackPlaying = AppModel.shared.playback.playing
            playbackSubscription = AppModel.shared.playback.didChange.observe { [weak self] in
                MainActor.assumeIsolated { self?.refreshPlaybackState() }
            }
        }
        @MainActor private func refreshPlaybackState() {
            let trackID = AppModel.shared.playback.track?.id
            let playing = AppModel.shared.playback.playing
            guard trackID != currentPlayingTrackID || playing != isPlaybackPlaying else { return }
            currentPlayingTrackID = trackID
            isPlaybackPlaying = playing
            guard let collectionView else { return }
            for item in collectionView.visibleItems() {
                guard let tile = item as? AlbumTile,
                      let path = collectionView.indexPath(for: tile) else { continue }
                let index = path.item
                guard albums.indices.contains(index) else { continue }
                tile.setAlbumPlaying(AppModel.shared.playback.isPlaying(oneOf: albums[index].rows), animated: true)
            }
        }
        @MainActor fileprivate func setHovered(_ hovered: Bool, tile: AlbumTile, animated: Bool) {
            if hovered {
                guard !zoomActive else {
                    tile.applyHovered(false, animated: false)
                    return
                }
                if hoveredTile !== tile {
                    hoveredTile?.applyHovered(false, animated: animated)
                    hoveredTile = tile
                }
                tile.applyHovered(true, animated: animated)
            } else {
                if hoveredTile === tile { hoveredTile = nil }
                tile.applyHovered(false, animated: animated)
            }
        }
        @MainActor func clearHover(animated: Bool) {
            hoveredTile?.applyHovered(false, animated: animated)
            hoveredTile = nil
            guard let collectionView else { return }
            for item in collectionView.visibleItems() {
                (item as? AlbumTile)?.applyHovered(false, animated: false)
            }
        }
        @MainActor func refreshHoverFromCursor(in collection: NSCollectionView) {
            guard !zoomActive, !interactionBlocked, let window = collection.window else {
                clearHover(animated: false)
                return
            }
            let pt = collection.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            var matched: AlbumTile?
            for item in collection.visibleItems() {
                guard let tile = item as? AlbumTile, tile.containsArtworkPoint(pt, in: collection) else { continue }
                matched = tile
                break
            }
            if let matched {
                setHovered(true, tile: matched, animated: false)
            } else {
                clearHover(animated: false)
            }
        }
        private func coverFrame(_ frame: NSRect) -> NSRect {
            let cover = AlbumTileLayout(size: frame.size, compact: onOpen == nil && artworkAspect == 1).shadow
            // Tile coordinates are unflipped, collection coordinates are flipped.
            return NSRect(x: frame.minX + cover.minX, y: frame.maxY - cover.maxY,
                          width: cover.width, height: cover.height)
        }

        private func anchor(at point: NSPoint, in collection: NSCollectionView) -> AlbumGridZoom.Anchor? {
            guard let clip = collection.enclosingScrollView?.contentView,
                  let layout = collection.collectionViewLayout else { return nil }
            // A pinch in a gutter still belongs to the closest visible cover.
            var nearest = Double.infinity
            var result: AlbumGridZoom.Anchor?
            var rebases = false
            defer { zoomRebases = rebases }
            for attributes in layout.layoutAttributesForElements(in: collection.visibleRect) {
                guard let index = attributes.indexPath?.item, albums.indices.contains(index) else { continue }
                // Where it is drawn: the pointer is on that one, even while covers glide.
                let offset = (collection.item(at: index) as? AlbumTile).map(glideOffset) ?? .zero
                let cover = coverFrame(attributes.frame).offsetBy(dx: offset.x, dy: offset.y)
                let dx = max(0, cover.minX - point.x, point.x - cover.maxX)
                let dy = max(0, cover.minY - point.y, point.y - cover.maxY)
                let distance = dx * dx + dy * dy
                guard distance < nearest else { continue }
                nearest = distance
                rebases = offset != .zero
                result = .init(item: index, pointerY: point.y, originY: clip.bounds.minY,
                               coverY: cover.minY, height: cover.height,
                               atTop: (collection.enclosingScrollView as? AlbumScrollView)?.isAtTop == true)
                if distance == 0 { break }
            }
            return result
        }

        private func restoreAnchor(in collection: NSCollectionView) {
            guard let anchor = zoom.anchor, albums.indices.contains(anchor.item),
                  let scroll = collection.enclosingScrollView,
                  let attributes = collection.layoutAttributesForItem(at: IndexPath(item: anchor.item, section: 0)) else { return }
            let clip = scroll.contentView
            let cover = coverFrame(attributes.frame)
            let top = -clip.contentInsets.top
            let bottom = max(top, collection.frame.height + clip.contentInsets.bottom - clip.bounds.height)
            let y = anchor.origin(coverY: cover.minY, height: cover.height, firstRow: anchor.item < columns, limits: top...bottom)
            guard abs(y - clip.bounds.minY) >= 0.5 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        private func beginZoom(in collection: NSCollectionView, at point: NSPoint?) {
            zoom.begin(size: artworkSize, anchor: point.flatMap { anchor(at: $0, in: collection) })
            clearHover(animated: false)
            covers.retain(in: collection)
        }

        func shouldForwardScroll(momentum: Bool) -> Bool {
            switch zoom.scrollAction(momentum: momentum) {
            case .ignoreMomentum: return false
            case .interrupt: finishZoom(interrupted: true)
            case .forward: break
            }
            return true
        }

        func magnify(by delta: Double, phase: AlbumGridZoom.Phase, at point: NSPoint, in collection: NSCollectionView) {
            if phase == .began { finishZoom() }
            defer {
                if phase == .ended || phase == .cancelled { finishZoom() }
            }
            guard zoom.acceptsDelta(phase) else { return }
            if !zoomActive { beginZoom(in: collection, at: point) }
            if let size = zoom.advance(delta: delta, speed: AlbumGridStyle.pinchSpeed, limits: GridSection.artworkSizeRange) {
                stageZoom(size, in: collection)
            }
        }

        /// One layout per display refresh, always for the latest size.
        private func stageZoom(_ size: Double, in collection: NSCollectionView) {
            let now = CACurrentMediaTime()
            guard now < nextZoomStep else { applyZoom(size, in: collection); return }
            let waiting = stagedSize != nil
            stagedSize = size
            guard !waiting else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (nextZoomStep - now)) { [weak self, weak collection] in
                MainActor.assumeIsolated {
                    guard let self, let collection, let size = self.stagedSize else { return }
                    self.applyZoom(size, in: collection)
                }
            }
        }

        private func applyZoom(_ size: Double, in collection: NSCollectionView) {
            stagedSize = nil
            let start = CACurrentMediaTime()
            updateZoom(size, in: collection)
            var refresh = 1.0 / 60
            if #available(macOS 12, *), let rate = collection.window?.screen?.maximumFramesPerSecond, rate > 0 { refresh = 1 / Double(rate) }
            nextZoomStep = AlbumGridZoom.nextStep(started: start, ended: CACurrentMediaTime(), refresh: refresh)
        }

        func updateZoom(_ size: Double, in collection: NSCollectionView) {
            if !zoomActive { beginZoom(in: collection, at: nil) }
            let limits = GridSection.artworkSizeRange
            let clamped = min(limits.upperBound, max(limits.lowerBound, size))
            // Coalesce imperceptible steps without losing their accumulated movement.
            guard clamped != artworkSize,
                  abs(clamped - artworkSize) >= 0.1 || clamped == limits.lowerBound || clamped == limits.upperBound else { return }
            let previousColumns = columns
            artworkSize = clamped
            reflow(collection)
            needsZoomPrefetch = columns == previousColumns
            if columns != previousColumns {
                covers.retain(in: collection)
                prefetchCovers(around: collection)
            }
            onArtworkSize(clamped)
        }
        private func gridLayout(width: Double, artworkSize: Double, maxSpread: Double = .infinity) -> AlbumGridLayout {
            let compact = onOpen == nil && artworkAspect == 1
            return AlbumGridLayout(width: width, artworkSize: artworkSize, tall: artworkAspect,
                                   caption: compact ? AlbumArtworkStyle.gridCaption : AlbumArtworkStyle.looseGridCaption,
                                   maxSpread: maxSpread)
        }

        /// Shares the leftover space out once the drag is over. Both drags run the event loop in its own
        /// mode, so the default one only comes back when they end; a sliding sidebar does not, and is
        /// given the time of its slide.
        @MainActor private func settleWhenResizeEnds(_ collection: NSCollectionView) {
            guard !awaitsResizeEnd else { return }
            awaitsResizeEnd = true
            RunLoop.main.perform(inModes: [.default]) { [weak self, weak collection] in
                MainActor.assumeIsolated {
                    guard let self, let collection else { return }
                    guard self.resizesLive() else { self.settleSpread(in: collection); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.sidebarAnimationDuration) { [weak self, weak collection] in
                        MainActor.assumeIsolated {
                            guard let self, let collection else { return }
                            self.awaitsResizeEnd = false
                            if self.resizesLive() { self.settleWhenResizeEnds(collection) } else { self.settleSpread(in: collection) }
                        }
                    }
                }
            }
        }

        @MainActor private func settleSpread(in collection: NSCollectionView) {
            awaitsResizeEnd = false
            reflow(collection, settles: true)
        }

        /// What is laid out now and where the viewport is over it; nil when nothing may move.
        @MainActor private func shownPlacement(in collection: NSCollectionView) -> Placement? {
            guard let grid, !albums.isEmpty, collection.window != nil, !collection.isHiddenOrHasHiddenAncestor, overlay.page == nil,
                  !reducesMotion(), let clip = collection.enclosingScrollView?.contentView else { return nil }
            let viewport = NSRect(origin: .zero, size: clip.bounds.size)
            var shown: [Int: NSPoint] = [:]
            func add(_ index: Int, _ tile: AlbumTile) {
                let offset = glideOffset(of: tile)
                let frame = tile.view.frame.offsetBy(dx: offset.x - clip.bounds.minX, dy: offset.y - clip.bounds.minY)
                if frame.intersects(viewport) { shown[index] = frame.origin }
            }
            for (index, tile) in leaving { add(index, tile) }
            for item in collection.visibleItems() {
                if let tile = item as? AlbumTile, let index = collection.indexPath(for: tile)?.item { add(index, tile) }
            }
            return Placement(grid: grid, origin: clip.bounds.origin, shown: shown)
        }

        private struct Placement {
            var grid: AlbumGridLayout
            var origin: NSPoint
            /// Where covers in the viewport are drawn, gliding or not, from its top left.
            var shown: [Int: NSPoint]
        }

        /// AppKit takes back the tile of a cover sent out of the viewport: these stand in while such
        /// covers glide out.
        private var leaving: [Int: AlbumTile] = [:]
        private var spareTiles: [AlbumTile] = []

        private func leavingTile(for index: Int, in collection: NSCollectionView) -> AlbumTile {
            let tile = spareTiles.popLast() ?? AlbumTile()
            let album = albums[index]
            tile.compact = onOpen == nil && artworkAspect == 1
            tile.ringAllowed = showsSelectionRing
            tile.ringEmphasized = selectionRingEmphasized
            tile.show(album, folder: folder, selected: selection.ids.contains(album.id) || album.id == overlay.selectedID,
                      interactionBlocked: true,
                      retained: album.artworkKey.flatMap { key in folder.flatMap { covers.retained(AlbumGridArtwork.url(key, in: $0)) } })
            tile.view.setAccessibilityElement(false)
            collection.addSubview(tile.view, positioned: .below, relativeTo: nil)
            return tile
        }

        private func retire(_ index: Int) {
            guard let tile = leaving.removeValue(forKey: index) else { return }
            tile.view.removeFromSuperview()
            tile.prepareForReuse()
            spareTiles.append(tile)
        }

        /// How far a tile is drawn from its place while it glides there.
        private func glideOffset(of tile: AlbumTile) -> NSPoint {
            guard tile.isGliding, let layer = tile.view.layer, let shown = layer.presentation() else { return .zero }
            return NSPoint(x: shown.position.x - layer.position.x, y: shown.position.y - layer.position.y)
        }

        /// The layout is already the new one, so sizes and margins keep following the fingers or the
        /// window. Only the way there is animated: an offset added on top, which later steps and glides
        /// simply add to, so each change starts from what is on screen and none waits for another.
        @MainActor private func glideTiles(from before: Placement, duration: Double, in collection: NSCollectionView) {
            guard let clip = collection.enclosingScrollView?.contentView else { return }
            collection.layoutSubtreeIfNeeded()
            let curve = AlbumGridStyle.reflowCurve
            let timing = CAMediaTimingFunction(controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3))
            let viewport = NSRect(origin: .zero, size: clip.bounds.size)
            wrapSerial &+= 1
            // A size chosen in the menu grows or shrinks on the way; a pinch already follows the fingers.
            let growth = zoomActive ? 1 : before.grid.tileWidth / (grid?.tileWidth ?? before.grid.tileWidth)
            func glide(_ tile: AlbumTile, from old: NSPoint, to new: NSPoint) {
                if abs(growth - 1) > 0.01, let layer = tile.view.layer {
                    let key = AlbumTile.glidePrefix + "Size"
                    let shown = layer.animation(forKey: key) == nil ? nil : layer.presentation()?.value(forKeyPath: "transform.scale.x") as? Double
                    let scale = CABasicAnimation(keyPath: "transform.scale")
                    scale.fromValue = (shown ?? 1) * growth
                    scale.toValue = 1
                    scale.duration = duration
                    scale.timingFunction = timing
                    layer.add(scale, forKey: key)
                }
                guard abs(old.x - new.x) > 0.5 || abs(old.y - new.y) > 0.5 else { return }
                // Across the rows, against the flow of its neighbours: in front of them.
                if !zoomActive, (old.x - new.x) * (old.y - new.y) < -1 {
                    let front = CABasicAnimation(keyPath: "zPosition")
                    front.fromValue = 1
                    front.toValue = 1
                    front.duration = duration
                    tile.view.layer?.add(front, forKey: AlbumTile.glidePrefix + "Front")
                }
                let glide = CABasicAnimation(keyPath: "position")
                glide.isAdditive = true
                glide.fromValue = NSValue(point: NSPoint(x: old.x - new.x, y: old.y - new.y))
                glide.toValue = NSValue(point: .zero)
                glide.duration = duration
                glide.timingFunction = timing
                tile.view.layer?.add(glide, forKey: AlbumTile.glidePrefix + String(wrapSerial))
            }
            var staying: Set<Int> = []
            for item in collection.visibleItems() {
                guard let tile = item as? AlbumTile, let index = collection.indexPath(for: tile)?.item else { continue }
                let new = tile.view.frame.offsetBy(dx: -clip.bounds.minX, dy: -clip.bounds.minY)
                let old = before.grid.frame(of: index).offsetBy(dx: -before.origin.x, dy: -before.origin.y)
                // Only what is seen moves.
                guard tile.isGliding || before.shown[index] != nil || new.intersects(viewport) else { continue }
                staying.insert(index)
                if tile.isGliding {
                    glide(tile, from: old.origin, to: new.origin)
                } else if let shown = before.shown[index] {
                    glide(tile, from: shown, to: new.origin)
                } else {
                    // A cover from far away comes from just outside.
                    glide(tile, from: NSPoint(x: old.minX, y: min(viewport.maxY, max(-old.height, old.minY))), to: new.origin)
                }
            }
            for index in leaving.keys where staying.contains(index) || before.shown[index] == nil { retire(index) }
            guard let grid else { return }
            for (index, shown) in before.shown where !staying.contains(index) && albums.indices.contains(index) {
                let frame = grid.frame(of: index)
                let new = frame.offsetBy(dx: -clip.bounds.minX, dy: -clip.bounds.minY)
                if let tile = leaving[index] {
                    let model = tile.view.frame.offsetBy(dx: -before.origin.x, dy: -before.origin.y)
                    tile.view.frame = frame
                    glide(tile, from: model.origin, to: new.origin)
                } else if abs(new.midY - viewport.midY) < viewport.height * 1.5 {
                    let tile = leavingTile(for: index, in: collection)
                    tile.view.frame = frame
                    tile.view.layoutSubtreeIfNeeded()
                    leaving[index] = tile
                    glide(tile, from: shown, to: new.origin)
                }
            }
            let serial = wrapSerial
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak collection] in
                MainActor.assumeIsolated {
                    guard let self, let collection, self.wrapSerial == serial else { return }
                    self.endGlide(in: collection)
                }
            }
        }

        @MainActor private func endGlide(in collection: NSCollectionView) {
            wrapEnd = 0
            for index in leaving.keys { retire(index) }
            guard !zoomActive else { return }
            // A grid that no longer fills the window must not settle under the bar.
            if let scroll = collection.enclosingScrollView as? AlbumScrollView, scroll.userScrolls == wrapPinnedAt {
                pinUnlessScrolled(collection)
            }
            refreshHoverFromCursor(in: collection)
        }
        private var wrapSerial = 0

        func finishZoom(interrupted: Bool = false) {
            let wasActive = zoomActive
            if let last = stagedSize {
                stagedSize = nil
                if wasActive, !interrupted, let collectionView { updateZoom(last, in: collectionView) }
            }
            let size = zoom.finish(displayedSize: artworkSize, interrupted: interrupted)
            guard wasActive else { return }
            let shouldPrefetch = needsZoomPrefetch
            needsZoomPrefetch = false
            zoomRebases = false
            if let size { onArtworkCommit(size) }
            if let collectionView {
                if shouldPrefetch { prefetchCovers(around: collectionView) }
                if !isWrapping { refreshHoverFromCursor(in: collectionView) }
            }
        }
        @MainActor func reflow(_ collection: NSCollectionView, reload: Bool = false, settles: Bool = false) {
            let width = Double(collection.enclosingScrollView?.contentView.bounds.width ?? collection.bounds.width)
            // While a drag lasts the spread only ever tightens: one path for each cover.
            let held = !settles && !reload && !zoomActive && resizesLive() ? self.grid?.spread : nil
            let grid = gridLayout(width: width, artworkSize: artworkSize, maxSpread: held ?? .infinity)
            if held != nil { settleWhenResizeEnds(collection) }
            let columnChanged = !reload && columns != 0 && grid.columns != columns
            let scroll = collection.enclosingScrollView as? AlbumScrollView
            let wasAtTop = scroll?.isAtTop == true
            if let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout {
                let verticalMargin = AlbumArtworkStyle.gridMargin
                let inset = NSEdgeInsets(top: verticalMargin, left: grid.margin, bottom: verticalMargin, right: grid.margin)
                let targetSize = NSSize(width: grid.tileWidth, height: grid.tileHeight)
                let targetSpacing = max(0, grid.columnGap - 0.01)
                let flow = layout as? AlbumGridFlowLayout
                let metricsUnchanged = columns == grid.columns
                    && abs(layout.itemSize.width - targetSize.width) < 0.01
                    && abs(layout.itemSize.height - targetSize.height) < 0.01
                    && abs(layout.minimumInteritemSpacing - targetSpacing) < 0.01
                    && abs(layout.minimumLineSpacing - grid.rowGap) < 0.01
                    && abs(layout.sectionInset.left - inset.left) < 0.01
                    && abs(layout.sectionInset.right - inset.right) < 0.01
                    && (flow == nil || (flow?.gridColumns == grid.columns && abs((flow?.exactColumnGap ?? 0) - grid.columnGap) < 0.001))
                if !reload && metricsUnchanged { return }
                // A cover changing rows slides there, as in Launchpad, whether the fingers, the window
                // or the sidebar moved it. Steps that keep the columns apply at once.
                let before = columnChanged || settles || (zoomActive && !reload && zoomRebases) ? shownPlacement(in: collection) : nil
                let duration = zoomActive ? AlbumGridStyle.pinchReflow : AlbumGridStyle.windowReflow
                if before != nil {
                    wrapEnd = CACurrentMediaTime() + duration
                    covers.retain(in: collection)
                } else if reload {
                    wrapEnd = 0
                    for index in leaving.keys { retire(index) }
                }
                zoomRebases = false
                self.grid = grid
                columns = grid.columns
                flow?.gridColumns = grid.columns
                flow?.exactColumnGap = grid.columnGap
                layout.itemSize = targetSize
                layout.minimumInteritemSpacing = targetSpacing
                layout.minimumLineSpacing = grid.rowGap
                layout.sectionInset = inset
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layout.invalidateLayout()
                if before != nil || (zoomActive && !reload) { collection.layoutSubtreeIfNeeded() }
                if zoomActive && !reload { restoreAnchor(in: collection) }
                if wasAtTop && (!zoomActive || zoom.anchor == nil) { scroll?.pinToTop() }
                if let before {
                    // A pinch can leave the top to follow its cover: nothing brings it back there.
                    wrapPinnedAt = wasAtTop && !zoomActive ? scroll?.userScrolls : nil
                    glideTiles(from: before, duration: duration, in: collection)
                } else {
                    for (index, tile) in leaving { tile.view.frame = grid.frame(of: index) }
                }
                CATransaction.commit()
            } else {
                columns = grid.columns
            }
            if reload {
                covers.retain(in: collection)
                covers.forgetNearby()
                revealGeneration &+= 1
                let gen = revealGeneration
                scrollRevealArmed = false
                revealedAlbumIDs.removeAll()
                collection.reloadData()
                if zoomActive {
                    collection.layoutSubtreeIfNeeded()
                    restoreAnchor(in: collection)
                } else if wasAtTop {
                    collection.layoutSubtreeIfNeeded()
                    pinUnlessScrolled(collection)
                }
                DispatchQueue.main.async { [weak self, weak collection] in
                    guard let self, let collection, self.revealGeneration == gen else { return }
                    for path in collection.indexPathsForVisibleItems() {
                        if let id = self.albumID(at: path) { self.revealedAlbumIDs.insert(id) }
                    }
                    self.scrollRevealArmed = true
                    if !self.zoomActive { self.refreshHoverFromCursor(in: collection) }
                    self.prefetchCovers(around: collection)
                }
            }
        }
        func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
            guard albums.indices.contains(indexPath.item) else { return }
            let id = albums[indexPath.item].id
            guard scrollRevealArmed, !zoomActive, !isWrapping, collectionView.window?.inLiveResize != true else {
                revealedAlbumIDs.insert(id)
                return
            }
            guard !revealedAlbumIDs.contains(id) else { return }
            // AppKit prepares tiles ahead of the visible area: those rise when they come into view.
            guard item.view.frame.intersects(collectionView.visibleRect) else { return }
            revealedAlbumIDs.insert(id)
            (item as? AlbumTile)?.animateScrollReveal()
        }

        var scrollObserver: NSObjectProtocol?

        deinit { if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) } }

        /// Tiles coming into view as the user scrolls rise into place.
        @MainActor func revealEntering(in collection: NSCollectionView) {
            guard scrollRevealArmed, !zoomActive, collection.window?.inLiveResize != true else { return }
            let visible = collection.visibleRect
            for item in collection.visibleItems() {
                guard let path = collection.indexPath(for: item), let id = albumID(at: path),
                      !revealedAlbumIDs.contains(id), item.view.frame.intersects(visible) else { continue }
                revealedAlbumIDs.insert(id)
                (item as? AlbumTile)?.animateScrollReveal()
            }
        }

        /// Decodes the covers above and below the visible ones, so they're ready before they scroll in.
        @MainActor func prefetchCovers(around collection: NSCollectionView) {
            guard let grid, let visible = collection.enclosingScrollView?.contentView.bounds else { return }
            let shown = grid.items(from: Double(visible.minY), to: Double(visible.maxY), count: albums.count)
            covers.prefetch(albums, folder: folder,
                            items: grid.decoded(around: shown, count: albums.count, room: AlbumGridStyle.decodedCovers))
        }
        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            albums.count
        }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            self.collectionView = collectionView
            let tile = collectionView.makeItem(withIdentifier: .init("album"), for: indexPath) as! AlbumTile
            let album = albums[indexPath.item]
            let url = album.artworkKey.flatMap { key in folder.map { AlbumGridArtwork.url(key, in: $0) } }
            tile.onActivate = { [weak self, weak collectionView, weak tile] in
                guard let self, let collectionView, let tile, let path = collectionView.indexPath(for: tile) else { return }
                self.activate(path, in: collectionView)
            }
            tile.onPlayAlbum = { [weak self] in
                guard let self, let first = album.rows.first else { return }
                if !AppModel.shared.playback.toggle(ifCurrentIn: album.rows) { self.onPlay(first, album.rows) }
            }
            let isSelected = selection.ids.contains(album.id) || album.id == overlay.selectedID
            let showsSync = onOpen == nil && artworkAspect == 1
            tile.compact = showsSync
            tile.ringAllowed = showsSelectionRing
            tile.ringEmphasized = selectionRingEmphasized
            tile.onHoverChange = { [weak self] tile, hovered, animated in
                self?.setHovered(hovered, tile: tile, animated: animated)
            }
            tile.show(
                album,
                folder: folder,
                selected: isSelected,
                isPlaying: AppModel.shared.playback.isPlaying(oneOf: album.rows),
                interactionBlocked: interactionBlocked,
                draggingHidden: draggedTileIDs.contains(album.id),
                retained: url.flatMap { covers.retained($0) },
                coverRows: pageAlbum(album).rows
            )
            tile.setCoverHidden(overlay.selectedID == album.id && !overlay.closingPage)
            return tile
        }
        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) {
            guard let path = paths.first else { return }
            activate(path, in: collectionView)
        }
        @MainActor func revealPlaybackTrack(_ id: String, in collection: NSCollectionView) {
            guard let index = albums.firstIndex(where: { pageAlbum($0).rows.contains(where: { $0.id == id }) }) else { return }
            if overlay.page?.album?.id != albums[index].id { openPage(index, in: collection, animated: false) }
            if overlay.page?.revealTrack(id) == true { NativePlaybackReveal.completeAlbum() }
        }
        @MainActor func activate(_ path: IndexPath, in collectionView: NSCollectionView) {
            let index = path.item
            guard albums.indices.contains(index) else { return }
            selection.activate(albums[index].id)
            collectionView.deselectAll(nil)
            updateVisibleSelection(in: collectionView)
            kind.activate(albums[index].id, onSelect: onSelect) {
                openPage(index, in: collectionView, animated: true)
            }
        }

        /// The tile's cover for album `index`, in the host's coordinates; nil when it isn't on screen.
        @MainActor private func tileCover(_ index: Int, in collection: NSCollectionView) -> (tile: AlbumTile, rect: NSRect)? {
            guard let host, let tile = collection.item(at: IndexPath(item: index, section: 0)) as? AlbumTile else { return nil }
            let rect = tile.coverRect(in: host)
            let visible = collection.enclosingScrollView.map { $0.convert($0.contentView.frame, to: host) } ?? host.bounds
            return visible.intersects(rect) ? (tile, rect) : nil
        }

        @MainActor func openPage(_ index: Int, in collection: NSCollectionView, animated: Bool) {
            guard let host, !overlay.transitioning, albums.indices.contains(index), let scroll = collection.enclosingScrollView else { return }
            finishZoom(interrupted: true)
            let album = pageAlbum(albums[index])
            albumDetailID = album.id
            overlay.open(album.id, in: host, grid: scroll, source: tileCover(index, in: collection), animated: animated,
                         onClose: { [weak self, weak collection] in
                             guard let self, let collection, !self.overlay.closingPage else { return }
                             self.onCloseDetail()
                             self.closePage(in: collection)
                         }, fill: { page, image in
                             page.albumDetail = makeAlbumDetail()
                             page.backInNavigationBar = backInNavigationBar
                             page.show(album, image: image, folder: folder, onPlay: onPlay, onToggleFavorite: onToggleFavorite)
                         })
            onOpenAlbum(album.id)
            syncBackButton()
        }

        @MainActor func closePage(in collection: NSCollectionView) {
            guard !overlay.closingPage, let host, let page = overlay.page, let scroll = collection.enclosingScrollView else { return }
            let index = page.album.flatMap { album in albums.firstIndex { $0.id == album.id } }
            // A playlist's grid never jumps: a tile no longer in view is simply not revealed.
            if let index, playlist == nil {
                collection.layoutSubtreeIfNeeded()
                collection.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestHorizontalEdge)
            }
            overlay.close(in: host, grid: scroll, target: index.flatMap { tileCover($0, in: collection) },
                          collection: collection) { [weak self, weak collection] in
                guard let self, let collection else { return }
                self.playlist = nil
                self.selection.clearTransientActivation()
                self.refreshSelectionRings(in: collection)
                self.syncBackButton()
            }
            syncBackButton()
        }

        @MainActor func cancelPage(in collection: NSCollectionView) {
            guard let scroll = collection.enclosingScrollView else { return }
            let clearOpenAlbum = playlist == nil && albumDetailID != nil
            overlay.cancel(in: host, grid: scroll, collection: collection)
            playlist = nil
            if clearOpenAlbum {
                albumDetailID = nil
                onOpenAlbum(nil)
            }
            selection.clearTransientActivation()
            refreshSelectionRings(in: collection)
            syncBackButton()
        }

        /// Navigation decides which playlist is open: its page is opened from its tile, kept current,
        /// then closed over the same grid. Another grid (a folder, Albums) replaces it at once.
        @MainActor func showPlaylist(_ shown: PlaylistPage?, in collection: NSCollectionView, animated: Bool, sameGrid: Bool) {
            guard let shown else {
                guard playlist != nil else { return }
                if sameGrid { closePage(in: collection) } else { cancelPage(in: collection) }
                return
            }
            if let playlist, playlist.playlistID == shown.playlist.id, !overlay.closingPage, let page = overlay.page {
                shown.update(page, coordinator: playlist)
                return
            }
            if overlay.page != nil { cancelPage(in: collection) }
            guard let host, let scroll = collection.enclosingScrollView else { return }
            finishZoom(interrupted: true)
            let opened = PlaylistPage.Coordinator()
            playlist = opened
            let id = shown.gridID
            let source = albums.firstIndex { $0.id == id }.flatMap { tileCover($0, in: collection) }
            overlay.open(id, in: host, grid: scroll, source: source, animated: animated,
                         onClose: { shown.onBack?() },
                         fill: { shown.open(in: $0, tileCover: $1, coordinator: opened) })
            syncBackButton()
        }

        /// The library changed under an open page: show the album's new songs, or leave it if it's gone.
        @MainActor func refreshPage() {
            guard playlist == nil, let page = overlay.page, let album = page.album else { return }
            if let fresh = albums.first(where: { $0.id == album.id }) {
                page.show(pageAlbum(fresh), image: page.cover.image, folder: folder, onPlay: onPlay, onToggleFavorite: onToggleFavorite)
            } else {
                if let collectionView { cancelPage(in: collectionView) }
            }
        }
        func playAlbum(at path: IndexPath) {
            let index = path.item
            guard albums.indices.contains(index), let first = albums[index].rows.first else { return }
            onPlay(first, albums[index].rows)
        }
        @MainActor func toggleSelection(_ path: IndexPath, in collectionView: NSCollectionView) {
            let index = path.item
            guard albums.indices.contains(index) else { return }
            let id = albums[index].id
            selection.toggle(id)
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func selectAll(in collectionView: NSCollectionView) {
            selection.set(Set(albums.map(\.id)))
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func setSelectedIDs(_ ids: Set<String>, in collectionView: NSCollectionView) {
            guard selection.set(ids) else { return }
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func selectRange(to path: IndexPath, in collection: NSCollectionView) {
            guard let id = albumID(at: path) else { return }
            selection.extend(to: id, in: albums.map(\.id))
            updateVisibleSelection(in: collection)
        }
        func setInteractionBlocked(_ blocked: Bool, in collectionView: NSCollectionView) {
            guard interactionBlocked != blocked else { return }
            interactionBlocked = blocked
            for item in collectionView.visibleItems() {
                (item as? AlbumTile)?.setInteractionBlocked(blocked)
            }
        }
        func albumID(at path: IndexPath) -> String? {
            let index = path.item
            guard albums.indices.contains(index) else { return nil }
            return albums[index].id
        }
        /// Albums open their page on a click: the ring marks only a selection of several.
        /// Games, which a click selects, keep it for one.
        var showsSelectionRing: Bool { selection.showsRing(selectsOnClick: onOpen != nil) }
        @MainActor func refreshSelectionRings(in collectionView: NSCollectionView) { updateVisibleSelection(in: collectionView) }
        @MainActor var selectionRingEmphasized: Bool {
            guard let collectionView, let window = collectionView.window else { return true }
            return MacWindowLifecycle.shared.isWindowVisuallyActive(window) && (selection.contextMenuOpen || window.firstResponder === collectionView)
        }
        @MainActor private func updateVisibleSelection(in collectionView: NSCollectionView) {
            let emphasized = selectionRingEmphasized
            for item in collectionView.visibleItems() {
                guard let tile = item as? AlbumTile,
                      let path = collectionView.indexPath(for: tile),
                      let id = albumID(at: path) else { continue }
                tile.compact = onOpen == nil && artworkAspect == 1
                tile.ringAllowed = showsSelectionRing
                tile.ringEmphasized = emphasized
                tile.setSelected(selection.ids.contains(id) || id == overlay.selectedID)
            }
        }
        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            let index = indexPath.item
            guard albums.indices.contains(index) else { return nil }
            guard let payload = TrackDrag.begin(albums[index].rows.map(\.id)) else { return nil }
            let item = NSPasteboardItem()
            item.setString(payload, forType: .string)
            return item
        }
        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {}
        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
            endDragSession()
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            endDragSession()
        }
        private func endDragSession() {
            TrackDrag.end()
            draggedTileIDs.removeAll()
            interactionBlocked = false
            guard let collectionView else { return }
            for item in collectionView.visibleItems() {
                guard let tile = item as? AlbumTile else { continue }
                tile.setDraggingHidden(false)
                tile.setInteractionBlocked(false)
            }
        }
        @MainActor func beginDrag(for path: IndexPath, event: NSEvent, in collectionView: NSCollectionView) {
            self.collectionView = collectionView
            let index = path.item
            guard albums.indices.contains(index) else { return }
            let clicked = albums[index]
            let draggedAlbums = selection.ids.contains(clicked.id)
                ? albums.filter { selection.ids.contains($0.id) }
                : [clicked]
            let trackIDs = draggedAlbums.flatMap { $0.rows.map(\.id) }
            // Games have no tracks: their ids are the archives' paths.
            guard let payload = onOpen != nil ? TrackDrag.beginGames(draggedAlbums.map(\.id)) : TrackDrag.begin(trackIDs) else { return }
            interactionBlocked = true
            draggedTileIDs = Set(draggedAlbums.map(\.id))
            for item in collectionView.visibleItems() {
                guard let tile = item as? AlbumTile,
                      let tilePath = collectionView.indexPath(for: tile),
                      let id = albumID(at: tilePath) else { continue }
                tile.setInteractionBlocked(true)
                if draggedTileIDs.contains(id) {
                    tile.setDraggingHidden(true)
                }
            }
            let item = NSPasteboardItem()
            item.setString(payload, forType: .string)
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            let frame = collectionView.layoutAttributesForItem(at: path)?.frame ?? NSRect(x: 0, y: 0, width: artworkSize, height: artworkSize)
            let clickedTile = collectionView.item(at: path) as? AlbumTile
            let preview = AlbumDragPreview.image(for: draggedAlbums, artworkSize: artworkSize) { album, first in
                self.artworkImage(for: album, fallbackTile: first ? clickedTile : nil)
            }
            let previewSize = preview.size
            let origin = NSPoint(x: frame.midX - previewSize.width / 2, y: frame.minY + (artworkSize - previewSize.height) / 2)
            draggingItem.setDraggingFrame(NSRect(origin: origin, size: previewSize), contents: preview)
            collectionView.beginDraggingSession(with: [draggingItem], event: event, source: self)
        }
        @MainActor private func artworkImage(for album: AlbumInfo, fallbackTile: AlbumTile?) -> NSImage {
            if fallbackTile?.albumID == album.id, let tileImage = fallbackTile?.transitionArtwork { return tileImage }
            if let key = album.artworkKey, let folder {
                let url = AlbumGridArtwork.url(key, in: folder)
                if let cached = covers.retained(url) ?? ThumbnailStore.shared.cached(url, pixels: AlbumGridStyle.thumbnailPixels) {
                    return cached
                }
            }
            return onOpen == nil ? AlbumArtwork.placeholder(dark: true) : (systemSymbol("square.stack", pointSize: AlbumGridStyle.gameDragPlaceholderSize) ?? NSImage())
        }
    }
}
#endif
