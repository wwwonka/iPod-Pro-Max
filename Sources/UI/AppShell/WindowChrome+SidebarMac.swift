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

    func sidebarColumn() -> NSView? {
        legacySidebar.sidebarColumn(anchor: sidebarAnchor)
    }

    func shapeAreaWhenReady(attempt: Int = 0) {
        if Self.nativeSplitMode {
            if ProcessInfo.processInfo.environment["IPPM_BENCH_SIDEBAR"] != nil {
                if let split = nativeSplit(), split.frame.width > WindowChromeMetrics.minSplitWidth {
                    guard !benchStarted else { return }
                    benchStarted = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        split.setSidebarOpen(true, animated: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { split.benchDrag() }
                    }
                } else if attempt < WindowChromeMetrics.legacyReadyMaxAttempts {
                    DispatchQueue.main.asyncAfter(deadline: .now() + WindowChromeMetrics.legacyReadyRetryDelay) { [weak self] in
                        MainActor.assumeIsolated { self?.shapeAreaWhenReady(attempt: attempt + 1) }
                    }
                }
            }
            return
        }
        legacySidebar.shapeAreaWhenReady(
            anchor: { [weak self] in self?.sidebarAnchor },
            isSidebarOpen: { [weak self] in self?.sidebar.isOpen ?? true },
            isSidebarAvailable: { [weak self] in self?.sidebar.isAvailable ?? true },
            attempt: attempt
        )
    }

    func dragSidebarEdge(to x: CGFloat) {
        legacySidebar.dragEdge(
            to: x,
            state: &sidebar,
            isSidebarShown: { [weak self] in self?.sidebar.isShown ?? false },
            sidebarAnchor: sidebarAnchor,
            contentContainer: { [weak self] in self?.contentContainer },
            onSidebarChange: onSidebarChange
        )
    }

    func endSidebarDrag() {
        legacySidebar.endDrag(
            state: sidebar,
            sidebarAnchor: sidebarAnchor,
            contentContainer: { [weak self] in self?.contentContainer },
            onSidebarWidth: onSidebarWidth
        )
    }

    /// A page whose scroller runs to the panel's bottom asks for square corners (iPod Summary).
    func setSquarePanelCorners(_ on: Bool) { containerMask?.squareCorners = on }

    func installContainerMask(attempt: Int = 0) {
        guard Self.nativeSplitMode, containerMask == nil else { return }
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
        guard Self.nativeSplitMode else { return }
        sidebar.beginPersistence(width: width)
        onPersistSidebarWidth = onChange
        reconcileNativeSidebar()
    }

    /// Called by the sidebar when it joins a window. A pending setup survives slow launches.
    func sidebarHierarchyDidChange() {
        guard Self.nativeSplitMode else { return }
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

    func setSidebarAvailable(_ available: Bool, attempt: Int = 0) {
        if attempt == 0, frameFilled == available { settleFrameFill(!available) }
        if Self.nativeSplitMode {
            sidebar.wantsAvailable = available
            sidebar.isAvailable = available
            reconcileNativeSidebar()
            return
        }
        legacySidebar.setAvailable(
            available,
            state: &sidebar,
            sidebarAnchor: { [weak self] in self?.sidebarAnchor },
            retry: { [weak self] nextAttempt in self?.setSidebarAvailable(available, attempt: nextAttempt) },
            attempt: attempt
        )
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
        if Self.nativeSplitMode {
            guard sidebar.isAvailable, let split = nativeSplit(),
                  split.frame.width > WindowChromeMetrics.minSplitWidth, split.subviews.count > 1 else { return }
            let open = sidebar.toggle()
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
            return
        }
        legacySidebar.toggle(
            state: &sidebar,
            sidebarAnchor: sidebarAnchor,
            contentContainer: contentContainer,
            onSidebarChange: onSidebarChange
        )
    }
}
#endif
