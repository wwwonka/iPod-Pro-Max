import Foundation

/// Visual constants and dot geometry for sidebar section swipes, page dots, and the rail ghost.
public enum SidebarSwipeStyle {
    // Swipe & snap transitions
    public static let dotsLinger = 1.3
    public static let pageSpringDamping = 46.0
    public static let pageSpringStiffness = 600.0
    public static let pageSpringMaxDuration = 0.35
    public static let settleSpringDamping = 40.0
    public static let settleSpringStiffness = 480.0

    /// How far a spring released at rest has gone at `time`, from 0 to 1: Core Animation's own curve,
    /// for what must move with a page without being one. Held at 1 rather than passing it.
    public static func springProgress(at time: Double, damping: Double, stiffness: Double) -> Double {
        let natural = stiffness.squareRoot()
        let ratio = damping / (2 * natural)
        guard ratio < 1 else { return min(1, 1 - exp(-natural * time) * (1 + natural * time)) }
        let decay = ratio * natural
        let swing = natural * (1 - ratio * ratio).squareRoot()
        return min(1, 1 - exp(-decay * time) * (cos(swing * time) + decay / swing * sin(swing * time)))
    }

    /// The strip's positions, in pages, from `start` to `end` while its spring plays: `time` goes from
    /// 0 to 1. Each page passed on the way has its own point, so that it is seen alone for that instant.
    public static func springPath(from start: Double, to end: Double, damping: Double, stiffness: Double,
                                  duration: Double) -> [(time: Double, position: Double)] {
        let steps = max(1, Int((duration * 120).rounded(.up)))
        var path = [(time: 0.0, position: start)]
        for step in 1...steps {
            let time = Double(step) / Double(steps), last = path[path.count - 1]
            let position = step == steps ? end : start + (end - start) * springProgress(
                at: duration * time, damping: damping, stiffness: stiffness)
            let low = min(last.position, position), high = max(last.position, position)
            let passed = stride(from: low.rounded(.up), through: high, by: 1).filter { $0 > low && $0 < high }
            for page in end < start ? passed.reversed() : passed {
                path.append((last.time + (time - last.time) * (page - last.position) / (position - last.position), page))
            }
            path.append((time, position))
        }
        return path
    }

    // Page dots pill
    public static let dotSize = 5.0
    public static let dotGap = 7.0
    public static let pillPadX = 8.0
    public static let pillPadY = 5.0
    public static let dotsBottomMargin = 18.0
    public static let dotHoverDuration = 0.18
    public static let dotBlendDuration = 0.25
    public static let dotsRevealDuration = 0.22
    public static let dotsConcealDuration = 0.35
    public static let dotsRiseOffset = 8.0
    public static let dotsRiseSpringDamping = 18.0
    public static let dotsRiseSpringStiffness = 260.0
    public static let dotsShadowOpacity: Float = 0.35
    public static let dotsShadowRadius = 4.0
    public static let dotsShadowOffsetY = -1.5
    public static let veilOpacityDark = 0.035
    public static let veilOpacityLight = 0.018
    public static let borderOpacityDark = 0.1
    public static let borderOpacityLight = 0.08
    public static let restDotAlpha = 0.25
    public static let hoveredDotAlpha = 0.5

    // Rail ghost behind icons
    public static let ghostBlurRadius = 18.0
    public static let ghostOpacity: Float = 0.20
    public static let ghostFadeDuration = 0.45
}

public enum PageDotsLayout {
    public static func pillWidth(count: Int) -> Double {
        let n = Double(max(count, 1))
        return SidebarSwipeStyle.pillPadX * 2 + n * SidebarSwipeStyle.dotSize + (n - 1) * SidebarSwipeStyle.dotGap
    }

    public static var pillHeight: Double {
        SidebarSwipeStyle.pillPadY * 2 + SidebarSwipeStyle.dotSize
    }

    public static func dotOriginX(index: Int) -> Double {
        SidebarSwipeStyle.pillPadX + Double(index) * (SidebarSwipeStyle.dotSize + SidebarSwipeStyle.dotGap)
    }

    public static func dotIndex(atX x: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let step = SidebarSwipeStyle.dotSize + SidebarSwipeStyle.dotGap
        let raw = Int(((x - SidebarSwipeStyle.pillPadX + SidebarSwipeStyle.dotGap / 2) / step).rounded(.down))
        return max(0, min(count - 1, raw))
    }

    public static func litAmount(index: Int, current: Int, blendTarget: Int?, blendProgress: Double) -> Double {
        var lit = index == current ? 1.0 : 0.0
        if let blendTarget, blendTarget != current {
            if index == current { lit = 1 - blendProgress }
            else if index == blendTarget { lit = blendProgress }
        }
        return lit
    }

    public static func dotAlpha(lit: Double, hovered: Bool) -> Double {
        let rest = hovered ? SidebarSwipeStyle.hoveredDotAlpha : SidebarSwipeStyle.restDotAlpha
        return rest + (1 - rest) * lit
    }
}

/// The section title's vertical roll on a rail click: the old title steps aside quickly, the new one
/// follows a moment later and settles gently.
public enum SectionTitleRollStyle {
    /// One title's part in the roll.
    public struct Part: Sendable {
        public let delay: Double
        public let moveDuration: Double
        public let fadeDuration: Double
        /// Cubic-bezier control points.
        public let curve: (Float, Float, Float, Float)
    }
    /// Share of the title's height that both titles travel.
    public static let travel = 0.6
    /// Size of a title at the far end of its travel, anchored at its leading edge.
    public static let farScale = 0.96
    public static let leaving = Part(delay: 0, moveDuration: 0.2, fadeDuration: 0.12, curve: (0.4, 0, 1, 1))
    public static let entering = Part(delay: 0.04, moveDuration: 0.3, fadeDuration: 0.2, curve: (0.16, 1, 0.3, 1))
    /// Reduce Motion: both titles cross-fade in place.
    public static let reducedFade = Part(delay: 0, moveDuration: 0, fadeDuration: 0.15, curve: (0.25, 0.1, 0.25, 1))
}
