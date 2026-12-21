#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import QuartzCore

/// A two-finger horizontal swipe on the sidebar turns between the rail's sections, following
/// macOS's Natural Scrolling setting. Like Launchpad's pages, the list tracks 1:1 with the
/// neighbouring section's real list beside it, so the user can peek; past a point (or with a
/// flick) the next or previous page snaps into place (at most one page per gesture). Only then
/// is the section selected, behind a page that already shows it, so nothing ever cuts. The
/// rail's highlight passes from one section to the next as their pages do. Page dots rise
/// at the bottom of the sidebar; they can be clicked, and fade away once the user settles.
@MainActor
final class SidebarSectionSwipe {
    private var session = SidebarSwipeSession()
    private weak var scroll: Sidebar.PinnedScrollView?
    private var pages: [Int: Sidebar.PinnedScrollView] = [:]
    private var sections: [SidebarItem] = []
    var isPresentingPages: Bool { !sections.isEmpty }
    private var home = 0
    private var destination = 0
    /// The last drag's bounds, kept through its spring; a dot click has none.
    private var allowed: ClosedRange<Double>?
    private var generation = 0
    private var settling = false
    private var requestedSection: SidebarItem?
    private var dots: SidebarPageDots?
    private var hideDots: DispatchWorkItem?
    private weak var previewRail: MediaRailView?
    private let ghost = RailGhost()
    private var ghostRange: ClosedRange<Int>?
    private var rail: MediaRailView? { MediaRailDropBridge.shared.railView }
    private var width: CGFloat { max(scroll?.bounds.width ?? 0, 1) }

    /// The real outline remains on its original page until the entire strip lands.
    /// The destination can already be several pages ahead after consecutive flicks.
    private func startStrip() -> Bool {
        if !sections.isEmpty { return true }
        guard let rail, let position = rail.sectionPosition else { return false }
        // The strip moves the title itself.
        SectionTitleRollMac.cancel()
        sections = rail.sections
        home = position.index
        destination = home
        scroll?.wantsLayer = true
        return true
    }

    private var position: CGFloat {
        guard let layer = scroll?.layer else { return 0 }
        let visible = settling ? layer.presentation() ?? layer : layer
        return CGFloat(home) * width - visible.sublayerTransform.m41
    }

    enum WheelRoute {
        case list, gesture, finishWithoutDelta, consume
    }

    /// Finger boundaries take precedence if AppKit also marks a momentum boundary.
    /// Momentum never contributes to travel or initiates a second snap.
    static func route(_ event: NSEvent, session: SidebarSwipeSession) -> WheelRoute {
        let phase = event.phase
        if !event.momentumPhase.isEmpty && phase.intersection([.began, .mayBegin]).isEmpty {
            if phase.contains(.ended) || phase.contains(.cancelled) { return .finishWithoutDelta }
            return session.consumesMomentum ? .consume : .list
        }
        return event.hasPreciseScrollingDeltas && !phase.isEmpty ? .gesture : .list
    }

    /// AppKit has already applied Natural Scrolling to `scrollingDeltaX` (so
    /// `isDirectionInvertedFromDevice` must not be applied again), and `NSScrollView` moves its
    /// visible origin by `-scrollingDeltaX`. The rail position is that origin: negate, no more.
    /// Fingers to the right: next section with Natural Scrolling off, previous with it on.
    static func horizontalDelta(for event: NSEvent) -> Double {
        -Double(event.scrollingDeltaX)
    }

