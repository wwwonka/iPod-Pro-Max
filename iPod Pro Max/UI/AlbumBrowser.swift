import Foundation
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit
import CoreImage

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
        fileprivate var transitioning = false
        fileprivate var closingPage = false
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

private final class SelectionMarqueeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Finder's rubber band: a neutral gray, not the accent color.
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.35).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 0
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Pinches that land on the scroll view itself (margins, scroller, an overlay without its own
/// handling) still zoom the grid instead of being dropped by NSScrollView.
private final class AlbumScrollView: NSScrollView {
    override func magnify(with event: NSEvent) {
        if let grid = documentView as? AlbumCollectionView { grid.magnify(with: event) } else { super.magnify(with: event) }
    }
    override func beginGesture(with event: NSEvent) {
        if let grid = documentView as? AlbumCollectionView { grid.beginGesture(with: event) } else { super.beginGesture(with: event) }
    }
    override func endGesture(with event: NSEvent) {
        if let grid = documentView as? AlbumCollectionView { grid.endGesture(with: event) } else { super.endGesture(with: event) }
    }
}

private final class AlbumCollectionView: NSCollectionView, NSMenuDelegate {
        let imageDrop = ImageDropRouter()
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingEntered(sender)
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            imageDrop.update(sender, in: self) ?? super.draggingUpdated(sender)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { imageDrop.clear(); super.draggingExited(sender) }
        override func draggingEnded(_ sender: NSDraggingInfo) { imageDrop.clear(); super.draggingEnded(sender) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            imageDrop.perform(sender) || super.performDragOperation(sender)
        }

    weak var coordinator: AlbumBrowser.Coordinator?
    private var menuTrackingObserver: NSObjectProtocol?
    private var menuDismissMonitor: Any?
    private var windowActivationObservers: [NSObjectProtocol] = []
    private lazy var marqueeView: SelectionMarqueeView = {
        let v = SelectionMarqueeView()
        v.isHidden = true
        addSubview(v)
        return v
    }()
    deinit {
        if let menuTrackingObserver {
            NotificationCenter.default.removeObserver(menuTrackingObserver)
        }
        if let menuDismissMonitor {
            NSEvent.removeMonitor(menuDismissMonitor)
        }
        for observer in windowActivationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    override var acceptsFirstResponder: Bool { true }
    /// Track Info edits every song of the selected albums.
    func selectedSongs() -> [TrackRow] {
        guard let coordinator else { return [] }
        return TrackInfoSelection.songs(coordinator.albums.filter { coordinator.selectedIDs.contains($0.id) }.map(\.rows))
    }
    override func becomeFirstResponder() -> Bool {
        TrackInfoCommand.register { [weak self] in self?.selectedSongs() ?? [] }
        let accepted = super.becomeFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in guard let self else { return }; self.coordinator?.refreshSelectionRings(in: self) } }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { DispatchQueue.main.async { [weak self] in guard let self else { return }; self.coordinator?.refreshSelectionRings(in: self) } }
        return resigned
    }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a" { selectAll(nil); return }
        if TrackInfoCommand.handle(event, selectedSongs) { return }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAll(nil); return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let coordinator else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        if let path = indexPathForItem(at: point), let id = coordinator.albumID(at: path) {
            if coordinator.selectedIDs.count > 1 && coordinator.selectedIDs.contains(id) {
                coordinator.temporaryContextSelection = false
            } else {
                coordinator.temporaryContextSelection = true
                coordinator.setSelectedIDs([id], in: self)
            }
        } else {
            coordinator.temporaryContextSelection = false
        }
        let selectedAlbums = coordinator.albums.filter { coordinator.selectedIDs.contains($0.id) }
        let title = selectedAlbums.count == 1 ? selectedAlbums[0].title : nil
        guard let menu = CollectionContextMenu.menu(
            title: title,
            tracks: selectedSongs(),
            artworkFolder: coordinator.folder,
            onPlay: coordinator.onPlay
        ) else {
            coordinator.temporaryContextSelection = false
            return nil
        }
        clearContextObservers()
        menu.delegate = self
        menuTrackingObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: menu,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.finishContextMenu()
            }
        }
        menuDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.finishContextMenu() }
                } else if event.window === self.window {
                    self.finishContextMenu()
                }
            }
            return event
        }
        coordinator.contextMenuOpen = true
        coordinator.refreshSelectionRings(in: self)
        return menu
    }
    func menuDidClose(_ menu: NSMenu) {
        finishContextMenu()
    }
    private func clearContextObservers() {
        if let menuTrackingObserver {
            NotificationCenter.default.removeObserver(menuTrackingObserver)
            self.menuTrackingObserver = nil
        }
        if let menuDismissMonitor {
            NSEvent.removeMonitor(menuDismissMonitor)
            self.menuDismissMonitor = nil
        }
    }
    private func finishContextMenu() {
        clearContextObservers()
        guard let coordinator else { return }
        guard coordinator.contextMenuOpen || coordinator.temporaryContextSelection else { return }
        coordinator.contextMenuOpen = false
        if coordinator.temporaryContextSelection {
            coordinator.temporaryContextSelection = false
            coordinator.clearContextSelection(in: self)
        } else {
            coordinator.refreshSelectionRings(in: self)
        }
    }
    override func selectAll(_ sender: Any?) {
        coordinator?.selectAll(in: self)
    }
    override func beginGesture(with event: NSEvent) {
        coordinator?.zoomActive = true
        coordinator?.clearHover(animated: false)
        super.beginGesture(with: event)
    }
    override func magnify(with event: NSEvent) {
        guard let coordinator else { return }
        if event.phase == .ended || event.phase == .cancelled {
            finishZoom()
            return
        }
        let size = coordinator.artworkSize * (1 + event.magnification * 1.35)
        // Stage only: no observed UI state is changed during the gesture. This also covers
        // an exit/eject before AppKit sends the final gesture event.
        coordinator.updateZoom(size, in: self)
    }
    override func endGesture(with event: NSEvent) {
        finishZoom()
        super.endGesture(with: event)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            finishZoom()
            if let pinchMonitor { NSEvent.removeMonitor(pinchMonitor); self.pinchMonitor = nil }
        }
        for observer in windowActivationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowActivationObservers.removeAll()
        super.viewWillMove(toWindow: newWindow)
    }
    /// Pinches don't always reach the grid through the responder chain (the SwiftCrossUI
    /// hierarchy above it can take them), so the grid also catches the ones over its visible
    /// area. The monitor only runs when a gesture event arrives.
    private var pinchMonitor: Any?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        if windowActivationObservers.isEmpty {
            let names: [Notification.Name] = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, MacWindowLifecycle.visualActivationDidChange]
            windowActivationObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: name == MacWindowLifecycle.visualActivationDidChange ? nil : window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.coordinator?.refreshSelectionRings(in: self)
                    }
                }
            }
            coordinator?.refreshSelectionRings(in: self)
        }
        guard pinchMonitor == nil else { return }
        pinchMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify]) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  !self.isHiddenOrHasHiddenAncestor, self.coordinator?.page == nil else { return event }
            if (event.phase == .ended || event.phase == .cancelled), self.coordinator?.zoomActive == true {
                self.magnify(with: event)
                return nil
            }
            guard let scroll = self.enclosingScrollView,
                  scroll.bounds.contains(scroll.convert(event.locationInWindow, from: nil)) else { return event }
            self.magnify(with: event)
            return nil
        }
    }
    private func finishZoom() {
        coordinator?.finishZoom()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let startPoint = convert(event.locationInWindow, from: nil)
        guard let coordinator, let window else {
            super.mouseDown(with: event); return
        }
        // MUS-15: play button on hover starts/toggles playback without opening detail or changing selection.
        for item in visibleItems() {
            if let tile = item as? AlbumTile, tile.hitTestPlayButton(startPoint, in: self) {
                tile.setPlayButtonPressed(true)
                while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                    let point = convert(next.locationInWindow, from: nil)
                    let inside = tile.hitTestPlayButton(point, in: self)
                    if next.type == .leftMouseDragged {
                        tile.setPlayButtonPressed(inside)
                    } else if next.type == .leftMouseUp {
                        tile.setPlayButtonPressed(false)
                        if inside { tile.onPlayAlbum() }
                        let currentPt = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                        if !tile.containsArtworkPoint(currentPt, in: self) {
                            tile.forceMouseExited()
                        }
                        return
                    }
                }
                tile.setPlayButtonPressed(false)
                return
            }
        }
        let cmdHeld = event.modifierFlags.contains(.command)
        let shiftHeld = event.modifierFlags.contains(.shift)
        if let path = indexPathForItem(at: startPoint) {
            // Track click vs drag explicitly so NSCollectionView's internal tracking never swallows
            // clicks with small pointer jitter.
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                let point = convert(next.locationInWindow, from: nil)
                if next.type == .leftMouseUp {
                    if indexPathForItem(at: point) == path {
                        if shiftHeld {
                            coordinator.selectRange(to: path, in: self)
                        } else if cmdHeld {
                            coordinator.toggleSelection(path, in: self)
                        } else if let open = coordinator.onOpen, let id = coordinator.albumID(at: path) {
                            coordinator.setSelectedIDs([id], in: self)
                            if next.clickCount >= 2 { open(id) }
                        } else if next.clickCount >= 2 {
                            coordinator.playAlbum(at: path)
                        } else {
                            coordinator.activate(path, in: self)
                        }
                    }
                    return
                }
                if hypot(point.x - startPoint.x, point.y - startPoint.y) >= 5 {
                    coordinator.beginDrag(for: path, event: event, in: self)
                    return
                }
            }
            return
        }
        // MUS-14: rubber-band selection starting in empty grid space.
        let initialSelected = coordinator.selectedIDs
        coordinator.setInteractionBlocked(true, in: self)
        var dragged = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseDragged {
                if !dragged && hypot(point.x - startPoint.x, point.y - startPoint.y) >= 4 {
                    dragged = true
                }
                if dragged {
                    let rect = NSRect(
                        x: min(startPoint.x, point.x),
                        y: min(startPoint.y, point.y),
                        width: abs(point.x - startPoint.x),
                        height: abs(point.y - startPoint.y)
                    )
                    marqueeView.frame = rect
                    marqueeView.isHidden = false
                    addSubview(marqueeView, positioned: .above, relativeTo: nil)
                    let attrs = collectionViewLayout?.layoutAttributesForElements(in: rect) ?? []
                    var hitIDs = Set<String>()
                    for attr in attrs where attr.representedElementCategory == .item {
                        if let path = attr.indexPath, let id = coordinator.albumID(at: path) {
                            hitIDs.insert(id)
                        }
                    }
                    coordinator.setSelectedIDs(AlbumSelectionRules.marquee(initial: initialSelected, hits: hitIDs, adding: shiftHeld, toggling: cmdHeld), in: self)
                }
            } else if next.type == .leftMouseUp {
                marqueeView.isHidden = true
                coordinator.setInteractionBlocked(false, in: self)
                if !dragged && !cmdHeld && !shiftHeld {
                    coordinator.setSelectedIDs([], in: self)
                }
                return
            }
        }
    }
    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        guard abs(oldWidth - newSize.width) > 1, let coordinator else { return }
        coordinator.reflow(self)
    }
}

