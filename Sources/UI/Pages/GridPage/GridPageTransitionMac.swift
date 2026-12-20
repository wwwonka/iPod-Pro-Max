#if canImport(AppKitBackend)
import AppKit
import MacTheme

@MainActor enum GridPageTransition {
    static let animationKey = "gridPageTransition"

    struct State: Equatable {
        var origin: NSPoint
        var selection: Set<String>
    }

    struct Change {
        var identity: String
        var restored: State?
        var shouldAnimate: Bool
    }

    final class StateCache {
        private var current: String?
        private var saved: [String: State] = [:]

        func change(to identity: String?, capturing state: State) -> Change? {
            guard let identity else {
                current = nil
                return nil
            }
            guard let current else {
                self.current = identity
                guard let restored = saved[identity] else { return nil }
                return Change(identity: identity, restored: restored, shouldAnimate: false)
            }
            guard current != identity else { return nil }
            saved[current] = state
            let restored = saved[identity]
            self.current = identity
            return Change(identity: identity, restored: restored, shouldAnimate: true)
        }
    }

    static func play(on view: NSView, reduceMotion: Bool) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let continuing = layer.animation(forKey: animationKey) != nil
        let presentation = layer.presentation()

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = continuing ? (presentation?.opacity ?? 0) : 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [fade]
        if !reduceMotion {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = continuing
                ? (presentation?.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0)
                : (view.isFlipped ? ViewTransitionTiming.groupRise : -ViewTransitionTiming.groupRise)
            rise.toValue = 0
            group.animations?.append(rise)
        }
        let curve = ViewTransitionTiming.curve
        group.duration = reduceMotion ? ViewTransitionTiming.reducedFade : ViewTransitionTiming.groupFade
        group.timingFunction = CAMediaTimingFunction(controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3))
        layer.add(group, forKey: animationKey)
    }
}
#endif
