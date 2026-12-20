#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

final class SelectionMarqueeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Finder's rubber band: a neutral gray, not the accent color.
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(AlbumGridStyle.marqueeFill).cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(AlbumGridStyle.marqueeBorder).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 0
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Pinches that land on the scroll view itself (margins, scroller, an overlay without its own
/// handling) still zoom the grid instead of being dropped by NSScrollView.
final class AlbumScrollView: NSScrollView {
    /// Resting at the top, the first row just below the bars (or rubber-banding past it).
    var isAtTop: Bool { contentView.bounds.minY <= -contentView.contentInsets.top + 0.5 }

    /// Brings the first row back below the bars after a change of size or layout moved it under them.
    func pinToTop() {
        let top = -contentView.contentInsets.top
        guard contentView.bounds.minY > top + 0.5 else { return }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: top))
        reflectScrolledClipView(contentView)
    }

    func keepingTop(_ change: () -> Void) {
        let wasAtTop = isAtTop
        change()
        if wasAtTop { pinToTop() }
    }

    /// Counts the user's own scrolling, which a deferred re-pin must never undo.
    private(set) var userScrolls = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Scroller drags, AppKit's own or the floating one, never reach `scrollWheel`.
        NotificationCenter.default.addObserver(self, selector: #selector(userScrolled),
                                               name: NSScrollView.didLiveScrollNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func userScrolled() { userScrolls &+= 1 }

    override func tile() { keepingTop { super.tile() } }
    override func scrollWheel(with event: NSEvent) {
        if let grid = documentView as? AlbumCollectionView, !grid.shouldForwardScroll(event) { return }
        userScrolls &+= 1
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if let grid = documentView as? AlbumCollectionView { grid.magnify(with: event) } else { super.magnify(with: event) }
    }
}

final class AlbumGridFlowLayout: NSCollectionViewFlowLayout {
    var gridColumns: Int = 1
    var exactColumnGap: CGFloat = AlbumArtworkStyle.gridGap

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        super.layoutAttributesForElements(in: rect).map { alignItem($0) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let attributes = super.layoutAttributesForItem(at: indexPath) else { return nil }
        return alignItem(attributes)
    }

    private func alignItem(_ attributes: NSCollectionViewLayoutAttributes) -> NSCollectionViewLayoutAttributes {
        guard attributes.representedElementCategory == .item,
              let indexPath = attributes.indexPath,
              gridColumns > 0,
              let copy = attributes.copy() as? NSCollectionViewLayoutAttributes else {
            return attributes
        }
        let column = indexPath.item % gridColumns
        let gap = gridColumns > 1 ? exactColumnGap : 0
        copy.frame.origin.x = sectionInset.left + CGFloat(column) * (itemSize.width + gap)
        return copy
    }
}

