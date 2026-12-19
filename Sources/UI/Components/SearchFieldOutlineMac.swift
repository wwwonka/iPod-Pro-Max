import MacTheme

#if canImport(AppKitBackend)
import AppKit

/// Draws `SearchFieldStyle` for the toolbar's Search and a section's Filter.
@MainActor
enum SearchFieldOutlineMac {
    static func isActive(_ window: NSWindow?) -> Bool { MacWindowLifecycle.shared.isWindowVisuallyActive(window) }

    static func draw(in bounds: NSRect, of view: NSView, focused: Bool, active: Bool) {
        let tone = SearchFieldStyle.tone(dark: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let color = NSColor(white: tone.white, alpha: tone.alpha)
        if SearchFieldStyle.isFilled(focused: focused, active: active) {
            color.setFill()
            fillShape(bounds)
        } else {
            let half = SearchFieldStyle.border / 2
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: half, dy: half),
                                    xRadius: SearchFieldStyle.radius - half, yRadius: SearchFieldStyle.radius - half)
            path.lineWidth = SearchFieldStyle.border
            color.setStroke()
            path.stroke()
        }
    }

    /// The same outline as a layer's own, whose width can then be animated without stretching its corners.
    static func style(_ layer: CALayer, of view: NSView, focused: Bool, active: Bool) {
        let tone = SearchFieldStyle.tone(dark: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let color = CGColor(gray: tone.white, alpha: tone.alpha)
        let filled = SearchFieldStyle.isFilled(focused: focused, active: active)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = SearchFieldStyle.radius
        layer.backgroundColor = filled ? color : nil
        layer.borderColor = color
        layer.borderWidth = filled ? 0 : SearchFieldStyle.border
        CATransaction.commit()
    }

    /// The field's shape, also the one the system draws its focus ring around.
    static func fillShape(_ bounds: NSRect) {
        NSBezierPath(roundedRect: bounds, xRadius: SearchFieldStyle.radius, yRadius: SearchFieldStyle.radius).fill()
    }
}
#endif