    func handle(_ event: NSEvent, in scroll: Sidebar.PinnedScrollView) -> Bool {
        guard scroll.window != nil else { return false }
        self.scroll = scroll
        switch Self.route(event, session: session) {
        case .consume: return true
        case .list: return false
        case .finishWithoutDelta:
            guard session.axis == .horizontal else {
                if session.consumesMomentum { return true }
                session.begin()
                return false
            }
            release(at: event.timestamp, cancelled: event.phase.contains(.cancelled))
            return true
        case .gesture: break
        }
        let phase = event.phase
        let starts = phase.contains(.began) || phase.contains(.mayBegin)
        if starts {
            if session.axis == .horizontal { release(at: event.timestamp, cancelled: true) }
            session.begin()
        }
        let cancelled = phase.contains(.cancelled)
        let ended = cancelled || phase.contains(.ended)
        let dx = Self.horizontalDelta(for: event)
        let horizontal = session.axis == .horizontal
        if !cancelled && (!ended || dx != 0) {
            if session.move(dx: dx, dy: event.scrollingDeltaY, time: event.timestamp,
                            position: startStrip() ? position : 0) {
                guard !sections.isEmpty else { session.begin(); return false }
                if !horizontal {
                    generation += 1
                    settling = false
                    showDots()
                }
                drag()
            }
        }
        guard session.axis == .horizontal else {
            if ended { session.begin() }
            return false
        }
        if ended { release(at: event.timestamp, cancelled: cancelled) }
        return true
    }

    private func release(at time: TimeInterval, cancelled: Bool) {
        let target = session.finish(from: destination, width: width, count: sections.count,
                                    time: time, cancelled: cancelled)
        scheduleDotsHide()
        settle(to: target)
    }

    // MARK: Pages

    private func page(_ index: Int) -> Sidebar.PinnedScrollView? {
        if index == home { return scroll }
        if let page = pages[index] { return page }
        guard let scroll, let container = scroll.superview, let list = scroll.makePeek?(sections[index]) else { return nil }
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
        pages[index] = list
        return list
    }

    /// Give every live list exactly the same displacement. During a spring, include
    /// all pages it will cross, even when the next gesture started very early.
    private func place(at x: CGFloat, through target: Int? = nil) {
        let range = SidebarSwipeSession.pageRange(at: x, width: width, count: sections.count,
                                                  through: target, within: allowed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in pages.keys where !range.contains(index) {
            pages.removeValue(forKey: index)?.removeFromSuperview()
        }
        func move(_ view: NSView?, _ index: Int) {
            guard let layer = view?.layer else { return }
            layer.removeAnimation(forKey: "page")
            let offset = SidebarSwipeSession.pageOffset(index, at: x, width: width)
            layer.sublayerTransform = CATransform3DMakeTranslation(offset, 0, 0)
        }
        move(scroll, home)
        for index in range where index != home { move(page(index), index) }
        CATransaction.commit()
    }

    private func drag() {
        guard let scroll, let rail else { return }
        let x = session.shownPosition(width: width, count: sections.count, page: destination)
        allowed = session.bounds(width: width, count: sections.count, page: destination)
        place(at: x)
        // The dots and ghost never point more than one section away.
        let fraction = min(max(x / width, CGFloat(destination - 1)), CGFloat(destination + 1))
        let base = min(max(Int(floor(fraction)), 0), sections.count - 1)
        let step = fraction < 0 ? -1 : 1
        let next = base + step
        let progress = abs(fraction - CGFloat(base))
        previewRail = rail
        rail.followSwipe(at: x / width, sections: sections)
        dots?.blend(from: base, toward: next, progress: progress)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let range = SidebarSwipeSession.pageRange(at: x, width: width, count: sections.count, within: allowed)
        if ghostRange != range, let current = page(base) {
            ghost.begin(in: rail, showing: current)
            if range.contains(next) { ghost.setIncoming(page(next)) }
            ghostRange = range
        }
        ghost.place((CGFloat(base) - fraction) * width, direction: range.contains(next) ? CGFloat(step) : 0, page: scroll)
        CATransaction.commit()
    }

    private func settle(to index: Int) {
        guard let scroll, let rail else { return }
        let x = position
        generation += 1
        let expected = generation
        let advancing = index != destination
        destination = index
        settling = true
        ghost.end()
        ghostRange = nil
        dots?.select(index)
        previewRail = rail
        place(at: x, through: index)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.generation == expected, self.scroll?.window != nil else { return }
            self.settling = false
            let target = self.sections[index]
            if index == self.home {
                self.reset()
            } else if rail.sections.contains(target) {
                self.requestedSection = target
                rail.selectSection(target)
            } else {
                self.reset()
            }
        }
        let damping = advancing ? SidebarSwipeStyle.pageSpringDamping : SidebarSwipeStyle.settleSpringDamping
        let stiffness = advancing ? SidebarSwipeStyle.pageSpringStiffness : SidebarSwipeStyle.settleSpringStiffness
        var duration = SidebarSwipeStyle.pageSpringMaxDuration
        func slide(_ view: NSView, _ page: Int) {
            guard let layer = view.layer else { return }
            let end = CGFloat(SidebarSwipeSession.pageOffset(page, at: Double(index) * width, width: width))
            let spring = CASpringAnimation(keyPath: "sublayerTransform.translation.x")
            spring.damping = damping
            spring.stiffness = stiffness
            spring.fromValue = layer.sublayerTransform.m41
            spring.toValue = end
            spring.duration = min(spring.settlingDuration, SidebarSwipeStyle.pageSpringMaxDuration)
            duration = spring.duration
            layer.sublayerTransform = CATransform3DMakeTranslation(end, 0, 0)
            layer.add(spring, forKey: "page")
        }
        slide(scroll, home)
        for (page, view) in pages { slide(view, page) }
        // In the same transaction: the highlight and the pages it stands for share one clock.
        rail.settleSwipe(SidebarSwipeStyle.springPath(from: x / width, to: Double(index), damping: damping,
                                                      stiffness: stiffness, duration: duration),
                         duration: duration, sections: sections, landingOn: sections[index])
        CATransaction.commit()
    }

