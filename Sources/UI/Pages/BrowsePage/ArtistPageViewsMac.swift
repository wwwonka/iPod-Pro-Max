#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import iPodKit
import SwiftCrossUI

extension ArtistTrackList {
    // MARK: Host Container with Sticky Header + Full-Height Scroller + Top Clip Fade

    final class ArtistScrollView: NSScrollView {
        override func tile() {
            super.tile()
            if let scroller = verticalScroller, !scroller.isHidden {
                var f = scroller.frame
                let delta = f.minY
                if abs(delta) > 0.5 {
                    f.origin.y = 0
                    f.size.height += delta
                    scroller.frame = f
                }
            }
        }
    }

    final class ArtistPageHostView: NSView {
        override var isFlipped: Bool { true }
        let header = ArtistTitleView()
        let scroll: NSScrollView
        private let fadeMask = CAGradientLayer()

        init(scroll: NSScrollView) {
            self.scroll = scroll
            super.init(frame: .zero)
            scroll.contentView.wantsLayer = true
            addSubview(scroll)
            addSubview(header)
            syncClipMask()
        }
        required init?(coder: NSCoder) { fatalError() }

        func syncClipMask() {
            scroll.contentView.wantsLayer = true
            guard let clipLayer = scroll.contentView.layer else { return }
            if clipLayer.mask !== fadeMask { clipLayer.mask = fadeMask }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let clipBounds = scroll.contentView.bounds
            fadeMask.frame = clipBounds
            let flipped = clipLayer.isGeometryFlipped || scroll.contentView.isFlipped
            fadeMask.startPoint = CGPoint(x: 0.5, y: flipped ? 0.0 : 1.0)
            fadeMask.endPoint = CGPoint(x: 0.5, y: flipped ? 1.0 : 0.0)
            let h = clipBounds.height
            guard h > 1 else { return }
            let startFrac = min(0.75, Double(ArtistLayoutMetrics.scrollFadeStartY / h))
            let endFrac = min(0.96, max(startFrac + 0.02, Double(ArtistLayoutMetrics.scrollFadeEndY / h)))
            let span = endFrac - startFrac
            let stops: [(Double, CGFloat)] = [
                (0.0, 0.0),
                (startFrac, 0.0),
                (startFrac + span * 0.16, 0.06),
                (startFrac + span * 0.34, 0.25),
                (startFrac + span * 0.52, 0.52),
                (startFrac + span * 0.70, 0.78),
                (startFrac + span * 0.86, 0.94),
                (endFrac, 1.0),
                (1.0, 1.0),
            ]
            fadeMask.colors = stops.map { NSColor.white.withAlphaComponent($0.1).cgColor }
            fadeMask.locations = stops.map { NSNumber(value: $0.0) }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scroll.frame = bounds
            header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: ArtistLayoutMetrics.stickyHeaderHeight)
            CATransaction.commit()
            scroll.layoutSubtreeIfNeeded()
            syncClipMask()
            header.contentWidth = scroll.contentView.bounds.width
        }

