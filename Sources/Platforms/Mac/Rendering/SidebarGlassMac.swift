#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import SwiftCrossUI

/// How much black the rail's glass is tinted with.
let railGlassTint: CGFloat = 0.25

/// The sidebar's panel: dark translucent glass, like the App Switcher's highlight, with the main
/// view's shape along its left side: the same rounding at the top left and the bottom left.
/// The blur is clipped by a mask image, not by the layer, which would switch the blur off.
struct SidebarGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> SidebarGlassView { SidebarGlassView() }
    func updateNSView(_ view: SidebarGlassView, context: Context) {}
}

final class SidebarGlassView: NSView {
    private let glass = NSVisualEffectView()
    private let tint = NSView()
    private let tintMask = CAShapeLayer()
    /// A dark 1 pt line along the right edge, as thick as the main view's outline.
    private let edge = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active  // stays glass when another app comes forward
        // Follow the window appearance while retaining the shared backdrop.
        glass.maskImage = Self.leftRoundedMask(radius: CGFloat(floatingPanelRadius))
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        // Lighter than the deeper content panes, one step below the un-tinted toolbar/rail.
        tint.wantsLayer = true
        updateTint()
        // Round on the left only. A shape mask, not `maskedCorners`: that one isn't honored when the
        // layer is rendered into an image, which rounded the right corners too.
        tint.layer?.mask = tintMask
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        edge.wantsLayer = true
        edge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        addSubview(edge)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    private func updateTint() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(GlassDepth.tintAlpha(for: .sidebar, dark: dark)).cgColor
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        tint.frame = bounds
        // The rounded rectangle reaches past the right edge, which cuts that side square.
        let r = CGFloat(floatingPanelRadius)
        tintMask.frame = bounds
        tintMask.path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: bounds.width + 2 * r, height: bounds.height),
                               cornerWidth: r, cornerHeight: r, transform: nil)
        edge.frame = NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
        applyBlurRadius()
        // The backdrop layer is created after the first draw: apply again once it exists.
        if !blurApplied { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.applyBlurRadius() } }
    }
    private var blurApplied = false

    /// The material's blur has no public setting. Its backdrop layer carries a gaussian blur filter whose
    /// radius can be raised; if the system's layer layout is different, the stock blur is kept.
    private func applyBlurRadius() {
        let radius = ProcessInfo.processInfo.environment["IPPM_SIDEBAR_BLUR"].flatMap(Double.init) ?? 60
        func visit(_ layer: CALayer) {
            if let filters = layer.filters, !filters.isEmpty {
                for filter in filters {
                    let object = filter as AnyObject
                    if (object.value(forKey: "name") as? String) == "gaussianBlur" {
                        object.setValue(radius, forKey: "inputRadius")
                        blurApplied = true
                    }
                }
                layer.filters = filters
            }
            layer.sublayers?.forEach(visit)
        }
        if let root = glass.layer { visit(root) }
    }

    /// A stretchable shape: round on the left, square on the right.
    static func leftRoundedMask(radius r: CGFloat) -> NSImage {
        let side = 2 * r + 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            NSBezierPath(rect: NSRect(x: rect.midX, y: 0, width: rect.width / 2, height: rect.height)).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}
#endif
