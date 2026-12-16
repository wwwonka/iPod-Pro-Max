#if canImport(AppKitBackend)
import AppKit

/// Keeps AppKit's scroller interaction/autohide above the pane's rounded content mask.
/// The original scroll view still owns document geometry, wheel scrolling and its gutter.
@MainActor final class FloatingScroller {
    private static let instances = NSMapTable<NSScrollView, FloatingScroller>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    static func attach(to scroll: NSScrollView) {
        if let existing = instances.object(forKey: scroll) { existing.refresh(); return }
        let item = FloatingScroller(scroll)
        instances.setObject(item, forKey: scroll)
        item.refresh()
    }
    static func overlay(for scroll: NSScrollView) -> NSScrollView? { instances.object(forKey: scroll)?.overlay }
    private weak var source: NSScrollView?
    private weak var hiddenScroller: NSScroller?
    private var previousMask: CALayer?
    private let invisible = CALayer()
    let overlay = ScrollerView()
    private let document = Document()
    private var observers: [NSObjectProtocol] = []
    private var updating = false
    private var queued = false
    private var needsFlash = false
    private var ancestors = Set<ObjectIdentifier>()

    private final class Document: NSView {
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { layer?.contents = nil }
    }
    final class ScrollerView: NSScrollView {
        weak var source: NSScrollView?
        override func scrollWheel(with event: NSEvent) { source?.scrollWheel(with: event) }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            var view: NSView? = hit
            while let candidate = view, candidate !== self {
                if candidate is NSScroller { return hit }
                view = candidate.superview
            }
            return nil
        }
    }
    private init(_ scroll: NSScrollView) {
        source = scroll
        overlay.source = scroll
        overlay.identifier = NSUserInterfaceItemIdentifier("mainScrollbarOverlay")
        overlay.drawsBackground = false
        overlay.contentView.drawsBackground = false
        overlay.borderType = .noBorder
        overlay.hasVerticalScroller = true
        overlay.hasHorizontalScroller = false
        overlay.automaticallyAdjustsContentInsets = false
        overlay.documentView = document
        overlay.contentView.postsBoundsChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView?.postsFrameChangedNotifications = true
        invisible.backgroundColor = NSColor.clear.cgColor
        observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.object as AnyObject? === self.overlay.contentView {
                    if !self.updating { self.moveSource() }
                } else if event.object as AnyObject? === self.source?.contentView {
                    self.enqueue(flash: true)
                }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: nil, queue: .main) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let changed = event.object as? NSView else { return }
                if self.ancestors.contains(ObjectIdentifier(changed)) || changed === self.source?.documentView { self.enqueue(flash: false) }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: .main) { [weak self] event in
            MainActor.assumeIsolated { if (event.object as? NSWindow) === self?.source?.window { self?.enqueue(flash: false) } }
        })
    }
    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        // Instances and their weak-key table are exclusively owned by the main actor.
        MainActor.assumeIsolated {
            overlay.removeFromSuperview()
            if hiddenScroller?.layer?.mask === invisible { hiddenScroller?.layer?.mask = previousMask }
        }
    }
    private func enqueue(flash: Bool) {
        guard !updating else { return }
        needsFlash = needsFlash || flash
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queued = false
            let flash = self.needsFlash; self.needsFlash = false
            self.refresh()
            if flash && !self.overlay.isHidden { self.overlay.flashScrollers() }
        }
    }
    func refresh() {
        guard !updating, let source else { return }
        guard let host = source.window?.contentView, let native = source.verticalScroller, source.hasVerticalScroller,
              !source.isHiddenOrHasHiddenAncestor else { overlay.isHidden = true; return }
        updating = true
        defer { updating = false }
        ancestors.removeAll(keepingCapacity: true)
        var ancestor: NSView? = source
        while let view = ancestor {
            ancestors.insert(ObjectIdentifier(view))
            view.postsFrameChangedNotifications = true
            ancestor = view.superview
        }
        if native.frame.width <= 0 || native.knobProportion <= 0 {
            source.tile()
            source.reflectScrolledClipView(source.contentView)
        }
        if overlay.superview !== host { overlay.removeFromSuperview(); host.addSubview(overlay, positioned: .above, relativeTo: nil) }
        if hiddenScroller !== native {
            if hiddenScroller?.layer?.mask === invisible { hiddenScroller?.layer?.mask = previousMask }
            native.wantsLayer = true
            hiddenScroller = native; previousMask = native.layer?.mask
            native.layer?.mask = invisible
        }
        if native.layer?.mask !== invisible { previousMask = native.layer?.mask; native.layer?.mask = invisible }
        invisible.frame = native.bounds
        let windowBounds = host.convert(host.bounds, to: nil)
        let pane = NSRect(x: windowBounds.minX, y: windowBounds.minY + CGFloat(floatingPanelMargin),
                          width: windowBounds.width, height: max(0, windowBounds.height - CGFloat(titleBarHeight) - CGFloat(floatingPanelMargin)))
        let sourceFrame = source.convert(source.bounds, to: nil)
        let visible = source.convert(source.visibleRect, to: nil).intersection(pane)
        let gutter = native.convert(native.bounds, to: nil)
        guard visible.height > 0, gutter.width > 0 else { overlay.isHidden = true; return }
        let x = gutter.midX >= sourceFrame.midX ? visible.maxX - gutter.width : visible.minX
        let frame = host.convert(NSRect(x: x - 1, y: visible.minY, width: gutter.width + 1, height: visible.height), from: nil)
        if overlay.isHidden { overlay.isHidden = false }
        var retile = false
        if overlay.scrollerStyle != source.scrollerStyle { overlay.scrollerStyle = source.scrollerStyle; retile = true }
        if overlay.scrollerKnobStyle != source.scrollerKnobStyle { overlay.scrollerKnobStyle = source.scrollerKnobStyle }
        if overlay.autohidesScrollers != source.autohidesScrollers { overlay.autohidesScrollers = source.autohidesScrollers; retile = true }
        if overlay.frame != frame { overlay.frame = frame; retile = true }
        if retile { overlay.tile() }
        let height = overlay.contentView.bounds.height
        let portion = max(0.000001, min(1, native.knobProportion))
        let size = NSSize(width: max(1, overlay.contentView.bounds.width), height: max(height, height / portion))
        if document.frame.size != size { document.setFrameSize(size) }
        let travel = max(0, size.height - height)
        overlay.contentView.scroll(to: NSPoint(x: 0, y: travel * CGFloat(native.doubleValue)))
        overlay.reflectScrolledClipView(overlay.contentView)
    }
    private func moveSource() {
        guard let source, let documentView = source.documentView else { return }
        let travel = max(0, document.frame.height - overlay.contentView.bounds.height)
        guard travel > 0 else { return }
        let fraction = min(1, max(0, overlay.contentView.bounds.minY / travel))
        let clip = source.contentView
        var probe = clip.bounds
        probe.origin.y = -1_000_000_000
        let low = clip.constrainBoundsRect(probe).minY
        probe.origin.y = 1_000_000_000
        let high = clip.constrainBoundsRect(probe).minY
        let y = documentView.isFlipped ? low + (high - low) * fraction : high - (high - low) * fraction
        let moved = abs(y - clip.bounds.minY) >= 0.5
        updating = true
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        source.reflectScrolledClipView(clip)
        updating = false
        // Dragging this scroller is the user scrolling the source: say so as AppKit would.
        if moved { NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: source) }
    }
}
#endif
