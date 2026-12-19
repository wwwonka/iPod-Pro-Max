#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// The media rail's highlight during a sidebar section swipe, while the buttons draw none. It leans
/// toward the neighbour under the fingers; as soon as they lift, it fades out where it is seen and
/// the landing section's fades in. The buttons take over once the selection has caught up.
@MainActor
final class RailSwipePlate {
    static let fadeKey = "highlightFade"
    /// The highlight of the section the swipe is on.
    private(set) var plate: CALayer?
    /// Those left behind. Each has one fade, which a newer swipe replaces from the opacity on screen.
    private(set) var leaving: [CALayer] = []
    private var landed = false
    private var generation = 0
    private let reduceMotion: () -> Bool

    init(reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reduceMotion = reduceMotion
    }

    private func makePlate(in host: NSView, frame: NSRect) -> CALayer? {
        guard let hostLayer = host.layer else { return nil }
        let plate = CALayer()
        plate.cornerRadius = MediaRailMetrics.cornerRadius
        plate.cornerCurve = .continuous
        let saved = NSAppearance.current
        NSAppearance.current = host.effectiveAppearance
        plate.backgroundColor = RailButton.overlay(MediaRailStyle.swipePlateOpacity).cgColor
        NSAppearance.current = saved
        plate.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
        plate.frame = frame
        hostLayer.insertSublayer(plate, at: 0)
        return plate
    }

    private func light(_ lit: RailButton, in buttons: [RailButton]) {
        for button in buttons { button.swipeLit = button === lit }
    }

    /// A highlight caught while it fades in goes on doing so under the fingers.
    func preview(in host: NSView, from home: RailButton, toward target: RailButton?, step: Int, progress: CGFloat, buttons: [RailButton]) {
        if plate == nil { plate = makePlate(in: host, frame: home.frame) }
        guard let plate else { return }
        light(home, in: buttons)
        landed = false
        generation += 1
        var frame = home.frame
        if !reduceMotion() {
            if let target {
                frame.origin.y += (target.frame.minY - home.frame.minY) * MediaRailStyle.swipeLean(progress: progress)
            } else {
                frame.origin.y += (host.isFlipped ? 1 : -1) * CGFloat(step) * MediaRailStyle.swipeNudge * progress
            }
        }
        plate.frame = frame
    }

    func end(in host: NSView, from home: RailButton, landingOn target: RailButton, buttons: [RailButton], canHandBack: @escaping () -> Bool) {
        if plate == nil { plate = makePlate(in: host, frame: home.frame) }
        guard let old = plate else { return }
        light(target, in: buttons)
        landed = false
        generation += 1
        let expected = generation
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // A newer swipe took the highlight over: not landed.
            guard let self, expected == self.generation else { return }
            self.landed = true
            self.handBackIfReady(buttons: buttons, canHandBack: canHandBack)
        }
        if old.frame == target.frame {
            fade(old, to: 1)
        } else if let back = leaving.first(where: { $0.frame == target.frame }) {
            // Turned back before it had gone: it lights up again from where it was.
            leaving.removeAll { $0 === back }
            leave(old)
            plate = back
            fade(back, to: 1)
        } else if let new = makePlate(in: host, frame: target.frame) {
            leave(old)
            plate = new
            fade(new, from: 0, to: 1)
        }
        CATransaction.commit()
    }

    private func leave(_ layer: CALayer) {
        leaving.append(layer)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak layer] in
            // Lit again, or fading anew, in the meantime: not gone.
            guard let self, let layer, layer.animation(forKey: Self.fadeKey) == nil,
                  self.leaving.contains(where: { $0 === layer }) else { return }
            self.leaving.removeAll { $0 === layer }
            layer.removeFromSuperlayer()
        }
        fade(layer, to: 0)
        CATransaction.commit()
    }

    private func fade(_ layer: CALayer, from start: Float? = nil, to end: Float) {
        let seen = start ?? (layer.animation(forKey: Self.fadeKey) == nil ? layer.opacity : layer.presentation()?.opacity ?? layer.opacity)
        layer.opacity = end
        guard seen != end else { layer.removeAnimation(forKey: Self.fadeKey); return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = seen
        fade.toValue = end
        fade.duration = reduceMotion() ? ViewTransitionTiming.reducedFade
            : MediaRailStyle.swipeFadeDuration(distance: Double(abs(end - seen)))
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: Self.fadeKey)
    }

    func handBackIfReady(buttons: [RailButton], canHandBack: () -> Bool) {
        guard landed, canHandBack() else { return }
        cancel(buttons: buttons)
    }

    func cancel(buttons: [RailButton]) {
        guard let plate else { return }
        generation += 1
        landed = false
        self.plate = nil
        let layers = [plate] + leaving
        leaving = []
        buttons.forEach { $0.swipeLit = nil }
        for layer in layers {
            layer.removeAnimation(forKey: Self.fadeKey)
            layer.removeFromSuperlayer()
        }
    }
}
#endif
