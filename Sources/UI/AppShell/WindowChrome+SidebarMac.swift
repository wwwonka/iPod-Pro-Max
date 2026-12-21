#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

extension MacChrome {
    /// Builds an isolated chrome for the opt-in native sidebar state-machine check, without
    /// installing application lifecycle hooks or changing the real window's chrome.
    static func sidebarCheckChrome(window: NSWindow) -> MacChrome {
        let chrome = MacChrome()
        chrome.window = window
        return chrome
    }

    /// The sidebar's column view, used by `WindowChrome+PageFillMac` to fade it with the page fill.
    func sidebarColumn() -> NSView? {
        guard var view = sidebarAnchor else { return nil }
        while let parent = view.superview, parent.frame.width <= sidebarWidthRange.upperBound + 1 { view = parent }
        return view
    }

    func benchSidebarWhenReady(attempt: Int = 0) {
        guard ProcessInfo.processInfo.environment["IPPM_BENCH_SIDEBAR"] != nil else { return }
        if let split = nativeSplit(), split.frame.width > WindowChromeMetrics.minSplitWidth {
            guard !benchStarted else { return }
            benchStarted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                split.setSidebarOpen(true, animated: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { split.benchDrag() }
            }
        } else if attempt < WindowChromeMetrics.benchMaxAttempts {
            DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.benchRetryDelay) { [weak self] in
                MainActor.assumeIsolated { self?.benchSidebarWhenReady(attempt: attempt + 1) }
            }
        }
    }

    /// A page whose scroller runs to the panel's bottom asks for square corners (iPod Summary).
    func setSquarePanelCorners(_ on: Bool) { containerMask?.squareCorners = on }

    func installContainerMask(attempt: Int = 0) {
        guard containerMask == nil else { return }
        if let split = nativeSplit(), split.frame.width > WindowChromeMetrics.minSplitWidth {
            containerMask = ContainerMask(split, frameRelief: chromeRelief)
            containerMask?.setFill(frameFilled ? 1 : 0, animated: false)
        } else if attempt < WindowChromeMetrics.sidebarMaxRetries {
            DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.sidebarRetryDelay) { [weak self] in
                MainActor.assumeIsolated { self?.installContainerMask(attempt: attempt + 1) }
            }
        }
    }

    /// Reconciles late-arriving preferences with any action the user already made.
    @discardableResult
    func restoreSidebar(open: Bool, width: Double?, onChange: @escaping (Double) -> Void) -> Bool {
        let result = sidebar.restore(open: open, width: width)
        onSidebarChange?(result.isOpen)
        setUpSidebarPersistence(width: result.initialWidth, onChange: onChange)
        if let flush = result.flushWidth { onChange(flush) }
        return result.isOpen
    }

    func setUpSidebarPersistence(width: Double?, onChange: @escaping (Double) -> Void) {
        sidebar.beginPersistence(width: width)
        onPersistSidebarWidth = onChange
        reconcileNativeSidebar()
    }

    /// Called by the sidebar when it joins a window. A pending setup survives slow launches.
    func sidebarHierarchyDidChange() {
        reconcileNativeSidebar()
    }

    private func scheduleSidebarRetry(attempt: Int) {
        guard sidebarRetry == nil, attempt < WindowChromeMetrics.sidebarMaxRetries else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sidebarRetry = nil
                self.reconcileNativeSidebar(attempt: attempt + 1)
            }
        }
        sidebarRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.sidebarRetryDelay, execute: work)
    }

    private func reconcileNativeSidebar(attempt: Int = 0) {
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
                    guard let self, self.sidebar.pendingWidth != nil || self.sidebarRetry != nil else { return }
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
                    let value = self.sidebar.recordDragWidth(Double(width))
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
        guard split.frame.width > WindowChromeMetrics.minSplitWidth, split.subviews.count > 1 else {
            scheduleSidebarRetry(attempt: attempt)
            return
        }
        sidebarRetry?.cancel()
        sidebarRetry = nil
        if let clamped = sidebar.takePendingClampedWidth(maxWidth: sidebarWidthRange.upperBound) {
            split.applySidebarWidth(CGFloat(clamped))
        }
        split.dividerDragEnabled = sidebar.isShown
        split.dividerTopInset = CGFloat(titleBarHeight)
        split.setSidebarOpenAtOnce(sidebar.isShown)
    }

    func sidebarDidCollapseByDrag(in split: NSCustomSplitView) {
        SectionTitleRollMac.cancel()
        sidebar.collapseByDrag()
    }

    func sidebarDidReopenByDrag(in split: NSCustomSplitView) {
        guard sidebar.reopenByDrag() else { return }
        split.dividerDragEnabled = true
        onSidebarChange?(true)
    }

    func finishSidebarCollapsedByDrag(in split: NSCustomSplitView, restoringWidth width: CGFloat?) {
        guard !sidebar.isOpen, let pane = split.subviews.first else { return }
        split.dividerDragEnabled = false
        // AppKit hides a collapsed pane but keeps its frame, and SwiftCrossUI's delegate may have
        // read the width before the pane was hidden: both would leave the sidebar's room empty.
        if pane.isHidden { pane.isHidden = false }
        split.setSidebarOpenAtOnce(false)
        if let value = sidebar.finishCollapsedByDrag(restoringWidth: width.map(Double.init)) {
            split.applySidebarWidth(CGFloat(value))
            onSidebarWidth?(Int(value))
            onPersistSidebarWidth?(value)
        }
        onSidebarChange?(false)
    }

    func setSidebarAvailable(_ available: Bool) {
        if frameFilled == available { settleFrameFill(!available) }
        sidebar.isAvailable = available
        reconcileNativeSidebar()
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
        split?.dividerDragEnabled = !active && sidebar.isOpen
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
                    sidebarCell.fadePlus(to: 0, duration: WindowChromeMetrics.sidebarPlusFadeOutDuration)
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
        guard sidebar.isAvailable, let split = nativeSplit(),
              split.frame.width > WindowChromeMetrics.minSplitWidth, split.subviews.count > 1 else { return }
        let open = sidebar.toggle()
        SectionTitleRollMac.cancel()
        if open, let pane = split.subviews.first {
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
            DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.sidebarAnimationDuration) { [weak self, weak split] in
                MainActor.assumeIsolated {
                    guard let self, self.sidebarAnimationGeneration == generation else { return }
                    self.setSidebarAnimationActive(false, in: split)
                }
            }
        }
        split.setSidebarOpen(open, animated: true)
        if isAnimatingSidebar {
            while NSCursor.current == .resizeLeftRight { NSCursor.pop() }
            NSCursor.arrow.set()
        }
        split.subviews.first?.layoutSubtreeIfNeeded()
        split.dividerDragEnabled = !isAnimatingSidebar && open
        onSidebarChange?(open)
    }
}
#endif