@MainActor
final class BlurredArtworkCache {
    static let shared = BlurredArtworkCache()
    private var cache: [URL: NSImage] = [:]
    private var inFlight: [URL: Task<Void, Never>] = [:]
    private nonisolated static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func cached(_ url: URL) -> NSImage? { cache[url] }

    func image(for url: URL) async -> NSImage? {
        if let existing = cache[url] { return existing }
        if let existingTask = inFlight[url] {
            await existingTask.value
            return cache[url]
        }
        let task = Task<Void, Never> {
            guard let source = await ThumbnailStore.shared.image(url, pixels: 344),
                  let tiff = source.tiffRepresentation else {
                inFlight[url] = nil
                return
            }
            let result = await Task.detached(priority: .utility) { () -> (CGImage, NSSize)? in
                guard let ciImage = CIImage(data: tiff) else { return nil }
                let extent = ciImage.extent
                let clamped = ciImage.clampedToExtent()
                guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
                blurFilter.setValue(clamped, forKey: kCIInputImageKey)
                blurFilter.setValue(10.0, forKey: kCIInputRadiusKey)
                guard let output = blurFilter.outputImage?.cropped(to: extent),
                      let cgImage = BlurredArtworkCache.ciContext.createCGImage(output, from: extent) else {
                    return nil
                }
                return (cgImage, extent.size)
            }.value
            if let result {
                if cache.count >= 48 { cache.removeAll(keepingCapacity: true) }
                cache[url] = NSImage(cgImage: result.0, size: result.1)
            }
            inFlight[url] = nil
        }
        inFlight[url] = task
        await task.value
        return cache[url]
    }
}

