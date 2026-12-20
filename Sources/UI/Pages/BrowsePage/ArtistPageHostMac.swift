#if canImport(AppKitBackend)
import AppKit
import MacTheme

extension ArtistTrackList {
    // MARK: Host Container with Sticky Header + Full-Height Scroller + Top Clip Fade

    final class ArtistScrollView: NSScrollView {
        override func tile() {
            super.tile()
            if let scroller = verticalScroller, !scroller.isHidden {
                // Under the top band, down to the pane's bottom right (flipped: y grows downward).
                let top = CGFloat(ScrollerTrackStyle.topBand)
                var f = scroller.frame
                f.origin.x = bounds.maxX - f.width - CGFloat(ScrollerTrackStyle.edgeInset)
                f.origin.y = top
                f.size.height = max(0, bounds.height - top)
                if f != scroller.frame { scroller.frame = f }
            }
        }
    }

    final class ArtistPageHostView: NSView {
        override var isFlipped: Bool { true }
        let header = ArtistTitleView()
        let scroll: NSScrollView
        private let fadeMask = CAGradientLayer()

        init(scroll: NSScrollView) {
            self.scroll = scroll
            super.init(frame: .zero)
            scroll.contentView.wantsLayer = true
            addSubview(scroll)
            addSubview(header)
            syncClipMask()
        }
        required init?(coder: NSCoder) { fatalError() }

        func syncClipMask() {
            scroll.contentView.wantsLayer = true
            guard let clipLayer = scroll.contentView.layer else { return }
            if clipLayer.mask !== fadeMask { clipLayer.mask = fadeMask }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let clipBounds = scroll.contentView.bounds
            fadeMask.frame = clipBounds
            let flipped = clipLayer.isGeometryFlipped || scroll.contentView.isFlipped
            fadeMask.startPoint = CGPoint(x: 0.5, y: flipped ? 0.0 : 1.0)
            fadeMask.endPoint = CGPoint(x: 0.5, y: flipped ? 1.0 : 0.0)
            let h = clipBounds.height
            guard h > 1 else { return }
            let stops = ArtistLayoutMetrics.fadeStops(height: h)
            fadeMask.colors = stops.map { NSColor.white.withAlphaComponent($0.1).cgColor }
            fadeMask.locations = stops.map { NSNumber(value: $0.0) }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scroll.frame = bounds
            header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: ArtistLayoutMetrics.stickyHeaderHeight)
            CATransaction.commit()
            scroll.layoutSubtreeIfNeeded()
            syncClipMask()
            roundPanelCorner()
            header.contentWidth = scroll.contentView.bounds.width
        }

        /// The native scrollbar reaches the pane's bottom right, which is the panel's rounded corner.
        private func roundPanelCorner() {
            scroll.wantsLayer = true
            guard let layer = scroll.layer else { return }
            layer.cornerRadius = CGFloat(floatingPanelRadius)
            layer.maskedCorners = layer.contentsAreFlipped() ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner
            layer.masksToBounds = true
        }

        override func mouseDown(with event: NSEvent) {
            if let table = scroll.documentView as? NSTableView {
                table.deselectAll(nil)
                window?.makeFirstResponder(table)
            }
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if PageFocusMemory.keyCode(event, is: 123), let table = scroll.documentView as? NSTableView,
               table.selectedColumn == 0 {
                PageFocusMemory.leaveContentLeft(event, in: window, atLeftEdge: true)
                return
            }
            if event.keyCode == 53, let table = scroll.documentView as? NSTableView {
                table.deselectAll(nil)
                return
            }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            (scroll.documentView as? NSTableView)?.deselectAll(nil)
        }
    }
}
#endif
