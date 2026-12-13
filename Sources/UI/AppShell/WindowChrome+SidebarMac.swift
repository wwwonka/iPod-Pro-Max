#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

extension MacChrome {
    /// The sidebar's whole column: the highest ancestor of its list still as narrow as the sidebar.
    func sidebarColumn() -> NSView? {
        guard var view = sidebarAnchor else { return nil }
        while let parent = view.superview, parent.frame.width <= sidebarWidthRange.upperBound + 1 { view = parent }
        return view
    }

    /// The sidebar and the content move together, from the very first frame. Nothing waits for
    /// the app's layout: both start on the compositor at once, the content's left edge following
    /// the sidebar's right edge. The app lays the content out for the new state a few frames later;
    /// the moment that lands, the content's slide is replaced by one that begins at the same
    /// instant as the first and picks up exactly where it was, so the edge never jumps. Layers
    /// are cut at the edge of the area they live in, so nothing crosses the rail.
    /// The cut and the rim must exist from the start, not only after the first slide: waits for the
    /// sidebar's views to be built.
    func shapeAreaWhenReady(attempt: Int = 0) {
        if Self.nativeSplitMode {
            if ProcessInfo.processInfo.environment["IPPM_BENCH_SIDEBAR"] != nil {
                if let split = nativeSplit(), split.frame.width > 500 {
                    guard !benchStarted else { return }
                    benchStarted = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        split.setSidebarOpen(true, animated: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { split.benchDrag() }
                    }
                } else if attempt < 100 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                        MainActor.assumeIsolated { self?.shapeAreaWhenReady(attempt: attempt + 1) }
                    }
                }
            }
            return
        }
        // Only once the layout has settled: the column is as wide as the sidebar and its area is wider.
        if let column = sidebarColumn(), let area = column.superview,
           column.frame.width > 150, column.frame.width <= sidebarWidthRange.upperBound + 10, area.frame.width > 500, abs(area.frame.minX - CGFloat(mediaRailWidth)) < 1 {
            shapeArea(area)
            installResizeHandle(on: column)
            return
        }
        guard attempt < 100 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.shapeAreaWhenReady(attempt: attempt + 1) }
        }
    }

    /// A thin strip along the sidebar's right edge that resizes it, like the Finder's: it stops at
    /// the narrowest width, and dragged on past that point the sidebar closes at once. It lives in the
    /// area the slides share, above the list and the content, and follows the column's width.
    private func installResizeHandle(on column: NSView) {
        guard resizeHandle == nil, let area = column.superview else { return }
        let handle = SidebarResizeHandle(frame: .zero)
        area.addSubview(handle, positioned: .above, relativeTo: nil)
        resizeHandle = handle
        column.postsFrameChangedNotifications = true
        handleObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: column, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeResizeHandle() }
        }
        placeResizeHandle()
    }

    private func placeResizeHandle() {
        guard let handle = resizeHandle, let column = sidebarColumn() else { return }
        let top = CGFloat(titleBarHeight), margin = CGFloat(floatingPanelMargin)
        let area = column.superview
        let y = (area?.isFlipped ?? false) ? top : margin
        handle.frame = NSRect(x: column.frame.maxX - 4, y: y, width: 8, height: column.frame.height - top - margin)
        // Kept while a drag is under way, so the gesture can reopen what it closed.
        handle.isHidden = (!sidebarOpen || !sidebarAvailable) && !handle.tracking
        // Always the topmost sibling, whatever the app added since.
        if let area, area.subviews.last !== handle { area.addSubview(handle, positioned: .above, relativeTo: nil) }
    }

    /// Narrowest the sidebar can be dragged to. It snaps shut once its edge is dragged past half that width
    /// (`snapShutBelow`); dragged back out 16 pt further (`snapOpenAbove`) it snaps open at the narrowest
    /// width, then follows the pointer.
    private static let narrowest: Double = 128
    private static let snapShutBelow: CGFloat = 64
    private static let snapOpenAbove: CGFloat = 80

    func dragSidebarEdge(to x: CGFloat) {
        if sidebarShown {
            if x < Self.snapShutBelow { setSidebarAtOnce(open: false); applyLiveWidth(); return }
        } else {
            guard x >= Self.snapOpenAbove else { return }
            setSidebarAtOnce(open: true)
        }
        // The content needs its own minimum, so the sidebar can't take more than the window leaves.
        let areaWidth = sidebarColumn()?.superview?.bounds.width ?? 1100
        let upper = max(Self.narrowest, min(sidebarWidthRange.upperBound, Double(areaWidth) - 760 - Double(floatingPanelMargin)))
        if liveContentRight == nil { liveContentRight = contentContainer?.frame.maxX }
        liveWidth = CGFloat(min(max(Double(x), Self.narrowest), upper).rounded())
        observeLiveFrame()
        applyLiveWidth()
    }

    /// Watches the content's frame, for the app putting it back to a stale layout (or catching up).
    private func observeLiveFrame() {
        guard liveObserver == nil, let content = contentContainer else { return }
        content.postsFrameChangedNotifications = true
        liveObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: content, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.applyingLive, let live = self.liveWidth, let content = self.contentContainer else { return }
                let left = self.sidebarShown ? live : 0
                if abs(content.frame.minX - left) < 0.5, !(self.resizeHandle?.tracking ?? false) {
                    self.finishLive()  // the app's layout has caught up
                } else {
                    self.applyLiveWidth()  // a stale layout: put the drag back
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

    /// Puts the sidebar's views and the content where the drag left them. Never re-entered by the
    /// frame changes it causes itself.
    private func applyLiveWidth() {
        guard !applyingLive, let live = liveWidth, let content = contentContainer else { return }
        applyingLive = true
        defer { applyingLive = false }
        if sidebarShown { resizeSidebarViews(to: live); placeResizeHandle() }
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

    /// Descendants as wide as their parent was follow it to the new width.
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

    /// Every view of the sidebar column that is as wide as the column gets the new width.
    private func resizeSidebarViews(to width: CGFloat) {
        guard let column = sidebarColumn() else { return }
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

    /// Opens or closes the sidebar with no slide and no fade: the drag itself is the motion.
    private func setSidebarAtOnce(open: Bool) {
        guard let column = sidebarColumn() else { return }
        if !sidebarPreferencesRestored { sidebarChangedBeforeRestore = true }
        sidebarOpen = open
        slideRevision += 1
        column.layer?.removeAnimation(forKey: "sidebarSlide")
        column.isHidden = !open
        if let list = sidebarAnchor?.layer { list.removeAnimation(forKey: "sidebarFade"); list.opacity = open ? 1 : 0 }
        onSidebarChange?(open)
    }

    /// The drag is over: the app lays out once for the final width; the handle takes its place again.
    func endSidebarDrag() {
        if sidebarOpen, let width = liveWidth { onSidebarWidth?(Int(width)) }
        placeResizeHandle()
        applyLiveWidth()
        // A safety net, once: if the app never lays out (same width as before), let go of the drag.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { if !(self?.resizeHandle?.tracking ?? false) { self?.finishLive() } }
        }
    }

    /// The area both slides live in is cut to the main view's outline: its two left corners are
    /// rounded where the rail ends, whatever the sidebar and the content are doing, so the shape
    /// never changes during a slide. The band above (title bar) is left whole.
    private func shapeArea(_ area: NSView) {
        area.wantsLayer = true
        guard let layer = area.layer else { return }
        layer.masksToBounds = true
        func update() {
            let w = area.bounds.width, h = area.bounds.height
            let top = CGFloat(titleBarHeight), bottom = CGFloat(floatingPanelMargin)
            let r = CGFloat(floatingPanelRadius)
            let path = CGMutablePath()
            // y grows downward in a flipped view, upward otherwise.
            let (bandY, panelY): (CGFloat, CGFloat) = area.isFlipped ? (0, top) : (h - top, bottom)
            path.addRect(CGRect(x: 0, y: bandY, width: w, height: top))
            path.addRoundedRect(in: CGRect(x: 0, y: panelY, width: w + 2 * r, height: h - top - bottom), cornerWidth: r, cornerHeight: r)
            let mask = CAShapeLayer()
            mask.frame = area.bounds
            mask.path = path
            layer.mask = mask
        }
        update()
        // The glass rim around the whole main view, over the content and the sidebar, outside the area's cut.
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

    /// True once the sidebar's column is laid out (the same test `shapeAreaWhenReady` waits for):
    /// before that, `sidebarColumn()` can't tell the column from the window's other views.
    private func sidebarIsLaidOut() -> Bool {
        guard let column = sidebarColumn(), let area = column.superview else { return false }
        return column.frame.width > 150 && column.frame.width <= sidebarWidthRange.upperBound + 10
            && area.frame.width > 500 && abs(area.frame.minX - CGFloat(mediaRailWidth)) < 1
    }

    /// A page whose scroller runs to the panel's bottom asks for square corners (iPod Summary).
    func setSquarePanelCorners(_ on: Bool) { containerMask?.squareCorners = on }

    func installContainerMask(attempt: Int = 0) {
        guard Self.nativeSplitMode, containerMask == nil else { return }
        if let split = nativeSplit(), split.frame.width > 500 {
            containerMask = ContainerMask(split, frameRelief: chromeRelief)
            containerMask?.setFill(frameFilled ? 1 : 0, animated: false)
        } else if attempt < 40 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                MainActor.assumeIsolated { self?.installContainerMask(attempt: attempt + 1) }
            }
        }
    }

    /// Builds an isolated chrome for the opt-in native sidebar state-machine check, without
    /// installing application lifecycle hooks or changing the real window's chrome.
    static func sidebarCheckChrome(window: NSWindow) -> MacChrome {
        let chrome = MacChrome()
        chrome.window = window
        return chrome
    }

    /// Reconciles late-arriving preferences with any action the user already made.
    @discardableResult
    func restoreSidebar(open: Bool, width: Double?, onChange: @escaping (Double) -> Void) -> Bool {
        if !sidebarChangedBeforeRestore { sidebarOpen = open }
        sidebarPreferencesRestored = true
        onSidebarChange?(sidebarOpen)
        setUpSidebarPersistence(width: sidebarWidthBeforeRestore ?? width, onChange: onChange)
        if let width = sidebarWidthBeforeRestore { onChange(width); sidebarWidthBeforeRestore = nil }
        return sidebarOpen
    }

    func setUpSidebarPersistence(width: Double?, onChange: @escaping (Double) -> Void) {
        guard Self.nativeSplitMode else { return }
        pendingSidebarWidth = width
        onPersistSidebarWidth = onChange
        reconcileNativeSidebar()
    }

    /// Called by the sidebar when it joins a window. A pending setup survives slow launches.
    func sidebarHierarchyDidChange() {
        guard Self.nativeSplitMode else { return }
        reconcileNativeSidebar()
    }

    private func scheduleSidebarRetry(attempt: Int) {
        guard sidebarRetry == nil, attempt < 40 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sidebarRetry = nil
                self.reconcileNativeSidebar(attempt: attempt + 1)
            }
        }
        sidebarRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func reconcileNativeSidebar(attempt: Int = 0) {
        guard Self.nativeSplitMode else { return }
        guard let split = nativeSplit() else {
            scheduleSidebarRetry(attempt: attempt)
            return
        }
        if observedSidebarSplit !== split {
            if let observer = sidebarFrameObserver { NotificationCenter.default.removeObserver(observer) }
            observedSidebarSplit = split
            split.postsFrameChangedNotifications = true
            sidebarFrameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: split, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.pendingSidebarWidth != nil || self.sidebarRetry != nil else { return }
                    self.reconcileNativeSidebar()
                }
            }
            split.onDragEnd = { [weak self, weak split] width in
                MainActor.assumeIsolated {
                    guard let self, let split else { return }
                    if width == 0 {
                        self.splitDelegateProxy?.dividerDragEnded(in: split)
                        return
                    }
                    self.splitDelegateProxy?.widthBeforeDrag = nil
                    self.splitDelegateProxy?.inDefaultDetent = false
                    let value = Double(width.rounded())
                    self.persistedSidebarWidth = CGFloat(value)
                    if !self.sidebarPreferencesRestored { self.sidebarWidthBeforeRestore = value }
                    self.onSidebarWidth?(Int(value))
                    self.onPersistSidebarWidth?(value)
                }
            }
        }
        if split.delegate !== splitDelegateProxy, let original = split.delegate {
            let proxy = SidebarSplitDelegateProxy(target: original, chrome: self)
            splitDelegateProxy = proxy
            split.delegate = proxy
        }
        guard split.frame.width > 500, split.subviews.count > 1 else {
            scheduleSidebarRetry(attempt: attempt)
            return
        }
        sidebarRetry?.cancel()
        sidebarRetry = nil
        if let width = pendingSidebarWidth {
            pendingSidebarWidth = nil
            let clamped = CGFloat(min(max(width, Self.narrowest), sidebarWidthRange.upperBound))
            persistedSidebarWidth = clamped
            split.applySidebarWidth(clamped)
        }
        split.dividerDragEnabled = sidebarAvailable && sidebarOpen
        split.dividerTopInset = CGFloat(titleBarHeight)
        split.setSidebarOpenAtOnce(sidebarAvailable && sidebarOpen)
    }

    /// The divider was dragged past half the narrowest width and AppKit collapsed the pane: the
    /// sidebar is closed from this very moment, so nothing in the same gesture can reopen it unless
    /// the user drags back right past 64 px before releasing.
    func sidebarDidCollapseByDrag(in split: NSCustomSplitView) {
        guard sidebarOpen else { return }
        if !sidebarPreferencesRestored { sidebarChangedBeforeRestore = true }
        sidebarOpen = false
    }

    /// The user dragged back right past 64 px before releasing: mark the sidebar open again.
    func sidebarDidReopenByDrag(in split: NSCustomSplitView) {
        guard !sidebarOpen else { return }
        sidebarOpen = true
        split.dividerDragEnabled = true
        onSidebarChange?(true)
    }

    /// Once AppKit is out of its resize pass: the pane is left exactly as the toolbar button leaves
    /// it (hidden at width 0, SwiftCrossUI's sidebar width 0), the width from before the drag is
    /// what reopening restores, and the app is told.
    func finishSidebarCollapsedByDrag(in split: NSCustomSplitView, restoringWidth width: CGFloat?) {
        guard !sidebarOpen, let pane = split.subviews.first else { return }
        split.dividerDragEnabled = false
        // AppKit hides a collapsed pane but keeps its frame, and SwiftCrossUI's delegate may have
        // read the width before the pane was hidden: both would leave the sidebar's room empty.
        if pane.isHidden { pane.isHidden = false }
        split.setSidebarOpenAtOnce(false)
        if let width, width >= CGFloat(Self.narrowest) {
            persistedSidebarWidth = width
            split.applySidebarWidth(width)
            let value = Double(width.rounded())
            if !sidebarPreferencesRestored { sidebarWidthBeforeRestore = value }
            onSidebarWidth?(Int(value))
            onPersistSidebarWidth?(value)
        }
        onSidebarChange?(false)
    }

    func setSidebarAvailable(_ available: Bool, attempt: Int = 0) {
        if attempt == 0, frameFilled == available { settleFrameFill(!available) }
        if Self.nativeSplitMode {
            wantsSidebar = available
            sidebarAvailable = available
            reconcileNativeSidebar()
            return
        }
        if attempt == 0 { wantsSidebar = available }
        guard wantsSidebar == available, available != sidebarAvailable else { return }
        // Taking the sidebar away waits until it exists (an iPod can be the first page shown).
        if !available, !sidebarIsLaidOut() {
            guard attempt < 40 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                MainActor.assumeIsolated { self?.setSidebarAvailable(available, attempt: attempt + 1) }
            }
            return
        }
        // No slide either way: the column is simply there or not with the page, in the same
        // update pass as the content's new padding (the app calls this from the sidebar's own
        // update). The user's open/closed choice (`sidebarOpen`) is left alone.
        sidebarAvailable = available
        if let column = sidebarColumn() {
            column.isHidden = !(available && sidebarOpen)
            if let list = sidebarAnchor?.layer { list.removeAnimation(forKey: "sidebarFade"); list.opacity = column.isHidden ? 0 : 1 }
        }
        placeResizeHandle()
    }

    func findSidebarOutlineView(in root: NSView) -> NSOutlineView? {
        if let cached = sidebarOutlineView, cached.isDescendant(of: root) { return cached }
        var stack = [root]
        while let view = stack.popLast() {
            if let outline = view as? NSOutlineView {
                sidebarOutlineView = outline
                return outline
            }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }

    func setSidebarAnimationActive(_ active: Bool, in split: NSCustomSplitView?) {
        guard isAnimatingSidebar != active else { return }
        isAnimatingSidebar = active
        split?.dividerDragEnabled = !active && sidebarOpen
        if active, let anchor = sidebarAnchor {
            anchor.resizeSubviews(withOldSize: anchor.bounds.size)
        }
        if !active {
            while NSCursor.current == .resizeLeftRight { NSCursor.pop() }
            NSCursor.arrow.set()
            window?.resetCursorRects()
        }
        guard let pane = split?.subviews.first, let outline = findSidebarOutlineView(in: pane) else { return }
        let mode: NSLineBreakMode = active ? .byClipping : .byTruncatingTail
        let mouseInWindow = pane.window?.mouseLocationOutsideOfEventStream
        outline.enumerateAvailableRowViews { rowView, _ in
            guard let cell = rowView.view(atColumn: 0) as? NSTableCellView else { return }
            let id = cell.identifier?.rawValue
            if id == "DataCell" || id == "DeviceCell" {
                cell.textField?.lineBreakMode = mode
            } else if id == "HeaderCell" || id == "SubHeaderCell", let sidebarCell = cell as? Sidebar.SidebarCell {
                if active {
                    sidebarCell.fadePlus(to: 0, duration: 0.08)
                } else if !pane.isHidden, let mouseInWindow {
                    let visibleRect = sidebarCell.convert(sidebarCell.visibleRect, to: nil)
                    if !visibleRect.isEmpty, visibleRect.contains(mouseInWindow) {
                        sidebarCell.fadePlus(to: 1)
                    }
                }
            }
        }
    }

    @objc func toggleSidebar() {
        if Self.nativeSplitMode {
            guard sidebarAvailable, let split = nativeSplit(), split.frame.width > 500, split.subviews.count > 1 else { return }
            if !sidebarPreferencesRestored { sidebarChangedBeforeRestore = true }
            sidebarOpen.toggle()
            if sidebarOpen, let pane = split.subviews.first {
                // `applySidebarWidth` snaps the divider immediately if `isSidebarOpen` (`!pane.isHidden`)
                // is true; temporarily hiding the pane updates `openWidth` without jump-cutting a
                // running close animation.
                let wasHidden = pane.isHidden
                if !wasHidden { pane.isHidden = true }
                split.applySidebarWidth(persistedSidebarWidth)
                if !wasHidden { pane.isHidden = false }
            }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                sidebarAnimationGeneration += 1
                let generation = sidebarAnimationGeneration
                setSidebarAnimationActive(true, in: split)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self, weak split] in
                    MainActor.assumeIsolated {
                        guard let self, self.sidebarAnimationGeneration == generation else { return }
                        self.setSidebarAnimationActive(false, in: split)
                    }
                }
            }
            split.setSidebarOpen(sidebarOpen, animated: true)
            if isAnimatingSidebar {
                while NSCursor.current == .resizeLeftRight { NSCursor.pop() }
                NSCursor.arrow.set()
            }
            split.subviews.first?.layoutSubtreeIfNeeded()
            split.dividerDragEnabled = !isAnimatingSidebar && sidebarOpen
            onSidebarChange?(sidebarOpen)
            return
        }
        guard sidebarAvailable, let column = sidebarColumn() else { return }
        if !sidebarPreferencesRestored { sidebarChangedBeforeRestore = true }
        sidebarOpen.toggle()
        let opening = sidebarOpen
        slideRevision += 1
        let revision = slideRevision
        let width = column.frame.width
        column.wantsLayer = true
        if let area = column.superview { shapeArea(area) }
        installResizeHandle(on: column)
        resizeHandle?.isHidden = true  // back, once the slide has ended
        // Where both are drawn right now, in case this interrupts a slide.
        let sidebarVisual = column.isHidden ? -width : (column.layer?.presentation()?.transform.m41 ?? 0)
        let content = contentContainer
        let contentVisualX = content.map { $0.layer?.presentation()?.frame.minX ?? $0.frame.minX }
        let contentVisualShift = content?.layer?.presentation()?.transform.m41 ?? 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        column.layer?.removeAnimation(forKey: "sidebarSlide")
        content?.layer?.removeAnimation(forKey: "contentPre")
        content?.layer?.removeAnimation(forKey: "contentSlide")
        if reduceMotion { onSidebarChange?(opening); column.isHidden = !opening; placeResizeHandle(); return }
        // The app's own update (laying the content out again) comes last: the slides below are handed
        // to the compositor first, so nothing the app computes can delay their start.
        defer {
            CATransaction.flush()
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onSidebarChange?(opening) } }
        }

        let duration = ProcessInfo.processInfo.environment["IPPM_SLIDE_SECONDS"].flatMap(Double.init) ?? 0.3
        // Arriving eases out, leaving eases in.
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
        // Sidebar and content, now.
        if opening { column.isHidden = false }
        slide(column.layer, from: sidebarVisual, to: opening ? 0 : -width, key: "sidebarSlide")
        // The list fades in as the panel slides in, and out as it slides out.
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
        if let content {
            content.wantsLayer = true
            // Until the new layout lands the old one moves by the sidebar's width.
            slide(content.layer, from: contentVisualShift, to: contentVisualShift + (opening ? width : -width), key: "contentPre")
        }
        // Bounded completion only; a reversal invalidates this callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.02) { [weak self, weak column, weak content] in
            guard let self, let column, self.slideRevision == revision else { return }
            column.layer?.removeAnimation(forKey: "sidebarSlide")
            content?.layer?.removeAnimation(forKey: "contentPre")
            content?.layer?.removeAnimation(forKey: "contentSlide")
            // Hidden, a closed sidebar neither draws nor catches clicks meant for the main view.
            if !opening { column.isHidden = true }
            self.placeResizeHandle()
        }
        // The layout landing: delivered synchronously from inside the app's layout pass.
        guard let content, let contentVisualX else { return }
        content.postsFrameChangedNotifications = true
        var token: NSObjectProtocol?
        func finish() { if let token { NotificationCenter.default.removeObserver(token) }; token = nil }
        token = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: content, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.slideRevision == revision else { return finish() }
                // The size may change before the origin does: wait for the move itself.
                let delta = contentVisualX - content.frame.minX
                guard abs(delta) > 0.5 else { return }
                finish()
                content.layer?.removeAnimation(forKey: "contentPre")
                slide(content.layer, from: delta, to: 0, key: "contentSlide", begin: startTime)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { MainActor.assumeIsolated { finish() } }
    }
}
#endif
