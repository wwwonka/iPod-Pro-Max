#if canImport(AppKitBackend)
import AppKit
import MacTheme
import QuartzCore

/// The pill of page dots at the bottom of the sidebar, one dot per rail section. Clicking a dot
/// turns to that section.
final class SidebarPageDots: NSView {
    var onPick: (Int) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    private(set) var isHovered = false
    private(set) var shown = false

    private let pill = NSVisualEffectView()
    private let veil = NSView()
    private var dotLayers: [CALayer] = []
    private var current = 0
    private var hoveredDot: Int?
    private var blendTarget: Int?
    private var blendProgress: CGFloat = 0

    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        // The same glass as the window's frame (rail and toolbar), with the same faint veil.
        pill.material = .underWindowBackground
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.masksToBounds = true
        pill.layer?.borderWidth = 0.5
        addSubview(pill)
        pill.addSubview(veil)
        veil.wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = SidebarSwipeStyle.dotsShadowOpacity
        layer?.shadowRadius = SidebarSwipeStyle.dotsShadowRadius
        layer?.shadowOffset = CGSize(width: 0, height: SidebarSwipeStyle.dotsShadowOffsetY)
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        shown ? super.hitTest(point).map { _ in self } : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; onHover(true); hoverDot(at: event) }
    override func mouseMoved(with event: NSEvent) { hoverDot(at: event) }
    override func mouseExited(with event: NSEvent) { isHovered = false; onHover(false); setHovered(nil) }

    /// Swipes over the pill still turn the pages.
    override func scrollWheel(with event: NSEvent) {
        (superview?.subviews.first { $0 is NSScrollView })?.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard shown, !dotLayers.isEmpty else { return }
        onPick(dotIndex(at: event))
    }

    override var fittingSize: NSSize {
        NSSize(width: PageDotsLayout.pillWidth(count: dotLayers.count), height: PageDotsLayout.pillHeight)
    }

    func configure(count: Int, current: Int) {
        if dotLayers.count != count {
            dotLayers.forEach { $0.removeFromSuperlayer() }
            dotLayers = (0..<count).map { _ in
                let layer = CALayer()
                layer.cornerRadius = SidebarSwipeStyle.dotSize / 2
                veil.layer?.addSublayer(layer)
                return layer
            }
        }
        self.current = current
        let size = fittingSize
        pill.frame = NSRect(origin: .zero, size: size)
        pill.layer?.cornerRadius = size.height / 2
        veil.frame = pill.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let veilOpacity = dark ? SidebarSwipeStyle.veilOpacityDark : SidebarSwipeStyle.veilOpacityLight
        let borderOpacity = dark ? SidebarSwipeStyle.borderOpacityDark : SidebarSwipeStyle.borderOpacityLight
        veil.layer?.backgroundColor = NSColor.white.withAlphaComponent(veilOpacity).cgColor
        pill.layer?.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(borderOpacity).cgColor
        layer?.shadowPath = CGPath(roundedRect: pill.frame, cornerWidth: size.height / 2, cornerHeight: size.height / 2, transform: nil)
        for (index, layer) in dotLayers.enumerated() {
            layer.frame = CGRect(x: PageDotsLayout.dotOriginX(index: index),
                                 y: SidebarSwipeStyle.pillPadY,
                                 width: SidebarSwipeStyle.dotSize,
                                 height: SidebarSwipeStyle.dotSize)
            layer.backgroundColor = color(for: index)
        }
        CATransaction.commit()
    }

    func blend(toward index: Int?, progress: CGFloat, animated: Bool = false) {
        blendTarget = index.flatMap { dotLayers.indices.contains($0) ? $0 : nil }
        blendProgress = blendTarget == nil ? 0 : progress
        updateDotColors(duration: animated ? SidebarSwipeStyle.dotBlendDuration : nil)
    }

    func select(_ index: Int) {
        guard dotLayers.indices.contains(index) else { return }
        current = index
        blendTarget = nil
        blendProgress = 0
        updateDotColors(duration: SidebarSwipeStyle.dotBlendDuration)
    }

    /// Fades in while rising a few points into place.
    func reveal() {
        guard !shown else { return }
        shown = true
        let rise = CASpringAnimation(keyPath: "transform.translation.y")
        let offset = SidebarSwipeStyle.dotsRiseOffset
        rise.fromValue = isFlipped ? offset : -offset
        rise.toValue = 0
        rise.damping = SidebarSwipeStyle.dotsRiseSpringDamping
        rise.stiffness = SidebarSwipeStyle.dotsRiseSpringStiffness
        rise.duration = rise.settlingDuration
        layer?.add(rise, forKey: "rise")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SidebarSwipeStyle.dotsRevealDuration
            animator().alphaValue = 1
        }
    }

    /// Only fades: the rise is for its arrival.
    func conceal() {
        guard shown else { return }
        shown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SidebarSwipeStyle.dotsConcealDuration
            animator().alphaValue = 0
        }
    }

    private func dotIndex(at event: NSEvent) -> Int {
        PageDotsLayout.dotIndex(atX: convert(event.locationInWindow, from: nil).x, count: dotLayers.count)
    }

    private func hoverDot(at event: NSEvent) {
        setHovered(dotLayers.isEmpty ? nil : dotIndex(at: event))
    }

    private func setHovered(_ index: Int?) {
        guard index != hoveredDot else { return }
        hoveredDot = index
        updateDotColors(duration: SidebarSwipeStyle.dotHoverDuration)
    }

    private func updateDotColors(duration: TimeInterval?) {
        CATransaction.begin()
        if let duration { CATransaction.setAnimationDuration(duration) } else { CATransaction.setDisableActions(true) }
        for (i, layer) in dotLayers.enumerated() { layer.backgroundColor = color(for: i) }
        CATransaction.commit()
    }

    private func color(for index: Int) -> CGColor {
        let lit = PageDotsLayout.litAmount(index: index, current: current, blendTarget: blendTarget, blendProgress: blendProgress)
        let alpha = PageDotsLayout.dotAlpha(lit: lit, hovered: index == hoveredDot)
        let on = dark ? NSColor.white : NSColor.labelColor
        return (dark ? NSColor.white : NSColor.black).blended(withFraction: lit, of: on)!
            .withAlphaComponent(alpha).cgColor
    }
}
#endif