    /// An unrelated outline refresh must not finish a swipe. If another gesture has
    /// already caught the landed page, rebase its coordinates without losing a delta.
    func listDidReload(_ media: SidebarItem) {
        guard !sections.isEmpty, sections[home] != media, let scroll else { return }
        guard requestedSection == media, let index = sections.firstIndex(of: media) else {
            // An explicit selection elsewhere takes precedence over a pending spring.
            session.begin()
            ghost.end()
            ghostRange = nil
            rail?.cancelSwipe()
            scheduleDotsHide()
            reset()
            return
        }
        requestedSection = nil
        let x = position
        home = index
        pages.removeValue(forKey: index)?.removeFromSuperview()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.layoutSubtreeIfNeeded()
        if session.axis == .horizontal {
            place(at: x)
        } else if settling {
            generation += 1
            settling = false
            place(at: x)
            settle(to: destination)
        } else {
            reset()
        }
    }

    func detach() {
        // Invalidate completions before removing the springs that can trigger them.
        reset()
        session.begin()
        scroll = nil
        previewRail?.cancelSwipe()
        previewRail = nil
        ghost.detach()
        ghostRange = nil
        hideDots?.cancel()
        hideDots = nil
        dots?.onPick = { _ in }
        dots?.onHover = { _ in }
        dots?.layer?.removeAllAnimations()
        dots?.removeFromSuperview()
        dots = nil
    }

    private func reset() {
        requestedSection = nil
        generation += 1
        settling = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scroll?.layer?.removeAnimation(forKey: "page")
        scroll?.layer?.sublayerTransform = CATransform3DIdentity
        for page in pages.values {
            page.layer?.removeAnimation(forKey: "page")
            page.removeFromSuperview()
        }
        pages.removeAll()
        sections = []
        allowed = nil
        CATransaction.commit()
    }

    func jump(to index: Int) {
        guard session.axis != .horizontal, let position = rail?.sectionPosition,
              index != (sections.isEmpty ? position.index : destination),
              startStrip(), sections.indices.contains(index) else { return }
        allowed = nil
        settle(to: index)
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
