import AppLogic
#if canImport(AppKitBackend)
    import AppKit
    import MacTheme

    /// How a list placed at `view` meets the toolbar: `extend` is how far its scroll view must grow
    /// upward to reach the window's top, `inset` the content inset that keeps its first row below the
    /// bar at rest. Both zero for a list that starts lower than the bar (under a header).
    @MainActor func toolbarReach(of view: NSView) -> (extend: CGFloat, inset: CGFloat) {
        guard let content = view.window?.contentView, !view.bounds.isEmpty else { return (0, 0) }
        let top = view.convert(view.bounds, to: nil).maxY
        let windowTop = content.convert(content.bounds, to: nil).maxY
        let barBottom = windowTop - CGFloat(titleBarHeight)
        guard top >= barBottom - 1 else { return (0, 0) }
        return (max(0, windowTop - top), CGFloat(titleBarHeight))
    }

    /// Runs `action` after each window resize (and leaving full screen): a view's distance to the
    /// toolbar changes then even when its own frame doesn't. Replaces the previous observation.
    @MainActor func watchWindowGeometry(of view: NSView, _ action: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
        guard let window = view.window else { return nil }
        return NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { DispatchQueue.main.async { action() } }
        }
    }

    /// Holds a list's scroll view and, when the list starts right under the toolbar, lets it reach up
    /// behind the bar with a matching content inset: at rest nothing moves, and rows scrolled (or
    /// stretched by the rubber band) past the top slide beneath the toolbar's blur, as in Safari.
    /// Lists that start lower (under a header) stay as they are.
    final class UnderToolbarHost: NSView {
        let scroll: NSScrollView
        private var extra: CGFloat = -1
        /// Resting breathing room for master lists, while retaining the toolbar overscroll reach.
        var restingTopPadding: CGFloat = 0
        /// Optional frosted bar pinned immediately below the toolbar, above the scroll view's resting content.
        var headerBar: NSView? {
            didSet {
                guard oldValue !== headerBar else { return }
                oldValue?.removeFromSuperview()
                if let headerBar { addSubview(headerBar, positioned: .above, relativeTo: scroll) }
                needsLayout = true
                place()
            }
        }
        var headerBarHeight: CGFloat = 0 {
            didSet {
                guard oldValue != headerBarHeight else { return }
                needsLayout = true
                place()
            }
        }
        /// What the list says when it has nothing, below the bar so that its controls stay usable.
        var emptyCover: NSView? {
            didSet {
                guard oldValue !== emptyCover else { return }
                oldValue?.removeFromSuperview()
                if let emptyCover { addSubview(emptyCover, positioned: .above, relativeTo: scroll) }
                place()
            }
        }
        /// Told, when placing the bar, whether the list starts at the top of the panel, under the toolbar.
        var onPlaceHeader: ((Bool) -> Void)?
        /// A page shown over the list (an Album page): it gets the list's frame and the inset below the bar,
        /// which stays above it so its Back chevron and `Filter` remain reachable on the second page.
        var overlay: NSView? {
            didSet {
                if let overlay, let headerBar, overlay.superview === self {
                    addSubview(headerBar, positioned: .above, relativeTo: overlay)
                }
                place()
            }
        }
        var onPlaceOverlay: ((NSView, CGFloat) -> Void)?

        init(_ scroll: NSScrollView) {
            self.scroll = scroll
            super.init(frame: .zero)
            clipsToBounds = false
            scroll.automaticallyAdjustsContentInsets = false
            ContentReflectionView.register(scroll)
            addSubview(scroll)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layout() { super.layout(); place() }
        override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); place() }
        override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); place() }
        private var resizeObserver: NSObjectProtocol?

        deinit { if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let resizeObserver = resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
            resizeObserver = watchWindowGeometry(of: self) { [weak self] in self?.place() }
            place()
        }
        /// Placed lower or higher by its ancestors (a header appearing above it) without being resized.
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); needsLayout = true }

        /// Called on each update: the list may have moved (a header shown above it) without resizing.
        func refresh() { DispatchQueue.main.async { [weak self] in self?.place() } }

        private func place() {
            let reach = toolbarReach(of: self)
            if reach.extend > 0 {
                // SwiftCrossUI's cornerRadius(0) still clips. Let a toolbar-adjacent list
                // overflow those square wrappers, retaining rounded and explicit masks.
                var ancestor = superview
                while let view = ancestor, let content = window?.contentView, view !== content {
                    if view.clipsToBounds, view.layer?.cornerRadius == 0, view.layer?.mask == nil {
                        view.clipsToBounds = false
                    }
                    if view.convert(view.bounds, to: nil).maxY >= content.convert(content.bounds, to: nil).maxY { break }
                    ancestor = view.superview
                }
            }
            let frame = NSRect(x: 0, y: isFlipped ? -reach.extend : 0, width: bounds.width, height: bounds.height + reach.extend)
            if scroll.frame != frame { scroll.frame = frame }
            let barHeight = (headerBar != nil && !(headerBar?.isHidden ?? true)) ? headerBarHeight : 0
            if let headerBar, barHeight > 0 {
                let barY = isFlipped ? reach.inset : bounds.height + reach.extend - reach.inset - barHeight
                let barFrame = NSRect(x: 0, y: barY, width: bounds.width, height: barHeight)
                if headerBar.frame != barFrame { headerBar.frame = barFrame }
            }
            onPlaceHeader?(reach.inset > 0)
            if let emptyCover {
                // A table's own header can hold the controls: the cover starts below it.
                let below = reach.inset + barHeight + ((scroll.documentView as? NSTableView)?.headerView?.frame.height ?? 0)
                let coverFrame = NSRect(x: 0, y: isFlipped ? below - reach.extend : 0, width: bounds.width,
                                        height: max(0, bounds.height + reach.extend - below))
                if emptyCover.frame != coverFrame { emptyCover.frame = coverFrame }
            }
            defer {
                if let overlay {
                    if overlay.frame != frame { overlay.frame = frame }
                    onPlaceOverlay?(overlay, max(0, scroll.contentInsets.top))
                }
                ContentReflectionView.refreshToolbarMask()
                FloatingScroller.attach(to: scroll)
            }
            let contentTop = reach.inset + restingTopPadding + barHeight
            guard contentTop != extra else { return }
            let initialPlacement = extra < 0
            extra = contentTop
            let wasAtTop = initialPlacement || scroll.contentView.bounds.minY <= -scroll.contentView.contentInsets.top + 0.5
            scroll.contentInsets = NSEdgeInsets(top: contentTop, left: 0, bottom: 0, right: 0)
            scroll.scrollerInsets = .init() // contentInsets already offsets the scroller below the toolbar.
            // Keep a list that was at its top at its top, now below the bar (and any table header).
            if wasAtTop, scroll.documentView?.isFlipped ?? true {
                scroll.tile()
                scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: -scroll.contentView.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }
    #if APP_CHECKS
    @MainActor func checkToolbarScrollerGeometry() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 2000))
        let host = UnderToolbarHost(scroll)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let window = NSWindow(contentRect: root.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = root
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600 - CGFloat(titleBarHeight))
        root.addSubview(host)
        host.layoutSubtreeIfNeeded()
        scroll.tile()
        precondition(scroll.contentInsets.top == CGFloat(titleBarHeight))
        precondition(abs((scroll.verticalScroller?.frame.minY ?? -1) - CGFloat(titleBarHeight)) < 0.5,
                     "The scrollbar must start immediately below the toolbar, with no doubled inset")
        let page = AlbumPageView(frame: scroll.frame)
        page.topInset = scroll.contentInsets.top
        host.addSubview(page)
        host.overlay = page
        page.layoutSubtreeIfNeeded()
        page.scroll.scrollerStyle = .legacy
        page.scroll.tile()
        precondition(abs((page.scroll.verticalScroller?.frame.minY ?? -1) - page.topInset - CGFloat(ScrollerTrackStyle.topBand)) < 0.5,
                     "The Album scrollbar must start under the top band below the toolbar")
        window.orderOut(nil)
        log("PASS: list/grid and Album scrollbars begin immediately below the toolbar")
    }
    #endif
#endif