private final class AccessibleAlbumTileView: NSView {
    var onPress: () -> Void = {}
    var onUpdateTrackingAreas: () -> Void = {}
    var onAppearanceChanged: () -> Void = {}
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); onAppearanceChanged() }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        onUpdateTrackingAreas()
    }
}

@MainActor final class AlbumPlayButton: NSVisualEffectView {
    private let tintOverlay = NSView()
    private let accentOverlay = NSView()
    private let playIcon = NSImageView()
    private let pauseIcon = NSImageView()
    private var hoverTrackingArea: NSTrackingArea?
    private var lastIconPointSize: CGFloat = 0
    private var isPlaying = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.masksToBounds = true

        tintOverlay.wantsLayer = true
        tintOverlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        accentOverlay.wantsLayer = true
        accentOverlay.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
        accentOverlay.alphaValue = 0

        playIcon.image = systemSymbol("play.fill", pointSize: 13)
        playIcon.contentTintColor = .white
        playIcon.imageScaling = .scaleProportionallyUpOrDown
        playIcon.wantsLayer = true

        pauseIcon.image = systemSymbol("pause.fill", pointSize: 13)
        pauseIcon.contentTintColor = .white
        pauseIcon.imageScaling = .scaleProportionallyUpOrDown
        pauseIcon.wantsLayer = true
        pauseIcon.alphaValue = 0

        for child in [tintOverlay, accentOverlay, playIcon, pauseIcon] {
            addSubview(child)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.width / 2
        tintOverlay.frame = bounds
        accentOverlay.frame = bounds
        let iconSide = max(12, round(bounds.width * 0.44))
        if abs(iconSide - lastIconPointSize) >= 1 {
            lastIconPointSize = iconSide
            playIcon.image = systemSymbol("play.fill", pointSize: iconSide)
            pauseIcon.image = systemSymbol("pause.fill", pointSize: iconSide)
        }
        let originY = round((bounds.height - iconSide) / 2)
        let originX = round((bounds.width - iconSide) / 2)
        playIcon.frame = NSRect(x: originX + max(1, round(bounds.width * 0.03)), y: originY, width: iconSide, height: iconSide)
        pauseIcon.frame = NSRect(x: originX, y: originY, width: iconSide, height: iconSide)
        playIcon.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        playIcon.layer?.position = CGPoint(x: playIcon.frame.midX, y: playIcon.frame.midY)
        pauseIcon.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        pauseIcon.layer?.position = CGPoint(x: pauseIcon.frame.midX, y: pauseIcon.frame.midY)
        if hoverTrackingArea?.rect != bounds {
            if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverTrackingArea = area
        }
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.07
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            accentOverlay.animator().alphaValue = 1
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            accentOverlay.animator().alphaValue = 0
        }
    }

    func resetHover() {
        accentOverlay.alphaValue = 0
    }

    func setPressed(_ pressed: Bool) {
        guard isPressed != pressed, let layer else { return }
        isPressed = pressed
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = center
        }
        let targetScale: CGFloat = pressed ? 0.94 : 1.0
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = (layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? (pressed ? 1.0 : 0.94)
        anim.toValue = targetScale
        anim.duration = pressed ? 0.07 : 0.12
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
        layer.add(anim, forKey: "pressScale")
    }

    func trackMouseClick(with event: NSEvent, action: () -> Void) {
        guard let window else { return }
        setPressed(true)
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let local = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(local)
            if next.type == .leftMouseDragged {
                setPressed(inside)
            } else if next.type == .leftMouseUp {
                setPressed(false)
                if inside { action() }
                return
            }
        }
        setPressed(false)
    }

    func setPlaying(_ playing: Bool, animated: Bool) {
        guard isPlaying != playing || !animated else { return }
        isPlaying = playing
        let showView = playing ? pauseIcon : playIcon
        let hideView = playing ? playIcon : pauseIcon
        if !animated {
            showView.alphaValue = 1
            showView.layer?.transform = CATransform3DIdentity
            hideView.alphaValue = 0
            hideView.layer?.transform = CATransform3DIdentity
            return
        }
        showView.layer?.transform = CATransform3DMakeScale(0.65, 0.65, 1)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            showView.animator().alphaValue = 1
            hideView.animator().alphaValue = 0
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.65
            grow.toValue = 1.0
            grow.duration = 0.18
            grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            showView.layer?.transform = CATransform3DIdentity
            showView.layer?.add(grow, forKey: "symbolReplace")
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1.0
            shrink.toValue = 0.65
            shrink.duration = 0.18
            shrink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            hideView.layer?.transform = CATransform3DMakeScale(0.65, 0.65, 1)
            hideView.layer?.add(shrink, forKey: "symbolReplace")
        }
    }

    func reset() {
        isPressed = false
        isPlaying = false
        accentOverlay.alphaValue = 0
        layer?.removeAllAnimations()
        layer?.transform = CATransform3DIdentity
        playIcon.alphaValue = 1
        playIcon.layer?.transform = CATransform3DIdentity
        pauseIcon.alphaValue = 0
        pauseIcon.layer?.transform = CATransform3DIdentity
    }
}

