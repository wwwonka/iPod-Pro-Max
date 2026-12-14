#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

extension ArtistTrackList {
    final class ArtistQueueTable: NSTableView {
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

        override var isOpaque: Bool { false }
        override func drawBackground(inClipRect clipRect: NSRect) {}
        weak var artistCoordinator: Coordinator?
        private var hoveredRow = -1
        private var trackingArea: NSTrackingArea?
        private var scrollObserver: NSObjectProtocol?
        private var playbackToken: ChangeObservation?
        private lazy var playing = SongPlaybackFollower(self) { [weak self] row in
            guard let self, let c = self.artistCoordinator, let song = c.songs.song(at: row),
                  let cell = self.view(atColumn: 0, row: row, makeIfNecessary: false) as? ArtistSongCell else { return nil }
            return (song, cell.lead)
        }
        private lazy var albumPanels = ArtistAlbumPanels(self)
        private lazy var scrollReveal = ArtistScrollReveal(self) { [weak self] in self?.albumPanels.activePanels ?? [:] }
        private lazy var menus = SongRowMenu()
        private var lastCoverSide: CGFloat = ArtistLayoutMetrics.minCoverSide
        private weak var pageHost: ArtistPageHostView?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            playbackToken = AppModel.shared.playback.didChange.observe { [weak self] in self?.refreshPlaybackStates() }
        }
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        func observeScroll(_ scroll: NSScrollView, host: ArtistPageHostView) {
            pageHost = host
            scroll.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pageHost?.syncClipMask()
                    self.refreshHover()
                    self.syncVisibleAlbumPanels()
                    self.scheduleVisibleReveal()
                    self.playing.refreshBars()
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            playing.windowChanged()
            refreshPlaybackStates()
        }

