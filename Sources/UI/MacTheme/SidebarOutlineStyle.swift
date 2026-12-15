import Foundation

/// Visual constants for the sidebar outline view and row drag feedback on macOS.
public enum SidebarOutlineStyle {
    /// Horizontal origin of every level-1 sidebar row so sections align whether or not any row expands.
    public static let firstRowX = 25.0
    public static let dragThreshold = 4.0
    public static let inlineEditDelay = 0.35
    public static let inlineEditHitOutsetX = 2.0
    public static let inlineEditHitOutsetY = 4.0
    public static let folderCollapseDuration = 0.18
    public static let reorderSlideDuration = 0.2
    public static let floatingAlpha = 0.85
    public static let floatingShadowOpacity: Float = 0.25
    public static let floatingShadowRadius = 6.0
    public static let floatingShadowOffsetY = -2.0
    public static let insertionCircleDiameter = 7.0
    public static let insertionLineWidth = 2.0
    public static let insertionCircleStrokeWidth = 1.8
    public static let insertionTrailingInset = 8.0
    public static let insertionDefaultCircleX = 10.0
    public static let insertionViewHeight = 8.0
    public static let escapeKeyCode: UInt16 = 53
    public static let mainHeaderHeight = 38.0
    public static let mainAddButtonSize = 24.0
    public static let subheaderAddButtonSize = 22.0
    public static let mainAddGlyphSize = 15.0
    public static let subheaderAddGlyphSize = 14.0
    public static let addButtonTrailing = 8.0
    public static let addMenuGap = 2.0
    public static let inactiveTextOpacity = 0.45
    public static let scrollTopTolerance = 0.5
    public static let renameCornerRadius = 5.0
    public static let renameTextInset = 2.0
    public static let renameBoxPadding = 3.0
    public static let syncIndicatorSize = 14.0
    public static let syncWarningGlyphSize = 12.0
    public static let addButtonFadeIn = 0.2
    public static let addButtonFadeOut = 0.3
}
