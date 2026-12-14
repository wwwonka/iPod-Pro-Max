#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// A compositor-backed image, cropped proportionally to fill the viewport at every size.
@MainActor final class AlbumBackdropArtwork: NSView {
    var image: NSImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = image
            CATransaction.commit()
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Transitions

/// Plays the View transitions between the album grid and an Album page with `ViewTransitionTiming`.
/// The cover flies as one layer anchored at its centre: its centre travels while it scales, so the
/// movement stays continuous from the tile to the page and back, with an ease-in-ease-out.
/// Core Animation calls this for the actual animation end, including inherited clock speed.
/// Clear the callback on cancellation too, so a removed layer cannot retain its page.
@MainActor private final class AlbumAnimationCompletion: NSObject, CAAnimationDelegate {
    private var completion: (() -> Void)?
    init(_ completion: @escaping () -> Void) { self.completion = completion }
    nonisolated func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        MainActor.assumeIsolated {
            let completion = self.completion
            self.completion = nil
            if flag { completion?() }
        }
    }
}

@MainActor enum AlbumPageTransition {
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static func curve(_ c: (Double, Double, Double, Double)) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }
    private static var settle: CAMediaTimingFunction { curve(ViewTransitionTiming.curve) }
    private static var flight: CAMediaTimingFunction { curve(ViewTransitionTiming.flightCurve) }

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
        page.flyingCover?.removeAllAnimations()
        page.flyingCover?.removeFromSuperlayer()
        page.flyingCover = nil
        page.coverShadow.alphaValue = 1
        page.cover.alphaValue = 1
        func clear(_ view: NSView) {
            if view.layer?.mask?.name == "albumFlightTextMask" { view.layer?.mask = nil }
            for key in ["fade", "enter", "enterText", "arrive"] { view.layer?.removeAnimation(forKey: key) }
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

    /// A layer showing `image` at `rect` (host coordinates), drawn above everything in `host`.
    static func flyingLayer(_ image: NSImage?, at rect: NSRect, in host: NSView) -> CALayer {
        host.wantsLayer = true
        let layer = CALayer()
        layer.name = "albumFlyingCover"
        layer.bounds = CGRect(origin: .zero, size: rect.size)
        layer.position = CGPoint(x: rect.midX, y: rect.midY)
        let artwork = CALayer()
        artwork.contents = image
        artwork.contentsGravity = .resizeAspect
        artwork.contentsScale = host.window?.backingScaleFactor ?? 2
        artwork.frame = layer.bounds
        artwork.cornerRadius = AlbumArtworkStyle.cornerRadius(width: rect.width)
        artwork.cornerCurve = .circular
        artwork.masksToBounds = true
        layer.addSublayer(artwork)
        AlbumArtwork.styleShadow(layer, expanded: true, isPlaceholder: AlbumArtwork.isPlaceholder(image))
        layer.zPosition = 1000
        host.layer?.addSublayer(layer)
        return layer
    }

    /// The text is revealed only to the right of the flying cover. The mask follows the
    /// same right-edge interpolation as position + scale, entirely on the render server.
    static func maskText(_ views: [NSView], from: NSRect, to: NSRect, in host: NSView, duration: Double, imageSize: NSSize? = nil) {
        let fraction = imageSize.map { ArtworkGeometry.fittedWidthFraction(imageWidth: $0.width, imageHeight: $0.height) } ?? 1
        let sourceEdge = from.maxX - from.width * (1 - fraction) / 2
        let targetEdge = to.maxX - to.width * (1 - fraction) / 2
        let feather: CGFloat = 28
        let width = max(host.bounds.width * 3, 1)
        for view in views {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let start = view.convert(NSPoint(x: sourceEdge, y: from.midY), from: host).x
            let end = view.convert(NSPoint(x: targetEdge, y: to.midY), from: host).x
            let mask = CAGradientLayer()
            mask.name = "albumFlightTextMask"
            mask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor]
            mask.locations = [0, NSNumber(value: Double(feather / width)), 1]
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.bounds = CGRect(x: 0, y: 0, width: width, height: view.bounds.height + 12)
            mask.position = CGPoint(x: end + width / 2, y: view.bounds.midY)
            layer.mask = mask
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = start + width / 2
            move.toValue = mask.position.x
            move.duration = duration
            move.beginTime = AlbumTransitionClock.animationTime(for: view)
            move.timingFunction = flight
            mask.add(move, forKey: "flightReveal")
        }
    }

    /// Moves the layer's centre to `to`'s centre while scaling it to `to`'s size, as one movement.
    static func fly(_ layer: CALayer, to: NSRect, duration: Double, expanding: Bool, completion: @escaping @MainActor () -> Void) {
        let size = layer.bounds.size
        let scale = size.width > 0 ? to.width / size.width : 1
        let fromPosition = layer.position, fromTransform = layer.transform
        let toPosition = CGPoint(x: to.midX, y: to.midY), toTransform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = toPosition
        layer.transform = toTransform
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: fromPosition)
        position.toValue = NSValue(point: toPosition)
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: toTransform)
        let group = CAAnimationGroup()
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = layer.shadowOpacity
        shadow.toValue = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        let blur = CABasicAnimation(keyPath: "shadowRadius")
        blur.fromValue = layer.shadowRadius
        let endRadius = (expanding ? AlbumArtworkStyle.detailShadowRadius : AlbumArtworkStyle.gridShadowRadius) / max(scale, 0.001)
        blur.toValue = endRadius
        let offset = CABasicAnimation(keyPath: "shadowOffset")
        offset.fromValue = NSValue(size: layer.shadowOffset)
        let endOffset = CGSize(width: 0, height: (expanding ? AlbumArtworkStyle.detailShadowOffset : AlbumArtworkStyle.gridShadowOffset) / max(scale, 0.001))
        offset.toValue = NSValue(size: endOffset)
        layer.shadowOpacity = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        layer.shadowRadius = endRadius
        layer.shadowOffset = endOffset
        group.animations = [position, transform, shadow, blur, offset]
        group.duration = duration
        group.animations?.forEach { $0.duration = duration }
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.timingFunction = flight
        group.delegate = AlbumAnimationCompletion(completion)
        layer.add(group, forKey: "flight")
        if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
            let subGroup = CAAnimationGroup()
            let subShadow = CABasicAnimation(keyPath: "shadowOpacity")
            subShadow.fromValue = placeholderShadow.shadowOpacity
            subShadow.toValue = layer.shadowOpacity
            let subBlur = CABasicAnimation(keyPath: "shadowRadius")
            subBlur.fromValue = placeholderShadow.shadowRadius
            subBlur.toValue = endRadius
            let subOffset = CABasicAnimation(keyPath: "shadowOffset")
            subOffset.fromValue = NSValue(size: placeholderShadow.shadowOffset)
            subOffset.toValue = NSValue(size: endOffset)
            placeholderShadow.shadowOpacity = layer.shadowOpacity
            placeholderShadow.shadowRadius = endRadius
            placeholderShadow.shadowOffset = endOffset
            subGroup.animations = [subShadow, subBlur, subOffset]
            subGroup.duration = duration
            subGroup.animations?.forEach { $0.duration = duration }
            subGroup.beginTime = group.beginTime
            subGroup.timingFunction = flight
            placeholderShadow.add(subGroup, forKey: "flightShadow")
        }
        CATransaction.commit()
    }

    /// Grid → page. `from` is the tile's cover in `host` coordinates; `grid` fades out behind.
    /// The album page simply fades in over the grid, and out again; the cover's flight from its tile
    /// (below) is kept for when that comes back.
    static let simpleFade = true

    static func open(_ page: AlbumPageView, in host: NSView, grid: NSView, from: NSRect, image: NSImage?,
                     tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        page.transitionGeneration += 1
        let generation = page.transitionGeneration
        page.sourceLabels = tileLabels
        let rows = page.visibleSongRows()
        let headers = page.headerViews
        if reduceMotion || (from.isEmpty && !simpleFade) {
            hideTileCover(true)
            for row in rows { row.alphaValue = 1 }
            fade(page, from: 0, to: 1, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.reducedFade)
            page.backdrop.backgroundArtwork.alphaValue = page.backdrop.artworkOpacity
            page.animatesNewRows = true
            after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
            return
        }
        // Sober: the page's cover rises in place where the tile's would fly to it; everything else
        // arrives in the same sequence either way.
        var duration = AlbumGridStyle.pageOpenDuration
        if simpleFade {
            hideTileCover(true)
            for label in tileLabels { fade(label, from: label.alphaValue, to: 0, duration: AlbumGridStyle.tileLabelFade) }
            arrive(page.coverShadow, delay: AlbumGridStyle.coverDelay, duration: AlbumGridStyle.coverDuration, rise: AlbumGridStyle.coverRise)
        } else {
            let target = page.convert(page.coverFrame, to: host)
            duration = ViewTransitionTiming.flightDuration(distance: Double(hypot(target.midX - from.midX, target.midY - from.midY)), opening: true)
            // The layer has the page cover's size and starts scaled down to the tile's.
            let layer = flyingLayer(image ?? page.cover.image, at: target, in: host)
            page.flyingCover = layer
            page.flightStartRect = from
            let startScale = target.width > 0 ? from.width / target.width : 1
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.position = CGPoint(x: from.midX, y: from.midY)
            layer.transform = CATransform3DMakeScale(startScale, startScale, 1)
            layer.shadowOpacity = AlbumArtworkStyle.gridShadowOpacity
            layer.shadowRadius = AlbumArtworkStyle.gridShadowRadius / max(startScale, 0.001)
            layer.shadowOffset = CGSize(width: 0, height: AlbumArtworkStyle.gridShadowOffset / max(startScale, 0.001))
            if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
                placeholderShadow.shadowOpacity = layer.shadowOpacity
                placeholderShadow.shadowRadius = layer.shadowRadius
                placeholderShadow.shadowOffset = layer.shadowOffset
            }
            CATransaction.commit()
            page.coverShadow.alphaValue = 0
            page.cover.alphaValue = 0
            hideTileCover(true)
            for label in tileLabels { fade(label, from: label.alphaValue, to: 0, duration: duration * 0.65) }
            for view in headers { view.alphaValue = 0 }
            maskText(page.maskedHeaderViews, from: from, to: target, in: host, duration: duration, imageSize: (image ?? page.cover.image)?.size)
            // The album stays "in hand": its tile's cover remains hidden until the page closes.
            fly(layer, to: target, duration: duration, expanding: true) { [weak page] in
                guard let page, page.transitionGeneration == generation else { return }
                page.flyingCover = nil
                page.flightStartRect = nil
                page.cover.alphaValue = 1
                page.coverShadow.alphaValue = 1
                for view in page.headerViews { view.layer?.mask = nil }
                layer.removeFromSuperlayer()
            }
        }
        // The background: the grid blurs away under a veil, then the cover's colours arrive.
        fade(page.backdrop.veil, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.backdrop.gridBlur, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.backdrop.backgroundArtwork, from: 0, to: page.backdrop.artworkOpacity, duration: ViewTransitionTiming.artworkFade,
             delay: ViewTransitionTiming.artworkDelay, timing: CAMediaTimingFunction(name: .easeOut))
        fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.backgroundFade, delay: ViewTransitionTiming.gridFadeDelay)
        for view in page.headingViews { arrive(view, delay: duration * AlbumGridStyle.headingDelay, duration: ViewTransitionTiming.headerFade, rise: AlbumGridStyle.headingRise) }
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

    /// Page → grid: the page fades, the cover flies back to `to` (the tile, `host` coordinates).
    static func close(_ page: AlbumPageView, in host: NSView, grid: NSView, to: NSRect?,
                      tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        let currentFlight = page.flyingCover?.presentation()
        let start = currentFlight?.frame ?? page.flightStartRect ?? page.convert(page.coverFrame, to: host)
        let shadowOpacity = currentFlight?.shadowOpacity ?? AlbumArtworkStyle.detailShadowOpacity
        let shadowScale = currentFlight.map { abs($0.transform.m11) } ?? 1
        let shadowRadius = (currentFlight?.shadowRadius ?? CGFloat(AlbumArtworkStyle.detailShadowRadius)) * shadowScale
        let shadowOffset = currentFlight?.shadowOffset ?? CGSize(width: 0, height: AlbumArtworkStyle.detailShadowOffset)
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
        let generation = page.transitionGeneration
        page.animatesNewRows = false
        guard !reduceMotion, !simpleFade, let to, !to.isEmpty else {
            fade(page, from: 1, to: 0, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.reducedFade)
            after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
            return
        }
        let layer = flyingLayer(page.cover.image, at: start, in: host)
        layer.shadowOpacity = shadowOpacity
        layer.shadowRadius = shadowRadius
        layer.shadowOffset = CGSize(width: shadowOffset.width * shadowScale, height: shadowOffset.height * shadowScale)
        if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
            placeholderShadow.shadowOpacity = layer.shadowOpacity
            placeholderShadow.shadowRadius = layer.shadowRadius
            placeholderShadow.shadowOffset = layer.shadowOffset
        }
        page.flyingCover = layer
        page.flightStartRect = start
        page.coverShadow.alphaValue = 0
        page.cover.alphaValue = 0
        hideTileCover(true)
        for view in page.headerViews + [page.songList, page.footer] {
            fade(view, from: view.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade)
        }
        fade(page.backdrop.backgroundArtwork, from: page.backdrop.backgroundArtwork.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade * 1.5)
        fade(page.backdrop.veil, from: page.backdrop.veil.alphaValue, to: 0, duration: ViewTransitionTiming.close)
        fade(page.backdrop.gridBlur, from: page.backdrop.gridBlur.alphaValue, to: 0, duration: ViewTransitionTiming.close)
        fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.close)
        let duration = ViewTransitionTiming.flightDuration(distance: Double(hypot(to.midX - start.midX, to.midY - start.midY)), opening: false)
        for label in tileLabels { fade(label, from: 0, to: 1, duration: duration * 0.16, delay: duration * 0.84) }
        fly(layer, to: to, duration: duration, expanding: false) { [weak page] in
            guard let page, page.transitionGeneration == generation else { return }
            page.flyingCover = nil
            hideTileCover(false)
            layer.removeFromSuperlayer()
            done()
        }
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