private final class AlbumTile: NSCollectionViewItem {
    var onActivate: () -> Void = {}
    var onPlayAlbum: () -> Void = {}
    var onToggleSync: () -> Void = {}
    var onHoverChange: (AlbumTile, Bool, Bool) -> Void = { _, _, _ in }
    private let selectionRing = NSView()
    private let shadow = NSView()
    var compact = true
    var transitionArtwork: NSImage? { cover.image }
    private var placeholderSymbol: String?
    private var fallbackArtwork: NSImage? {
        compact ? AlbumArtwork.placeholder(symbol: placeholderSymbol, for: view) : systemSymbol("square.stack", pointSize: 55)
    }
    private let cover = NSImageView()
    private let coverDrop = ImageDropView()
    private let playButton = AlbumPlayButton()
    private let albumTitle = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private var task: Task<Void, Never>?
    private var trackingArea: NSTrackingArea?
    private(set) var albumID = ""
    private var artworkURL: URL?
    private var hasRealArtwork = false {
        didSet {
            if compact, hasRealArtwork != oldValue {
                AlbumArtwork.styleShadow(shadow.layer, expanded: false, isPlaceholder: !hasRealArtwork)
            }
        }
    }
    private var canPlay = false
    private var tileSelected = false
    private var isHovered = false
    private var interactionBlocked = false
    private var isDraggingHidden = false
    private var coverInTransition = false
    var displayedArtwork: (URL, NSImage)? {
        guard hasRealArtwork, let artworkURL, let image = cover.image else { return nil }
        return (artworkURL, image)
    }
    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func viewDidLayout() {
        super.viewDidLayout()
        let width = view.bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let caption = compact ? AlbumArtworkStyle.gridCaption : 50
        let slot = NSRect(x: 0, y: caption, width: width, height: max(0, view.bounds.height - caption))
        shadow.frame = compact ? slot : slot.insetBy(dx: 3, dy: 3)
        selectionRing.frame = compact ? slot.insetBy(dx: -3, dy: -3) : slot
        cover.frame = shadow.bounds
        coverDrop.frame = shadow.bounds
        if compact {
            let radius = AlbumArtworkStyle.cornerRadius(width: shadow.bounds.width)
            cover.layer?.cornerRadius = radius
            cover.layer?.cornerCurve = .circular
            selectionRing.layer?.cornerRadius = radius + 3
            AlbumArtwork.styleShadow(shadow.layer, expanded: false, isPlaceholder: !hasRealArtwork)
        } else {
            shadow.layer?.shadowOpacity = 0.28
            shadow.layer?.shadowRadius = 4
            shadow.layer?.shadowOffset = CGSize(width: 0, height: -2)
            cover.layer?.cornerRadius = 3
            selectionRing.layer?.cornerRadius = 6
            shadow.layer?.shadowPath = CGPath(roundedRect: shadow.bounds, cornerWidth: 3, cornerHeight: 3, transform: nil)
        }
        coverDrop.wantsLayer = true
        coverDrop.layer?.cornerRadius = cover.layer?.cornerRadius ?? 0
        let btnSize = min(32, max(24, round(shadow.frame.width * 0.165)))
        playButton.frame = NSRect(
            x: shadow.frame.minX + 7,
            y: shadow.frame.minY + 7,
            width: btnSize,
            height: btnSize
        )
        albumTitle.frame = NSRect(x: 0, y: compact ? 18 : 25, width: width, height: compact ? 18 : 19)
        artist.frame = NSRect(x: 0, y: compact ? 1 : 6, width: width, height: compact ? 16 : 17)
        refreshTrackingArea()
        if isHovered && !cursorInsideArtwork() {
            onHoverChange(self, false, false)
        }
    }
    private func refreshTrackingArea() {
        guard trackingArea?.rect != shadow.frame else { return }
        if let trackingArea { view.removeTrackingArea(trackingArea) }
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if isHovered && cursorInsideArtwork() { options.insert(.assumeInside) }
        let area = NSTrackingArea(
            rect: shadow.frame,
            options: options,
            owner: self,
            userInfo: nil
        )
        view.addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) {
        onHoverChange(self, true, true)
    }
    override func mouseExited(with event: NSEvent) {
        onHoverChange(self, false, true)
    }
    private func cursorInsideArtwork() -> Bool {
        guard let window = view.window else { return false }
        let pt = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return shadow.frame.contains(pt)
    }
    func containsArtworkPoint(_ pointInCollectionView: NSPoint, in collectionView: NSCollectionView) -> Bool {
        let pt = view.convert(pointInCollectionView, from: collectionView)
        return shadow.frame.contains(pt)
    }
    func applyHovered(_ hovered: Bool, animated: Bool) {
        if !hovered { playButton.resetHover() }
        guard isHovered != hovered else { return }
        isHovered = hovered
        updatePlayButtonVisibility(animated: animated)
    }
    func forceMouseExited() {
        onHoverChange(self, false, true)
    }
    func hitTestPlayButton(_ pointInCollectionView: NSPoint, in collectionView: NSCollectionView) -> Bool {
        guard canPlay && !interactionBlocked && !isDraggingHidden && playButton.alphaValue > 0.05 else { return false }
        let pt = view.convert(pointInCollectionView, from: collectionView)
        return playButton.frame.insetBy(dx: -4, dy: -4).contains(pt)
    }
    func setPlayButtonPressed(_ pressed: Bool) {
        playButton.setPressed(pressed)
    }
    func setAlbumPlaying(_ playing: Bool, animated: Bool) {
        playButton.setPlaying(playing, animated: animated)
    }
    /// The cover's frame in `view`'s coordinates (the View transition flies from or to it).
    func coverRect(in other: NSView) -> NSRect { self.view.convert(shadow.frame, to: other) }
    /// Hidden while its copy flies to or from the Album page.
    var transitionLabels: [NSView] { [albumTitle, artist] }
    func setCoverHidden(_ hidden: Bool) {
        coverInTransition = hidden
        if hidden {
            for target in [shadow, albumTitle, artist] { target.layer?.removeAnimation(forKey: "scrollReveal") }
        }
        shadow.alphaValue = hidden ? 0 : 1; playButton.isHidden = hidden
        if !hidden {
            for label in transitionLabels { label.layer?.removeAnimation(forKey: "fade"); label.alphaValue = 1 }
        }
    }
    func animateScrollReveal() {
        guard !coverInTransition, !isDraggingHidden else { return }
        for target in [shadow, albumTitle, artist] as [NSView] {
            addBottomToTopScrollReveal(to: target, flipped: false, rise: 16, duration: 0.42)
        }
    }
    var ringAllowed = true
    var ringEmphasized = true
    func setSelected(_ selected: Bool) {
        tileSelected = selected
        view.setAccessibilitySelected(selected)
        view.setAccessibilityExpanded(selected)
        updateTileAppearance(animated: false)
    }
    func setInteractionBlocked(_ blocked: Bool) {
        interactionBlocked = blocked
        updatePlayButtonVisibility(animated: false)
    }
    func setDraggingHidden(_ hidden: Bool) {
        isDraggingHidden = hidden
        updateTileAppearance(animated: true)
        updatePlayButtonVisibility(animated: false)
    }
    private func updatePlayButtonVisibility(animated: Bool) {
        let show = isHovered && canPlay && !interactionBlocked && !isDraggingHidden && !coverInTransition
        let target: CGFloat = show ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                playButton.animator().alphaValue = target
            }
        } else {
            playButton.alphaValue = target
        }
    }
    private func currentRingColor() -> CGColor {
        let saved = NSAppearance.current
        NSAppearance.current = view.effectiveAppearance
        let color = (ringEmphasized ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.24)).cgColor
        NSAppearance.current = saved
        return color
    }
    private func updateTileAppearance(animated: Bool) {
        let showBorder = tileSelected && ringAllowed && !isDraggingHidden
        let ringAlpha: CGFloat = showBorder ? 1 : 0
        let ringColor = currentRingColor()
        let textAlpha: CGFloat = 1
        let coverAlpha: CGFloat = coverInTransition ? 0 : isDraggingHidden ? 0.35 : 1
        if animated {
            selectionRing.layer?.borderColor = ringColor
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                selectionRing.animator().alphaValue = ringAlpha
                if !coverInTransition {
                    albumTitle.animator().alphaValue = textAlpha
                    artist.animator().alphaValue = textAlpha
                }
                shadow.animator().alphaValue = coverAlpha
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionRing.layer?.borderColor = ringColor
            selectionRing.layer?.removeAllAnimations()
            selectionRing.alphaValue = ringAlpha
            if !coverInTransition {
                albumTitle.alphaValue = textAlpha
                artist.alphaValue = textAlpha
            }
            shadow.alphaValue = coverAlpha
            CATransaction.commit()
        }
    }
    override func loadView() {
        let accessibleView = AccessibleAlbumTileView(frame: NSRect(x: 0, y: 0, width: 172, height: 222))
        accessibleView.setAccessibilityElement(true)
        accessibleView.setAccessibilityRole(.button)
        accessibleView.onPress = { [weak self] in self?.onActivate() }
        accessibleView.onUpdateTrackingAreas = { [weak self] in self?.refreshTrackingArea() }
        accessibleView.onAppearanceChanged = { [weak self] in
            guard let self else { return }
            self.updateTileAppearance(animated: false)
            if !self.hasRealArtwork {
                self.cover.image = self.fallbackArtwork
            }
        }
        accessibleView.clipsToBounds = false
        view = accessibleView
        selectionRing.frame = NSRect(x: 0, y: 50, width: 172, height: 172)
        selectionRing.wantsLayer = true
        selectionRing.layer?.cornerRadius = 6
        selectionRing.layer?.borderWidth = 3
        selectionRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionRing.alphaValue = 0
        cover.frame = NSRect(x: 0, y: 0, width: 166, height: 166)
        cover.imageScaling = .scaleProportionallyUpOrDown
        shadow.wantsLayer = true
        shadow.clipsToBounds = false
        shadow.layer?.shadowColor = NSColor.black.cgColor; shadow.layer?.shadowOpacity = 0.28
        shadow.layer?.shadowRadius = 4; shadow.layer?.shadowOffset = CGSize(width: 0, height: -2)
        cover.wantsLayer = true; cover.layer?.cornerRadius = 3; cover.layer?.masksToBounds = true
        shadow.addSubview(cover)
        coverDrop.passesClicksThrough = true
        coverDrop.autoresizingMask = [.width, .height]
        shadow.addSubview(coverDrop)
        playButton.alphaValue = 0
        albumTitle.frame = NSRect(x: 0, y: 25, width: 172, height: 19)
        artist.frame = NSRect(x: 0, y: 6, width: 172, height: 17)
        albumTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        artist.font = .systemFont(ofSize: 12); artist.textColor = .secondaryLabelColor
        for field in [albumTitle, artist] { field.lineBreakMode = .byTruncatingTail }
        for child in [selectionRing, shadow, playButton, albumTitle, artist] { view.addSubview(child) }
    }
    func show(
        _ album: AlbumInfo,
        folder: URL?,
        selected: Bool,
        isPlaying: Bool = false,
        interactionBlocked: Bool = false,
        draggingHidden: Bool = false,
        retained: NSImage? = nil
    ) {
        _ = view
        let previousURL = albumID == album.id && hasRealArtwork ? artworkURL : nil
        albumID = album.id; task?.cancel()
        let rows = album.rows
        coverDrop.onImageDrop = rows.isEmpty ? nil : { [weak self] file in
            let id = album.id
            ImageDrop.setAlbumCover(file, rows: rows) { image in
                guard let self, self.albumID == id else { return }
                ImageDrop.crossfade(self.cover.layer)
                self.cover.image = image
                self.hasRealArtwork = true
            }
        }
        canPlay = !album.rows.isEmpty
        tileSelected = selected
        self.interactionBlocked = interactionBlocked
        isDraggingHidden = draggingHidden
        let nextHovered = !interactionBlocked && cursorInsideArtwork()
        isHovered = nextHovered
        if nextHovered { onHoverChange(self, true, false) }
        playButton.setPlaying(isPlaying, animated: false)
        updateTileAppearance(animated: false)
        updatePlayButtonVisibility(animated: false)
        albumTitle.stringValue = album.title; artist.stringValue = album.artist
        placeholderSymbol = album.placeholderSymbol
        view.setAccessibilityLabel("\(album.title), \(album.artist)")
        view.setAccessibilitySelected(selected)
        view.setAccessibilityExpanded(selected)
        guard let key = album.artworkKey, let folder else {
            artworkURL = nil; hasRealArtwork = false
            cover.image = fallbackArtwork; return
        }
        let url = folder.appendingPathComponent(key + ".jpg")
        artworkURL = url
        // The same album with a new cover (one was dropped on it): keep the old one until the new one fades in.
        let replacing = previousURL != nil && previousURL != url
        if let image = retained ?? ThumbnailStore.shared.cached(url, pixels: 344) {
            if replacing { ImageDrop.crossfade(cover.layer) }
            hasRealArtwork = true; cover.image = image; return
        }
        if !replacing {
            hasRealArtwork = false
            cover.image = fallbackArtwork
        }
        task = Task { [weak self] in
            let image = await ThumbnailStore.shared.image(url, pixels: 344)
            guard !Task.isCancelled, let self, self.albumID == album.id else { return }
            if let image {
                if replacing { ImageDrop.crossfade(self.cover.layer) }
                self.cover.image = image; self.hasRealArtwork = true
            }
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        albumID = ""
        artworkURL = nil
        hasRealArtwork = false
        canPlay = false
        tileSelected = false
        isHovered = false
        interactionBlocked = false
        isDraggingHidden = false
        coverInTransition = false
        playButton.alphaValue = 0
        playButton.reset()
        albumTitle.alphaValue = 1
        artist.alphaValue = 1
        shadow.alphaValue = 1
        for target in [shadow, albumTitle, artist] { target.layer?.removeAnimation(forKey: "scrollReveal") }
        selectionRing.alphaValue = 0
        cover.image = nil
    }
}
@MainActor func checkNativeAlbumGrid() {
    let coordinator = AlbumBrowser.Coordinator()
    coordinator.albums = [AlbumInfo(id: "check", title: "Album", year: "2026", rows: [], durationMs: 0)]
    let scroll = AlbumBrowser.makeScroll(coordinator: coordinator)
    let collection = scroll.documentView as! NSCollectionView
    let tile = coordinator.collectionView(collection, itemForRepresentedObjectAt: IndexPath(item: 0, section: 0))
    func includesArtwork(_ view: NSView) -> Bool { view is NSImageView || view.subviews.contains(where: includesArtwork) }
    precondition(includesArtwork(tile.view), "Album tiles must retain their artwork view")
    let dragTile = tile as! AlbumTile
    dragTile.setDraggingHidden(true)
    precondition(dragTile.transitionLabels.allSatisfy { $0.alphaValue == 1 }, "Multi-album drags must retain their titles")
    dragTile.setDraggingHidden(false)
    scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
    let host = UnderToolbarHost(scroll)
    host.frame = scroll.frame
    coordinator.host = host
    window.contentView = host
    collection.reloadData()
    window.layoutIfNeeded()
    collection.layoutSubtreeIfNeeded()
    precondition(collection.numberOfItems(inSection: 0) == 1)
    coordinator.collectionView(collection, didSelectItemsAt: [IndexPath(item: 0, section: 0)])
    precondition(coordinator.page?.album?.id == "check")
    precondition(coordinator.numberOfSections(in: collection) == 1)
    var stagedSizes: [Double] = [], committedSizes: [Double] = []
    coordinator.onArtworkSize = { stagedSizes.append($0) }
    coordinator.onArtworkCommit = { committedSizes.append($0) }
    coordinator.updateZoom(190, in: collection)
    coordinator.updateZoom(210, in: collection)
    precondition(stagedSizes == [190, 210] && committedSizes.isEmpty)
    coordinator.finishZoom()
    coordinator.finishZoom() // AppKit can send both an ended phase and endGesture.
    precondition(committedSizes == [210] && !coordinator.zoomActive)
    let opened = coordinator.albums[0]
    let other = AlbumInfo(id: "other", title: "Other", year: "", rows: [], durationMs: 0)
    coordinator.albums = [other, opened]
    coordinator.reflow(collection, reload: true)
    precondition(coordinator.selectedID == "check" && coordinator.selectedIndex == 1,
                 "An open album must keep its identity when the list is reordered")
    coordinator.albums = coordinator.filterAlbums(coordinator.albums, query: "Album", sameSource: false)
    coordinator.reflow(collection, reload: true)
    precondition(coordinator.selectedID == "check" && coordinator.selectedIndex == 0,
                 "Filtering must relocate the selected album without dropping it")
    let accessibleTile = coordinator.collectionView(collection, itemForRepresentedObjectAt: IndexPath(item: 0, section: 0))
    precondition(accessibleTile.view.isAccessibilitySelected() && accessibleTile.view.isAccessibilityExpanded(),
                 "The open album must expose selected and expanded states")
    collection.layoutSubtreeIfNeeded()
    precondition(coordinator.page?.superview === host && host.overlay === coordinator.page,
                 "An album opens as an overlay, never an inline footer")
    coordinator.albums = [opened, other]
    coordinator.activate(IndexPath(item: 0, section: 0), in: collection)
    coordinator.albums = [other]
    coordinator.refreshPage()
    coordinator.reflow(collection, reload: true)
    precondition(coordinator.selectedID == nil && coordinator.selectedIndex == nil,
                 "Removing or filtering out an open album must close its detail")
    // None of these 100 covers is in ThumbnailStore: force the case where its bounded
    // cache has evicted every visible image, and verify a reload still keeps those images.
    coordinator.albums = (0..<100).map { index in
        AlbumInfo(id: "album-\(index)", title: "Album \(index)", year: "", artworkKey: "cover-\(index)", rows: [], durationMs: 0)
    }
    coordinator.folder = URL(fileURLWithPath: "/fixture")
    coordinator.reflow(collection, reload: true)
    collection.layoutSubtreeIfNeeded()
    let sample = NSImage(size: NSSize(width: 2, height: 2))
    let visible = collection.visibleItems()
    precondition(!visible.isEmpty)
    for item in visible {
        guard let tile = item as? AlbumTile, let path = collection.indexPath(for: item) else { continue }
        tile.show(coordinator.albums[path.item], folder: coordinator.folder, selected: false, retained: sample)
    }
    coordinator.reflow(collection, reload: true)
    collection.layoutSubtreeIfNeeded()
    precondition(collection.visibleItems().allSatisfy { ($0 as? AlbumTile)?.displayedArtwork?.1 === sample },
                 "Visible artwork must survive reload even when the shared thumbnail cache has evicted it")
    window.orderOut(nil)
    log("PASS: native album grid reuses tiles and retains visible artwork through reload")
}