final class AlbumCollectionView: NSCollectionView, NSMenuDelegate {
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
        return TrackInfoSelection.songs(coordinator.albums.filter { coordinator.selection.ids.contains($0.id) }.map { coordinator.pageAlbum($0).rows })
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
        if PageFocusMemory.keyCode(event, is: 123) {
            let atLeftEdge = selectionIndexPaths.first?.item == 0
            if atLeftEdge {
                PageFocusMemory.leaveContentLeft(event, in: window, atLeftEdge: true)
                return
            }
        }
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
        let hitID = indexPathForItem(at: point).flatMap { coordinator.albumID(at: $0) }
        if hitID == nil {
            return coordinator.backgroundMenu()
        }
        if coordinator.selection.prepareMenu(at: hitID) {
            coordinator.refreshSelectionRings(in: self)
        }
        let selectedAlbums = coordinator.albums.filter { coordinator.selection.ids.contains($0.id) }
        let title = selectedAlbums.count == 1 ? selectedAlbums[0].title : nil
        guard let menu = CollectionContextMenu.menu(
            title: title,
            tracks: selectedSongs(),
            onPlay: coordinator.onPlay,
            unofficial: coordinator.kind == .playlists && selectedAlbums.count == 1
                ? coordinator.unofficialOption(selectedAlbums[0].id) : nil
        ) else {
            coordinator.selection.refuseMenu()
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
        coordinator.selection.openMenu()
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
        if coordinator.selection.closeMenu() { coordinator.refreshSelectionRings(in: self) }
    }
    override func selectAll(_ sender: Any?) {
        coordinator?.selectAll(in: self)
    }
    override func magnify(with event: NSEvent) {
        guard let coordinator else { return }
        let phase: AlbumGridZoom.Phase
        if event.phase.contains(.cancelled) { phase = .cancelled }
        else if event.phase.contains(.ended) { phase = .ended }
        else if event.phase.contains(.began) { phase = .began }
        else if event.phase.isEmpty { phase = .unphased }
        else { phase = .changed }

        guard !isHiddenOrHasHiddenAncestor, coordinator.overlay.page == nil, !coordinator.interactionBlocked else {
            coordinator.finishZoom(interrupted: phase != .ended && phase != .cancelled)
            return
        }
        coordinator.magnify(by: event.magnification, phase: phase, at: convert(event.locationInWindow, from: nil), in: self)
    }
    override func endGesture(with event: NSEvent) {
        coordinator?.finishZoom()
        super.endGesture(with: event)
    }
    // AppKit can deliver wheel input directly to the scroll view or through its document.
    fileprivate func shouldForwardScroll(_ event: NSEvent) -> Bool {
        coordinator?.shouldForwardScroll(momentum: !event.momentumPhase.isEmpty) ?? true
    }
    override func scrollWheel(with event: NSEvent) {
        if shouldForwardScroll(event) { super.scrollWheel(with: event) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            coordinator?.finishZoom(interrupted: true)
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
            let names: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.didEndLiveResizeNotification,
                MacWindowLifecycle.visualActivationDidChange
            ]
            windowActivationObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: name == MacWindowLifecycle.visualActivationDidChange ? nil : window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if name == NSWindow.didEndLiveResizeNotification {
                            self.coordinator?.reflow(self, settles: true)
                            return
                        }
                        if name == NSWindow.didResignKeyNotification { self.coordinator?.finishZoom(interrupted: true) }
                        self.coordinator?.refreshSelectionRings(in: self)
                    }
                }
            }
            coordinator?.refreshSelectionRings(in: self)
        }
        guard pinchMonitor == nil else { return }
        pinchMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .endGesture]) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  let coordinator = self.coordinator else { return event }
            if event.type == .endGesture {
                coordinator.finishZoom()
                return event
            }
            // Keep ownership outside the viewport until the gesture ends.
            if !coordinator.zoomActive || event.phase.contains(.began) {
                guard !self.isHiddenOrHasHiddenAncestor, coordinator.overlay.page == nil,
                      !coordinator.interactionBlocked, let scroll = self.enclosingScrollView,
                      scroll.visibleRect.contains(scroll.convert(event.locationInWindow, from: nil)) else {
                    coordinator.finishZoom(interrupted: !event.phase.contains(.ended) && !event.phase.contains(.cancelled))
                    return event
                }
            }
            self.magnify(with: event)
            return nil
        }
    }
    override func mouseDown(with event: NSEvent) {
        coordinator?.finishZoom(interrupted: true)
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
                if hypot(point.x - startPoint.x, point.y - startPoint.y) >= AlbumGridStyle.dragThreshold {
                    coordinator.beginDrag(for: path, event: event, in: self)
                    return
                }
            }
            return
        }
        // MUS-14: rubber-band selection starting in empty grid space.
        let initialSelected = coordinator.selection.ids
        coordinator.setInteractionBlocked(true, in: self)
        var dragged = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseDragged {
                if !dragged && hypot(point.x - startPoint.x, point.y - startPoint.y) >= AlbumGridStyle.marqueeThreshold {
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
        keepingTop {
            super.setFrameSize(newSize)
            guard abs(oldWidth - newSize.width) > 0.01, let coordinator else { return }
            coordinator.reflow(self)
        }
    }
    override func layout() { keepingTop { super.layout() } }
    private func keepingTop(_ change: () -> Void) {
        if let scroll = enclosingScrollView as? AlbumScrollView { scroll.keepingTop(change) } else { change() }
    }
}
#endif