        override func mouseDown(with event: NSEvent) {
            if let table = scroll.documentView as? NSTableView {
                table.deselectAll(nil)
                window?.makeFirstResponder(table)
            }
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, let table = scroll.documentView as? NSTableView {
                table.deselectAll(nil)
                return
            }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            (scroll.documentView as? NSTableView)?.deselectAll(nil)
        }
    }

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
        private var visibilityObserver: NSObjectProtocol?
        private var playbackToken: SwiftCrossUI.Cancellable?
        private var spectrumToken: SwiftCrossUI.Cancellable?
        private var spectrumLink: LCDSpectrumDisplayLink?
        private var activePanels: [Int: AlbumArtworkPanel] = [:]
        private var reusablePanels: [AlbumArtworkPanel] = []
        private var menuSongs: [TrackRow]?
        private var lastCoverSide: CGFloat = ArtistLayoutMetrics.minCoverSide
        private var revealedRows: Set<Int> = []
        private var revealedAlbumIndices: Set<Int> = []
        private var scrollRevealArmed = false
        private var revealScheduled = false
        private var isRevealing = false
        private var revealGeneration = 0
        private weak var pageHost: ArtistPageHostView?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            playbackToken = PlaybackController.shared.didChange.observe { [weak self] in self?.refreshPlaybackStates() }
            spectrumToken = PlayerDisplayController.shared.didChange.observe { [weak self] in self?.refreshSpectrumLink() }
        }
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            spectrumLink?.stop()
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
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
                    self.refreshSpectrumLink()
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
            visibilityObserver = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshSpectrumLink() }
                }
            }
            refreshPlaybackStates()
        }

        override func layout() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            super.layout()
            let side = ArtistLayoutMetrics.coverSide(for: bounds.width)
            if abs(side - lastCoverSide) >= 0.5 {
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
                        cell.contentCard.needsDisplay = true
                    } else if let cell = view.view(atColumn: 0) as? AlbumHeaderCell {
                        cell.needsLayout = true
                    }
                }
            }
            syncVisibleAlbumPanels()
            if window?.inLiveResize == true {
                seedVisibleElements()
            }
        }

        // MARK: Scroll Reveal Effects

        func resetScrollReveal() {
            revealGeneration &+= 1
            let gen = revealGeneration
            scrollRevealArmed = false
            revealScheduled = false
            revealedRows.removeAll()
            revealedAlbumIndices.removeAll()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revealGeneration == gen else { return }
                self.seedVisibleElements()
                self.scrollRevealArmed = true
            }
        }

        private func unmaskedVisibleRect() -> NSRect {
            var area = visibleRect
            let cutoff = ArtistLayoutMetrics.scrollFadeStartY
            if area.height > cutoff {
                area.origin.y += cutoff
                area.size.height -= cutoff
            }
            return area
        }

        private func seedVisibleElements() {
            let area = unmaskedVisibleRect()
            let visible = rows(in: area)
            if visible.length > 0 {
                for row in visible.location..<NSMaxRange(visible) {
                    revealedRows.insert(row)
                }
            }
            for (albumIndex, panel) in activePanels where panel.frame.intersects(area) {
                revealedAlbumIndices.insert(albumIndex)
            }
        }

        func scheduleVisibleReveal() {
            guard scrollRevealArmed, !revealScheduled, !isRevealing else { return }
            revealScheduled = true
            let gen = revealGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revealGeneration == gen else { return }
                self.revealScheduled = false
                self.revealNewlyVisibleElements()
            }
        }

        func revealNewlyVisibleElements() {
            guard scrollRevealArmed, window?.inLiveResize != true else {
                seedVisibleElements()
                return
            }
            isRevealing = true
            defer { isRevealing = false }
            layoutSubtreeIfNeeded()
            let area = unmaskedVisibleRect()
            let visible = rows(in: area)
            if visible.length > 0, let c = artistCoordinator {
                for row in visible.location..<NSMaxRange(visible) where !revealedRows.contains(row) && c.entries.indices.contains(row) {
                    switch c.entries[row] {
                    case .spacer:
                        revealedRows.insert(row)
                    case .song:
                        guard let cell = view(atColumn: 0, row: row, makeIfNecessary: true) as? ArtistSongCell else { continue }
                        revealedRows.insert(row)
                        cell.animateScrollReveal()
                    case .album:
                        guard let header = view(atColumn: 0, row: row, makeIfNecessary: true) as? AlbumHeaderCell else { continue }
                        revealedRows.insert(row)
                        header.animateScrollReveal()
                    }
                }
            }
            for (albumIndex, panel) in activePanels where !revealedAlbumIndices.contains(albumIndex) && panel.frame.intersects(area) {
                revealedAlbumIndices.insert(albumIndex)
                panel.animateScrollReveal()
            }
        }

        // MARK: Virtualized Left Album Cover Panels

        func resetAlbumPanels() {
            for (_, panel) in activePanels { parkPanel(panel) }
            activePanels.removeAll()
        }

        func syncVisibleAlbumPanels() {
            guard let c = artistCoordinator, !c.albumSections.isEmpty else {
                resetAlbumPanels()
                return
            }
            let visible = rows(in: visibleRect)
            guard visible.length > 0 else {
                resetAlbumPanels()
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            let firstRow = visible.location
            let lastRow = max(firstRow, NSMaxRange(visible) - 1)
            let firstAlbumRaw = c.albumIndex(atRow: firstRow)
            let lastAlbumRaw = c.albumIndex(atRow: lastRow)
            let minAlbum = max(0, (firstAlbumRaw >= 0 ? firstAlbumRaw : 0) - 1)
            let maxAlbum = min(c.albumSections.count - 1, max(minAlbum, lastAlbumRaw >= 0 ? lastAlbumRaw : c.albumSections.count - 1))
            let wanted = Set(minAlbum...maxAlbum)

            for key in Array(activePanels.keys) where !wanted.contains(key) {
                if let panel = activePanels.removeValue(forKey: key) { parkPanel(panel) }
            }
            let side = ArtistLayoutMetrics.coverSide(for: bounds.width)
            let currentTrackID = PlaybackController.shared.track?.id
            let isPlaying = PlaybackController.shared.playing
            for albumIndex in minAlbum...maxAlbum {
                let section = c.albumSections[albumIndex]
                let headerRect = rect(ofRow: section.headerRow)
                let frame = NSRect(
                    x: ArtistLayoutMetrics.leftMargin,
                    y: headerRect.minY + 4,
                    width: side,
                    height: side + ArtistLayoutMetrics.coverFooterGap + ArtistLayoutMetrics.footerHeight
                )
                guard frame.intersects(visibleRect) || frame.maxY >= visibleRect.minY - 40 else {
                    if let panel = activePanels.removeValue(forKey: albumIndex) { parkPanel(panel) }
                    continue
                }
                let sectionKey = "\(c.artistID):\(albumIndex):\(section.album.id):\(section.album.artworkKey ?? "")"
                let panel: AlbumArtworkPanel
                let playAlbumAction: () -> Void = { [weak c] in
                    guard let c else { return }
                    if let activeID = PlaybackController.shared.track?.id,
                       section.album.rows.contains(where: { $0.id == activeID }) {
                        PlaybackController.shared.toggle()
                    } else {
                        playTracksInOrder(section.album.rows, artworkFolder: c.artworkFolder, onPlay: c.onPlay)
                    }
                }
                if let existing = activePanels[albumIndex] {
                    panel = existing
                    if panel.configuredKey != sectionKey {
                        panel.configure(key: sectionKey, album: section.album, folder: c.artworkFolder,
                                        trackID: currentTrackID, playing: isPlaying, onPlay: playAlbumAction)
                    }
                } else {
                    panel = reusablePanels.popLast() ?? AlbumArtworkPanel()
                    panel.configure(key: sectionKey, album: section.album, folder: c.artworkFolder,
                                    trackID: currentTrackID, playing: isPlaying, onPlay: playAlbumAction)
                    addSubview(panel)
                    activePanels[albumIndex] = panel
                }
                if panel.frame != frame {
                    panel.frame = frame
                    panel.needsLayout = true
                    panel.layoutSubtreeIfNeeded()
                }
            }
        }

        private func parkPanel(_ panel: AlbumArtworkPanel) {
            panel.prepareForReuse()
            panel.removeFromSuperview()
            reusablePanels.append(panel)
        }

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
            guard point.x >= ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - 8 else { return -1 }
            let row = self.row(at: point)
            guard row >= 0, let c = artistCoordinator, c.entries.indices.contains(row), case .song = c.entries[row] else { return -1 }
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
            refreshSpectrumLink()
        }

        func refreshPlaybackStates() {
            let currentID = PlaybackController.shared.track?.id
            let playing = PlaybackController.shared.playing
            enumerateAvailableRowViews { view, row in
                guard let c = self.artistCoordinator, c.entries.indices.contains(row),
                      case .song(let song) = c.entries[row],
                      let cell = view.view(atColumn: 0) as? ArtistSongCell else { return }
                cell.isCurrent = (currentID == song.id)
                cell.isPlaying = playing && cell.isCurrent
            }
            for (_, panel) in activePanels {
                panel.refreshPlayback(trackID: currentID, playing: playing, animated: true)
            }
            refreshSpectrumLink()
        }

        private func refreshSpectrumLink() {
            let player = PlaybackController.shared
            let shouldRun = (window?.occlusionState.contains(.visible) == true)
                && !isHiddenOrHasHiddenAncestor
                && player.playing
                && hasVisiblePlayingRow(id: player.track?.id)
            guard shouldRun else {
                spectrumLink?.stop()
                return
            }
            if spectrumLink == nil {
                spectrumLink = LCDSpectrumDisplayLink { [weak self] in
                    guard let self else { return }
                    let p = PlaybackController.shared
                    guard p.playing, let id = p.track?.id else { self.spectrumLink?.stop(); return }
                    let levels = songAudioBarLevels(at: p.exactPosition)
                    self.enumerateAvailableRowViews { view, row in
                        guard let c = self.artistCoordinator, c.entries.indices.contains(row),
                              case .song(let song) = c.entries[row], song.id == id,
                              let cell = view.view(atColumn: 0) as? ArtistSongCell else { return }
                        cell.bars.levels = levels
                    }
                }
            }
            spectrumLink?.start(reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }

        private func hasVisiblePlayingRow(id: String?) -> Bool {
            guard let id, let c = artistCoordinator else { return false }
            let visible = rows(in: visibleRect)
            guard visible.length > 0 else { return false }
            for row in visible.location..<NSMaxRange(visible) where c.entries.indices.contains(row) {
                if case .song(let song) = c.entries[row], song.id == id { return true }
            }
            return false
        }

        // MARK: Mouse, Keys & Menus

        override func mouseDown(with event: NSEvent) {
            for panel in activePanels.values where panel.handlePlayButtonMouseDown(with: event, in: self) {
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            if let window, let panel = activePanels.values.first(where: { $0.hitCoverImage(at: point, in: self) }) {
                while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                    if next.type == .leftMouseUp { return }
                    let current = convert(next.locationInWindow, from: nil)
                    if hypot(current.x - point.x, current.y - point.y) >= 5 {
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
                if !cell.favorite.isHidden, cell.favorite.bounds.insetBy(dx: -4, dy: -6).contains(cell.favorite.convert(point, from: self)) {
                    cell.favorite.performClick(nil); return
                }
                if cell.more.bounds.insetBy(dx: -4, dy: -4).contains(cell.more.convert(point, from: self)) {
                    cell.more.performClick(nil); return
                }
                if event.clickCount == 1, !cell.play.isHidden,
                   cell.play.frame.insetBy(dx: -8, dy: -8).contains(cell.convert(point, from: self)) {
                    playRow(clicked)
                    return
                }
            }
            let trackLeft = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - 8
            let trackRight = bounds.width - ArtistLayoutMetrics.rightMargin
            if clicked < 0 || point.x < trackLeft || point.x > trackRight {
                deselectAll(nil)
                window?.makeFirstResponder(self)
                return
            }
            if let c = artistCoordinator, c.entries.indices.contains(clicked) {
                if case .song = c.entries[clicked] {
                    super.mouseDown(with: event)
                    return
                }
            }
            deselectAll(nil)
            window?.makeFirstResponder(self)
        }

        private func beginAlbumDrag(panel: AlbumArtworkPanel, event: NSEvent) {
            guard let album = panel.albumInfo else { return }
            let ids = album.rows.compactMap { $0.path != nil ? $0.id : nil }
            let allIDs = ids.isEmpty ? album.rows.map(\.id) : ids
            guard let payload = TrackDrag.begin(allIDs) else { return }
            let side = round(panel.bounds.width * 0.72)
            let source = panel.displayedCoverImage ?? AlbumArtwork.placeholder(for: panel)
            let preview = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .high
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).addClip()
                source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.82)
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
            guard let c = artistCoordinator, c.entries.indices.contains(index), case .song(let row) = c.entries[index], row.path != nil else { return }
            if PlaybackController.shared.track?.id == row.id { PlaybackController.shared.toggle(); return }
            PlayerArtwork.folder = c.artworkFolder
            let allSongs = c.entries.compactMap { if case .song(let s) = $0 { s } else { nil } }
            c.onPlay(row, allSongs)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            let row = self.row(at: point)
            guard point.x >= ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - 8,
                  let c = artistCoordinator, c.entries.indices.contains(row), case .song(let song) = c.entries[row], song.path != nil else { return nil }
            if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            return songMenu()
        }

        func songMenu(songs: [TrackRow]? = nil) -> NSMenu {
            let targets = songs ?? selectedSongs()
            menuSongs = targets
            let menu = NSMenu()
            if targets.count == 1, let only = targets.first, only.path != nil {
                let play = NSMenuItem(title: "Play", action: #selector(playMenuTarget), keyEquivalent: "")
                play.target = self
                menu.addItem(play)
                menu.addItem(.separator())
            }
            for (title, action) in [("Play Next", #selector(nextInQueue)), ("Add to Queue", #selector(appendQueue))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
            }
            if let c = artistCoordinator, !c.playlists.isEmpty {
                let usable = c.playlists.filter { !$0.isFolder }
                if !usable.isEmpty {
                    let parent = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
                    let choices = NSMenu()
                    for playlist in usable {
                        let item = NSMenuItem(title: playlist.name, action: #selector(addToPlaylist(_:)), keyEquivalent: "")
                        item.representedObject = playlist.id
                        item.target = self
                        choices.addItem(item)
                    }
                    parent.submenu = choices
                    menu.addItem(parent)
                }
            }
            let urls = targets.compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
            if !urls.isEmpty {
                let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealTargets), keyEquivalent: "")
                reveal.target = self
                menu.addItem(reveal)
            }
            let info = TrackInfoCommand.menuItem(for: targets)
            let batch = BatchLookupCommand.menuItem(for: targets)
            if info != nil || batch != nil {
                menu.addItem(.separator())
                if let batch { menu.addItem(batch) }
                if let info { menu.addItem(info) }
            }
            return menu
        }

        func selectedSongs() -> [TrackRow] {
            guard let c = artistCoordinator else { return [] }
            return TrackInfoSelection.songs([selectedRowIndexes.compactMap { index -> TrackRow? in
                guard c.entries.indices.contains(index), case .song(let song) = c.entries[index] else { return nil }; return song
            }])
        }
        override func becomeFirstResponder() -> Bool {
            TrackInfoCommand.register({ [weak self] in self?.selectedSongs() ?? [] }, listing: { [weak self] in
                self?.artistCoordinator?.entries.compactMap { if case .song(let song) = $0 { return song }; return nil } ?? []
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
        @objc private func playMenuTarget() {
            guard let first = (menuSongs ?? selectedSongs()).first, let c = artistCoordinator else { return }
            let all = c.entries.compactMap { if case .song(let s) = $0 { s } else { nil } }
            PlayerArtwork.folder = c.artworkFolder
            c.onPlay(first, all)
        }
        @objc private func nextInQueue() { enqueue(next: true) }
        @objc private func appendQueue() { enqueue(next: false) }
        private func enqueue(next: Bool) {
            guard let c = artistCoordinator else { return }
            PlayerArtwork.folder = c.artworkFolder
            PlaybackController.shared.enqueue(menuSongs ?? selectedSongs(), next: next)
        }
        @objc private func addToPlaylist(_ sender: NSMenuItem) {
            guard let c = artistCoordinator, let playlistID = sender.representedObject as? String else { return }
            let ids = (menuSongs ?? selectedSongs()).map(\.id)
            guard !ids.isEmpty else { return }
            c.onAddToPlaylist(ids, playlistID)
        }
        @objc private func revealTargets() {
            let urls = (menuSongs ?? selectedSongs()).compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
            guard !urls.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}
#endif
