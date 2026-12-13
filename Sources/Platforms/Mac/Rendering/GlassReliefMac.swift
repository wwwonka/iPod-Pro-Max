#if canImport(AppKitBackend)
import AppKit

/// One continuous frame: toolbar, rail, and the narrow bottom/right returns. The system
/// backdrop stays underneath; the illumination is confined to the frame's actual geometry.
@MainActor
final class GlassFrameRelief: NSView {
    /// Converted from the very same rectangle used by ContainerMask, not re-created here.
    var panelRect: NSRect? { didSet { if panelRect != oldValue { needsDisplay = true; placeFill() } } }
    /// Lightens the recessed panel and the narrow returns around it to the toolbar's tint, so the
    /// iPod page reads as one flush sheet of glass. Its opacity is the amount: 0 recessed, 1 flush.
    let fillLayer = CALayer()
    /// A picture of the iPod page, taken the last time it was shown: it appears with the fill
    /// while a swipe heads there, so the page is already in view before the switch.
    let pagePicture = CALayer()
    private let panelFill = CAShapeLayer()
    private let returnsFill = CAShapeLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        fillLayer.opacity = 0
        fillLayer.addSublayer(panelFill)
        fillLayer.addSublayer(returnsFill)
        pagePicture.isHidden = true
        pagePicture.contentsGravity = .resize
        fillLayer.addSublayer(pagePicture)
        layer?.addSublayer(fillLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); placeFill() }
    private func placeFill() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        panelFill.frame = bounds; returnsFill.frame = bounds
        if let panelRect {
            // The layer shares the view's flipped geometry: the rectangle is used as is.
            let r = CGFloat(floatingPanelRadius)
            let panel = CGPath(roundedRect: panelRect, cornerWidth: r, cornerHeight: r, transform: nil)
            panelFill.path = panel
            let returns = CGMutablePath()
            returns.addRect(CGRect(x: panelRect.minX, y: panelRect.minY, width: bounds.maxX - panelRect.minX, height: bounds.maxY - panelRect.minY))
            returns.addPath(panel)
            returnsFill.path = returns
            returnsFill.fillRule = .evenOdd
        }
        // The frame's own veil: the returns carry it already, the panel gets it too.
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        panelFill.fillColor = NSColor.white.withAlphaComponent(dark ? 0.035 : 0.018).cgColor
        returnsFill.fillColor = NSColor.clear.cgColor
        CATransaction.commit()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        placeFill()
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let panelRect, panelRect.width > 0, panelRect.height > 0 else { return }
        let frame = NSBezierPath(rect: bounds)
        frame.windingRule = .evenOdd
        frame.append(NSBezierPath(roundedRect: panelRect, xRadius: CGFloat(floatingPanelRadius),
                                  yRadius: CGFloat(floatingPanelRadius)))
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.white.withAlphaComponent(dark ? 0.035 : 0.018).setFill()
        frame.fill()
        // No synthetic outer border/corner mask: NSWindow alone owns the exact native outline.
    }
}

