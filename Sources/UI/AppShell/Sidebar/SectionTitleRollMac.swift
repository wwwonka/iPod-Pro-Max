#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Plays `SectionTitleTransition` on the sidebar's main title: a vertical text roll after a rail click.
@MainActor enum SectionTitleRollMac {
    /// Set by the rail click, used by the next title change only.
    static var pending: SectionTitleTransition = .none {
        didSet {
            guard pending != .none else { return }
            // Never left for a later change (a swipe) if this click's title change didn't come.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pending = .none }
        }
    }

    static func show(_ title: String, in label: NSTextField) {
        let transition = pending
        let old = label.stringValue
        guard old != title else { return }
        pending = .none
        label.stringValue = title
        guard !old.isEmpty, transition != .none, label.window != nil, let superview = label.superview else { return }
        label.wantsLayer = true
        let leaving = NSTextField(labelWithString: old)
        leaving.font = label.font; leaving.textColor = label.textColor
        leaving.alphaValue = label.alphaValue
        leaving.frame = label.frame
        leaving.wantsLayer = true
        superview.addSubview(leaving)
        let fade = { (layer: CALayer?, from: Float, to: Float) in
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = from; anim.toValue = to
            anim.duration = SectionTitleRollStyle.fadeDuration
            layer?.opacity = to
            layer?.add(anim, forKey: "titleFade")
        }
        fade(leaving.layer, 1, 0)
        fade(label.layer, 0, 1)
        if case .roll(let upward) = transition {
            // Flipped or not, "up" on screen is toward the window's top.
            let up: CGFloat = (superview.isFlipped ? -1 : 1) * label.frame.height * CGFloat(SectionTitleRollStyle.travel)
            let distance = upward ? up : -up
            let roll = { (layer: CALayer?, from: CGFloat, to: CGFloat) in
                let spring = CASpringAnimation(keyPath: "transform.translation.y")
                spring.damping = SectionTitleRollStyle.springDamping
                spring.stiffness = SectionTitleRollStyle.springStiffness
                spring.mass = SectionTitleRollStyle.springMass
                spring.fromValue = from; spring.toValue = to
                spring.duration = min(spring.settlingDuration, SectionTitleRollStyle.maxDuration)
                layer?.add(spring, forKey: "titleRoll")
            }
            roll(leaving.layer, 0, distance)
            leaving.layer?.transform = CATransform3DMakeTranslation(0, distance, 0)
            roll(label.layer, -distance, 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + SectionTitleRollStyle.maxDuration + 0.05) { leaving.removeFromSuperview() }
    }
}
#endif
