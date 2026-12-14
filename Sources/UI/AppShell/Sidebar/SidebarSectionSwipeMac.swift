#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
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
    private var session = SidebarSwipeSession()
    /// Once snapping, the rest of the gesture is ignored.
    private var snapping = false
    private weak var scroll: Sidebar.PinnedScrollView?
    private var peek: Sidebar.PinnedScrollView?
    private var peekTarget: SidebarItem?
    private var peekDirection: CGFloat = 0
    /// Set while a page that snapped waits for the real list to show the same section.
    private var swapTarget: SidebarItem?
    private var dots: SidebarPageDots?
    private var hideDots: DispatchWorkItem?
    private let ghost = RailGhost()
    /// A swipe toward the iPod fills the frame in as it goes.
    private var fillingFrame = false

    private var rail: MediaRailView? { MediaRailDropBridge.shared.railView }

    /// True when the event belongs to a section swipe (and must not scroll the list).
    func handle(_ event: NSEvent, in scroll: Sidebar.PinnedScrollView) -> Bool {
        self.scroll = scroll
        // Mouse wheels never switch; the momentum after a sideways swipe is swallowed.
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else {
            return session.axis == .horizontal && !event.momentumPhase.isEmpty
        }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            snapping = false
            if swapTarget == nil { scroll.layer?.opacity = 1 }
            session.begin(currentOffset: currentOffset(of: scroll), isSwapping: swapTarget != nil)
        }
        let fingerDX = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        let tracked = session.trackAxis(absDeltaX: abs(event.scrollingDeltaX), absDeltaY: abs(event.scrollingDeltaY))
        if tracked.becameHorizontal { showDots() }

        let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        guard tracked.axis == .horizontal else {
            if ended { session.resetAxis() }
            return false
        }
        if ended {
            session.resetAxis()
            scheduleDotsHide()
            guard !snapping, swapTarget == nil else { return true }
            let width = max(scroll.bounds.width, 1)
            let offset = currentOffset(of: scroll)
            if let target = peekTarget,
               session.shouldSnap(offset: offset, width: width, direction: peekDirection, hasTarget: true) {
                snap(to: target)
            } else {
                springBack()
            }
            return true
        }
        // Until the real list has the new section (a few milliseconds), it can't be moved.
        guard !snapping, swapTarget == nil else { return true }
        session.addTravel(fingerDX)
        guard session.travel != 0 else { return true }

        let step = session.step
        let target = rail?.section(steppedBy: step)
        preparePeek(target, direction: CGFloat(step), beside: scroll)
        let width = max(scroll.bounds.width, 1)
        let offset = session.offset(width: width, hasTarget: target != nil)
        place(offset)
        rail?.previewSwipe(toward: target, step: step, progress: session.railProgress(offset: offset, width: width, hasTarget: target != nil))

        let toIPod: Bool = { if case .device = target { return true }; return false }()
        let snapProgress = session.snapProgress(offset: offset, width: width)
        if toIPod || fillingFrame {
            fillingFrame = toIPod
            MacChrome.shared.previewFrameFill(toIPod ? snapProgress : 0)
        }
        if target != nil, let position = rail?.sectionPosition {
            dots?.blend(toward: position.index + step, progress: snapProgress)
        }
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
        peek?.removeFromSuperview()
        peek = nil
        peekTarget = target
        peekDirection = direction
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        let spring = pageSpring(from: (layer.presentation() ?? layer).sublayerTransform.m41, to: x, snappy: snappy)
        layer.sublayerTransform = CATransform3DMakeTranslation(x, 0, 0)
        layer.add(spring, forKey: "page")
    }

    private func pageSpring(from: CGFloat, to: CGFloat, snappy: Bool = true) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "sublayerTransform.translation.x")
        spring.damping = snappy ? SidebarSwipeStyle.pageSpringDamping : SidebarSwipeStyle.settleSpringDamping
        spring.stiffness = snappy ? SidebarSwipeStyle.pageSpringStiffness : SidebarSwipeStyle.settleSpringStiffness
        spring.fromValue = from
        spring.toValue = to
        spring.duration = min(spring.settlingDuration, SidebarSwipeStyle.pageSpringMaxDuration)
        return spring
    }

    private func snap(to target: SidebarItem) {
        guard let scroll, let rail, let layer = scroll.layer else { return }
        snapping = true
        ghost.end()
        rail.endSwipePreview(landingOn: target)
        if let index = rail.sections.firstIndex(of: target) { dots?.select(index) }
        if case .device = target {
            fillingFrame = false
            let offset = currentOffset(of: scroll)
            let spring = pageSpring(from: offset, to: peekDirection * scroll.bounds.width)
            layer.sublayerTransform = CATransform3DMakeTranslation(peekDirection * scroll.bounds.width, 0, 0)
            layer.add(spring, forKey: "page")
            hideDots?.cancel()
            dots?.conceal()
            MacChrome.shared.settleFrameFill(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + SidebarSwipeStyle.deviceSnapDelay) { [weak self] in
                rail.selectSection(target)
                DispatchQueue.main.async { MacChrome.shared.revealFilledPage() }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.removeAllAnimations()
                layer.sublayerTransform = CATransform3DIdentity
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
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = max(spring.duration, SidebarSwipeStyle.pictureFadeDuration)
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            picture.opacity = 0
            picture.add(fade, forKey: "fade")
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + SidebarSwipeStyle.swapTimeout) { [weak self] in self?.finishSwap() }
    }

    /// The sidebar's list now holds the new section.
    func listDidReload(_ scroll: NSScrollView) {
        guard swapTarget != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.finishSwap() }
    }

    /// Hands over from the peek to the real list, which follows the peek's very motion.
    private func finishSwap() {
        guard swapTarget != nil, let scroll, let layer = scroll.layer else { return }
        swapTarget = nil
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        // Lay out and draw every row before showing so reused cells settle in the same frame.
        let outline = scroll.documentView as? NSOutlineView
        scroll.layoutSubtreeIfNeeded()
        outline?.layoutSubtreeIfNeeded()
        outline?.enumerateAvailableRowViews { row, _ in
            row.needsLayout = true
            row.layoutSubtreeIfNeeded()
            row.subviews.forEach { $0.layoutSubtreeIfNeeded() }
        }
        scroll.displayIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DIdentity
        if let motion = peek?.layer?.animation(forKey: "page") { layer.add(motion, forKey: "page") }
        layer.opacity = 1
        CATransaction.commit()
        peek?.removeFromSuperview()
        peek = nil
        peekTarget = nil
    }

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
            guard let self, self.peek === leaving, self.session.axis != .horizontal else { return }
            leaving?.removeFromSuperview()
            self.peek = nil
            self.peekTarget = nil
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
        hideDots?.cancel()
        hideDots = nil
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
        let margin = SidebarSwipeStyle.dotsBottomMargin
        dots.frame = NSRect(x: ((container.bounds.width - size.width) / 2).rounded(),
                            y: container.isFlipped ? container.bounds.height - size.height - margin : margin,
                            width: size.width, height: size.height)
        dots.reveal()
    }

    private func scheduleDotsHide() {
        hideDots?.cancel()
        guard dots?.isHovered != true else { return }
        let work = DispatchWorkItem { [weak self] in
            guard self?.dots?.isHovered != true else { return }
            self?.dots?.conceal()
        }
        hideDots = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SidebarSwipeStyle.dotsLinger, execute: work)
    }
}
#endif
