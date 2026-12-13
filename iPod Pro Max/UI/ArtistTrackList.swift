import Foundation
import SwiftCrossUI

#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import iPodKit

private enum ArtistLayoutMetrics {
    static let leftMargin: CGFloat = 36
    static let minCoverSide: CGFloat = 160
    static let maxCoverSide: CGFloat = 260
    static let columnGap: CGFloat = 28
    static let rightMargin: CGFloat = 36
    static let stickyHeaderHeight: CGFloat = 92
    static let scrollFadeStartY: CGFloat = 78
    static let scrollFadeEndY: CGFloat = 116
    static let scrollTopInset: CGFloat = 116
    static let albumHeaderHeight: CGFloat = 54
    static let songHeight: CGFloat = 38
    static let coverFooterGap: CGFloat = 8
    static let footerHeight: CGFloat = 32
    static let albumSpacing: CGFloat = 64
    static let cardRadius: CGFloat = 5

    static func coverSide(for tableWidth: CGFloat) -> CGFloat {
        guard tableWidth > 0 else { return minCoverSide }
        let usable = max(0, tableWidth - leftMargin - rightMargin - columnGap)
        return min(maxCoverSide, max(minCoverSide, (usable * 0.30).rounded()))
    }

    static func trackColumnLeft(for tableWidth: CGFloat) -> CGFloat {
        leftMargin + coverSide(for: tableWidth) + columnGap
    }

    static func minCoverBlockHeight(for tableWidth: CGFloat) -> CGFloat {
        coverSide(for: tableWidth) + coverFooterGap + footerHeight + 8
    }
}

@MainActor private func uppercaseAlbumSummary(_ count: Int, durationMs: Int) -> String {
    let songs = songCount(count).uppercased()
    guard let time = formattedAlbumDuration(durationMs: durationMs, fullUnits: false)?.uppercased() else {
        return songs
    }
    return "\(songs), \(time)"
}

