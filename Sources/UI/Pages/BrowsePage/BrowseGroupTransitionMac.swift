import AppLogic
#if canImport(AppKitBackend)
import AppKit
import ObjectiveC
import MacTheme

@MainActor private var browseGroupKey: UInt8 = 0

/// One identity per native detail view. Updates within the same group (favorites, playback,
/// search, device progress) never restart the transition or schedule background work.
@MainActor enum BrowseGroupTransition {
    private final class Identity: NSObject {
        var value: String
        init(_ value: String) { self.value = value }
    }

    static func update(_ view: NSView, identity: String, reduceMotion: Bool? = nil) {
        guard let previous = objc_getAssociatedObject(view, &browseGroupKey) as? Identity else {
            objc_setAssociatedObject(view, &browseGroupKey, Identity(identity), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return
        }
        guard previous.value != identity else { return }
        previous.value = identity
        let reduced = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [fade]
        if !reduced {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = (view.superview?.isFlipped == true ? 1 : -1) * ViewTransitionTiming.groupRise
            rise.toValue = 0
            group.animations?.append(rise)
        }
        let slowmo = ProcessInfo.processInfo.environment["IPPM_QA_SLOWMO"].flatMap(Double.init) ?? 1
        group.duration = (reduced ? ViewTransitionTiming.reducedFade : ViewTransitionTiming.groupFade) * slowmo
        group.animations?.forEach { $0.duration = group.duration }
        let curve = ViewTransitionTiming.curve
        group.timingFunction = CAMediaTimingFunction(controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3))
        // The model stays visible. Replacing this one animation also handles rapid group changes.
        layer.add(group, forKey: "browseGroup")
    }
}

#if APP_CHECKS
@MainActor func checkBrowseGroupTransition() {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    BrowseGroupTransition.update(view, identity: "Artist A", reduceMotion: false)
    precondition(view.layer?.animation(forKey: "browseGroup") == nil)
    BrowseGroupTransition.update(view, identity: "Artist B", reduceMotion: false)
    let movement = view.layer?.animation(forKey: "browseGroup") as? CAAnimationGroup
    precondition(movement?.animations?.count == 2)
    view.layer?.removeAllAnimations()
    BrowseGroupTransition.update(view, identity: "Artist B", reduceMotion: false)
    precondition(view.layer?.animation(forKey: "browseGroup") == nil, "Unrelated updates must not animate the same group")
    BrowseGroupTransition.update(view, identity: "Artist C", reduceMotion: true)
    let reduced = view.layer?.animation(forKey: "browseGroup") as? CAAnimationGroup
    precondition(reduced?.animations?.count == 1, "Reduce Motion must omit the translation")
    log("PASS: Browse group changes animate once; same-group updates stay still; Reduce Motion only fades")
}
#endif
#endif
