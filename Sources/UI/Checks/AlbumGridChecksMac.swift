#if APP_CHECKS
#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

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
    precondition(coordinator.overlay.page?.album?.id == "check")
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
    precondition(coordinator.overlay.selectedID == "check" && coordinator.selectedIndex == 1,
                 "An open album must keep its identity when the list is reordered")
    coordinator.albums = coordinator.filterAlbums(coordinator.albums, query: "Album")
    coordinator.reflow(collection, reload: true)
    precondition(coordinator.overlay.selectedID == "check" && coordinator.selectedIndex == 0,
                 "Filtering must relocate the selected album without dropping it")
    let accessibleTile = coordinator.collectionView(collection, itemForRepresentedObjectAt: IndexPath(item: 0, section: 0))
    precondition(accessibleTile.view.isAccessibilitySelected() && accessibleTile.view.isAccessibilityExpanded(),
                 "The open album must expose selected and expanded states")
    collection.layoutSubtreeIfNeeded()
    precondition(coordinator.overlay.page?.superview === host && host.overlay === coordinator.overlay.page,
                 "An album opens as an overlay, never an inline footer")
    coordinator.albums = [opened, other]
    coordinator.activate(IndexPath(item: 0, section: 0), in: collection)
    coordinator.albums = [other]
    coordinator.refreshPage()
    coordinator.reflow(collection, reload: true)
    precondition(coordinator.overlay.selectedID == nil && coordinator.selectedIndex == nil,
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
            if !coordinator.overlay.transitioning { return }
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
        precondition(coordinator.overlay.page != nil && coordinator.overlay.transitioning)
        if let page = coordinator.overlay.page {
            for control in page.transportViews + [page.overflowView] {
                let entrance = control.layer?.animation(forKey: "fade") as? CAAnimationGroup
                precondition(entrance?.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "opacity" } == true)
                precondition(entrance?.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "transform.translation.y" } == true,
                             "Album controls must rise gently while fading in")
            }
        }
        await waitForEnd()
        try? await Task.sleep(nanoseconds: 30_000_000)
        guard let page = coordinator.overlay.page else { preconditionFailure("Opening lost its page") }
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
        precondition(coordinator.overlay.page == nil && host.overlay == nil && scroll.alphaValue == 1)
    }
    playback.setRate(0.02)
    coordinator.openPage(0, in: collection, animated: true)
    let flight = host.layer?.sublayers?.first { $0.name == "albumFlyingCover" }
    precondition(flight == nil && coordinator.overlay.page?.coverShadow.layer?.animation(forKey: "fade") != nil,
                 "The current album entrance rises in place without a flying cover")
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    coordinator.overlay.page?.songList.keyDown(with: escape)
    precondition(coordinator.overlay.page != nil && coordinator.overlay.transitioning && coordinator.overlay.closingPage,
                 "Escape must start closing the active page rather than discard it")
    precondition(host.layer?.sublayers?.contains { $0.name == "albumFlyingCover" } != true,
                 "Closing must not leave a flying cover layer behind")
    playback.setRate(1)
    await waitForEnd()
    precondition(coordinator.overlay.page == nil && !coordinator.overlay.transitioning,
                 "Closing must return to the grid and unlock it")
    coordinator.openPage(0, in: collection, animated: true)
    precondition(coordinator.overlay.page != nil && coordinator.overlay.transitioning, "A reversed transition must replay immediately")
    coordinator.cancelPage(in: collection)
    coordinator.openPage(0, in: collection, animated: true)
    try? await Task.sleep(nanoseconds: 100_000_000)
    playback.setRate(1)
    await waitForEnd()
    coordinator.closePage(in: collection)
    await waitForEnd()
    precondition(coordinator.overlay.page == nil && !coordinator.overlay.transitioning)
    log("PASS: three album open/close cycles including slow motion, live acceleration, toolbar clipping, Escape reversal and replay")
}

@MainActor func checkAlbumSelectionGestures() {
    let c = AlbumBrowser.Coordinator()
    c.albums = ["a", "b", "c", "d"].map { AlbumInfo(id: $0, title: $0, year: "", rows: [], durationMs: 0) }
    let scroll = AlbumBrowser.makeScroll(coordinator: c)
    let grid = scroll.documentView as! NSCollectionView
    c.setSelectedIDs(["a"], in: grid)
    precondition(c.showsSelectionRing, "The first marquee-selected album must be highlighted")
    c.toggleSelection(IndexPath(item: 1, section: 0), in: grid)
    precondition(c.selection.ids == ["a", "b"])
    c.selectRange(to: IndexPath(item: 3, section: 0), in: grid)
    precondition(c.selection.ids == ["a", "b", "c", "d"])
    c.toggleSelection(IndexPath(item: 2, section: 0), in: grid)
    precondition(c.selection.ids == ["a", "b", "d"])
    grid.selectAll(nil)
    precondition(c.selection.ids == ["a", "b", "c", "d"])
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

private extension AlbumPageView {
    func visibleSongPresentationIssues() -> [String] {
        let entries = visibleSongEntries()
        guard !entries.isEmpty else { return table.numberOfRows > 0 ? ["No visible song cells"] : [] }
        var issues: [String] = []
        for (row, content) in entries {
            for (name, view) in [("card", content as NSView), ("text", content.text)] {
                if view.layer?.presentation() == nil {
                    issues.append("row \(row) \(name): no presentation layer after opening")
                }
                var current: NSView? = view
                while let candidate = current, candidate !== self.superview {
                    if candidate.isHidden || candidate.alphaValue < 0.95 {
                        issues.append("row \(row) \(name): hidden model in \(type(of: candidate))")
                    }
                    if let layer = candidate.layer {
                        let local = layer.convertTime(CACurrentMediaTime(), from: nil)
                        for key in ["enter", "enterText", "fade"] {
                            if let animation = layer.animation(forKey: key), animation.beginTime > local + 0.05 {
                                issues.append("row \(row) \(name): \(key) incorrectly scheduled in the future")
                            }
                        }
                    }
                    if let layer = candidate.layer, let presented = layer.presentation(), presented.opacity < 0.95 {
                        let local = layer.convertTime(CACurrentMediaTime(), from: nil)
                        issues.append("row \(row) \(name): presented opacity \(presented.opacity), local \(local), animations \(layer.animationKeys() ?? [])")
                    }
                    if candidate === self { break }
                    current = candidate.superview
                }
            }
        }
        return issues
    }
}
#endif
#endif