/// The "By Artist" page: sticky artist heading with circular controls at the top, soft
/// gradient fade into a virtualized two-column album + card song list with responsive cover sizing.
struct ArtistTrackList: NSViewRepresentable {
    var artistID: String = ""
    var artistTitle: String = ""
    var artistTrackCount: Int = 0
    var albums: [AlbumInfo]
    var artworkFolder: URL?
    var playlists: [Playlist] = []
    var showArtistInAlbumHeader = false
    var allowsPhotoSelection = false
    var query: String
    var devices: [String]
    var busyDevices: Set<String>
    var onSend: ([String], String) -> Void
    var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
    var onChoosePhoto: () -> Void = {}
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// nil hides the favorite icon.
    var onToggleFavorite: (([String], Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> ArtistPageHostView {
        let table = ArtistQueueTable()
        table.artistCoordinator = context.coordinator
        context.coordinator.table = table
        ListAppearance.shared.observe(context.coordinator) { [weak coordinator = context.coordinator] in
            coordinator?.reloadVisibleSongs()
        }
        table.headerView = nil
        if #available(macOS 11, *) { table.style = .plain }
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.intercellSpacing = .zero
        table.wantsLayer = true
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        let column = NSTableColumn(identifier: .init("song"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        column.maxWidth = .greatestFiniteMagnitude
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.playSelected(_:))
        table.registerForDraggedTypes([.string, .fileURL])

        let scroll = ArtistScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.contentView.wantsLayer = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: ArtistLayoutMetrics.scrollTopInset, left: 0, bottom: 0, right: 0)
        scroll.scrollerInsets = .init()
        let host = ArtistPageHostView(scroll: scroll)
        table.observeScroll(scroll, host: host)
        return host
    }

    func updateNSView(_ host: ArtistPageHostView, context: Context) {
        let scroll = host.scroll
        let c = context.coordinator
        defer { NativePlaybackReveal.applyArtist(c) }
        let artistChanged = c.artistID != artistID
        let changedRows = artistChanged
            || c.artistTitle != artistTitle
            || c.artistTrackCount != artistTrackCount
            || !c.albums.sameStorage(as: albums)
            || c.query != query
            || c.artworkFolder != artworkFolder
            || c.showArtistInAlbumHeader != showArtistInAlbumHeader
        let changedFavorites = (c.onToggleFavorite == nil) != (onToggleFavorite == nil)
        let changedControls = c.devices != devices
            || c.busyDevices != busyDevices
            || c.playlists.map(\.id) != playlists.map(\.id)
            || c.allowsPhotoSelection != allowsPhotoSelection
        c.artistID = artistID
        c.artistTitle = artistTitle
        c.artistTrackCount = artistTrackCount
        c.showArtistInAlbumHeader = showArtistInAlbumHeader
        c.allowsPhotoSelection = allowsPhotoSelection
        c.devices = devices
        c.busyDevices = busyDevices
        c.playlists = playlists
        c.onSend = onSend
        c.onAddToPlaylist = onAddToPlaylist
        c.onChoosePhoto = onChoosePhoto
        c.onPlay = onPlay
        c.onToggleFavorite = onToggleFavorite
        guard changedRows || changedFavorites || changedControls else { return }
        if !changedRows && !changedControls && changedFavorites { c.reloadVisibleSongs(); return }

        let table = scroll.documentView as? ArtistQueueTable
        let tableWidth = table?.bounds.width ?? host.bounds.width
        let selected = artistChanged ? [] : table.map { Set(c.selectedSongIDs($0)) } ?? []
        if changedRows {
            let sameAlbums = c.albums.sameStorage(as: albums)
            c.albums = albums
            c.artworkFolder = artworkFolder
            c.query = query
            c.rebuildEntries(sameAlbums: sameAlbums, tableWidth: tableWidth)
        }
        let allTracks = c.albumSections.flatMap { $0.album.rows }
        let allIDs = allTracks.map(\.id)
        let summary = "\(c.albumSections.count) ALBUM\(c.albumSections.count == 1 ? "" : "S"), \(songCount(allTracks.count).uppercased())"
        host.header.configure(
            title: artistTitle,
            summary: summary,
            hasPlayableTracks: allTracks.contains { $0.path != nil },
            allowsPhotoSelection: allowsPhotoSelection,
            devices: devices,
            busy: busyDevices,
            onPlay: { [weak c] in
                guard let c else { return }
                playTracksInOrder(allTracks, artworkFolder: c.artworkFolder, onPlay: c.onPlay)
            },
            onShuffle: { [weak c] in
                guard let c else { return }
                shuffleTracks(allTracks, artworkFolder: c.artworkFolder, onPlay: c.onPlay)
            },
            onEnqueue: { [weak c] in
                guard let c else { return }
                PlayerArtwork.folder = c.artworkFolder
                PlaybackController.shared.enqueue(allTracks, next: false)
            },
            onChoosePhoto: { [weak c] in c?.onChoosePhoto() },
            onSend: { [weak c] device in c?.onSend(allIDs, device) }
        )
        host.header.contentWidth = scroll.contentView.bounds.width
        host.header.needsLayout = true

        if let table {
            if changedRows { table.resetAlbumPanels() }
            table.reloadData()
            if changedRows { table.resetScrollReveal() }
            let kept = IndexSet(c.entries.indices.filter { if case .song(let song) = c.entries[$0] { selected.contains(song.id) } else { false } })
            if kept.isEmpty { table.deselectAll(nil) } else { table.selectRowIndexes(kept, byExtendingSelection: false) }
            if artistChanged {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            host.syncClipMask()
            table.syncVisibleAlbumPanels()
            table.refreshPlaybackStates()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ArtistPageHostView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 600, proposal.height ?? 400)
    }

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

    private final class ArtistQueueTable: NSTableView {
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
                    if let cell = view.view(atColumn: 0) as? SongCell {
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
                        guard let cell = view(atColumn: 0, row: row, makeIfNecessary: true) as? SongCell else { continue }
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
                      let cell = view.view(atColumn: 0) as? SongCell else { return }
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
                              let cell = view.view(atColumn: 0) as? SongCell else { return }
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
            if clicked >= 0, let cell = view(atColumn: 0, row: clicked, makeIfNecessary: false) as? SongCell {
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

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        enum Entry {
            case album(AlbumInfo)
            case song(TrackRow)
            case spacer(CGFloat)
        }
        struct AlbumSection {
            let album: AlbumInfo
            let headerRow: Int
            let spacerRow: Int
        }

        var artistID = ""
        var artistTitle = ""
        var artistTrackCount = 0
        var albums: [AlbumInfo] = []
        var showArtistInAlbumHeader = false
        var allowsPhotoSelection = false
        private var keysAlbums: [AlbumInfo] = []
        private var foldedSongKeys: [[String]] = []
        var artworkFolder: URL?
        var playlists: [Playlist] = []
        var entries: [Entry] = []
        fileprivate var albumSections: [AlbumSection] = []
        private var entryAlbumIndex: [Int] = []
        private var entrySongIndexInAlbum: [Int] = []

        func albumIndex(atRow row: Int) -> Int {
            entryAlbumIndex.indices.contains(row) ? entryAlbumIndex[row] : -1
        }

        private func spacerHeight(for trackCount: Int, tableWidth: CGFloat) -> CGFloat {
            let rightHeight = ArtistLayoutMetrics.albumHeaderHeight + CGFloat(trackCount) * ArtistLayoutMetrics.songHeight
            let minPad = max(0, ArtistLayoutMetrics.minCoverBlockHeight(for: tableWidth) - rightHeight)
            return minPad + ArtistLayoutMetrics.albumSpacing
        }

        func updateSpacerHeights(forTableWidth width: CGFloat) -> IndexSet {
            var changed = IndexSet()
            for section in albumSections {
                let next = spacerHeight(for: section.album.rows.count, tableWidth: width)
                if entries.indices.contains(section.spacerRow), case .spacer(let current) = entries[section.spacerRow], abs(current - next) >= 0.5 {
                    entries[section.spacerRow] = .spacer(next)
                    changed.insert(section.spacerRow)
                }
            }
            return changed
        }

        func rebuildEntries(sameAlbums: Bool, tableWidth: CGFloat = 0) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var matchedAlbums: [AlbumInfo] = []
            if trimmed.isEmpty {
                matchedAlbums = albums
            } else {
                if !sameAlbums || !albums.sameStorage(as: keysAlbums) {
                    foldedSongKeys = albums.map { $0.rows.map(FastSearch.rowKey) }
                    keysAlbums = albums
                }
                let needle = FastSearch.fold(trimmed)
                for (albumIndex, album) in albums.enumerated() {
                    let keys = foldedSongKeys[albumIndex]
                    var matched: [TrackRow] = []
                    for (rowIndex, row) in album.rows.enumerated() where FastSearch.containsUTF8(keys[rowIndex], needle: needle) {
                        matched.append(row)
                    }
                    if !matched.isEmpty {
                        var copy = album
                        copy.rows = matched
                        matchedAlbums.append(copy)
                    }
                }
            }

            var nextEntries: [Entry] = []
            var nextSections: [AlbumSection] = []
            var nextAlbumIndex: [Int] = []
            var nextSongIndexInAlbum: [Int] = []

            for (secIdx, album) in matchedAlbums.enumerated() {
                let headerRow = nextEntries.count
                nextEntries.append(.album(album))
                nextAlbumIndex.append(secIdx)
                nextSongIndexInAlbum.append(-1)

                for (songIdx, song) in album.rows.enumerated() {
                    nextEntries.append(.song(song))
                    nextAlbumIndex.append(secIdx)
                    nextSongIndexInAlbum.append(songIdx)
                }

                let spacerRow = nextEntries.count
                nextSections.append(AlbumSection(album: album, headerRow: headerRow, spacerRow: spacerRow))
                nextEntries.append(.spacer(spacerHeight(for: album.rows.count, tableWidth: tableWidth)))
                nextAlbumIndex.append(secIdx)
                nextSongIndexInAlbum.append(-1)
            }

            entries = nextEntries
            albumSections = nextSections
            entryAlbumIndex = nextAlbumIndex
            entrySongIndexInAlbum = nextSongIndexInAlbum
        }

        var dragPayload: String?
        var query = ""
        var devices: [String] = []
        var busyDevices: Set<String> = []
        var onSend: ([String], String) -> Void = { _, _ in }
        var onAddToPlaylist: ([String], String) -> Void = { _, _ in }
        var onChoosePhoto: () -> Void = {}
        var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
        var onToggleFavorite: (([String], Bool) -> Void)?
        weak var table: NSTableView?

        func selectedSongIDs(_ table: NSTableView) -> [String] {
            table.selectedRowIndexes.compactMap { index in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song.id
            }
        }

        /// The clicked song, or the whole selection when it is part of it; a mixed selection
        /// becomes all favorites. The selection itself doesn't change.
        func toggleFavorite(row: Int) {
            guard let table, let onToggleFavorite, entries.indices.contains(row), case .song = entries[row] else { return }
            let songs = (table.selectedRowIndexes.contains(row) ? table.selectedRowIndexes : IndexSet(integer: row)).compactMap { index -> TrackRow? in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song
            }
            onToggleFavorite(songs.map(\.id), songs.contains { !ListAppearance.shared.isFavorite($0) })
        }

        func reloadVisibleSongs() {
            guard let table else { return }
            let visible = table.rows(in: table.visibleRect)
            for index in visible.location..<NSMaxRange(visible) where entries.indices.contains(index) {
                guard case .song(let song) = entries[index],
                      let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? SongCell else { continue }
                showFavorite(song, in: cell)
            }
        }

        private func showFavorite(_ song: TrackRow, in cell: SongCell) {
            cell.favorite.isHidden = onToggleFavorite == nil || song.path == nil
            guard !cell.favorite.isHidden else { return }
            cell.favorite.show(ListAppearance.shared.isFavorite(song)) { [weak self, weak cell] in
                guard let self, let cell, let table = self.table else { return }
                self.toggleFavorite(row: table.row(for: cell))
            }
        }

        @objc func playSelected(_ table: NSTableView) {
            guard entries.indices.contains(table.clickedRow), case .song(let row) = entries[table.clickedRow], row.path != nil else { return }
            if let event = NSApp.currentEvent, table.hitTest(table.superview?.convert(event.locationInWindow, from: nil) ?? .zero) is FavoriteButton { return }
            onPlay(row, entries.compactMap { if case .song(let song) = $0 { song } else { nil } })
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            syncSelectionCards()
        }

        func syncSelectionCards() {
            guard let table else { return }
            table.enumerateAvailableRowViews { view, row in
                guard let cell = view.view(atColumn: 0) as? SongCell else { return }
                let selected = table.selectedRowIndexes.contains(row)
                let joinsAbove = (row > 0 && table.selectedRowIndexes.contains(row - 1) && isSongRow(row - 1))
                let joinsBelow = (table.selectedRowIndexes.contains(row + 1) && isSongRow(row + 1))
                cell.selected = selected
                cell.contentCard.joinsAbove = joinsAbove
                cell.contentCard.joinsBelow = joinsBelow
            }
        }

        private func isSongRow(_ row: Int) -> Bool {
            guard entries.indices.contains(row), case .song = entries[row] else { return false }
            return true
        }

        private static let songRowID = NSUserInterfaceItemIdentifier("artistSongRow")
        private static let plainRowID = NSUserInterfaceItemIdentifier("artistPlainRow")
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard entries.indices.contains(row), case .song = entries[row] else {
                return (tableView.makeView(withIdentifier: Self.plainRowID, owner: nil) as? PlainArtistRowView) ?? {
                    let v = PlainArtistRowView()
                    v.identifier = Self.plainRowID
                    return v
                }()
            }
            return (tableView.makeView(withIdentifier: Self.songRowID, owner: nil) as? ArtistSongRowView) ?? {
                let v = ArtistSongRowView()
                v.identifier = Self.songRowID
                return v
            }()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            switch entries[row] {
            case .album: return ArtistLayoutMetrics.albumHeaderHeight
            case .song: return ArtistLayoutMetrics.songHeight
            case .spacer(let height): return max(1, height)
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .song = entries[row] { return true }
            return false
        }

        func selectedIDs(_ table: NSTableView, row: Int) -> [String] {
            let indexes = table.selectedRowIndexes.contains(row) ? table.selectedRowIndexes : IndexSet(integer: row)
            return indexes.compactMap { index in
                guard entries.indices.contains(index), case .song(let song) = entries[index] else { return nil }
                return song.id
            }
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard case .song = entries[row] else { return nil }
            if dragPayload == nil { dragPayload = TrackDrag.begin(selectedIDs(tableView, row: row)) }
            guard let dragPayload else { return nil }
            let item = NSPasteboardItem()
            item.setString(dragPayload, forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragPayload = nil
            TrackDrag.end()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            switch entries[row] {
            case .album(let album):
                let id = NSUserInterfaceItemIdentifier("albumHeader")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? AlbumHeaderCell) ?? AlbumHeaderCell()
                cell.identifier = id
                cell.configure(
                    album: album,
                    showArtist: showArtistInAlbumHeader,
                    devices: devices,
                    busy: busyDevices,
                    onPlay: { [weak self] in
                        guard let self else { return }
                        playTracksInOrder(album.rows, artworkFolder: self.artworkFolder, onPlay: self.onPlay)
                    },
                    onShuffle: { [weak self] in
                        guard let self else { return }
                        shuffleTracks(album.rows, artworkFolder: self.artworkFolder, onPlay: self.onPlay)
                    },
                    onEnqueue: { [weak self] in
                        guard let self else { return }
                        PlayerArtwork.folder = self.artworkFolder
                        PlaybackController.shared.enqueue(album.rows, next: false)
                    },
                    onSend: { [weak self] device in
                        self?.onSend(album.rows.map(\.id), device)
                    }
                )
                return cell
            case .song(let song):
                let id = NSUserInterfaceItemIdentifier("song")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SongCell) ?? SongCell()
                cell.identifier = id
                let songIdx = entrySongIndexInAlbum.indices.contains(row) ? max(0, entrySongIndexInAlbum[row]) : row
                cell.contentCard.isCard = songIdx % 2 == 0
                let selected = tableView.selectedRowIndexes.contains(row)
                cell.selected = selected
                cell.contentCard.joinsAbove = (row > 0 && tableView.selectedRowIndexes.contains(row - 1) && isSongRow(row - 1))
                cell.contentCard.joinsBelow = (tableView.selectedRowIndexes.contains(row + 1) && isSongRow(row + 1))
                cell.hovered = false
                let player = PlaybackController.shared
                cell.isCurrent = (player.track?.id == song.id)
                cell.isPlaying = player.playing && cell.isCurrent
                cell.show(song)
                cell.onMore = { [weak tableView, weak cell] button in
                    guard let queueTable = tableView as? ArtistQueueTable, let cell else { return }
                    let currentRow = queueTable.row(for: cell)
                    guard currentRow >= 0,
                          let c = queueTable.artistCoordinator,
                          c.entries.indices.contains(currentRow),
                          case .song(let target) = c.entries[currentRow] else { return }
                    let songs = queueTable.selectedRowIndexes.contains(currentRow) ? queueTable.selectedSongs() : [target]
                    queueTable.songMenu(songs: songs).popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
                }
                showFavorite(song, in: cell)
                return cell
            case .spacer:
                let id = NSUserInterfaceItemIdentifier("spacer")
                return tableView.makeView(withIdentifier: id, owner: nil) ?? {
                    let v = NSView(); v.identifier = id; return v
                }()
            }
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            if let cell = rowView.view(atColumn: 0) as? SongCell {
                cell.contentCard.layer?.removeAnimation(forKey: "scrollReveal")
                cell.contentCard.text.layer?.removeAnimation(forKey: "scrollRevealText")
                cell.selected = rowView.isSelected
                cell.contentCard.emphasized = rowView.isEmphasized
                cell.refreshEmphasis()
            } else if let header = rowView.view(atColumn: 0) as? AlbumHeaderCell {
                header.clearScrollReveal()
            }
            (tableView as? ArtistQueueTable)?.scheduleVisibleReveal()
        }
    }
}

// MARK: - Sticky Top Artist Heading

@MainActor final class ArtistTitleView: NSView {
    override var isFlipped: Bool { true }
    var contentWidth: CGFloat = 0 { didSet { if abs(contentWidth - oldValue) >= 0.5 { needsLayout = true } } }
    private let title = NSTextField(labelWithString: "")
    private var headingCapTop: CGFloat = 18
    private let divider = NSBox()
    private let summary = NSTextField(labelWithString: "")
    private let play = CircleButton(symbolName: "play.fill", size: 11, tint: .controlAccentColor)
    private let shuffle = CircleButton(symbolName: "shuffle", size: 11, tint: .controlAccentColor)
    private let more = CircleButton(symbolName: "ellipsis", size: 13, tint: .controlAccentColor)
    private var allowsPhotoSelection = false
    private var devices: [String] = []
    private var busy: Set<String> = []
    private var onPlay: () -> Void = {}
    private var onShuffle: () -> Void = {}
    private var onEnqueue: () -> Void = {}
    private var onChoosePhoto: () -> Void = {}
    private var onSend: (String) -> Void = { _ in }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = NSColor.labelColor.withAlphaComponent(0.10)
        summary.font = .systemFont(ofSize: 11, weight: .semibold)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        play.toolTip = "Play"
        shuffle.toolTip = "Shuffle"
        more.toolTip = "More"
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        for view: NSView in [title, divider, summary, play, shuffle, more] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            // The source-list's first heading may receive its Auto Layout frame later in this pass.
            DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
        }
    }

    func configure(title artistName: String, summary summaryText: String, hasPlayableTracks: Bool,
                   allowsPhotoSelection: Bool, devices: [String], busy: Set<String>,
                   onPlay: @escaping () -> Void, onShuffle: @escaping () -> Void,
                   onEnqueue: @escaping () -> Void, onChoosePhoto: @escaping () -> Void,
                   onSend: @escaping (String) -> Void) {
        title.stringValue = artistName
        summary.stringValue = summaryText
        self.allowsPhotoSelection = allowsPhotoSelection
        self.devices = devices
        self.busy = busy
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onEnqueue = onEnqueue
        self.onChoosePhoto = onChoosePhoto
        self.onSend = onSend
        play.isEnabled = hasPlayableTracks
        shuffle.isEnabled = hasPlayableTracks
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local), local.x < bounds.width - 18 else { return nil }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        let effectiveWidth = contentWidth > 0 ? contentWidth : bounds.width
        let left = ArtistLayoutMetrics.leftMargin
        let right = effectiveWidth - ArtistLayoutMetrics.rightMargin
        let buttonSize: CGFloat = 28
        let gap: CGFloat = 8
        let controlsWidth = buttonSize * 3 + gap * 2
        let controlsX = max(left, right - controlsWidth)
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: left, y: 12, width: max(0, controlsX - left - 16), height: titleH)
        if let capTop = MacChrome.shared.sectionHeadingCapTop(in: self) { headingCapTop = capTop }
        let capOffset = title.firstBaselineOffsetFromTop - (title.font?.capHeight ?? 0)
        // A few points below the sidebar heading, so the block breathes under the toolbar.
        let drop: CGFloat = 6
        title.frame.origin.y = headingCapTop - capOffset + drop
        let buttonY = title.frame.midY - buttonSize / 2
        play.frame = NSRect(x: controlsX, y: buttonY, width: buttonSize, height: buttonSize)
        shuffle.frame = NSRect(x: controlsX + buttonSize + gap, y: buttonY, width: buttonSize, height: buttonSize)
        more.frame = NSRect(x: controlsX + (buttonSize + gap) * 2, y: buttonY, width: buttonSize, height: buttonSize)
        divider.frame = NSRect(x: left, y: 54 + drop, width: max(0, right - left), height: 1)
        let sumH = ceil(summary.intrinsicContentSize.height)
        summary.frame = NSRect(x: left, y: 64 + drop, width: max(0, right - left), height: sumH)
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func enqueueClicked() { onEnqueue() }
    @objc private func photoClicked() { onChoosePhoto() }
    @objc private func sendClicked(_ sender: NSMenuItem) {
        if let device = sender.representedObject as? String { onSend(device) }
    }
    @objc private func moreClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (label, sel) in [("Play", #selector(playClicked)), ("Shuffle", #selector(shuffleClicked)), ("Add to Queue", #selector(enqueueClicked))] {
            let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if allowsPhotoSelection {
            menu.addItem(.separator())
            let photo = NSMenuItem(title: "Choose Artist Photo…", action: #selector(photoClicked), keyEquivalent: "")
            photo.target = self
            menu.addItem(photo)
        }
        if !devices.isEmpty {
            menu.addItem(.separator())
            for device in devices {
                let label = devices.count > 1 ? "Send to \(device)" : "Send to iPod"
                let item = NSMenuItem(title: label, action: #selector(sendClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                item.isEnabled = !busy.contains(device)
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

// MARK: - Left Cover Panel (Recycled per visible album)

@MainActor private final class AlbumArtworkPanel: NSView {
    override var isFlipped: Bool { true }
    private let coverShadow = NSView()
    private let coverLayer = CALayer()
    private let coverView = ImageDropView()
    private let playButton = AlbumPlayButton()
    private let footer = NSTextField(wrappingLabelWithString: "")
    private(set) var configuredKey = ""
    private(set) var albumInfo: AlbumInfo?
    private(set) var displayedCoverImage: NSImage?
    private var artworkURL: URL?
    private var artworkTask: Task<Void, Never>?
    private var isShowingPlaceholder = true
    private var albumTrackIDs: Set<String> = []
    private var canPlay = false
    private var isHovered = false
    private var onPlay: () -> Void = {}
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        coverShadow.wantsLayer = true
        coverShadow.clipsToBounds = false
        coverView.wantsLayer = true
        coverView.layer?.masksToBounds = true
        coverLayer.contentsGravity = .resizeAspectFill
        coverLayer.masksToBounds = true
        if #available(macOS 10.15, *) { coverLayer.cornerCurve = .circular }
        coverView.layer?.addSublayer(coverLayer)
        coverShadow.addSubview(coverView)

        playButton.alphaValue = 0
        playButton.toolTip = "Play Album"
        coverView.addSubview(playButton)

        footer.wantsLayer = true
        footer.font = .systemFont(ofSize: 11, weight: .semibold)
        footer.textColor = .secondaryLabelColor
        footer.maximumNumberOfLines = 2
        footer.lineBreakMode = .byTruncatingTail

        addSubview(coverShadow)
        addSubview(footer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        configuredKey = ""
        albumInfo = nil
        displayedCoverImage = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkURL = nil
        albumTrackIDs.removeAll()
        canPlay = false
        isHovered = false
        isShowingPlaceholder = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverShadow.layer?.removeAnimation(forKey: "scrollReveal")
        footer.layer?.removeAnimation(forKey: "scrollReveal")
        coverLayer.contents = nil
        CATransaction.commit()
        playButton.alphaValue = 0
        playButton.reset()
    }

    func configure(key: String, album: AlbumInfo, folder: URL?, trackID: String?, playing: Bool, onPlay: @escaping () -> Void) {
        let previousURL = (configuredKey == key && !isShowingPlaceholder) ? artworkURL : nil
        configuredKey = key
        albumInfo = album
        self.onPlay = onPlay
        albumTrackIDs = Set(album.rows.map(\.id))
        let rows = album.rows
        coverView.onImageDrop = { [weak self] file in
            ImageDrop.setAlbumCover(file, rows: rows) { image in
                guard let self, self.configuredKey == key else { return }
                ImageDrop.crossfade(self.coverLayer)
                self.setCoverImage(image, isPlaceholder: false)
            }
        }
        canPlay = album.rows.contains { $0.path != nil }
        refreshPlayback(trackID: trackID, playing: playing, animated: false)
        updatePlayButtonVisibility(animated: false)
        footer.stringValue = uppercaseAlbumSummary(album.rows.count, durationMs: album.durationMs)
        let newURL = (album.artworkKey != nil && folder != nil) ? folder!.appendingPathComponent(album.artworkKey! + ".jpg", isDirectory: false) : nil
        artworkURL = newURL
        artworkTask?.cancel()
        let replacing = previousURL != nil && newURL != nil && previousURL != newURL
        if let newURL, let cached = ThumbnailStore.shared.cached(newURL, pixels: 520) {
            if replacing { ImageDrop.crossfade(coverLayer) }
            setCoverImage(cached, isPlaceholder: false)
            return
        }
        if !replacing { setCoverImage(AlbumArtwork.placeholder(for: self), isPlaceholder: true) }
        guard let newURL else { return }
        artworkTask = Task { [weak self] in
            let loaded = await ThumbnailStore.shared.image(newURL, pixels: 520)
            guard !Task.isCancelled, let self, self.configuredKey == key, self.artworkURL == newURL, let loaded else { return }
            if replacing { ImageDrop.crossfade(self.coverLayer) }
            self.setCoverImage(loaded, isPlaceholder: false)
        }
    }

    func refreshPlayback(trackID: String?, playing: Bool, animated: Bool) {
        let isAlbumPlaying = playing && (trackID.map { albumTrackIDs.contains($0) } ?? false)
        playButton.setPlaying(isAlbumPlaying, animated: animated)
    }

    func hitCoverImage(at pointInTable: NSPoint, in tableView: NSTableView) -> Bool {
        let local = convert(pointInTable, from: tableView)
        return NSRect(x: 0, y: 0, width: bounds.width, height: bounds.width).contains(local)
    }

    private func setCoverImage(_ image: NSImage, isPlaceholder: Bool) {
        isShowingPlaceholder = isPlaceholder
        displayedCoverImage = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverLayer.contentsScale = window?.backingScaleFactor ?? 2
        coverLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.commit()
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: false, isPlaceholder: isPlaceholder)
        // Slightly higher above the page than in the grid: a wider, lower shadow.
        coverShadow.layer?.shadowRadius = CGFloat(AlbumArtworkStyle.gridShadowRadius) * 1.35
        coverShadow.layer?.shadowOffset = CGSize(width: 0, height: AlbumArtworkStyle.gridShadowOffset * 1.4)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if isShowingPlaceholder { setCoverImage(AlbumArtwork.placeholder(for: self), isPlaceholder: true) }
    }

    override func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        super.layout()
        let side = bounds.width
        let coverRect = NSRect(x: 0, y: 0, width: side, height: side)
        coverShadow.frame = coverRect
        coverView.frame = coverShadow.bounds
        let radius = AlbumArtworkStyle.cornerRadius(width: side)
        coverView.layer?.cornerRadius = radius
        if #available(macOS 10.15, *) { coverView.layer?.cornerCurve = .circular }
        coverLayer.frame = coverView.bounds
        coverLayer.cornerRadius = radius
        coverLayer.contentsScale = window?.backingScaleFactor ?? 2
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: false, isPlaceholder: isShowingPlaceholder)

        let btnSize = min(64, max(46, (side * 0.28).rounded()))
        let playRect = NSRect(x: ((side - btnSize) / 2).rounded(), y: ((side - btnSize) / 2).rounded(),
                              width: btnSize, height: btnSize)
        playButton.frame = playRect
        // The press animation scales around the centre (anchor 0.5). Place the layer from whatever
        // anchor it has: resetting only the anchor left it shifted by half its size, up and right.
        if let layer = playButton.layer {
            layer.position = CGPoint(x: playRect.minX + layer.anchorPoint.x * playRect.width,
                                     y: playRect.minY + layer.anchorPoint.y * playRect.height)
        }
        footer.frame = NSRect(x: 0, y: side + ArtistLayoutMetrics.coverFooterGap, width: side, height: ArtistLayoutMetrics.footerHeight)
        refreshTrackingAreas(side: side)
    }

    func animateScrollReveal() {
        for target in [coverShadow, footer] as [NSView] {
            addBottomToTopScrollReveal(to: target, flipped: true)
        }
    }

    func handlePlayButtonMouseDown(with event: NSEvent, in tableView: NSTableView) -> Bool {
        guard canPlay, playButton.alphaValue > 0.05 else { return false }
        let local = coverView.convert(event.locationInWindow, from: nil)
        guard playButton.frame.insetBy(dx: -4, dy: -4).contains(local) else { return false }
        playButton.trackMouseClick(with: event) { onPlay() }
        return true
    }

    private func updatePlayButtonVisibility(animated: Bool) {
        let target: CGFloat = (isHovered && canPlay) ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                playButton.animator().alphaValue = target
            }
        } else {
            playButton.alphaValue = target
        }
    }

    private func refreshTrackingAreas(side: CGFloat) {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: NSRect(x: 0, y: 0, width: side, height: side),
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
        if let window, side > 0 {
            let pt = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = NSRect(x: 0, y: 0, width: side, height: side).contains(pt)
            if inside != isHovered {
                isHovered = inside
                if !inside { playButton.resetHover() }
                updatePlayButtonVisibility(animated: false)
            }
        }
    }
    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updatePlayButtonVisibility(animated: true)
    }
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        playButton.resetHover()
        updatePlayButtonVisibility(animated: true)
    }
}

