import AppLogic
#if canImport(AppKitBackend)
import AppKit
import ObjectiveC

@MainActor private var albumClockKey: UInt8 = 0

/// Only the album host's layer tree changes speed; the player and other pages keep their clocks.
@MainActor final class AlbumTransitionClock {
    private weak var layer: CALayer?

    static func attach(to view: NSView) {
        view.wantsLayer = true
        if let clock = objc_getAssociatedObject(view, &albumClockKey) as? AlbumTransitionClock {
            if clock.layer !== view.layer { clock.layer = view.layer; clock.updateRate() }
            return
        }
        let clock = AlbumTransitionClock()
        clock.layer = view.layer
        objc_setAssociatedObject(view, &albumClockKey, clock, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        AlbumTransitionPlayback.shared.observe(clock) { [weak clock] in clock?.updateRate() }
        clock.updateRate()
    }

    /// AppKit may return a cell before installing its backing layer in the table's layer tree.
    /// In that state convertTime(from:nil) is wall time, not the album host's rebased time.
    /// Use the eventual host clock until the layer has actually joined that tree.
    static func animationTime(for view: NSView, reference: CALayer? = nil) -> CFTimeInterval {
        let now = CACurrentMediaTime()
        guard let layer = view.layer else { return now }
        var root = reference
        if root == nil {
            var ancestor: NSView? = view
            while let current = ancestor {
                if let clock = objc_getAssociatedObject(current, &albumClockKey) as? AlbumTransitionClock {
                    root = clock.layer
                    break
                }
                ancestor = current.superview
            }
        }
        guard let root else { return layer.convertTime(now, from: nil) }
        var ancestor: CALayer? = layer
        while let current = ancestor {
            if current === root { return layer.convertTime(now, from: nil) }
            ancestor = current.superlayer
        }
        return root.convertTime(now, from: nil)
    }

    private func updateRate() {
        guard let layer else { return }
        Self.setRate(AlbumTransitionPlayback.shared.rate, on: layer)
    }

    /// Rebase at the current local time so dragging the slider never jumps the animation.
    static func setRate(_ rate: Double, on layer: CALayer, now: CFTimeInterval = CACurrentMediaTime()) {
        let local = layer.convertTime(now, from: nil)
        let parent = layer.superlayer?.convertTime(now, from: nil) ?? now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.speed = Float(rate)
        layer.beginTime = parent
        layer.timeOffset = local
        CATransaction.commit()
    }
}

#if APP_CHECKS
@MainActor func checkAlbumTransitionClock() {
    let root = CALayer(), child = CALayer()
    root.addSublayer(child)
    let now = CACurrentMediaTime()
    let before = child.convertTime(now, from: nil)
    AlbumTransitionClock.setRate(0.02, on: root, now: now)
    precondition(abs(child.convertTime(now, from: nil) - before) < 0.00001, "Slowing down must preserve the current frame")
    let later = now + 2
    let slowed = child.convertTime(later, from: nil)
    precondition(abs(slowed - before - 0.04) < 0.00001)
    AlbumTransitionClock.setRate(1, on: root, now: later)
    precondition(abs(child.convertTime(later, from: nil) - slowed) < 0.00001, "Speeding up must preserve the current frame")
    precondition(abs(child.convertTime(later + 1, from: nil) - slowed - 1) < 0.00001)
    log("PASS: live album speed preserves the frame and the timing of child layers")
}
#endif
#endif
