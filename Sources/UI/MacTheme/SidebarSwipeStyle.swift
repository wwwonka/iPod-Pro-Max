import Foundation

/// Visual constants and dot geometry for sidebar section swipes, page dots, and the rail ghost.
public enum SidebarSwipeStyle {
    // Swipe & snap transitions
    public static let dotsLinger = 1.3
    public static let pageSpringDamping = 26.0
    public static let pageSpringStiffness = 360.0
    public static let pageSpringMaxDuration = 0.55
    public static let settleSpringDamping = 24.0
    public static let settleSpringStiffness = 300.0
    public static let pictureFadeDuration = 0.45
    public static let swapTimeout = 0.5
    public static let deviceSnapDelay = 0.28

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