// MARK: - Right-Column Album Header

@MainActor private final class AlbumHeaderCell: NSTableCellView {
    override var isFlipped: Bool { true }
    private let contentWrap = FlippedHeaderContentView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let play = CircleButton(symbolName: "play.fill", size: 11, tint: .controlAccentColor)
    private let shuffle = CircleButton(symbolName: "shuffle", size: 11, tint: .controlAccentColor)
    private let more = CircleButton(symbolName: "ellipsis", size: 13, tint: .controlAccentColor)
    private var albumRows: [TrackRow] = []
    private var albumTrackIDs: [String] = []
    private var devices: [String] = []
    private var busy: Set<String> = []
    private var onPlay: () -> Void = {}
    private var onShuffle: () -> Void = {}
    private var onEnqueue: () -> Void = {}
    private var onSend: (String) -> Void = { _ in }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentWrap.wantsLayer = true
        addSubview(contentWrap)
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 11, weight: .semibold)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        play.toolTip = "Play Album"
        shuffle.toolTip = "Shuffle Album"
        more.toolTip = "More"
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        for view: NSView in [title, subtitle, play, shuffle, more] { contentWrap.addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        clearScrollReveal()
    }

    func clearScrollReveal() {
        contentWrap.layer?.removeAnimation(forKey: "scrollReveal")
    }

    func animateScrollReveal() {
        addBottomToTopScrollReveal(to: contentWrap, flipped: true)
    }

    func configure(album: AlbumInfo, showArtist: Bool = false, devices: [String], busy: Set<String>,
                   onPlay: @escaping () -> Void, onShuffle: @escaping () -> Void,
                   onEnqueue: @escaping () -> Void, onSend: @escaping (String) -> Void) {
        title.stringValue = album.title
        let subParts: [String] = [
            (showArtist && !album.artist.isEmpty) ? album.artist.uppercased() : nil,
            album.genre?.isEmpty == false ? album.genre!.uppercased() : nil,
            album.year.isEmpty ? nil : album.year,
        ].compactMap { $0 }
        subtitle.stringValue = subParts.joined(separator: " · ")
        subtitle.isHidden = subtitle.stringValue.isEmpty
        self.devices = devices
        self.busy = busy
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onEnqueue = onEnqueue
        self.onSend = onSend
        let playable = album.rows.contains { $0.path != nil }
        play.isEnabled = playable
        shuffle.isEnabled = playable
        albumRows = album.rows
        albumTrackIDs = album.rows.map(\.id)
        refreshSyncState()
    }

    func refreshSyncState() {}

    override func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        super.layout()
        contentWrap.frame = bounds
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width)
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        let buttonSize: CGFloat = 28
        let buttonGap: CGFloat = 8
        let controlsWidth = buttonSize * 3 + buttonGap * 2
        let controlsX = max(left, right - controlsWidth)
        let titleWidth = max(0, controlsX - left - 12)
        title.frame = NSRect(x: left, y: 2, width: titleWidth, height: 24)
        subtitle.frame = NSRect(x: left, y: 28, width: titleWidth, height: 15)
        let buttonY: CGFloat = 4
        play.frame = NSRect(x: controlsX, y: buttonY, width: buttonSize, height: buttonSize)
        shuffle.frame = NSRect(x: controlsX + buttonSize + buttonGap, y: buttonY, width: buttonSize, height: buttonSize)
        more.frame = NSRect(x: controlsX + (buttonSize + buttonGap) * 2, y: buttonY, width: buttonSize, height: buttonSize)
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func enqueueClicked() { onEnqueue() }
    @objc private func sendClicked(_ sender: NSMenuItem) {
        if let device = sender.representedObject as? String { onSend(device) }
    }
    @objc private func moreClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (label, sel) in [("Play Album", #selector(playClicked)), ("Shuffle Album", #selector(shuffleClicked)), ("Add to Queue", #selector(enqueueClicked))] {
            let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let info = TrackInfoCommand.menuItem(for: albumRows)
        let batch = BatchLookupCommand.menuItem(for: albumRows)
        if info != nil || batch != nil {
            menu.addItem(.separator())
            if let batch { menu.addItem(batch) }
            if let info { menu.addItem(info) }
        }
        if !devices.isEmpty {
            menu.addItem(.separator())
            for device in devices {
                let label = devices.count > 1 ? "Send Album to \(device)" : "Send Album to iPod"
                let item = NSMenuItem(title: label, action: #selector(sendClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                item.isEnabled = !busy.contains(device)
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

private final class FlippedHeaderContentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Right-Column Song Row & Card Cell (AlbumPageMac Style)

@MainActor private final class PlainArtistRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

@MainActor private final class ArtistSongRowView: NSTableRowView {
    var hovered = false { didSet { if hovered != oldValue { cell?.hovered = hovered } } }
    var cell: SongCell? { numberOfColumns > 0 ? view(atColumn: 0) as? SongCell : nil }
    override var isSelected: Bool { didSet { cell?.selected = isSelected } }
    override var isEmphasized: Bool {
        didSet {
            cell?.contentCard.emphasized = isEmphasized
            cell?.refreshEmphasis()
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

@MainActor private final class ArtistSongCard: NSView {
    let text = NSView()
    private let hoverLayer = CALayer()
    var isCard = false { didSet { needsDisplay = true } }
    var hovered = false { didSet { if hovered != oldValue { syncHover(animated: window != nil) } } }
    var selected = false { didSet { if selected != oldValue { syncHover(animated: false); needsDisplay = true } } }
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    var joinsAbove = false { didSet { needsDisplay = true } }
    var joinsBelow = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        hoverLayer.opacity = 0
        layer?.addSublayer(hoverLayer)
        text.wantsLayer = true
        addSubview(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var cardRect: NSRect {
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - 8
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        return right > left ? NSRect(x: left, y: 0, width: right - left, height: bounds.height) : .zero
    }
    override func layout() {
        super.layout()
        text.frame = bounds
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    func syncHover(animated: Bool) {
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: animated)
    }

    override func draw(_ dirtyRect: NSRect) {
        var rect = cardRect
        guard rect.width > 0 else { return }
        let color: NSColor
        if selected { color = trackSelectionColor(emphasized: emphasized) }
        else { color = NSColor.labelColor.withAlphaComponent(isCard ? 0.035 : 0) }
        color.setFill()
        NSBezierPath(rect: bounds).addClip()
        if selected {
            if joinsAbove { rect.size.height += ArtistLayoutMetrics.cardRadius }
            if joinsBelow { rect.origin.y -= ArtistLayoutMetrics.cardRadius; rect.size.height += ArtistLayoutMetrics.cardRadius }
        }
        NSBezierPath(roundedRect: rect, xRadius: ArtistLayoutMetrics.cardRadius, yRadius: ArtistLayoutMetrics.cardRadius).fill()
    }
}

@MainActor private final class SongCell: NSTableCellView {
    let contentCard = ArtistSongCard()
    let favorite = FavoriteButton()
    let number = NSTextField(labelWithString: "")
    let play = NSImageView()
    let bars = SongAudioBars()
        let title = NSTextField(labelWithString: "")
    let duration = NSTextField(labelWithString: "")
    let more = NSButton()
    var isCurrent = false { didSet { if isCurrent != oldValue { refresh(animated: window != nil) } } }
    var isPlaying = false { didSet { if isPlaying != oldValue { refresh(animated: window != nil) } } }
    var hovered = false { didSet { if hovered != oldValue { refresh(animated: window != nil) } } }
    var selected = false { didSet { refresh(animated: false) } }
    var onMore: (NSView) -> Void = { _ in }
    private var unavailable = false

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { refresh(animated: false) }
    }

    init() {
        super.init(frame: .zero)
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        number.alignment = .center
        number.wantsLayer = true
        play.wantsLayer = true
        bars.wantsLayer = true
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        duration.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        duration.alignment = .right
        play.image = albumSymbol("play.fill", size: 11, weight: .bold)
        more.isBordered = false; more.imagePosition = .imageOnly; more.refusesFirstResponder = true
        more.image = albumSymbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
        contentCard.wantsLayer = true
        addSubview(contentCard)
        for view in [favorite, number, play, bars, title, duration, more] as [NSView] {
            contentCard.text.addSubview(view)
        }
        refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentCard.layer?.removeAnimation(forKey: "scrollReveal")
        contentCard.text.layer?.removeAnimation(forKey: "scrollRevealText")
        number.layer?.removeAnimation(forKey: kCATransition)
        play.layer?.removeAnimation(forKey: kCATransition)
        bars.layer?.removeAnimation(forKey: kCATransition)
    }

    func animateScrollReveal() {
        addBottomToTopScrollReveal(to: contentCard, flipped: false, textLayer: contentCard.text.layer)
    }

    func show(_ song: TrackRow) {
        unavailable = (song.path == nil)
        number.stringValue = song.number
        title.stringValue = song.title
        duration.stringValue = song.duration
        refresh(animated: false)
    }

    func refreshEmphasis() { refresh(animated: false) }

    private func refresh(animated: Bool = false) {
        contentCard.hovered = hovered
        contentCard.selected = selected
        let emphasized = selected && contentCard.emphasized
        favorite.emphasized = emphasized
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : (unavailable ? .secondaryLabelColor : .labelColor)
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        updateTrackLeadingIndicator(
            number: number,
            play: play,
            bars: bars,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            hovered: hovered,
            unavailable: unavailable,
            symbolSize: 11,
            soft: soft,
            playTint: emphasized ? strong : .controlAccentColor,
            barsAccent: emphasized ? strong : .controlAccentColor,
            animated: animated
        )
        title.textColor = strong
        duration.textColor = soft
        more.contentTintColor = emphasized ? strong : (hovered ? .controlAccentColor : .secondaryLabelColor)
        more.isHidden = false
    }

    override func layout() {
        super.layout()
        contentCard.frame = bounds
        contentCard.text.frame = contentCard.bounds
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width)
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        let mid = bounds.midY
        favorite.frame = NSRect(x: left - 1, y: (mid - 8).rounded(), width: 16, height: 16)
        let numH = ceil(number.intrinsicContentSize.height)
        number.frame = NSRect(x: left + 17, y: (mid - numH / 2).rounded(), width: 24, height: numH)
        play.frame = NSRect(x: left + 22, y: (mid - 7).rounded(), width: 14, height: 14)
        bars.frame = NSRect(x: left + 22, y: (mid - 7).rounded(), width: 14, height: 14)
        let moreX = max(left + 54, right - 25)
        more.frame = NSRect(x: moreX, y: (mid - 11).rounded(), width: 22, height: 22)
        let timeRight = max(left + 90, more.frame.minX - 10)
        let durH = ceil(duration.intrinsicContentSize.height)
        duration.frame = NSRect(x: timeRight - 56, y: (mid - durH / 2).rounded(), width: 56, height: durH)
        let titleX = left + 46
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: titleX, y: (mid - titleH / 2).rounded(), width: max(0, timeRight - 64 - titleX), height: titleH)
    }

    @objc private func showMore() { onMore(more) }
}

/// Shared bottom-to-top reveal matching `AlbumPageTransition.enter` (`ViewTransitionTiming`).
@MainActor func addBottomToTopScrollReveal(to view: NSView, flipped: Bool, textLayer: CALayer? = nil,
                                           rise: CGFloat = CGFloat(ViewTransitionTiming.rowRise), duration: Double = ViewTransitionTiming.rowFade) {
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let duration = reduceMotion ? ViewTransitionTiming.reducedFade : duration
    let timing = CAMediaTimingFunction(name: .easeOut)
    let opacity = CABasicAnimation(keyPath: "opacity")
    opacity.fromValue = 0
    opacity.toValue = 1
    var animations: [CAAnimation] = [opacity]
    if !reduceMotion {
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = flipped ? rise : -rise
        move.toValue = 0
        animations.append(move)
    }
    let group = CAAnimationGroup()
    group.animations = animations
    group.duration = duration
    group.animations?.forEach { $0.duration = duration }
    group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
    group.fillMode = .backwards
    group.timingFunction = timing
    layer.add(group, forKey: "scrollReveal")

    if let textLayer {
        let lead = reduceMotion ? 0 : ViewTransitionTiming.rowTextLead
        let textOpacity = CABasicAnimation(keyPath: "opacity")
        textOpacity.fromValue = 0
        textOpacity.toValue = 1
        textOpacity.duration = max(0.1, duration - lead)
        textOpacity.beginTime = textLayer.convertTime(CACurrentMediaTime(), from: nil) + lead
        textOpacity.fillMode = .backwards
        textOpacity.timingFunction = timing
        textLayer.add(textOpacity, forKey: "scrollRevealText")
    }
}
#endif
