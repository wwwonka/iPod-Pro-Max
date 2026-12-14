#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import MacTheme

/// Owns the `IPPM_LEGACY_SPLIT=1` overlay sidebar's resize handle, live drag frames, area mask,
/// panel rim, and Core Animation slide state.
@MainActor
final class LegacySidebarOverlay {
    private var resizeHandle: SidebarResizeHandle?
    private var handleObserver: NSObjectProtocol?
    private var liveWidth: CGFloat?
    private var liveContentRight: CGFloat?
    private var liveObserver: NSObjectProtocol?
    private var applyingLive = false
    private var areaObserver: NSObjectProtocol?
    private var rim: PanelRim?
    private var slideRevision = 0

    /// The sidebar's whole column: the highest ancestor of its list still as narrow as the sidebar.
    func sidebarColumn(anchor: NSView?) -> NSView? {
        guard var view = anchor else { return nil }
        while let parent = view.superview, parent.frame.width <= sidebarWidthRange.upperBound + 1 { view = parent }
        return view
    }

    func shapeAreaWhenReady(
        anchor: @escaping () -> NSView?,
        isSidebarOpen: @escaping () -> Bool,
        isSidebarAvailable: @escaping () -> Bool,
        attempt: Int = 0
    ) {
        if let column = sidebarColumn(anchor: anchor()), let area = column.superview,
           isColumnLaidOut(column, in: area) {
            shapeArea(area)
            installResizeHandle(on: column, anchor: anchor, isSidebarOpen: isSidebarOpen, isSidebarAvailable: isSidebarAvailable)
            return
        }
        guard attempt < WindowChromeMetrics.legacyReadyMaxAttempts else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.legacyReadyRetryDelay) { [weak self] in
            MainActor.assumeIsolated {
                self?.shapeAreaWhenReady(anchor: anchor, isSidebarOpen: isSidebarOpen,
                                         isSidebarAvailable: isSidebarAvailable, attempt: attempt + 1)
            }
        }
    }

    func dragEdge(
        to x: CGFloat,
        state: inout SidebarChromeState,
        isSidebarShown: @escaping () -> Bool,
        sidebarAnchor: NSView?,
        contentContainer: @escaping () -> NSView?,
        onSidebarChange: ((Bool) -> Void)?
    ) {
        if state.isShown {
            if Double(x) < SidebarChromeState.snapShutBelow {
                setSidebarAtOnce(open: false, state: &state, sidebarAnchor: sidebarAnchor, onSidebarChange: onSidebarChange)
                applyLiveWidth(sidebarShown: state.isShown, sidebarAnchor: sidebarAnchor, contentContainer: contentContainer)
                return
            }
        } else {
            guard Double(x) >= SidebarChromeState.snapOpenAbove else { return }
            setSidebarAtOnce(open: true, state: &state, sidebarAnchor: sidebarAnchor, onSidebarChange: onSidebarChange)
        }
        let areaWidth = (sidebarColumn(anchor: sidebarAnchor)?.superview?.bounds.width).map(Double.init)
            ?? WindowChromeMetrics.legacyFallbackAreaWidth
        if liveContentRight == nil { liveContentRight = contentContainer()?.frame.maxX }
        liveWidth = SidebarChromeState.clampLegacyDragWidth(
            Double(x),
            areaWidth: areaWidth,
            maxWidth: sidebarWidthRange.upperBound,
            panelMargin: Double(floatingPanelMargin)
        )
        observeLiveFrame(sidebarShown: isSidebarShown, sidebarAnchor: { [weak sidebarAnchor] in sidebarAnchor }, contentContainer: contentContainer)
        applyLiveWidth(sidebarShown: state.isShown, sidebarAnchor: sidebarAnchor, contentContainer: contentContainer)
    }

    func endDrag(
        state: SidebarChromeState,
        sidebarAnchor: NSView?,
        contentContainer: @escaping () -> NSView?,
        onSidebarWidth: ((Int) -> Void)?
    ) {
        if state.isOpen, let width = liveWidth { onSidebarWidth?(Int(width)) }
        placeResizeHandle(sidebarAnchor: sidebarAnchor, isSidebarOpen: state.isOpen, isSidebarAvailable: state.isAvailable)
        applyLiveWidth(sidebarShown: state.isShown, sidebarAnchor: sidebarAnchor, contentContainer: contentContainer)
        DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.legacyDragFinishSafetyDelay) { [weak self] in
            MainActor.assumeIsolated { if !(self?.resizeHandle?.tracking ?? false) { self?.finishLive() } }
        }
    }

    func setAvailable(
        _ available: Bool,
        state: inout SidebarChromeState,
        sidebarAnchor: @escaping () -> NSView?,
        retry: @escaping (Int) -> Void,
        attempt: Int = 0
    ) {
        if attempt == 0 { state.wantsAvailable = available }
        guard state.wantsAvailable == available, available != state.isAvailable else { return }
        if !available, !isLaidOut(anchor: sidebarAnchor()) {
            guard attempt < WindowChromeMetrics.sidebarMaxRetries else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.sidebarRetryDelay) {
                MainActor.assumeIsolated { retry(attempt + 1) }
            }
            return
        }
        state.isAvailable = available
        if let column = sidebarColumn(anchor: sidebarAnchor()) {
            column.isHidden = !(available && state.isOpen)
            if let list = sidebarAnchor()?.layer {
                list.removeAnimation(forKey: "sidebarFade")
                list.opacity = column.isHidden ? 0 : 1
            }
        }
        placeResizeHandle(sidebarAnchor: sidebarAnchor(), isSidebarOpen: state.isOpen, isSidebarAvailable: state.isAvailable)
    }

    func toggle(
        state: inout SidebarChromeState,
        sidebarAnchor: NSView?,
        contentContainer: NSView?,
        onSidebarChange: ((Bool) -> Void)?
    ) {
        guard state.isAvailable, let column = sidebarColumn(anchor: sidebarAnchor) else { return }
        let opening = state.toggle()
        slideRevision += 1
        let revision = slideRevision
        let width = column.frame.width
        column.wantsLayer = true
        if let area = column.superview { shapeArea(area) }
        installResizeHandle(on: column, anchor: { [weak sidebarAnchor] in sidebarAnchor },
                            isSidebarOpen: { [weak column] in column.map { !$0.isHidden } ?? opening },
                            isSidebarAvailable: { true })
        resizeHandle?.isHidden = true

        let sidebarVisual = column.isHidden ? -width : (column.layer?.presentation()?.transform.m41 ?? 0)
        let contentVisualX = contentContainer.map { $0.layer?.presentation()?.frame.minX ?? $0.frame.minX }
        let contentVisualShift = contentContainer?.layer?.presentation()?.transform.m41 ?? 0
        column.layer?.removeAnimation(forKey: "sidebarSlide")
        contentContainer?.layer?.removeAnimation(forKey: "contentPre")
        contentContainer?.layer?.removeAnimation(forKey: "contentSlide")

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            onSidebarChange?(opening)
            column.isHidden = !opening
            placeResizeHandle(sidebarAnchor: sidebarAnchor, isSidebarOpen: opening, isSidebarAvailable: state.isAvailable)
            return
        }
        defer {
            CATransaction.flush()
            DispatchQueue.main.async { MainActor.assumeIsolated { onSidebarChange?(opening) } }
        }

        let duration = ProcessInfo.processInfo.environment["IPPM_SLIDE_SECONDS"].flatMap(Double.init) ?? WindowChromeMetrics.legacySlideDuration
        let easing = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
        let startTime = CACurrentMediaTime()
        func slide(_ layer: CALayer?, from: CGFloat, to: CGFloat, key: String, begin: CFTimeInterval? = nil) {
            guard let layer else { return }
            let animation = CABasicAnimation(keyPath: "transform.translation.x")
            animation.fromValue = from; animation.toValue = to
            animation.duration = duration; animation.timingFunction = easing
            animation.fillMode = .both; animation.isRemovedOnCompletion = false
            if let begin { animation.beginTime = layer.convertTime(begin, from: nil) }
            layer.add(animation, forKey: key)
        }
        if opening { column.isHidden = false }
        slide(column.layer, from: sidebarVisual, to: opening ? 0 : -width, key: "sidebarSlide")
        if let list = sidebarAnchor {
            list.wantsLayer = true
            if let layer = list.layer {
                let target: Float = opening ? 1 : 0
                let from = layer.presentation()?.opacity ?? layer.opacity
                layer.removeAnimation(forKey: "sidebarFade")
                layer.opacity = target
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = from; fade.toValue = target
                fade.duration = duration; fade.timingFunction = easing
                layer.add(fade, forKey: "sidebarFade")
            }
        }
        if let contentContainer {
            contentContainer.wantsLayer = true
            slide(contentContainer.layer, from: contentVisualShift,
                  to: contentVisualShift + (opening ? width : -width), key: "contentPre")
        }
        let available = state.isAvailable
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + WindowChromeMetrics.legacySlideCompletionPad) { [weak self, weak column, weak contentContainer, weak sidebarAnchor] in
            guard let self, let column, self.slideRevision == revision else { return }
            column.layer?.removeAnimation(forKey: "sidebarSlide")
            contentContainer?.layer?.removeAnimation(forKey: "contentPre")
            contentContainer?.layer?.removeAnimation(forKey: "contentSlide")
            if !opening { column.isHidden = true }
            self.placeResizeHandle(sidebarAnchor: sidebarAnchor, isSidebarOpen: opening, isSidebarAvailable: available)
        }
        guard let contentContainer, let contentVisualX else { return }
        contentContainer.postsFrameChangedNotifications = true
        var token: NSObjectProtocol?
        func finish() { if let token { NotificationCenter.default.removeObserver(token) }; token = nil }
        token = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: contentContainer, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.slideRevision == revision else { return finish() }
                let delta = contentVisualX - contentContainer.frame.minX
                guard abs(delta) > 0.5 else { return }
                finish()
                contentContainer.layer?.removeAnimation(forKey: "contentPre")
                slide(contentContainer.layer, from: delta, to: 0, key: "contentSlide", begin: startTime)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + WindowChromeMetrics.legacyLayoutObserverTimeout) {
            MainActor.assumeIsolated { finish() }
        }
    }

    // MARK: Private Helpers

    private func isLaidOut(anchor: NSView?) -> Bool {
        guard let column = sidebarColumn(anchor: anchor), let area = column.superview else { return false }
        return isColumnLaidOut(column, in: area)
    }

    private func isColumnLaidOut(_ column: NSView, in area: NSView) -> Bool {
        column.frame.width > WindowChromeMetrics.legacyMinColumnWidth
            && column.frame.width <= sidebarWidthRange.upperBound + 10
            && area.frame.width > WindowChromeMetrics.minSplitWidth
            && abs(area.frame.minX - CGFloat(mediaRailWidth)) < 1
    }

    private func installResizeHandle(
        on column: NSView,
        anchor: @escaping () -> NSView?,
        isSidebarOpen: @escaping () -> Bool,
        isSidebarAvailable: @escaping () -> Bool
    ) {
        guard resizeHandle == nil, let area = column.superview else { return }
        let handle = SidebarResizeHandle(frame: .zero)
        area.addSubview(handle, positioned: .above, relativeTo: nil)
        resizeHandle = handle
        column.postsFrameChangedNotifications = true
        handleObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: column, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.placeResizeHandle(sidebarAnchor: anchor(), isSidebarOpen: isSidebarOpen(), isSidebarAvailable: isSidebarAvailable())
            }
        }
        placeResizeHandle(sidebarAnchor: anchor(), isSidebarOpen: isSidebarOpen(), isSidebarAvailable: isSidebarAvailable())
    }

    private func placeResizeHandle(sidebarAnchor: NSView?, isSidebarOpen: Bool, isSidebarAvailable: Bool) {
        guard let handle = resizeHandle, let column = sidebarColumn(anchor: sidebarAnchor) else { return }
        let top = CGFloat(titleBarHeight), margin = CGFloat(floatingPanelMargin)
        let area = column.superview
        let y = (area?.isFlipped ?? false) ? top : margin
        let w = WindowChromeMetrics.legacyHandleWidth
        handle.frame = NSRect(x: column.frame.maxX - w / 2, y: y, width: w, height: column.frame.height - top - margin)
        handle.isHidden = (!isSidebarOpen || !isSidebarAvailable) && !handle.tracking
        if let area, area.subviews.last !== handle { area.addSubview(handle, positioned: .above, relativeTo: nil) }
    }

    private func observeLiveFrame(
        sidebarShown: @escaping () -> Bool,
        sidebarAnchor: @escaping () -> NSView?,
        contentContainer: @escaping () -> NSView?
    ) {
        guard liveObserver == nil, let content = contentContainer() else { return }
        content.postsFrameChangedNotifications = true
        liveObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: content, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.applyingLive, let live = self.liveWidth, let content = contentContainer() else { return }
                let left = sidebarShown() ? live : 0
                if abs(content.frame.minX - left) < 0.5, !(self.resizeHandle?.tracking ?? false) {
                    self.finishLive()
                } else {
                    self.applyLiveWidth(sidebarShown: sidebarShown(), sidebarAnchor: sidebarAnchor(), contentContainer: contentContainer)
                }
            }
        }
    }

    private func finishLive() {
        liveWidth = nil
        liveContentRight = nil
        if let observer = liveObserver { NotificationCenter.default.removeObserver(observer) }
        liveObserver = nil
    }

    private func applyLiveWidth(sidebarShown: Bool, sidebarAnchor: NSView?, contentContainer: () -> NSView?) {
        guard !applyingLive, let live = liveWidth, let content = contentContainer() else { return }
        applyingLive = true
        defer { applyingLive = false }
        if sidebarShown {
            resizeSidebarViews(to: live, anchor: sidebarAnchor)
            placeResizeHandle(sidebarAnchor: sidebarAnchor, isSidebarOpen: true, isSidebarAvailable: true)
        }
        let left = sidebarShown ? live : 0
        let right = liveContentRight ?? content.frame.maxX
        let target = NSRect(x: left, y: content.frame.minY, width: max(right - left, 1), height: content.frame.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.layer?.setAffineTransform(.identity)
        if abs(content.frame.minX - target.minX) >= 0.5 || abs(content.frame.width - target.width) >= 0.5 {
            let old = content.frame.width
            content.frame = target
            resizeWidth(of: content, from: old, to: target.width)
        }
        CATransaction.commit()
    }

    private func resizeWidth(of view: NSView, from oldWidth: CGFloat, to width: CGFloat) {
        for sub in view.subviews {
            let subOld = sub.frame.width
            guard abs(subOld - oldWidth) < 1.5 else { continue }
            var frame = sub.frame
            frame.size.width = width
            sub.frame = frame
            resizeWidth(of: sub, from: subOld, to: width)
        }
    }

    private func resizeSidebarViews(to width: CGFloat, anchor: NSView?) {
        guard let column = sidebarColumn(anchor: anchor) else { return }
        let old = column.frame.width
        func resize(_ view: NSView, from oldWidth: CGFloat) {
            for sub in view.subviews where sub !== resizeHandle {
                let subOld = sub.frame.width
                guard abs(subOld - oldWidth) < 1.5 || abs(subOld - width) < 0.5 else { continue }
                if abs(subOld - width) >= 0.5 {
                    var frame = sub.frame
                    frame.size.width = width
                    sub.frame = frame
                }
                resize(sub, from: subOld)
            }
        }
        resize(column, from: old)
        if abs(old - width) >= 0.5 {
            var frame = column.frame
            frame.size.width = width
            column.frame = frame
        }
    }

    private func setSidebarAtOnce(
        open: Bool,
        state: inout SidebarChromeState,
        sidebarAnchor: NSView?,
        onSidebarChange: ((Bool) -> Void)?
    ) {
        guard let column = sidebarColumn(anchor: sidebarAnchor) else { return }
        state.setAtOnce(open: open)
        slideRevision += 1
        column.layer?.removeAnimation(forKey: "sidebarSlide")
        column.isHidden = !open
        if let list = sidebarAnchor?.layer {
            list.removeAnimation(forKey: "sidebarFade")
            list.opacity = open ? 1 : 0
        }
        onSidebarChange?(open)
    }

    private func shapeArea(_ area: NSView) {
        area.wantsLayer = true
        guard let layer = area.layer else { return }
        layer.masksToBounds = true
        func update() {
            let w = area.bounds.width, h = area.bounds.height
            let top = CGFloat(titleBarHeight), bottom = CGFloat(floatingPanelMargin), r = CGFloat(floatingPanelRadius)
            let path = CGMutablePath()
            let (bandY, panelY): (CGFloat, CGFloat) = area.isFlipped ? (0, top) : (h - top, bottom)
            path.addRect(CGRect(x: 0, y: bandY, width: w, height: top))
            path.addRoundedRect(in: CGRect(x: 0, y: panelY, width: w + 2 * r, height: h - top - bottom), cornerWidth: r, cornerHeight: r)
            let mask = CAShapeLayer()
            mask.frame = area.bounds
            mask.path = path
            layer.mask = mask
        }
        update()
        if rim == nil, let host = area.superview {
            let line = PanelRim()
            line.areaIsFlipped = area.isFlipped
            rim = line
            host.addSubview(line, positioned: .above, relativeTo: area)
        }
        func placeRim() { rim?.frame = area.frame; rim?.needsDisplay = true }
        placeRim()
        if areaObserver == nil {
            area.postsFrameChangedNotifications = true
            areaObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: area, queue: .main) { _ in
                MainActor.assumeIsolated { update(); placeRim() }
            }
        }
    }
}
#endif
