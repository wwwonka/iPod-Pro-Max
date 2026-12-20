#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// Plays the page's finite fades and row entrances on the local layer clock.
@MainActor enum AlbumPageTransition {
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static func curve(_ c: (Double, Double, Double, Double)) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }
    private static var settle: CAMediaTimingFunction { curve(ViewTransitionTiming.curve) }

    /// Explicit local start times and animation delegates keep deadlines reliable after every
    /// replay, including when the host clock has already been slowed down or rebased.
    private static func after(_ delay: Double, in host: NSView, page: AlbumPageView, _ work: @escaping @MainActor () -> Void) {
        guard delay > 0, let parent = host.layer else { work(); return }
        let generation = page.transitionGeneration
        let marker = CALayer()
        marker.name = "albumTransitionDeadline"
        marker.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        marker.opacity = 1
        parent.addSublayer(marker)
        page.transitionMarkers.append(marker)
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = delay
        animation.beginTime = marker.convertTime(CACurrentMediaTime(), from: nil)
        animation.delegate = AlbumAnimationCompletion { [weak page] in
            marker.removeFromSuperlayer()
            page?.transitionMarkers.removeAll { $0 === marker }
            guard page?.transitionGeneration == generation else { return }
            work()
        }
        marker.add(animation, forKey: "deadline")
    }

    /// Remove an abandoned transition; user Escape uses the animated return instead.
    static func cancel(_ page: AlbumPageView, grid: NSView, restoreGrid: Bool = true) {
        page.transitionGeneration += 1
        page.animatesNewRows = false
        for marker in page.transitionMarkers { marker.removeAllAnimations(); marker.removeFromSuperlayer() }
        page.transitionMarkers.removeAll()
        page.coverShadow.alphaValue = 1
        page.cover.alphaValue = 1
        func clear(_ view: NSView) {
            for key in ["fade", "enter", "enterText", "arrive", "scrollReveal", "scrollRevealText"] {
                view.layer?.removeAnimation(forKey: key)
            }
            for child in view.subviews { clear(child) }
        }
        clear(page)
        grid.layer?.removeAnimation(forKey: "fade")
        if restoreGrid {
            grid.alphaValue = 1
            for label in page.sourceLabels { label.layer?.removeAnimation(forKey: "fade"); label.alphaValue = 1 }
        }
    }

    /// Delays and fades both run in local layer time. The visible model is never held at zero
    /// while waiting for a wall-clock callback, so live speed changes keep every phase together.
    private static func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0, timing: CAMediaTimingFunction? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer else { view.alphaValue = to; return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.beginTime = AlbumTransitionClock.animationTime(for: view) + delay
        animation.fillMode = .backwards
        animation.timingFunction = timing ?? settle
        view.alphaValue = to
        layer.add(animation, forKey: "fade")
    }

    private static func arrive(_ view: NSView, delay: Double, duration: Double, rise: CGFloat = AlbumGridStyle.arrivalRise) {
        view.wantsLayer = true
        guard let layer = view.layer else { view.alphaValue = 1; return }
        view.alphaValue = 1
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0; opacity.toValue = 1
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = (view.superview?.isFlipped == true ? 1 : -1) * rise
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = reduceMotion ? [opacity] : [opacity, move]
        group.duration = reduceMotion ? ViewTransitionTiming.reducedFade : duration
        group.animations?.forEach { $0.duration = group.duration }
        group.beginTime = AlbumTransitionClock.animationTime(for: view) + (reduceMotion ? 0 : delay)
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "fade")
    }

    /// The page fades over the grid; its cover and songs rise in place.
    static func open(_ page: AlbumPageView, in host: NSView, grid: NSView, from: NSRect, image: NSImage?,
                     tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        page.transitionGeneration += 1
        page.sourceLabels = tileLabels
        let rows = page.visibleSongRows()
        if reduceMotion {
            hideTileCover(true)
            for row in rows { row.alphaValue = 1 }
            fade(page, from: 0, to: 1, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.reducedFade)
            page.backdrop.backgroundArtwork.alphaValue = page.backdrop.artworkOpacity
            page.animatesNewRows = true
            after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
            return
        }
        let duration = AlbumGridStyle.pageOpenDuration
        hideTileCover(true)
        for label in tileLabels { fade(label, from: label.alphaValue, to: 0, duration: AlbumGridStyle.tileLabelFade) }
        arrive(page.coverShadow, delay: AlbumGridStyle.coverDelay, duration: AlbumGridStyle.coverDuration, rise: AlbumGridStyle.coverRise)
        // The background: the grid blurs away under a veil, then the cover's colours arrive.
        fade(page.backdrop.veil, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.backdrop.gridBlur, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.backdrop.backgroundArtwork, from: 0, to: page.backdrop.artworkOpacity, duration: ViewTransitionTiming.artworkFade,
             delay: ViewTransitionTiming.artworkDelay, timing: CAMediaTimingFunction(name: .easeOut))
        fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.backgroundFade, delay: ViewTransitionTiming.gridFadeDelay)
        for view in page.headingViews { arrive(view, delay: duration * AlbumGridStyle.headingDelay, duration: ViewTransitionTiming.headerFade, rise: AlbumGridStyle.headingRise) }
        if !page.backButton.isHidden {
            RevealMac.play(.row, on: page.backButton, reduceMotion: false,
                           delay: duration * AlbumGridStyle.headingDelay)
        }
        for view in page.transportViews { arrive(view, delay: ViewTransitionTiming.transportDelay(flightDuration: duration), duration: AlbumGridStyle.controlDuration) }
        arrive(page.overflowView, delay: ViewTransitionTiming.overflowDelay(flightDuration: duration), duration: AlbumGridStyle.controlDuration, rise: AlbumGridStyle.headingRise)
        // One quiet entrance for the entire visible batch, with the card just ahead of text.
        for (index, row) in rows.enumerated() { enter(row, delay: ViewTransitionTiming.rowDelay(index, flightDuration: duration), clock: page.animationClock) }
        arrive(page.footer, delay: ViewTransitionTiming.rowDelay(rows.count, flightDuration: duration), duration: ViewTransitionTiming.rowFade, rise: AlbumGridStyle.arrivalRise)
        page.animatesNewRows = true
        let end = max(duration, ViewTransitionTiming.overflowDelay(flightDuration: duration) + AlbumGridStyle.controlDuration)
        after(ViewTransitionTiming.rowDelay(rows.count, flightDuration: duration), in: host, page: page) { page.animatesNewRows = true }
        after(end, in: host, page: page) { done() }
    }

    /// Freeze an interrupted entrance before fading back to the grid.
    static func close(_ page: AlbumPageView, in host: NSView, grid: NSView, to: NSRect?,
                      tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        func freeze(_ view: NSView) {
            let layer = view.layer
            let fade = layer?.animation(forKey: "fade")
            let opacity = (fade as? CAAnimationGroup)?.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "opacity" }
            let initial = ((fade as? CABasicAnimation)?.fromValue ?? opacity?.fromValue) as? NSNumber
            let pendingRow = layer?.animation(forKey: "enter") != nil || layer?.animation(forKey: "enterText") != nil
            view.alphaValue = CGFloat(layer?.presentation()?.opacity ?? initial?.floatValue ?? (pendingRow ? 0 : Float(view.alphaValue)))
            for child in view.subviews { freeze(child) }
        }
        freeze(page)
        freeze(grid)
        cancel(page, grid: grid, restoreGrid: false)
        page.animatesNewRows = false
        fade(page, from: 1, to: 0, duration: ViewTransitionTiming.reducedFade)
        fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.reducedFade)
        after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
    }

    /// AppKit owns the row and cell layers. Only animate the cell's dedicated content layer;
    /// keeping the model visible and filling backwards prevents delayed rows flashing on layout.
    static func enter(_ view: NSView, delay: Double, clock: CALayer? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        view.alphaValue = 1
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        // The content's parent is an unflipped NSTableCellView; down is negative Y.
        move.fromValue = -ViewTransitionTiming.rowRise
        move.toValue = 0
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        let group = CAAnimationGroup()
        group.animations = reduceMotion ? [appear] : [move, appear]
        group.duration = (reduceMotion ? ViewTransitionTiming.reducedFade : ViewTransitionTiming.rowFade)
        group.animations?.forEach { $0.duration = group.duration }
        group.beginTime = AlbumTransitionClock.animationTime(for: view, reference: clock) + (reduceMotion ? 0 : delay)
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "enter")
        if let content = view as? SongCard, let text = content.text.layer {
            content.text.alphaValue = 1
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            let lead = reduceMotion ? 0 : ViewTransitionTiming.rowTextLead
            appear.duration = max(0.1, group.duration - lead)
            appear.beginTime = AlbumTransitionClock.animationTime(for: content.text, reference: clock) + (reduceMotion ? 0 : delay) + lead
            appear.fillMode = .backwards
            appear.timingFunction = group.timingFunction
            text.add(appear, forKey: "enterText")
        }
    }
}
#endif
