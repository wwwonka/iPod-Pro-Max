#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import iPodKit
import SwiftCrossUI

struct AlbumBrowser: NSViewRepresentable {
    var albums: [AlbumInfo]
    var artworkFolder: URL?
    var query: String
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
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> UnderToolbarHost {
        let host = UnderToolbarHost(Self.makeScroll(coordinator: context.coordinator))
        context.coordinator.host = host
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
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: AlbumArtworkStyle.defaultGridSize, height: AlbumArtworkStyle.defaultGridSize + AlbumArtworkStyle.gridCaption)
        layout.minimumInteritemSpacing = 20; layout.minimumLineSpacing = 20
        layout.sectionInset = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        collection.collectionViewLayout = layout
        // Assigning the first layout switches NSCollectionView out of legacy mode and clears registrations.
        collection.register(AlbumTile.self, forItemWithIdentifier: .init("album"))
        let scroll = AlbumScrollView(); scroll.documentView = collection
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        coordinator.scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil
        ) { [weak coordinator, weak collection] _ in
            MainActor.assumeIsolated {
                guard let coordinator, let collection else { return }
                coordinator.revealEntering(in: collection)
                coordinator.prefetchCovers(around: collection)
            }
        }
        return scroll
    }
    func updateNSView(_ host: UnderToolbarHost, context: Context) {
        let scroll = host.scroll
        host.refresh()
        let c = context.coordinator
        c.onOpen = onOpen; c.artworkAspect = artworkAspect
        c.onSelect = onSelect; c.onArtworkSize = onArtworkSize; c.onArtworkCommit = onArtworkCommit; c.onPlay = onPlay; c.onToggleFavorite = onToggleFavorite
        guard let collection = scroll.documentView as? AlbumCollectionView else { return }
        let changed = !c.source.sameStorage(as: albums) || c.query != query || c.folder != artworkFolder
        // An unrelated update must not restore the pre-gesture size over a live pinch.
        let sizeChanged = !c.zoomActive && abs(c.artworkSize - artworkSize) > 0.5
        defer {
            if let id = NativePlaybackReveal.pendingAlbumID { c.revealPlaybackTrack(id, in: collection) }
        }
        guard changed || sizeChanged else { return }
        let sameAlbums = c.source.sameStorage(as: albums)
        c.source = albums; c.query = query; c.folder = artworkFolder
        if !c.zoomActive { c.artworkSize = artworkSize }
        if changed { c.albums = c.filterAlbums(albums, query: query, sameSource: sameAlbums); c.refreshPage() }
        c.reflow(collection, reload: changed)
    }
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSDraggingSource {
        var source: [AlbumInfo] = []
        private var keysSource: [AlbumInfo] = []
        private var foldedKeys: [String] = []
        private var lastFoldedQuery = ""
        private var filteredIndices: [Int] = []

        func filterAlbums(_ albums: [AlbumInfo], query: String, sameSource: Bool) -> [AlbumInfo] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                lastFoldedQuery = ""
                filteredIndices = []
                return albums
            }
            if !albums.sameStorage(as: keysSource) {
                foldedKeys = albums.map(FastSearch.albumKey)
                keysSource = albums
            }
            let needle = FastSearch.fold(trimmed)
            let narrowing = sameSource && !lastFoldedQuery.isEmpty && needle.hasPrefix(lastFoldedQuery)
            var nextIndices: [Int] = []
            var nextAlbums: [AlbumInfo] = []
            if narrowing {
                for i in filteredIndices where FastSearch.containsUTF8(foldedKeys[i], needle: needle) {
                    nextIndices.append(i)
                    nextAlbums.append(albums[i])
                }
            } else {
                for i in albums.indices where FastSearch.containsUTF8(foldedKeys[i], needle: needle) {
                    nextIndices.append(i)
                    nextAlbums.append(albums[i])
                }
            }
            lastFoldedQuery = needle
            filteredIndices = nextIndices
            return nextAlbums
        }
        var albums: [AlbumInfo] = [] {
            didSet {
                let valid = Set(albums.map(\.id))
                selectedIDs = selectedIDs.intersection(valid)
            }
        }
        var query = ""
        var folder: URL?
        var onSelect: (String) -> Void = { _ in }
        var onOpen: ((String) -> Void)?
        var artworkAspect = 1.0
        var onArtworkSize: (Double) -> Void = { _ in }
        var onArtworkCommit: (Double) -> Void = { _ in }
        var zoomActive = false
        var mouseTracking = false
        var dragStarted = false
        var interactionBlocked = false
        // Only the currently displayed covers are pinned through a collection reload.
        private var visibleArtwork: [URL: NSImage] = [:]
        weak var collectionView: NSCollectionView?
        weak var host: UnderToolbarHost?
        /// The open Album page, over the grid.
        private(set) var page: AlbumPageView?
        var transitioning = false
        var closingPage = false
        var selectionAnchor: String?
        private var selectionIntent = false
        /// The tile whose album is "in hand" on the page: its place in the grid stays empty.
        private weak var hiddenTile: AlbumTile?
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onToggleFavorite: (([String], Bool) -> Void)?
        var artworkSize = AlbumArtworkStyle.defaultGridSize
        private(set) var selectedID: String?
        var selectedIndex: Int? { selectedID.flatMap { id in albums.firstIndex { $0.id == id } } }
        var selectedIDs: Set<String> = []
        var columns = 0
        var dragPayload: String?
        private var draggedTileIDs: Set<String> = []
        private var revealedAlbumIDs: Set<String> = []
        private var scrollRevealArmed = false
        private var revealGeneration = 0
        private var isBatchAnimating = false
        private var pendingReflowAfterBatch = false
        private weak var hoveredTile: AlbumTile?
        private var playbackSubscription: SwiftCrossUI.Cancellable?
        private var currentPlayingTrackID: String?
        private var isPlaybackPlaying = false
        @MainActor override init() {
            super.init()
            currentPlayingTrackID = PlaybackController.shared.track?.id
            isPlaybackPlaying = PlaybackController.shared.playing
            playbackSubscription = PlaybackController.shared.didChange.observe { [weak self] in
                MainActor.assumeIsolated { self?.refreshPlaybackState() }
            }
        }
        private func isAlbumPlaying(_ album: AlbumInfo) -> Bool {
            guard isPlaybackPlaying, let trackID = currentPlayingTrackID else { return false }
            return album.rows.contains { $0.id == trackID }
        }
        @MainActor private func refreshPlaybackState() {
            let trackID = PlaybackController.shared.track?.id
            let playing = PlaybackController.shared.playing
            guard trackID != currentPlayingTrackID || playing != isPlaybackPlaying else { return }
            currentPlayingTrackID = trackID
            isPlaybackPlaying = playing
            guard let collectionView else { return }
            for item in collectionView.visibleItems() {
                guard let tile = item as? AlbumTile,
                      let path = collectionView.indexPath(for: tile) else { continue }
                let index = path.item
                guard albums.indices.contains(index) else { continue }
                tile.setAlbumPlaying(isAlbumPlaying(albums[index]), animated: true)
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
        private func retainVisibleArtwork(in collection: NSCollectionView) {
            let visible = collection.visibleItems().compactMap { ($0 as? AlbumTile)?.displayedArtwork }
            guard !visible.isEmpty else { return }
            if visibleArtwork.count > 160 { visibleArtwork.removeAll(keepingCapacity: true) }
            for (url, image) in visible { visibleArtwork[url] = image }
        }
        @MainActor func updateZoom(_ size: Double, in collection: NSCollectionView) {
            if !zoomActive {
                zoomActive = true
                clearHover(animated: false)
                retainVisibleArtwork(in: collection)
            }
            let minSize = GridSection.artworkSizeRange.lowerBound
            let maxSize = GridSection.artworkSizeRange.upperBound
            let clamped = min(maxSize, max(minSize, size))
            guard abs(clamped - artworkSize) >= 0.1 else { return }
            artworkSize = clamped
            reflow(collection)
            // Covers that a smaller size brings in are decoded before they show (no grey flash).
            retainVisibleArtwork(in: collection)
            prefetchCovers(around: collection)
            onArtworkSize(clamped)
        }
        @MainActor func finishZoom() {
            guard zoomActive else { return }
            zoomActive = false
            onArtworkCommit(artworkSize)
            if let collectionView, !isBatchAnimating {
                refreshHoverFromCursor(in: collectionView)
            }
        }
        @MainActor func reflow(_ collection: NSCollectionView, reload: Bool = false) {
            let compact = onOpen == nil && artworkAspect == 1
            let width = Double(collection.bounds.width)
            let gap = compact ? AlbumArtworkStyle.gridGap : 20.0
            let margin = compact ? AlbumArtworkStyle.gridMargin : 24.0
            let n = compact ? AlbumArtworkStyle.columns(width: width, requestedSize: artworkSize)
                            : max(1, Int((max(0, width - margin * 2) + gap) / (max(1, artworkSize) + gap)))
            let columnChanged = !reload && columns != 0 && n != columns
            if let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout {
                // During a pinch the grid follows the fingers directly: nothing is held back
                // behind an animation, so the size never stalls.
                if !reload && isBatchAnimating && !zoomActive {
                    pendingReflowAfterBatch = true
                    return
                }
                columns = n
                let side = (compact && width > margin * 2) ? min(max(1, floor(width - margin * 2)), artworkSize) : artworkSize
                let spacing = (width > margin * 2 && n > 1)
                    ? max(gap, (width - margin * 2 - Double(n) * side) / Double(n - 1))
                    : gap
                layout.itemSize = NSSize(width: side, height: (side * artworkAspect).rounded() + (compact ? AlbumArtworkStyle.gridCaption : 50))
                layout.minimumInteritemSpacing = spacing
                layout.minimumLineSpacing = gap
                if columnChanged, collection.window != nil, zoomActive,
                   !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    // Mid-pinch, covers hop to their new row as in Launchpad: quick, and never
                    // holding the size back (the next step of the pinch simply retargets them).
                    retainVisibleArtwork(in: collection)
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.16
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                        context.allowsImplicitAnimation = true
                        collection.animator().performBatchUpdates(nil)
                    }
                } else if columnChanged, collection.window != nil, !zoomActive {
                    retainVisibleArtwork(in: collection)
                    isBatchAnimating = true
                    pendingReflowAfterBatch = false
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                        collection.animator().performBatchUpdates(nil)
                    }, completionHandler: { [weak self, weak collection] in
                        Task { @MainActor [weak self, weak collection] in
                            guard let self, let collection else { return }
                            self.isBatchAnimating = false
                            if self.pendingReflowAfterBatch {
                                self.pendingReflowAfterBatch = false
                                self.reflow(collection)
                            } else if !self.zoomActive {
                                self.refreshHoverFromCursor(in: collection)
                            }
                        }
                    })
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layout.invalidateLayout()
                    CATransaction.commit()
                }
            } else {
                columns = n
            }
            if reload {
                isBatchAnimating = false
                pendingReflowAfterBatch = false
                retainVisibleArtwork(in: collection)
                revealGeneration &+= 1
                let gen = revealGeneration
                scrollRevealArmed = false
                revealedAlbumIDs.removeAll()
                collection.reloadData()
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
            guard scrollRevealArmed, !zoomActive, collectionView.window?.inLiveResize != true else {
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
        private var prefetched: Set<URL> = []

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

        /// Decodes the covers about a screen and a half above and below the visible ones, so they're
        /// ready before they scroll in.
        @MainActor func prefetchCovers(around collection: NSCollectionView) {
            guard let folder, let layout = collection.collectionViewLayout else { return }
            let visible = collection.visibleRect
            let area = visible.insetBy(dx: 0, dy: -visible.height * 1.5)
            for attributes in layout.layoutAttributesForElements(in: area) {
                guard let index = attributes.indexPath?.item, albums.indices.contains(index),
                      let key = albums[index].artworkKey else { continue }
                let url = folder.appendingPathComponent(key + ".jpg")
                guard !prefetched.contains(url), ThumbnailStore.shared.cached(url, pixels: 344) == nil else { continue }
                prefetched.insert(url)
                Task { _ = await ThumbnailStore.shared.image(url, pixels: 344) }
            }
            if prefetched.count > 2000 { prefetched.removeAll() }
        }
        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            albums.count
        }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            self.collectionView = collectionView
            let tile = collectionView.makeItem(withIdentifier: .init("album"), for: indexPath) as! AlbumTile
            let album = albums[indexPath.item]
            let url = album.artworkKey.flatMap { key in folder?.appendingPathComponent(key + ".jpg", isDirectory: false) }
            tile.onActivate = { [weak self, weak collectionView, weak tile] in
                guard let self, let collectionView, let tile, let path = collectionView.indexPath(for: tile) else { return }
                self.activate(path, in: collectionView)
            }
            tile.onPlayAlbum = { [weak self] in
                guard let self, let first = album.rows.first else { return }
                if let activeID = PlaybackController.shared.track?.id, album.rows.contains(where: { $0.id == activeID }) {
                    PlaybackController.shared.toggle()
                } else {
                    self.onPlay(first, album.rows)
                }
            }
            let isSelected = selectedIDs.contains(album.id) || album.id == selectedID
            let showsSync = onOpen == nil && artworkAspect == 1
            tile.compact = showsSync
            tile.ringAllowed = showsSelectionRing
            tile.ringEmphasized = MainActor.assumeIsolated { selectionRingEmphasized }
            tile.onHoverChange = { [weak self] tile, hovered, animated in
                self?.setHovered(hovered, tile: tile, animated: animated)
            }
            tile.show(
                album,
                folder: folder,
                selected: isSelected,
                isPlaying: isAlbumPlaying(album),
                interactionBlocked: interactionBlocked || zoomActive,
                draggingHidden: draggedTileIDs.contains(album.id),
                retained: url.flatMap { visibleArtwork[$0] }
            )
            tile.setCoverHidden(page?.album?.id == album.id)
            return tile
        }
        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) {
            guard !mouseTracking, let path = paths.first else { return }
            activate(path, in: collectionView)
        }
        @MainActor func revealPlaybackTrack(_ id: String, in collection: NSCollectionView) {
            guard let index = albums.firstIndex(where: { $0.rows.contains(where: { $0.id == id }) }) else { return }
            if page?.album?.id != albums[index].id { openPage(index, in: collection, animated: false) }
            if page?.revealTrack(id) == true { NativePlaybackReveal.completeAlbum() }
        }
        /// A click on a cover opens its Album page.
        @MainActor func activate(_ path: IndexPath, in collectionView: NSCollectionView) {
            let index = path.item
            guard albums.indices.contains(index) else { return }
            selectionIntent = false
            selectionAnchor = albums[index].id
            selectedIDs = [albums[index].id]
            collectionView.deselectAll(nil)
            updateVisibleSelection(in: collectionView)
            openPage(index, in: collectionView, animated: true)
        }

        /// The tile's cover for album `index`, in the host's coordinates; nil when it isn't on screen.
        @MainActor private func tileCover(_ index: Int, in collection: NSCollectionView) -> (tile: AlbumTile, rect: NSRect)? {
            guard let host, let tile = collection.item(at: IndexPath(item: index, section: 0)) as? AlbumTile else { return nil }
            let rect = tile.coverRect(in: host)
            let visible = collection.enclosingScrollView.map { $0.convert($0.contentView.frame, to: host) } ?? host.bounds
            return visible.intersects(rect) ? (tile, rect) : nil
        }

        @MainActor func openPage(_ index: Int, in collection: NSCollectionView, animated: Bool) {
            guard let host, !transitioning, albums.indices.contains(index), let scroll = collection.enclosingScrollView else { return }
            page?.removeFromSuperview()
            let album = albums[index]
            selectedID = album.id
            let source = tileCover(index, in: collection)
            let image = source?.tile.transitionArtwork
            let page = AlbumPageView(frame: scroll.frame)
            page.topInset = scroll.contentInsets.top
            page.show(album, image: image, folder: folder, onPlay: onPlay, onToggleFavorite: onToggleFavorite)
            page.onBack = { [weak self, weak collection] in
                guard let self, let collection else { return }
                self.closePage(in: collection)
            }
            page.onCancel = { [weak self, weak collection] in
                guard let self, let collection else { return }
                self.closePage(in: collection)
            }
            host.addSubview(page)
            host.overlay = page
            self.page = page
            page.window?.makeFirstResponder(page.songList)
            hiddenTile = source?.tile
            guard animated else {
                source?.tile.setCoverHidden(true)
                scroll.alphaValue = CGFloat(ViewTransitionTiming.backgroundOpacity)
                ContentReflectionView.refreshToolbarMask()
                _ = page.visibleSongRows()
                page.animatesNewRows = true
                return
            }
            transitioning = true
            AlbumPageTransition.open(page, in: host, grid: scroll, from: source?.rect ?? .zero, image: image,
                                     tileLabels: source?.tile.transitionLabels ?? [],
                                     hideTileCover: { source?.tile.setCoverHidden($0) },
                                     done: { [weak self] in self?.transitioning = false })
            // The covers reflected under the toolbar fade with the grid.
            ContentReflectionView.refreshToolbarMask()
        }

        @MainActor func closePage(in collection: NSCollectionView) {
            guard !closingPage else { return }
            guard let host, let page, let scroll = collection.enclosingScrollView else { return }
            let index = page.album.flatMap { album in albums.firstIndex { $0.id == album.id } }
            if let index {
                collection.layoutSubtreeIfNeeded()
                collection.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestHorizontalEdge)
            }
            let target = index.flatMap { tileCover($0, in: collection) }
            transitioning = true
            closingPage = true
            AlbumPageTransition.close(page, in: host, grid: scroll, to: target?.rect,
                                      tileLabels: target?.tile.transitionLabels ?? [],
                                      hideTileCover: { target?.tile.setCoverHidden($0) },
                                      done: { [weak self, weak collection] in
                                          self?.hiddenTile?.setCoverHidden(false)
                                          self?.hiddenTile = nil
                                          page.removeFromSuperview()
                                          host.overlay = nil
                                          scroll.alphaValue = 1
                                          self?.page = nil
                                          self?.selectedID = nil
                                          self?.transitioning = false
                                          self?.closingPage = false
                                          if let collection { collection.window?.makeFirstResponder(collection) }
                                      })
            ContentReflectionView.refreshToolbarMask()
            if AlbumPageTransition.simpleFade {
                // The album settles back into its tile: a short rise as the page fades.
                hiddenTile?.setCoverHidden(false)
                hiddenTile = nil
                target?.tile.setCoverHidden(false)
                target?.tile.animateScrollReveal()
            }
        }

        @MainActor func cancelPage(in collection: NSCollectionView) {
            guard let page, let scroll = collection.enclosingScrollView else { return }
            AlbumPageTransition.cancel(page, grid: scroll)
            hiddenTile?.setCoverHidden(false)
            hiddenTile = nil
            page.removeFromSuperview()
            host?.overlay = nil
            self.page = nil
            selectedID = nil
            transitioning = false
            closingPage = false
            for item in collection.visibleItems() { (item as? AlbumTile)?.setCoverHidden(false) }
            collection.window?.makeFirstResponder(collection)
            ContentReflectionView.refreshToolbarMask()
        }

        /// The library changed under an open page: show the album's new songs, or leave it if it's gone.
        @MainActor func refreshPage() {
            guard let page, let album = page.album else { return }
            if let fresh = albums.first(where: { $0.id == album.id }) {
                page.show(fresh, image: page.cover.image, folder: folder, onPlay: onPlay, onToggleFavorite: onToggleFavorite)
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
            selectionIntent = true
            selectionAnchor = id
            if selectedIDs.contains(id) { selectedIDs.remove(id) }
            else { selectedIDs.insert(id) }
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func selectAll(in collectionView: NSCollectionView) {
            selectionIntent = true
            selectedIDs = Set(albums.map(\.id))
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func setSelectedIDs(_ ids: Set<String>, in collectionView: NSCollectionView) {
            let hadIntent = selectionIntent
            selectionIntent = true
            guard selectedIDs != ids || !hadIntent else { return }
            selectedIDs = ids
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func selectRange(to path: IndexPath, in collection: NSCollectionView) {
            guard let id = albumID(at: path) else { return }
            selectionIntent = true
            selectedIDs = AlbumSelectionRules.range(in: albums.map(\.id), from: selectionAnchor, to: id, addingTo: selectedIDs)
            if selectionAnchor == nil { selectionAnchor = id }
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
        var showsSelectionRing: Bool { selectionIntent || onOpen != nil || selectedIDs.count > 1 || contextMenuOpen }
        /// A right-click rings the album its menu acts on, until the menu closes.
        var contextMenuOpen = false
        var temporaryContextSelection = false
        @MainActor func clearContextSelection(in collectionView: NSCollectionView) {
            selectionIntent = false
            selectedIDs = []
            updateVisibleSelection(in: collectionView)
        }
        @MainActor func refreshSelectionRings(in collectionView: NSCollectionView) { updateVisibleSelection(in: collectionView) }
        @MainActor var selectionRingEmphasized: Bool {
            guard let collectionView, let window = collectionView.window else { return true }
            return MacWindowLifecycle.shared.isWindowVisuallyActive(window) && (contextMenuOpen || window.firstResponder === collectionView)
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
                tile.setSelected(selectedIDs.contains(id) || id == selectedID)
            }
        }
        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            let index = indexPath.item
            guard albums.indices.contains(index) else { return nil }
            guard let payload = TrackDrag.begin(albums[index].rows.map(\.id)) else { return nil }
            dragPayload = payload
            let item = NSPasteboardItem()
            item.setString(payload, forType: .string)
            return item
        }
        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
            dragStarted = true
        }
        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
            endDragSession()
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            endDragSession()
        }
        @MainActor private func endDragSession() {
            dragPayload = nil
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
            let draggedAlbums = selectedIDs.contains(clicked.id)
                ? albums.filter { selectedIDs.contains($0.id) }
                : [clicked]
            let trackIDs = draggedAlbums.flatMap { $0.rows.map(\.id) }
            // Games have no tracks: their ids are the archives' paths.
            guard let payload = onOpen != nil ? TrackDrag.beginGames(draggedAlbums.map(\.id)) : TrackDrag.begin(trackIDs) else { return }
            dragPayload = payload
            dragStarted = true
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
            let preview = dragPreviewImage(for: draggedAlbums, clickedTile: collectionView.item(at: path) as? AlbumTile)
            let previewSize = preview.size
            let origin = NSPoint(x: frame.midX - previewSize.width / 2, y: frame.minY + (artworkSize - previewSize.height) / 2)
            draggingItem.setDraggingFrame(NSRect(origin: origin, size: previewSize), contents: preview)
            collectionView.beginDraggingSession(with: [draggingItem], event: event, source: self)
        }
        @MainActor private func artworkImage(for album: AlbumInfo, fallbackTile: AlbumTile?) -> NSImage {
            if fallbackTile?.albumID == album.id, let tileImage = fallbackTile?.transitionArtwork { return tileImage }
            if let key = album.artworkKey, let folder {
                let url = folder.appendingPathComponent(key + ".jpg")
                if let cached = visibleArtwork[url] ?? ThumbnailStore.shared.cached(url, pixels: 344) {
                    return cached
                }
            }
            return onOpen == nil ? AlbumArtwork.placeholder(dark: true) : (systemSymbol("square.stack", pointSize: 45) ?? NSImage())
        }
        @MainActor private func dragPreviewImage(for draggedAlbums: [AlbumInfo], clickedTile: AlbumTile?) -> NSImage {
            let side = round(artworkSize * 0.82)
            if draggedAlbums.count <= 1 {
                let source = draggedAlbums.first.map { artworkImage(for: $0, fallbackTile: clickedTile) } ?? NSImage()
                return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                    NSGraphicsContext.current?.imageInterpolation = .high
                    let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                    path.addClip()
                    source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.78)
                    return true
                }
            }
            // Several albums: a stack of smaller covers in the space of one, with the song count
            // in a red badge at its lower right, like Finder's.
            let stackAlbums = Array(draggedAlbums.prefix(3))
            let canvasSize = NSSize(width: side, height: side)
            let trackCount = draggedAlbums.reduce(0) { $0 + $1.rows.count }
            let mini = round(side * 0.74 / 3)
            return NSImage(size: canvasSize, flipped: false) { _ in
                NSGraphicsContext.current?.imageInterpolation = .high
                let offsets: [(CGFloat, CGFloat, CGFloat)] = [(-6, 10, -4), (6, 4, 4), (0, 0, 0)]
                let start = max(0, offsets.count - stackAlbums.count)
                for (idx, album) in stackAlbums.enumerated().reversed() {
                    let (dx0, dy0, angle) = offsets[start + idx]
                    let dx = dx0 * 0.7, dy = dy0 * 0.7 - 4
                    let img = self.artworkImage(for: album, fallbackTile: idx == 0 ? clickedTile : nil)
                    NSGraphicsContext.saveGraphicsState()
                    let center = NSPoint(x: canvasSize.width / 2 + dx, y: canvasSize.height / 2 + dy)
                    let xform = NSAffineTransform()
                    xform.translateX(by: center.x, yBy: center.y)
                    xform.rotate(byDegrees: angle)
                    xform.translateX(by: -mini / 2, yBy: -mini / 2)
                    xform.concat()
                    let rect = NSRect(x: 0, y: 0, width: mini, height: mini)
                    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
                    img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.85)
                    NSColor.white.withAlphaComponent(0.35).setStroke()
                    let border = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                    border.lineWidth = 1
                    border.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                }
                let badgeText = "\(trackCount)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let textSize = badgeText.size(withAttributes: attrs)
                let badgeW = max(22, textSize.width + 12)
                let badgeRect = NSRect(x: canvasSize.width - badgeW - 2, y: 2, width: badgeW, height: 22)
                NSColor.systemRed.setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 11, yRadius: 11).fill()
                badgeText.draw(at: NSPoint(x: badgeRect.midX - textSize.width / 2, y: badgeRect.midY - textSize.height / 2), withAttributes: attrs)
                return true
            }
        }

    }
}
#endif