/// Exercise complete open/close cycles against a real layer tree, then Escape during slow motion.
@MainActor func checkAlbumTransitionReplay() async {
    let playback = AlbumTransitionPlayback.shared
    let savedRate = playback.rate
    playback.setRate(1)
    defer { playback.setRate(savedRate) }
    let coordinator = AlbumBrowser.Coordinator()
    let rows = (0..<12).map { TrackRow(id: "replay-\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)", year: "", duration: "3:00") }
    coordinator.albums = [AlbumInfo(id: "replay", title: "Replay", year: "", rows: rows, durationMs: 0)]
    let scroll = AlbumBrowser.makeScroll(coordinator: coordinator)
    let collection = scroll.documentView as! NSCollectionView
    let rect = NSRect(x: 0, y: 0, width: 800, height: 600)
    let root = NSView(frame: rect)
    let host = UnderToolbarHost(scroll)
    host.frame = rect
    coordinator.host = host
    host.onPlaceOverlay = { overlay, inset in (overlay as? AlbumPageView)?.topInset = inset }
    let reflection = ContentReflectionView(frame: rect)
    root.addSubview(reflection)
    root.addSubview(host)
    let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = root
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    collection.reloadData()
    window.layoutIfNeeded()
    collection.layoutSubtreeIfNeeded()
    func waitForEnd() async {
        for _ in 0..<600 {
            if !coordinator.transitioning { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        preconditionFailure("Album transition failed to complete; replay would stay blocked")
    }
    for iteration in 0..<3 {
        if iteration == 1, let layer = host.layer {
            let now = CACurrentMediaTime()
            AlbumTransitionClock.setRate(0.02, on: layer, now: now - 20)
            AlbumTransitionClock.setRate(1, on: layer, now: now)
        }
        playback.setRate(iteration == 2 ? 0.25 : 1)
        coordinator.openPage(0, in: collection, animated: true)
        precondition(coordinator.page != nil && coordinator.transitioning)
        if let page = coordinator.page {
            for control in page.transportViews + [page.overflowView] {
                let entrance = control.layer?.animation(forKey: "fade") as? CAAnimationGroup
                precondition(entrance?.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "opacity" } == true)
                precondition(entrance?.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "transform.translation.y" } == true,
                             "Album controls must rise gently while fading in")
            }
        }
        await waitForEnd()
        try? await Task.sleep(nanoseconds: 30_000_000)
        guard let page = coordinator.page else { preconditionFailure("Opening lost its page") }
        page.layoutSubtreeIfNeeded()
        let issues = page.visibleSongPresentationIssues()
        if !issues.isEmpty { log("FAIL: " + issues.joined(separator: " | ")) }
        precondition(issues.isEmpty, "Song presentation must be visible after every opening, including a rebased clock")
        ContentReflectionView.refreshToolbarMask()
        let toolbarPoint = page.scroll.convert(NSPoint(x: root.bounds.midX, y: root.bounds.maxY - 10), from: root)
        let mask = page.scroll.layer?.mask as? CAShapeLayer
        precondition(mask?.path != nil && mask?.path?.contains(toolbarPoint) == false,
                     "Elastic scroll content must never paint sharply over the toolbar")
        coordinator.closePage(in: collection)
        await waitForEnd()
        precondition(coordinator.page == nil && host.overlay == nil && scroll.alphaValue == 1)
    }
    playback.setRate(0.02)
    coordinator.openPage(0, in: collection, animated: true)
    let flight = host.layer?.sublayers?.first { $0.name == "albumFlyingCover" }
    let animation = flight?.animation(forKey: "flight") as? CAAnimationGroup
    precondition(animation?.animations?.allSatisfy { $0.duration == animation?.duration } == true, "Every part of the flight must span its full duration")
    precondition(animation?.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "shadowOpacity" } == true,
                 "The flying cover must carry an animated shadow")
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    let originalFlight = host.layer?.sublayers?.first { $0.name == "albumFlyingCover" }
    let originalAnimation = originalFlight?.animation(forKey: "flight") as? CAAnimationGroup
    let originalValue = (originalAnimation?.animations?.first as? CABasicAnimation)?.fromValue as? NSValue
    let originalPosition = originalFlight?.presentation()?.position ?? originalValue?.pointValue
    coordinator.page?.songList.keyDown(with: escape)
    precondition(coordinator.page != nil && coordinator.transitioning && coordinator.closingPage,
                 "Escape must retarget the active flight rather than discard the page")
    let returning = host.layer?.sublayers?.first { $0.name == "albumFlyingCover" }
    let reverse = returning?.animation(forKey: "flight") as? CAAnimationGroup
    let reversePosition = (reverse?.animations?.first as? CABasicAnimation)?.fromValue as? NSValue
    if let originalPosition { precondition(hypot((reversePosition?.pointValue.x ?? 0) - originalPosition.x, (reversePosition?.pointValue.y ?? 0) - originalPosition.y) < 1) }
    playback.setRate(1)
    await waitForEnd()
    precondition(coordinator.page == nil && !coordinator.transitioning,
                 "The reverse flight must return the cover and unlock the grid")
    coordinator.openPage(0, in: collection, animated: true)
    precondition(coordinator.page != nil && coordinator.transitioning, "A reversed transition must replay immediately")
    coordinator.cancelPage(in: collection)
    coordinator.openPage(0, in: collection, animated: true)
    try? await Task.sleep(nanoseconds: 100_000_000)
    playback.setRate(1)
    await waitForEnd()
    coordinator.closePage(in: collection)
    await waitForEnd()
    precondition(coordinator.page == nil && !coordinator.transitioning)
    log("PASS: three album open/close cycles including slow motion, live acceleration, toolbar clipping, flying shadow, animated Escape reversal and replay")
}

