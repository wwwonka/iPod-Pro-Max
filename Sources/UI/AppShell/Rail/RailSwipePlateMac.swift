#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// Floating plate shown on the media rail during a sidebar section swipe; buttons hide theirs until
/// the plate lands and selection catches up so only one plate is ever visible.
@MainActor
final class RailSwipePlate {
    private var layer: CALayer?
    private var landed = false
    private var generation = 0

    private func ensureLayer(in host: NSView, homeFrame: NSRect) -> CALayer? {
        if let layer { return layer }
        guard let hostLayer = host.layer else { return nil }
        let plate = CALayer()
        plate.cornerRadius = MediaRailMetrics.cornerRadius
        let saved = NSAppearance.current
        NSAppearance.current = host.effectiveAppearance
        plate.backgroundColor = RailButton.overlay(MediaRailStyle.swipePlateOpacity).cgColor
        NSAppearance.current = saved
        plate.actions = ["position": NSNull(), "bounds": NSNull()]
        plate.frame = homeFrame
        hostLayer.insertSublayer(plate, at: 0)
        layer = plate
        return plate
    }

    func preview(in host: NSView, homeFrame: NSRect, targetFrame: NSRect?, step: Int, progress: CGFloat, buttons: [RailButton]) {
        guard let plate = ensureLayer(in: host, homeFrame: homeFrame) else { return }
        buttons.forEach { $0.plateHidden = true }
        landed = false
        generation += 1
        plate.removeAnimation(forKey: "glide")
        var frame = homeFrame
        if let targetFrame {
            frame.origin.y += (targetFrame.minY - homeFrame.minY) * progress
        } else {
            frame.origin.y += (host.isFlipped ? 1 : -1) * CGFloat(step) * MediaRailStyle.swipeNudge * progress
        }
        plate.frame = frame
    }

    func end(in host: NSView, homeFrame: NSRect, targetFrame: NSRect?, buttons: [RailButton], canHandBack: @escaping () -> Bool) {
        guard let plate = ensureLayer(in: host, homeFrame: homeFrame) else { return }
        buttons.forEach { $0.plateHidden = true }
        let target = targetFrame ?? plate.frame
        let spring = CASpringAnimation(keyPath: "position")
        spring.damping = MediaRailStyle.swipeSpringDamping
        spring.stiffness = MediaRailStyle.swipeSpringStiffness
        spring.fromValue = plate.presentation()?.position ?? plate.position
        spring.toValue = CGPoint(x: target.midX, y: target.midY)
        spring.duration = min(spring.settlingDuration, MediaRailStyle.swipeMaxDuration)
        landed = false
        CATransaction.begin()
        generation += 1
        let expected = generation
        CATransaction.setCompletionBlock { [weak self] in
            // A newer swipe took the plate over: not landed.
            guard let self, expected == self.generation else { return }
            self.landed = true
            self.handBackIfReady(buttons: buttons, canHandBack: canHandBack)
        }
        plate.position = CGPoint(x: target.midX, y: target.midY)
        plate.add(spring, forKey: "glide")
        CATransaction.commit()
    }

    func handBackIfReady(buttons: [RailButton], canHandBack: () -> Bool) {
        guard landed, canHandBack() else { return }
        cancel(buttons: buttons)
    }

    func cancel(buttons: [RailButton]) {
        guard let plate = layer else { return }
        generation += 1
        landed = false
        plate.removeAnimation(forKey: "glide")
        layer = nil
        buttons.forEach { $0.plateHidden = false }
        plate.removeFromSuperlayer()
    }
}
#endif
