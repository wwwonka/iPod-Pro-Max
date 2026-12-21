#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import MacTheme

/// Plays `RevealMotion` on layers. Only animations: the views themselves always stay visible, so that
/// stopping one, or reusing its view, leaves nothing to restore.
@MainActor enum RevealMac {
    private static let key = "scrollReveal"
    private static let textKey = "scrollRevealText"

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// `downward`: y grows downward in the layer that holds `layer`.
    static func play(_ motion: RevealMotion, on layer: CALayer, texts: [CALayer] = [], downward: Bool) {
        play(motion, on: layer, texts: texts, downward: downward, delay: 0)
    }

    static func play(_ motion: RevealMotion, on layer: CALayer, texts: [CALayer] = [],
                     downward: Bool, delay: TimeInterval) {
        var animations: [CAAnimation] = [fade(from: motion.startOpacity)]
        if motion.rise != 0 {
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = CGFloat(downward ? motion.rise : -motion.rise)
            move.toValue = 0
            animations.append(move)
        }
        animations.forEach { $0.duration = motion.card.duration }
        let group = CAAnimationGroup()
        group.animations = animations
        add(group, motion.card, to: layer, key: key, delay: delay)
        for text in texts { add(fade(from: motion.startOpacity), motion.text, to: text, key: textKey, delay: delay) }
    }

    /// Reveals something the user just added, whole: it has no card for its text to follow.
    static func play(_ motion: RevealMotion = .row, on view: NSView, reduceMotion: Bool? = nil) {
        play(motion, on: view, reduceMotion: reduceMotion, delay: 0)
    }

    static func play(_ motion: RevealMotion, on view: NSView, reduceMotion: Bool?, delay: TimeInterval) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        play(motion.respecting(reduceMotion: reduceMotion ?? reducesMotion), on: layer,
             downward: view.superview?.isFlipped ?? false, delay: delay)
    }

    /// Invisible until `play` or `stop`. A finished animation that holds: nothing runs meanwhile.
    static func hold(_ layer: CALayer) {
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.duration = 0.001
        hidden.fillMode = .both
        hidden.isRemovedOnCompletion = false
        layer.add(hidden, forKey: key)
    }

    static func stop(_ layer: CALayer?) {
        layer?.removeAnimation(forKey: key)
        layer?.removeAnimation(forKey: textKey)
    }

    private static func fade(from opacity: Double) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 1
        return fade
    }

    private static func add(_ animation: CAAnimation, _ track: RevealMotion.Track, to layer: CALayer,
                            key: String, delay: TimeInterval) {
        let curve = RevealMotion.curve
        animation.duration = track.duration
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + track.delay + delay
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3))
        layer.add(animation, forKey: key)
    }
}

/// The reveal of album tiles and artist rows.
@MainActor func addBottomToTopScrollReveal(to view: NSView, flipped: Bool, textLayer: CALayer? = nil,
                                           rise: CGFloat = CGFloat(ViewTransitionTiming.rowRise), duration: Double = ViewTransitionTiming.rowFade) {
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    let motion = RevealMotion(rise: Double(rise), duration: duration).respecting(reduceMotion: RevealMac.reducesMotion)
    RevealMac.play(motion, on: layer, texts: textLayer.map { [$0] } ?? [], downward: flipped)
}
#endif