@MainActor func checkAlbumSelectionGestures() {
    let c = AlbumBrowser.Coordinator()
    c.albums = ["a", "b", "c", "d"].map { AlbumInfo(id: $0, title: $0, year: "", rows: [], durationMs: 0) }
    let scroll = AlbumBrowser.makeScroll(coordinator: c)
    let grid = scroll.documentView as! NSCollectionView
    c.setSelectedIDs(["a"], in: grid)
    precondition(c.showsSelectionRing, "The first marquee-selected album must be highlighted")
    c.toggleSelection(IndexPath(item: 1, section: 0), in: grid)
    precondition(c.selectedIDs == ["a", "b"])
    c.selectRange(to: IndexPath(item: 3, section: 0), in: grid)
    precondition(c.selectedIDs == ["a", "b", "c", "d"])
    c.toggleSelection(IndexPath(item: 2, section: 0), in: grid)
    precondition(c.selectedIDs == ["a", "b", "d"])
    grid.selectAll(nil)
    precondition(c.selectedIDs == ["a", "b", "c", "d"])
    log("PASS: single album highlight, command toggle, shift range and select all")
}

@MainActor func checkAlbumArtworkSurface() {
    let placeholder = AlbumArtwork.placeholder(dark: true)
    precondition(AlbumArtwork.placeholder(dark: true) === placeholder, "Placeholder must be shared, not redrawn per row")
    let tile = AlbumTile()
    let album = AlbumInfo(id: "no-art", title: "No artwork", year: "", rows: [], durationMs: 0)
    tile.show(album, folder: nil, selected: false)
    tile.view.frame = NSRect(x: 0, y: 0, width: 160, height: 160 + AlbumArtworkStyle.gridCaption)
    tile.viewDidLayout()
    let gridShadow = tile.view.subviews.first { $0.layer?.shadowPath != nil }
    precondition(gridShadow?.layer?.masksToBounds == false && gridShadow?.layer?.shadowOpacity == AlbumArtworkStyle.gridShadowOpacity,
                 "The grid must not clip its own cast shadow")
    let gridCover = gridShadow?.subviews.first
    precondition(abs((gridCover?.layer?.cornerRadius ?? 0) - AlbumArtworkStyle.cornerRadius(width: 160)) < 0.001)
    let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    page.show(album, image: tile.transitionArtwork, folder: nil, onPlay: { _, _ in })
    precondition(AlbumArtwork.isPlaceholder(tile.transitionArtwork) && page.cover.image === tile.transitionArtwork,
                 "The grid, flying cover and detail must keep the same placeholder")
    page.layoutSubtreeIfNeeded()
    precondition(abs((page.cover.layer?.cornerRadius ?? 0) - AlbumArtworkStyle.cornerRadius(width: page.cover.frame.width)) < 0.001)
    precondition(page.cover.superview?.layer?.shadowOpacity == AlbumArtworkStyle.detailShadowOpacity)
    precondition(page.cover.superview?.layer?.sublayers?.contains(where: {
        $0.name == "albumPlaceholderShadow" && !$0.isHidden && $0.shadowOpacity == AlbumArtworkStyle.detailShadowOpacity
    }) == true, "Placeholder detail cover must cast full external shadow")
    if let path = ProcessInfo.processInfo.environment["IPPM_ARTWORK_PREVIEW"],
       let cg = placeholder.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        let bitmap = NSBitmapImageRep(cgImage: cg)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    log("PASS: missing-art placeholder is shared across grid/flight/detail with matching corners and stronger shadow")
}
#endif
