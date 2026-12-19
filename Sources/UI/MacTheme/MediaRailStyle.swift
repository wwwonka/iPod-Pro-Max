import Foundation

/// Visual constants and slot geometry for the media rail on macOS.
public enum MediaRailStyle {
    public static let menuFontSize = 15.0
    public static let fallbackMenuTitleWidth = 80.0
    public static let buttonSlideDuration = 0.2
    public static let deviceAppearDuration = 0.25
    public static let deviceDisappearDuration = 0.2
    public static let reorderSlideDuration = 0.2
    public static let reorderSnapDuration = 0.15
    public static let dividerHorizontalInset = 4.0
    public static let dividerHeight = 1.0
    public static let dropHitOutset = 8.0
    public static let swipePlateOpacity = 0.065
    public static let swipeNudge = 6.0
    /// The highlight goes at most half way to the neighbour under the fingers, so that a fade from
    /// one to the other is always left to see when they lift, even after a drag to the very end.
    public static let swipeMaxLean = 0.5
    /// No longer than the sidebar's page takes to land; a fade caught half way has less left to do.
    public static let swipeFade = 0.26
    public static let swipeMinFade = 0.14

    public static func swipeLean(progress: Double) -> Double { min(max(progress, 0), 1) * swipeMaxLean }
    /// `distance`: how much opacity is left to cross, from 0 to 1.
    public static func swipeFadeDuration(distance: Double) -> Double {
        min(swipeFade, max(swipeMinFade, swipeFade * distance))
    }
}

public enum MediaRailLayout {
    public static func deviceButtonY(
        containerHeight: Double, titleBarHeight: Double, topGap: Double, buttonSize: Double
    ) -> Double {
        containerHeight - titleBarHeight - topGap - buttonSize
    }

    /// Vertical origin for a section button in `slot` (0 = first main library slot).
    public static func slotY(
        slot: Int,
        containerHeight: Double,
        titleBarHeight: Double,
        topGap: Double,
        buttonSize: Double,
        pitch: Double,
        separatorExtra: Double,
        libraryCount: Int,
        hasDevices: Bool
    ) -> Double {
        let gap = slot >= libraryCount ? separatorExtra : 0
        let deviceGap = hasDevices ? pitch + separatorExtra : 0
        return deviceButtonY(containerHeight: containerHeight, titleBarHeight: titleBarHeight, topGap: topGap, buttonSize: buttonSize)
            - deviceGap - Double(slot) * pitch - gap
    }

    public static func extrasDividerY(
        lastMainY: Double,
        firstExtraY: Double,
        buttonSize: Double
    ) -> Double {
        (lastMainY + firstExtraY + buttonSize) / 2
    }
}
