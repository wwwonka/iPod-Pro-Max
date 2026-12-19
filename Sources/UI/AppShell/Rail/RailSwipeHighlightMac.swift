#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// The rail's highlight while a sidebar swipe goes on, until it has landed and the selection has
/// caught up. One plate travels between the icons and their tint passes from one to the other, both
/// as far as the page on screen. `position` is the strip's, in pages.
@MainActor
final class RailSwipeHighlight {
    static let plateKey = "swipePlate"
    /// Reduce Motion: no plate travels, each button's own fades with its glyph.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private(set) var plate: CALayer?
    private var active = false
    private var still = false
    private var landed = false
    private var generation = 0

    /// Follows the fingers: what is seen is the page's own progress, at once.
    func follow(_ position: Double, in host: NSView, slots: [RailButton?], buttons: [RailButton]) {
        if !active {
            active = true
            still = reduceMotion()
            if !still { plate = makePlate(in: host) }
        }
        landed = false
        generation += 1
        for (button, weight) in weights(at: position, slots: slots, buttons: buttons) {
            button.setSwipeWeight(weight, withPlate: still)
        }
        guard let plate, let frame = frame(at: position, slots: slots) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.removeAnimation(forKey: Self.plateKey)
        plate.frame = frame
        CATransaction.commit()
    }

    /// Follows the strip's spring through `path` (`time` from 0 to 1), on the strip's own clock.
    func settle(_ path: [(time: Double, position: Double)], duration: Double, in host: NSView, slots: [RailButton?],
                buttons: [RailButton], canHandBack: @escaping () -> Bool) {
        guard let last = path.last else { return }
        follow(last.position, in: host, slots: slots, buttons: buttons)
        let expected = generation
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // A newer swipe took the highlight over: not landed.
            guard let self, expected == self.generation else { return }
            self.landed = true
            self.handBackIfReady(buttons: buttons, canHandBack: canHandBack)
        }
        let steps = path.map { weights(at: $0.position, slots: slots, buttons: buttons) }
        let times = path.map { NSNumber(value: $0.time) }
        for (index, button) in buttons.enumerated() {
            button.playSwipeWeights(steps.map { $0[index].1 }, at: times, duration: duration, withPlate: still)
        }
        let centers = path.compactMap { frame(at: $0.position, slots: slots) }.map { CGPoint(x: $0.midX, y: $0.midY) }
        if let plate, centers.count == path.count, centers.contains(where: { $0 != centers.last }) {
            let travel = CAKeyframeAnimation(keyPath: "position")
            travel.values = centers
            travel.keyTimes = times
            travel.calculationMode = .linear
            travel.duration = duration
            plate.add(travel, forKey: Self.plateKey)
        }
        CATransaction.commit()
    }

    private func makePlate(in host: NSView) -> CALayer? {
        guard let hostLayer = host.layer else { return nil }
        let plate = CALayer()
        plate.cornerRadius = MediaRailMetrics.cornerRadius
        plate.cornerCurve = .continuous
        let saved = NSAppearance.current
        NSAppearance.current = host.effectiveAppearance
        plate.backgroundColor = RailButton.overlay(MediaRailStyle.swipePlateOpacity).cgColor
        NSAppearance.current = saved
        hostLayer.insertSublayer(plate, at: 0)
        return plate
    }

    /// Between the buttons of the two pages in view, as far from each as the strip is.
    private func frame(at position: Double, slots: [RailButton?]) -> NSRect? {
        let shown = min(max(position, 0), Double(max(slots.count - 1, 0)))
        let lower = Int(shown.rounded(.down)), upper = Int(shown.rounded(.up))
        guard slots.indices.contains(upper), let from = slots[lower] ?? slots[upper], let to = slots[upper] ?? slots[lower] else { return nil }
        let share = shown - Double(lower)
        return from.frame.offsetBy(dx: (to.frame.minX - from.frame.minX) * share, dy: (to.frame.minY - from.frame.minY) * share)
    }

    private func weights(at position: Double, slots: [RailButton?], buttons: [RailButton]) -> [(RailButton, Double)] {
        buttons.map { button in
            let weight = slots.indices.filter { slots[$0] === button }
                .map { SidebarSwipeSession.highlight(of: $0, at: position, count: slots.count) }.max() ?? 0
            return (button, weight)
        }
    }

    func handBackIfReady(buttons: [RailButton], canHandBack: () -> Bool) {
        guard landed, canHandBack() else { return }
        cancel(buttons: buttons)
    }

    func cancel(buttons: [RailButton]) {
        guard active else { return }
        active = false
        landed = false
        generation += 1
        buttons.forEach { $0.setSwipeWeight(nil) }
        plate?.removeFromSuperlayer()
        plate = nil
    }
}
#endif
