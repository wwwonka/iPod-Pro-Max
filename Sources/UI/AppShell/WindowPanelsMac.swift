#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation

@MainActor
final class ContainerMask {
    private weak var split: NSView?
    private let shape = CAShapeLayer()
    private let edges = GlassPlaneEdges()
    private weak var frameRelief: GlassFrameRelief?
    private var observer: NSObjectProtocol?
    private var dividerObserver: NSObjectProtocol?
    private var shapeKey: (CGRect, Bool)?
    /// The panel without its rounded corners, so nothing along its edges is cut.
    var squareCorners = false { didSet { if squareCorners != oldValue { update() } } }
    init(_ split: NSView, frameRelief: GlassFrameRelief? = nil) {
        self.split = split
        self.frameRelief = frameRelief
        split.wantsLayer = true
        split.postsFrameChangedNotifications = true
        split.layer?.mask = shape
        edges.wantsLayer = true
        split.superview?.addSubview(edges, positioned: .above, relativeTo: split)
        dividerObserver = NotificationCenter.default.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: split, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }
    private func update() {
        guard let split else { return }
        let bounds = split.bounds
        let margin = CGFloat(floatingPanelMargin), top = CGFloat(titleBarHeight), r = CGFloat(floatingPanelRadius)
        // Coordinates follow the layer: the origin is at the bottom unless the view is flipped.
        let flipped = split.isFlipped
        let panel = CGRect(x: 0, y: flipped ? top : margin, width: bounds.width - margin, height: bounds.height - top - margin)
        let strip = CGRect(x: 0, y: flipped ? 0 : bounds.height - top, width: bounds.width, height: top)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if shapeKey?.0 != bounds || shapeKey?.1 != squareCorners {
            shapeKey = (bounds, squareCorners)
            let path = CGMutablePath()
            if squareCorners { path.addRect(panel) } else { path.addRoundedRect(in: panel, cornerWidth: r, cornerHeight: r) }
            path.addRect(strip)
            shape.frame = bounds
            shape.path = path
        }
        if edges.frame != split.frame {
            edges.frame = split.frame
            edges.needsDisplay = true
        }
        edges.panelRect = edges.convert(panel, from: split)
        if let frameRelief { frameRelief.panelRect = frameRelief.convert(panel, from: split) }
        if let native = split as? NSCustomSplitView, native.isSidebarOpen, let sidebar = native.subviews.first, !sidebar.isHidden {
            edges.dividerX = sidebar.frame.maxX
        } else {
            edges.dividerX = nil
        }
        CATransaction.commit()
    }
    /// While the frame fills in, the split view's divider line is drawn by the edges, which fade.
    func handOffDivider(_ on: Bool) {
        guard let split = split as? NSCustomSplitView else { return }
        split.dividerTopInset = on ? split.bounds.height + 1 : CGFloat(titleBarHeight)
        split.needsDisplay = true
        let line = edges.dividerLayer
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if on, let sidebar = split.subviews.first, let panel = edges.panelRect {
            if line.superlayer == nil { edges.layer?.addSublayer(line) }
            line.backgroundColor = NSColor.black.cgColor
            let x = edges.convert(NSPoint(x: sidebar.frame.maxX, y: 0), from: split).x
            line.frame = CGRect(x: x, y: panel.minY, width: split.dividerThickness, height: panel.height)
            line.opacity = 1
            line.isHidden = false
        } else {
            line.isHidden = true
        }
        CATransaction.commit()
    }
    func fadeDivider(_ opacity: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edges.dividerLayer.opacity = Float(opacity)
        CATransaction.commit()
    }
    /// How far the recessed panel is filled in with the frame's glass: 0 recessed, 1 flush with
    /// the toolbar and rail (the iPod page). `animated` springs there from wherever it is now.
    func setFill(_ amount: CGFloat, animated: Bool) {
        let layers: [(CALayer?, Float)] = [(frameRelief?.fillLayer, Float(amount)), (edges.layer, Float(1 - amount))]
        for (layer, value) in layers {
            guard let layer else { continue }
            let from = (layer.presentation() ?? layer).opacity
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: "fill")
            layer.opacity = value
            CATransaction.commit()
            if animated, from != value {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = from; fade.toValue = value
                fade.duration = 0.32
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(fade, forKey: "fill")
            }
        }
    }
    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let dividerObserver { NotificationCenter.default.removeObserver(dividerObserver) }
    }
}
#endif