/// Draws the contact shadows and thin lips where the three planes meet. Lives above the
/// native split, outside its rounded mask; input continues straight through to the controls.
@MainActor
final class GlassPlaneEdges: NSView {
    var panelRect: NSRect? { didSet { if panelRect != oldValue { needsDisplay = true } } }
    /// The split view's black divider line, shown here instead while the frame fills in, so it
    /// can fade with the page.
    let dividerLayer = CALayer()
    var dividerX: CGFloat? {
        didSet {
            guard dividerX != oldValue else { return }
            // Only the moving seam changes during a sidebar slide, not the whole window.
            // The sidebar's own lighter shadow spans from the panel edge to the seam.
            let xs = [oldValue, dividerX].compactMap { $0 }
            if let lo = xs.min(), let hi = xs.max() {
                let minX = (oldValue == nil || dividerX == nil) ? (panelRect?.minX ?? 0) : lo - 16
                setNeedsDisplay(NSRect(x: minX, y: panelRect?.minY ?? 0, width: hi - minX + 32,
                                      height: panelRect?.height ?? bounds.height))
            }
        }
    }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let rect = panelRect, rect.width > 0, rect.height > 0 else { return }
        let top = rect.minY
        let r = CGFloat(floatingPanelRadius)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let strength: CGFloat = dark ? 1 : 0.55
        NSGraphicsContext.saveGraphicsState()
        let shape = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        shape.addClip()
        // The toolbar/rail cast a shadow into the recessed panel. The sidebar sits one step
        // higher, just under the frame, so it receives a much shorter, lighter shadow.
        let sidebarEdge = dividerX.flatMap { $0 > 1 && $0 < rect.maxX - 1 ? $0 : nil }
        let deep = sidebarEdge.map { NSRect(x: $0, y: rect.minY, width: rect.maxX - $0, height: rect.height) } ?? rect
        NSGraphicsContext.saveGraphicsState()
        deep.clip()
        NSGradient(starting: NSColor.black.withAlphaComponent(0.22 * strength), ending: .clear)?
            .draw(from: NSPoint(x: rect.midX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.minY + 18), options: [])
        if sidebarEdge == nil {
            NSGradient(starting: NSColor.black.withAlphaComponent(0.16 * strength), ending: .clear)?
                .draw(from: NSPoint(x: rect.minX, y: rect.midY), to: NSPoint(x: rect.minX + 14, y: rect.midY), options: [])
        }
        NSGraphicsContext.restoreGraphicsState()
        if let edge = sidebarEdge {
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: rect.minX, y: rect.minY, width: edge - rect.minX, height: rect.height).clip()
            NSGradient(starting: NSColor.black.withAlphaComponent(0.09 * strength), ending: .clear)?
                .draw(from: NSPoint(x: rect.midX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.minY + 6), options: [])
            NSGradient(starting: NSColor.black.withAlphaComponent(0.06 * strength), ending: .clear)?
                .draw(from: NSPoint(x: rect.minX, y: rect.midY), to: NSPoint(x: rect.minX + 5, y: rect.midY), options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
        if let x = dividerX, x > 1, x < rect.maxX - 1 {
            // The middle plane casts a soft shadow onto the content; its edge is a lit glass
            // bevel (no dark line), brightest near the top and fading out at both ends.
            // No hard contact line: the shadow ramps in over a few points, then fades out.
            let black = NSColor.black
            NSGradient(colorsAndLocations:
                (black.withAlphaComponent(0.06 * strength), 0), (black.withAlphaComponent(0.11 * strength), 0.12),
                (black.withAlphaComponent(0.04 * strength), 0.5), (black.withAlphaComponent(0), 1))?
                .draw(from: NSPoint(x: x, y: rect.midY), to: NSPoint(x: x + 26, y: rect.midY), options: [])
            glassEdge(x: x, top: top, height: rect.height, strength: strength)
        }
        NSGraphicsContext.restoreGraphicsState()
        // One unbroken lip, including both lower corners and the right/bottom returns.
        let lip = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        lip.lineWidth = 1
        NSColor.white.withAlphaComponent(0.10 * strength).setStroke()
        lip.stroke()
    }
}

/// A glass pane's edge: a faint inner glow and a bright hairline that fade out top and bottom.
@MainActor func glassEdge(x: CGFloat, top: CGFloat, height: CGFloat, strength: CGFloat) {
    let white = NSColor.white
    let line = NSGradient(colorsAndLocations:
        (white.withAlphaComponent(0), 0), (white.withAlphaComponent(0.05 * strength), 0.12),
        (white.withAlphaComponent(0.03 * strength), 0.6), (white.withAlphaComponent(0), 1))
    line?.draw(in: NSRect(x: x - 1, y: top, width: 1, height: height), angle: 90)
    // The pane's own tint thickens toward its edge, so the bevel blends into the sidebar.
    NSGradient(starting: white.withAlphaComponent(0), ending: white.withAlphaComponent(0.012 * strength))?
        .draw(in: NSRect(x: x - 13, y: top, width: 12, height: height), angle: 0)
}

/// A second, wider contact shadow under a master list, cast onto the deepest content plane.
/// Kept separate from the nine-point input target so the depth never steals content clicks.
@MainActor
final class GlassListStep: NSView {
    static let depth: CGFloat = 28
    private let shade = CAGradientLayer()
    private let lip = CAGradientLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shade.startPoint = CGPoint(x: 0, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 0.5)
        shade.locations = [0, 0.18, 0.55, 1]
        lip.locations = [0, 0.12, 0.6, 1]
        layer?.addSublayer(shade)
        layer?.addSublayer(lip)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }
    private func updateAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let strength: CGFloat = dark ? 1 : 0.5
        shade.colors = [0.07, 0.10, 0.04, 0].map { NSColor.black.withAlphaComponent($0 * strength).cgColor }
        // A lit glass edge, fading out top and bottom, instead of a flat line.
        lip.colors = [0, 0.08, 0.04, 0].map { NSColor.white.withAlphaComponent($0 * strength).cgColor }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.frame = bounds
        lip.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        CATransaction.commit()
    }
}
/// Short contact shadow below a floating column-header plate. Input passes through to rows.
@MainActor
final class GlassHeaderShadow: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSGradient(starting: NSColor.black.withAlphaComponent(dark ? 0.30 : 0.12), ending: .clear)?
            .draw(from: NSPoint(x: bounds.midX, y: 0), to: NSPoint(x: bounds.midX, y: bounds.height), options: [])
    }
}
#endif
