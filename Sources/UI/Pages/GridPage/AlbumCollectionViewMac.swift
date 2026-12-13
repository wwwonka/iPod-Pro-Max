#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import iPodKit
import SwiftCrossUI

final class SelectionMarqueeView: NSView {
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
final class AlbumScrollView: NSScrollView {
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
#endif
