#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import SwiftCrossUI

    enum MacSplitEdgeMetrics {
        /// A common, forgiving target for both the native sidebar and secondary list edges.
        static let hitWidth: CGFloat = 9
    }

    /// The 1 pt black line between a list column (artists, podcast shows) and the content, as macOS
    /// draws its split view dividers. Dragging it resizes the column; the grab area is a few points
    /// wider than the line, like an NSSplitView's.
    struct ColumnResizeHandle: NSViewRepresentable {
        var width: Double
        var range: ClosedRange<Double>
        var onResize: (Double) -> Void
        var onResizeEnd: (Double) -> Void

        func makeNSView(context: Context) -> ColumnResizeLine { ColumnResizeLine(frame: .zero) }

        func updateNSView(_ view: ColumnResizeLine, context: Context) {
            view.grabber.width = width; view.grabber.range = range
            view.grabber.onResize = onResize; view.grabber.onResizeEnd = onResizeEnd
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: ColumnResizeLine, context: Context) -> ViewSize {
            ViewSize(1, proposal.height ?? 10)
        }
    }

    final class ColumnResizeLine: NSView {
        /// A sibling laid over the line, wider than it, so the edge is easy to grab.
        let grabber = ColumnResizeGrabber(frame: .zero)
        private let step = GlassListStep(frame: .zero)
        private var geometryObservers: [NSObjectProtocol] = []

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            installGrabber()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installGrabber()
        }
        private func installGrabber() {
            geometryObservers.forEach(NotificationCenter.default.removeObserver)
            geometryObservers.removeAll()
            grabber.removeFromSuperview()
            step.removeFromSuperview()
            guard window != nil else { return }
            // SwiftCrossUI wraps the one-point representable in one-point containers. A target
            // extending outside those wrappers cannot be hit. Host it in the full content row.
            var ancestors: [NSView] = []
            var ancestor = superview
            // Never insert an overlay among an NSSplitView's arranged panes. During the
            // first layout all the narrow wrappers may still be zero-sized: observe them
            // until their content row has its real width instead of climbing into the split.
            while let view = ancestor, !(view is NSSplitView) {
                ancestors.append(view)
                ancestor = view.superview
            }
            let host = ancestors.first { $0.bounds.width > MacSplitEdgeMetrics.hitWidth }
            if let host {
                host.addSubview(step, positioned: .above, relativeTo: nil)
                host.addSubview(grabber, positioned: .above, relativeTo: nil)
            }
            for view in ancestors {
                view.postsFrameChangedNotifications = true
                geometryObservers.append(NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: view, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.placeGrabber() } })
            }
            if host != nil { placeGrabber() }
        }
        override func removeFromSuperview() {
            geometryObservers.forEach(NotificationCenter.default.removeObserver)
            geometryObservers.removeAll()
            grabber.removeFromSuperview()
            step.removeFromSuperview()
            super.removeFromSuperview()
        }
        override var isHidden: Bool { didSet { grabber.isHidden = isHidden; step.isHidden = isHidden } }
        override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); placeGrabber() }
        override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); placeGrabber() }
        override func layout() { super.layout(); placeGrabber() }
        override func viewDidHide() { super.viewDidHide(); grabber.isHidden = true; step.isHidden = true }
        override func viewDidUnhide() { super.viewDidUnhide(); grabber.isHidden = isHiddenOrHasHiddenAncestor; step.isHidden = isHiddenOrHasHiddenAncestor }
        private func placeGrabber() {
            guard let host = grabber.superview else {
                if window != nil, bounds.height > 0 { installGrabber() }
                return
            }
            let line = convert(bounds, to: host)
            let rect = NSRect(x: line.midX - MacSplitEdgeMetrics.hitWidth / 2, y: line.minY,
                              width: MacSplitEdgeMetrics.hitWidth, height: line.height)
            if grabber.frame != rect {
                grabber.frame = rect
                window?.invalidateCursorRects(for: grabber)
            }
            grabber.isHidden = isHiddenOrHasHiddenAncestor
            step.isHidden = isHiddenOrHasHiddenAncestor
            let shadowRect = NSRect(x: line.maxX, y: line.minY, width: GlassListStep.depth, height: line.height)
            if step.frame != shadowRect { step.frame = shadowRect }
        }
        deinit { geometryObservers.forEach(NotificationCenter.default.removeObserver) }
    }

    final class ColumnResizeGrabber: NSView, ScrollerYieldingView {
        var width = 250.0
        var range = 160.0...480.0
        var onResize: (Double) -> Void = { _ in }
        var onResizeEnd: (Double) -> Void = { _ in }
        private var start: (x: CGFloat, width: Double)?
        private var latest = 0.0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            start = (event.locationInWindow.x, width); latest = width
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            NSCursor.resizeLeftRight.set()
            let proposed = min(max(start.width + Double(event.locationInWindow.x - start.x), range.lowerBound), range.upperBound)
            let rounded = proposed.rounded()
            guard rounded != latest else { return }
            latest = rounded
            onResize(rounded)
        }
        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            onResizeEnd(latest)
        }
    }
#endif
