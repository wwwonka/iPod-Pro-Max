#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

/// Shared bottom-to-top reveal matching `AlbumPageTransition.enter` (`ViewTransitionTiming`).
@MainActor func addBottomToTopScrollReveal(to view: NSView, flipped: Bool, textLayer: CALayer? = nil,
                                           rise: CGFloat = CGFloat(ViewTransitionTiming.rowRise), duration: Double = ViewTransitionTiming.rowFade) {
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let duration = reduceMotion ? ViewTransitionTiming.reducedFade : duration
    let timing = CAMediaTimingFunction(name: .easeOut)
    let opacity = CABasicAnimation(keyPath: "opacity")
    opacity.fromValue = 0
    opacity.toValue = 1
    var animations: [CAAnimation] = [opacity]
    if !reduceMotion {
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = flipped ? rise : -rise
        move.toValue = 0
        animations.append(move)
    }
    let group = CAAnimationGroup()
    group.animations = animations
    group.duration = duration
    group.animations?.forEach { $0.duration = duration }
    group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
    group.fillMode = .backwards
    group.timingFunction = timing
    layer.add(group, forKey: "scrollReveal")

    if let textLayer {
        let lead = reduceMotion ? 0 : ViewTransitionTiming.rowTextLead
        let textOpacity = CABasicAnimation(keyPath: "opacity")
        textOpacity.fromValue = 0
        textOpacity.toValue = 1
        textOpacity.duration = max(0.1, duration - lead)
        textOpacity.beginTime = textLayer.convertTime(CACurrentMediaTime(), from: nil) + lead
        textOpacity.fillMode = .backwards
        textOpacity.timingFunction = timing
        textLayer.add(textOpacity, forKey: "scrollRevealText")
    }
}
#endif