        override func layout() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            super.layout()
            let side = ArtistLayoutMetrics.coverSide(for: bounds.width)
            if abs(side - lastCoverSide) >= ArtistLayoutMetrics.changeThreshold {
                lastCoverSide = side
                if let c = artistCoordinator {
                    let changed = c.updateSpacerHeights(forTableWidth: bounds.width)
                    if !changed.isEmpty {
                        NSAnimationContext.beginGrouping()
                        NSAnimationContext.current.duration = 0
                        noteHeightOfRows(withIndexesChanged: changed)
                        NSAnimationContext.endGrouping()
                    }
                }
                enumerateAvailableRowViews { view, _ in
                    if let cell = view.view(atColumn: 0) as? ArtistSongCell {
                        cell.needsLayout = true
                    } else if let cell = view.view(atColumn: 0) as? AlbumHeaderCell {
                        cell.needsLayout = true
                    }
                }
            }
            syncVisibleAlbumPanels()
            if window?.inLiveResize == true {
                scrollReveal.seedVisibleElements()
            }
        }

        func resetScrollReveal() { scrollReveal.reset() }
        func scheduleVisibleReveal() { scrollReveal.schedule() }
        func resetAlbumPanels() { albumPanels.reset() }
        func syncVisibleAlbumPanels() { albumPanels.sync() }

        // MARK: Hover & Live Playback State

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect]
            let area = NSTrackingArea(rect: bounds, options: options, owner: self)
            addTrackingArea(area)
            trackingArea = area
        }
        override func mouseMoved(with event: NSEvent) { setHovered(hoverRow(for: convert(event.locationInWindow, from: nil))) }
        override func mouseExited(with event: NSEvent) { setHovered(-1) }
        func refreshHover() {
            guard let window else { setHovered(-1); return }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            setHovered(visibleRect.contains(point) ? hoverRow(for: point) : -1)
        }
        private func hoverRow(for point: NSPoint) -> Int {
            guard point.x >= ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - ArtistLayoutMetrics.cardLeadingInset else { return -1 }
            let row = self.row(at: point)
            guard artistCoordinator?.songs.song(at: row) != nil else { return -1 }
            return row
        }
        private func setHovered(_ row: Int) {
            guard row != hoveredRow else { return }
            if hoveredRow >= 0, hoveredRow < numberOfRows {
                (rowView(atRow: hoveredRow, makeIfNecessary: false) as? ArtistSongRowView)?.hovered = false
            }
            hoveredRow = row
            if row >= 0, row < numberOfRows {
                (rowView(atRow: row, makeIfNecessary: false) as? ArtistSongRowView)?.hovered = true
            }
            playing.refreshBars()
        }

        func refreshPlaybackStates() {
            playing.refresh()
            let playback = AppModel.shared.playback
            for (_, panel) in albumPanels.activePanels {
                panel.refreshPlayback(trackID: playback.track?.id, playing: playback.playing, animated: true)
            }
        }

        // MARK: Mouse, Keys & Menus

        override func mouseDown(with event: NSEvent) {
            for panel in albumPanels.activePanels.values where panel.handlePlayButtonMouseDown(with: event, in: self) {
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            if let window, let panel = albumPanels.activePanels.values.first(where: { $0.hitCoverImage(at: point, in: self) }) {
                while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                    if next.type == .leftMouseUp { return }
                    let current = convert(next.locationInWindow, from: nil)
                    if hypot(current.x - point.x, current.y - point.y) >= ArtistLayoutMetrics.dragThreshold {
                        beginAlbumDrag(panel: panel, event: event)
                        return
                    }
                }
                return
            }
            if let button = hitTest(point) as? NSButton, !button.isHidden {
                button.performClick(nil)
                return
            }
            let clicked = row(at: point)
            if clicked >= 0, let cell = view(atColumn: 0, row: clicked, makeIfNecessary: false) as? ArtistSongCell {
                if !cell.favorite.isHidden, cell.favorite.bounds.insetBy(dx: -ArtistLayoutMetrics.favoriteHitInset.x, dy: -ArtistLayoutMetrics.favoriteHitInset.y).contains(cell.favorite.convert(point, from: self)) {
                    cell.favorite.performClick(nil); return
                }
                if cell.more.bounds.insetBy(dx: -ArtistLayoutMetrics.moreHitInset, dy: -ArtistLayoutMetrics.moreHitInset).contains(cell.more.convert(point, from: self)) {
                    cell.more.performClick(nil); return
                }
                if event.clickCount == 1, cell.lead.playContains(point, from: self) {
                    playRow(clicked)
                    return
                }
            }
            let trackLeft = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - ArtistLayoutMetrics.cardLeadingInset
            let trackRight = bounds.width - ArtistLayoutMetrics.rightMargin
            if clicked < 0 || point.x < trackLeft || point.x > trackRight {
                deselectAll(nil)
                window?.makeFirstResponder(self)
                return
            }
            if artistCoordinator?.songs.song(at: clicked) != nil {
                super.mouseDown(with: event)
                return
            }
            deselectAll(nil)
            window?.makeFirstResponder(self)
        }

        private func beginAlbumDrag(panel: AlbumArtworkPanel, event: NSEvent) {
            guard let album = panel.albumInfo else { return }
            let allIDs = ArtistSongs.dragIDs(album.rows)
            guard let payload = TrackDrag.begin(allIDs) else { return }
            let side = round(panel.bounds.width * ArtistLayoutMetrics.dragScale)
            let source = panel.displayedCoverImage ?? AlbumArtwork.placeholder(for: panel)
            let preview = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .high
                NSBezierPath(roundedRect: rect, xRadius: ArtistLayoutMetrics.dragRadius, yRadius: ArtistLayoutMetrics.dragRadius).addClip()
                source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: ArtistLayoutMetrics.dragOpacity)
                return true
            }
            let item = NSPasteboardItem()
            item.setString(payload, forType: .string)
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            let coverFrameInTable = convert(NSRect(x: 0, y: 0, width: panel.bounds.width, height: panel.bounds.width), from: panel)
            let origin = NSPoint(x: coverFrameInTable.midX - side / 2, y: coverFrameInTable.midY - side / 2)
            draggingItem.setDraggingFrame(NSRect(origin: origin, size: NSSize(width: side, height: side)), contents: preview)
            beginDraggingSession(with: [draggingItem], event: event, source: self)
        }

        override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }

        override func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            super.draggingSession(session, endedAt: screenPoint, operation: operation)
            TrackDrag.end()
        }

        private func playRow(_ index: Int) {
            guard let c = artistCoordinator, let row = c.songs.song(at: index), row.path != nil else { return }
            if AppModel.shared.playback.toggle(ifCurrentIn: [row]) { return }
            c.onPlay(row, c.songs.tracks)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            let row = self.row(at: point)
            guard point.x >= ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - ArtistLayoutMetrics.cardLeadingInset,
                  let song = artistCoordinator?.songs.song(at: row), song.path != nil else { return nil }
            if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            return songMenu()
        }

        func songMenu(songs: [TrackRow]? = nil) -> NSMenu {
            let targets = songs ?? selectedSongs()
            let playlists = SongMenu.playlistChoices(artistCoordinator?.playlists ?? [])
            return menus.make(
                songs: targets,
                playlists: playlists,
                artworkFolder: artistCoordinator?.artworkFolder,
                context: .artistSongs(canBatchLookup: BatchLookupCommand.onLookup != nil),
                actions: .init(
                    play: { [weak self] rows in
                        guard let first = rows.first, let c = self?.artistCoordinator else { return }
                        c.onPlay(first, c.songs.tracks)
                    },
                    addToPlaylist: { [weak self] ids, playlistID in
                        self?.artistCoordinator?.onAddToPlaylist(ids, playlistID)
                    }
                )
            ) ?? NSMenu()
        }

        func selectedSongs() -> [TrackRow] {
            guard let c = artistCoordinator else { return [] }
            return TrackInfoSelection.songs([c.songs.selected(selectedRowIndexes)])
        }
        override func becomeFirstResponder() -> Bool {
            TrackInfoCommand.register({ [weak self] in self?.selectedSongs() ?? [] }, listing: { [weak self] in
                self?.artistCoordinator?.songs.tracks ?? []
            })
            return super.becomeFirstResponder()
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 {
                deselectAll(nil)
                return
            }
            if TrackInfoCommand.handle(event, selectedSongs) { return }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            deselectAll(nil)
        }
    }
}
#endif
