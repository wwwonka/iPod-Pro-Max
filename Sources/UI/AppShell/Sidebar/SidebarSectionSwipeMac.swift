import AppLogic
#if canImport(AppKitBackend)
    import AppKit
    import AppLogic
    import QuartzCore

    /// A two-finger horizontal swipe on the sidebar turns to the rail's next section (fingers to the
    /// right) or previous one (to the left), whatever the scrolling direction setting: what counts is
    /// where the fingers go. Like Launchpad's pages, the list follows the fingers with the
    /// neighbouring section's real list beside it, so the user can peek; past a point (or with a
    /// flick) the new page snaps into place. Only then is the section selected, behind a page that
    /// already shows it, so nothing ever cuts. The rail's plate follows the fingers, and page dots
    /// rise at the bottom of the sidebar; they can be clicked, and fade away once the user settles.
    @MainActor
    final class SidebarSectionSwipe {
        private enum Axis { case undecided, horizontal, vertical }
        private var axis = Axis.undecided
        private var travel: CGFloat = 0 // finger travel, positive to the right
        private var startX: CGFloat = 0, startY: CGFloat = 0
        private var lastFingerDX: CGFloat = 0
        /// Once snapping, the rest of the gesture is ignored.
        private var snapping = false
        private weak var scroll: Sidebar.PinnedScrollView?
        private var peek: Sidebar.PinnedScrollView?
        private var peekTarget: SidebarItem?
        private var peekDirection: CGFloat = 0
        /// Set while a page that snapped waits for the real list to show the same section.
        private var swapTarget: SidebarItem?
        private var snapStart: CFTimeInterval = 0
        private var dots: SidebarPageDots?
        private var hideDots: DispatchWorkItem?

        /// Share of the width past which the page snaps (during the swipe or on release).
        private let snapShare: CGFloat = 0.38
        private let releaseShare: CGFloat = 0.25
        private let flickSpeed: CGFloat = 12 // points per event, finger speed
        /// How long the dots stay once the user stops swiping (and isn't pointing at them).
        private let dotsLinger: TimeInterval = 1.3

        private var rail: MediaRailView? { MediaRailDropBridge.shared.railView }
        /// The pages passing under the rail, blurred, while the fingers move them.
        private let ghost = RailGhost()
        /// A swipe toward the iPod fills the frame in as it goes.
        private var fillingFrame = false

        /// True when the event belongs to a section swipe (and must not scroll the list).
        func handle(_ event: NSEvent, in scroll: Sidebar.PinnedScrollView) -> Bool {
            self.scroll = scroll
            // Mouse wheels never switch; the momentum after a sideways swipe is swallowed.
            guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return axis == .horizontal && !event.momentumPhase.isEmpty }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                axis = .undecided; startX = 0; startY = 0; snapping = false
                if swapTarget == nil { scroll.layer?.opacity = 1 }
                // A new swipe during a page's arrival picks it up where it is (fast flipping, as in Launchpad).
                travel = swapTarget == nil ? currentOffset(of: scroll) / 0.85 : 0
            }
            let fingerDX = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            if axis == .undecided {
                startX += abs(event.scrollingDeltaX); startY += abs(event.scrollingDeltaY)
                // Decide on the first few points: clearly sideways, or it stays a normal scroll.
                if startX + startY >= 6 {
                    axis = startX > startY * 1.8 ? .horizontal : .vertical
                    if axis == .horizontal { showDots() }
                }
            }
            let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
            guard axis == .horizontal else {
                if ended { axis = .undecided }
                return false
            }
            if ended {
                axis = .undecided
                scheduleDotsHide()
                guard !snapping, swapTarget == nil else { return true }
                let width = max(scroll.bounds.width, 1)
                let offset = currentOffset(of: scroll)
                if let target = peekTarget, offset * peekDirection > 0,
                   abs(offset) >= width * releaseShare || lastFingerDX * peekDirection >= flickSpeed / 2 {
                    snap(to: target)
                } else {
                    springBack()
                }
                return true
            }
            // Until the real list has the new section (a few milliseconds), it can't be moved.
            guard !snapping, swapTarget == nil else { return true }
            travel += fingerDX
            lastFingerDX = fingerDX
            guard travel != 0 else { return true }
            let step = travel > 0 ? 1 : -1
            let target = rail?.section(steppedBy: step)
            preparePeek(target, direction: CGFloat(step), beside: scroll)
            let width = max(scroll.bounds.width, 1)
            let offset: CGFloat
            if target != nil {
                // Nearly one to one, a touch heavier than the fingers.
                offset = max(-width, min(width, travel * 0.85))
            } else {
                // The end of the rail: a stiff rubber band.
                offset = 16 * tanh(travel / 120)
            }
            place(offset)
            rail?.previewSwipe(toward: target, step: step, progress: target == nil ? min(abs(travel) / 110, 1) : abs(offset) / width)
            let toIPod: Bool = { if case .device = target { return true }; return false }()
            if toIPod || fillingFrame {
                fillingFrame = toIPod
                MacChrome.shared.previewFrameFill(toIPod ? min(abs(offset) / (width * snapShare), 1) : 0)
            }
            if target != nil, let position = rail?.sectionPosition {
                dots?.blend(toward: position.index + step, progress: min(abs(offset) / (width * snapShare), 1))
            }
            // The page follows the fingers to the end; only the release decides (as in Arc).
            return true
        }

        // MARK: Pages

        private func currentOffset(of scroll: NSScrollView) -> CGFloat {
            guard let layer = scroll.layer else { return 0 }
            return (layer.presentation() ?? layer).sublayerTransform.m41
        }

        /// The list of `target` beside the sidebar's, on the side the page comes from.
        private func preparePeek(_ target: SidebarItem?, direction: CGFloat, beside scroll: Sidebar.PinnedScrollView) {
            guard target != peekTarget || direction != peekDirection || peek == nil else { return }
            peek?.removeFromSuperview(); peek = nil
            peekTarget = target; peekDirection = direction
            if case .device = target { return } // the iPod page has no sidebar
            guard let target, let container = scroll.superview, let list = scroll.makePeek?(target) else { return }
            list.wantsLayer = true
            list.scrollOwner = scroll
            list.frame = scroll.frame
            container.addSubview(list, positioned: .above, relativeTo: scroll)
            list.contentInsets = scroll.contentInsets
            list.scrollerInsets = scroll.scrollerInsets
            list.layoutSubtreeIfNeeded()
            (list.documentView as? NSOutlineView)?.sizeLastColumnToFit()
            list.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
            list.reflectScrolledClipView(list.contentView)
            peek = list
            ghost.setIncoming(list)
        }

        private func place(_ offset: CGFloat) {
            guard let scroll else { return }
            scroll.wantsLayer = true
            let width = scroll.bounds.width
            CATransaction.begin(); CATransaction.setDisableActions(true)
            scroll.layer?.removeAllAnimations()
            scroll.layer?.sublayerTransform = CATransform3DMakeTranslation(offset, 0, 0)
            peek?.layer?.removeAllAnimations()
            peek?.layer?.sublayerTransform = CATransform3DMakeTranslation(offset - peekDirection * width, 0, 0)
            if let rail {
                if !ghost.isActive { ghost.begin(in: rail, showing: scroll) }
                ghost.place(offset, direction: peek == nil ? 0 : peekDirection, page: scroll)
            }
            CATransaction.commit()
        }

        private func slide(_ layer: CALayer?, to x: CGFloat, snappy: Bool) {
            guard let layer else { return }
            let spring = CASpringAnimation(keyPath: "sublayerTransform.translation.x")
            spring.damping = snappy ? 26 : 24; spring.stiffness = snappy ? 360 : 300
            spring.fromValue = (layer.presentation() ?? layer).sublayerTransform.m41
            spring.toValue = x
            spring.duration = min(spring.settlingDuration, 0.55)
            layer.sublayerTransform = CATransform3DMakeTranslation(x, 0, 0)
            layer.add(spring, forKey: "page")
        }

        /// The magnet: the new page slides fully in. The section is selected at once; a picture of the
        /// old page carries on out while the sidebar's list, hidden, reloads, then takes over from the peek
        /// mid-motion (they show the same thing at the same place).
        private func snap(to target: SidebarItem) {
            guard let scroll, let rail, let layer = scroll.layer else { return }
            snapping = true
            ghost.end()
            rail.endSwipePreview(landingOn: target)
            if let index = rail.sections.firstIndex(of: target) { dots?.select(index) }
            if case .device = target {
                // The iPod page: the list carries on out while the frame fills in and the sidebar
                // fades, then the page changes under a frame already flush.
                fillingFrame = false
                let offset = currentOffset(of: scroll)
                let spring = pageSpring(from: offset, to: peekDirection * scroll.bounds.width)
                layer.sublayerTransform = CATransform3DMakeTranslation(peekDirection * scroll.bounds.width, 0, 0)
                layer.add(spring, forKey: "page")
                hideDots?.cancel(); dots?.conceal()
                MacChrome.shared.settleFrameFill(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                    rail.selectSection(target)
                    DispatchQueue.main.async { MacChrome.shared.revealFilledPage() }
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    layer.removeAllAnimations(); layer.sublayerTransform = CATransform3DIdentity
                    CATransaction.commit()
                    self?.snapping = false
                }
                return
            }
            let width = scroll.bounds.width
            let offset = currentOffset(of: scroll)

            if let host = scroll.superview?.layer, let rep = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds) {
                scroll.cacheDisplay(in: scroll.bounds, to: rep)
                let picture = CALayer()
                picture.contents = rep.cgImage
                picture.contentsScale = scroll.window?.backingScaleFactor ?? 2
                picture.frame = scroll.frame
                picture.transform = CATransform3DMakeTranslation(offset, 0, 0)
                host.insertSublayer(picture, above: layer)
                CATransaction.begin()
                CATransaction.setCompletionBlock { picture.removeFromSuperlayer() }
                let spring = pageSpring(from: offset, to: peekDirection * width)
                picture.transform = CATransform3DMakeTranslation(peekDirection * width, 0, 0)
                picture.add(spring, forKey: "page")
                // The old section doesn't vanish on release: it carries on out while fading gently.
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1; fade.toValue = 0
                fade.duration = max(spring.duration, 0.45)
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                picture.opacity = 0
                picture.add(fade, forKey: "fade")
                CATransaction.commit()
            }
            snapStart = CACurrentMediaTime()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.removeAllAnimations()
            layer.sublayerTransform = CATransform3DIdentity
            // Hidden behind the peek until it holds the new section (with no peek, it simply stays).
            layer.opacity = peek == nil ? 1 : 0
            CATransaction.commit()
            if let peekLayer = peek?.layer {
                let spring = pageSpring(from: (peekLayer.presentation() ?? peekLayer).sublayerTransform.m41, to: 0)
                peekLayer.sublayerTransform = CATransform3DIdentity
                peekLayer.add(spring, forKey: "page")
            }
            swapTarget = target
            rail.selectSection(target)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.finishSwap() } // never stuck
        }

        private func pageSpring(from: CGFloat, to: CGFloat) -> CASpringAnimation {
            let spring = CASpringAnimation(keyPath: "sublayerTransform.translation.x")
            spring.damping = 26; spring.stiffness = 360
            spring.fromValue = from; spring.toValue = to
            spring.duration = min(spring.settlingDuration, 0.55)
            return spring
        }

        /// The sidebar's list now holds the new section.
        func listDidReload(_ scroll: NSScrollView) {
            guard swapTarget != nil else { return }
            // Its rows are laid out on this pass; take over right after.
            DispatchQueue.main.async { [weak self] in self?.finishSwap() }
        }

        /// Hands over from the peek to the real list, which follows the peek's very motion.
        private func finishSwap() {
            guard swapTarget != nil, let scroll, let layer = scroll.layer else { return }
            swapTarget = nil
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
            scroll.reflectScrolledClipView(scroll.contentView)
            // Every row fully laid out and drawn before it shows: reused rows (custom icons such as
            // Podcasts') would otherwise settle a frame later, a few points off.
            let outline = scroll.documentView as? NSOutlineView
            scroll.layoutSubtreeIfNeeded()
            outline?.layoutSubtreeIfNeeded()
            outline?.enumerateAvailableRowViews { row, _ in
                row.needsLayout = true
                row.layoutSubtreeIfNeeded()
                row.subviews.forEach { $0.layoutSubtreeIfNeeded() }
            }
            scroll.displayIfNeeded()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.sublayerTransform = CATransform3DIdentity
            if let motion = peek?.layer?.animation(forKey: "page") { layer.add(motion, forKey: "page") }
            layer.opacity = 1
            CATransaction.commit()
            peek?.removeFromSuperview(); peek = nil; peekTarget = nil
        }

        /// Not far enough: both pages spring back, and the peek goes once out of sight.
        private func springBack() {
            guard let scroll else { return }
            ghost.end()
            rail?.endSwipePreview(landingOn: nil)
            dots?.blend(toward: nil, progress: 0, animated: true)
            if fillingFrame { fillingFrame = false; MacChrome.shared.settleFrameFill(false) }
            let leaving = peek
            let width = scroll.bounds.width
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, self.peek === leaving, self.axis != .horizontal else { return }
                leaving?.removeFromSuperview(); self.peek = nil; self.peekTarget = nil
            }
            slide(scroll.layer, to: 0, snappy: false)
            slide(leaving?.layer, to: -peekDirection * width, snappy: false)
            CATransaction.commit()
        }

        /// A click on the page dots: that section comes in as if it were the next page.
        func jump(to index: Int) {
            guard swapTarget == nil, let scroll, let rail, let position = rail.sectionPosition,
                  rail.sections.indices.contains(index), index != position.index else { return }
            let direction: CGFloat = index > position.index ? 1 : -1
            let target = rail.sections[index]
            peekTarget = nil
            preparePeek(target, direction: direction, beside: scroll)
            place(0)
            scroll.layer?.displayIfNeeded()
            snap(to: target)
        }

        // MARK: Page dots

        private func showDots() {
            hideDots?.cancel(); hideDots = nil
            guard let scroll, let container = scroll.superview, let position = rail?.sectionPosition else { return }
            let dots = self.dots ?? SidebarPageDots()
            if self.dots == nil {
                dots.onPick = { [weak self] index in self?.jump(to: index) }
                dots.onHover = { [weak self] inside in
                    guard let self else { return }
                    if inside { self.hideDots?.cancel(); self.hideDots = nil } else { self.scheduleDotsHide() }
                }
            }
            self.dots = dots
            if dots.superview !== container { container.addSubview(dots) }
            dots.appearance = container.window?.effectiveAppearance
            dots.configure(count: position.count, current: position.index)
            let size = dots.fittingSize
            dots.frame = NSRect(x: ((container.bounds.width - size.width) / 2).rounded(),
                                y: container.isFlipped ? container.bounds.height - size.height - 18 : 18,
                                width: size.width, height: size.height)
            dots.reveal()
        }

        /// Gone once the user has stayed a moment on the page they swiped to, unless pointing at the dots.
        private func scheduleDotsHide() {
            hideDots?.cancel()
            guard dots?.isHovered != true else { return }
            let work = DispatchWorkItem { [weak self] in
                guard self?.dots?.isHovered != true else { return }
                self?.dots?.conceal()
            }
            hideDots = work
            DispatchQueue.main.asyncAfter(deadline: .now() + dotsLinger, execute: work)
        }
    }

    /// The pill of page dots at the bottom of the sidebar, one dot per rail section. Clicking a dot
    /// turns to that section.
    final class SidebarPageDots: NSView {
        var onPick: (Int) -> Void = { _ in }
        var onHover: (Bool) -> Void = { _ in }
        private(set) var isHovered = false
        private let pill = NSVisualEffectView()
        private let veil = NSView()
        private var dotLayers: [CALayer] = []
        private var current = 0
        private let dot: CGFloat = 5, gap: CGFloat = 7, padX: CGFloat = 8, padY: CGFloat = 5
        private(set) var shown = false
        private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            alphaValue = 0
            // The same glass as the window's frame (rail and toolbar), with the same faint veil.
            pill.material = .underWindowBackground
            pill.blendingMode = .behindWindow
            pill.state = .active
            pill.wantsLayer = true
            pill.layer?.masksToBounds = true
            pill.layer?.borderWidth = 0.5
            addSubview(pill)
            pill.addSubview(veil)
            veil.wantsLayer = true
            // A soft drop shadow lifts it off the list.
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.35
            layer?.shadowRadius = 4
            layer?.shadowOffset = CGSize(width: 0, height: -1.5)
            layer?.masksToBounds = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            shown ? super.hitTest(point).map { _ in self } : nil
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { isHovered = true; onHover(true); hoverDot(at: event) }
        override func mouseMoved(with event: NSEvent) { hoverDot(at: event) }
        override func mouseExited(with event: NSEvent) { isHovered = false; onHover(false); setHovered(nil) }
        /// Swipes over the pill still turn the pages.
        override func scrollWheel(with event: NSEvent) {
            (superview?.subviews.first { $0 is NSScrollView })?.scrollWheel(with: event)
        }

        private var hoveredDot: Int?
        private func dotIndex(at event: NSEvent) -> Int {
            let x = convert(event.locationInWindow, from: nil).x
            return max(0, min(dotLayers.count - 1, Int(((x - padX + gap / 2) / (dot + gap)).rounded(.down))))
        }
        private func hoverDot(at event: NSEvent) { setHovered(dotLayers.isEmpty ? nil : dotIndex(at: event)) }
        /// A dot under the pointer brightens a little, fading in and out.
        private func setHovered(_ index: Int?) {
            guard index != hoveredDot else { return }
            hoveredDot = index
            CATransaction.begin(); CATransaction.setAnimationDuration(0.18)
            for (i, layer) in dotLayers.enumerated() { layer.backgroundColor = color(for: i) }
            CATransaction.commit()
        }
        /// While a swipe is under way the lit dot hands its light to the next one: their two
        /// shares always add up to one lit dot.
        private var blendTarget: Int?
        private var blendProgress: CGFloat = 0
        private func color(for index: Int) -> CGColor {
            var lit: CGFloat = index == current ? 1 : 0
            if let blendTarget, blendTarget != current {
                if index == current { lit = 1 - blendProgress }
                else if index == blendTarget { lit = blendProgress }
            }
            let rest: CGFloat = index == hoveredDot ? 0.5 : 0.25
            // Lit, a dot takes the colour of a selected rail icon and of the toolbar's glyphs.
            let on = dark ? NSColor.white : NSColor.labelColor
            let alpha = rest + (1 - rest) * lit
            return (dark ? NSColor.white : NSColor.black).blended(withFraction: lit, of: on)!
                .withAlphaComponent(alpha).cgColor
        }
        func blend(toward index: Int?, progress: CGFloat, animated: Bool = false) {
            blendTarget = index.flatMap { dotLayers.indices.contains($0) ? $0 : nil }
            blendProgress = blendTarget == nil ? 0 : progress
            CATransaction.begin()
            if animated { CATransaction.setAnimationDuration(0.25) } else { CATransaction.setDisableActions(true) }
            for (i, layer) in dotLayers.enumerated() { layer.backgroundColor = color(for: i) }
            CATransaction.commit()
        }
        override func mouseDown(with event: NSEvent) {
            guard shown, !dotLayers.isEmpty else { return }
            onPick(dotIndex(at: event))
        }

        override var fittingSize: NSSize {
            let count = CGFloat(max(dotLayers.count, 1))
            return NSSize(width: padX * 2 + count * dot + (count - 1) * gap, height: padY * 2 + dot)
        }

        func configure(count: Int, current: Int) {
            if dotLayers.count != count {
                dotLayers.forEach { $0.removeFromSuperlayer() }
                dotLayers = (0..<count).map { _ in
                    let layer = CALayer()
                    layer.cornerRadius = dot / 2
                    veil.layer?.addSublayer(layer)
                    return layer
                }
            }
            self.current = current
            let size = fittingSize
            pill.frame = NSRect(origin: .zero, size: size)
            pill.layer?.cornerRadius = size.height / 2
            veil.frame = pill.bounds
            CATransaction.begin(); CATransaction.setDisableActions(true)
            veil.layer?.backgroundColor = NSColor.white.withAlphaComponent(dark ? 0.035 : 0.018).cgColor
            pill.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.08)).cgColor
            layer?.shadowPath = CGPath(roundedRect: pill.frame, cornerWidth: size.height / 2, cornerHeight: size.height / 2, transform: nil)
            for (index, layer) in dotLayers.enumerated() {
                layer.frame = CGRect(x: padX + CGFloat(index) * (dot + gap), y: padY, width: dot, height: dot)
                layer.backgroundColor = color(for: index)
            }
            CATransaction.commit()
        }

        func select(_ index: Int) {
            guard dotLayers.indices.contains(index) else { return }
            current = index
            blendTarget = nil; blendProgress = 0
            CATransaction.begin(); CATransaction.setAnimationDuration(0.25)
            for (i, layer) in dotLayers.enumerated() { layer.backgroundColor = color(for: i) }
            CATransaction.commit()
        }


        /// Fades in while rising a few points into place.
        func reveal() {
            guard !shown else { return }
            shown = true
            let rise = CASpringAnimation(keyPath: "transform.translation.y")
            rise.fromValue = isFlipped ? 8 : -8; rise.toValue = 0
            rise.damping = 18; rise.stiffness = 260
            rise.duration = rise.settlingDuration
            layer?.add(rise, forKey: "rise")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                animator().alphaValue = 1
            }
        }

        /// Only fades: the rise is for its arrival.
        func conceal() {
            guard shown else { return }
            shown = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.35
                animator().alphaValue = 0
            }
        }
    }

    /// Blurred pictures of the sidebar's pages behind the rail's icons: what slides out of the sidebar
    /// to the left (or comes in from there) is seen passing under the rail's glass.
    @MainActor
    final class RailGhost {
        private let container = CALayer()
        private let current = CALayer()
        private let incoming = CALayer()
        private(set) var isActive = false

        init() {
            container.masksToBounds = true
            for layer in [current, incoming] {
                layer.contentsGravity = .resize
                if let blur = CIFilter(name: "CIGaussianBlur") {
                    // The toolbar reflection's own blur and strength (ContentReflectionView).
                    blur.setValue(18.0, forKey: kCIInputRadiusKey)
                    layer.filters = [blur]
                }
                container.addSublayer(layer)
            }
        }

        private static func picture(of view: NSView) -> CGImage? {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.cgImage
        }

        func begin(in rail: NSView, showing page: NSView) {
            rail.wantsLayer = true
            rail.layerUsesCoreImageFilters = true
            guard let host = rail.layer else { return }
            isActive = true
            CATransaction.begin(); CATransaction.setDisableActions(true)
            container.removeAllAnimations()
            if container.superlayer !== host { host.insertSublayer(container, at: 0) }
            container.frame = host.bounds
            container.opacity = 0.20
            current.contents = Self.picture(of: page)
            incoming.contents = nil
            CATransaction.commit()
        }

        func setIncoming(_ page: NSView?) {
            guard isActive else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            incoming.contents = page.flatMap(Self.picture)
            CATransaction.commit()
        }

        /// The pages' places for a page offset, in the rail's coordinates.
        func place(_ offset: CGFloat, direction: CGFloat, page: NSView) {
            guard isActive, let rail = container.superlayer.flatMap({ _ in MediaRailDropBridge.shared.railView }) else { return }
            let base = rail.convert(page.bounds, from: page)
            current.frame = base.offsetBy(dx: offset, dy: 0)
            incoming.isHidden = direction == 0
            incoming.frame = base.offsetBy(dx: offset - direction * base.width, dy: 0)
        }

        func end() {
            guard isActive else { return }
            isActive = false
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = container.presentation()?.opacity ?? container.opacity
            fade.toValue = 0
            fade.duration = 0.45
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            container.opacity = 0
            container.add(fade, forKey: "fade")
        }
    }
#endif
