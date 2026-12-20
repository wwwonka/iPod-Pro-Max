import Foundation

/// Visual metrics, timing constants, and header geometry for macOS window chrome and sidebar transitions.
public enum WindowChromeMetrics {
    public static let sidebarAnimationDuration = 0.32
    public static let sidebarPlusFadeOutDuration = 0.08
    public static let sidebarRetryDelay = 0.15
    public static let sidebarMaxRetries = 40
    public static let minSplitWidth = 500.0
    public static let benchRetryDelay = 0.1
    public static let benchMaxAttempts = 100

    // Player header leading Back navigation
    public static let backButtonLeading = 72.0
    public static let backButtonFullScreenHiddenLeading = 52.0
    public static let backButtonFullScreenRevealedLeading = 76.0
    public static let backButtonToTransportGap = 8.0
    public static let backButtonShiftDuration = 0.12
    public static let backButtonRevealDuration = 0.12

    // Player header trailing controls
    public static let queueButtonXGap = 8.0
    public static let queueButtonY = 9.0
    public static let queueButtonWidth = 39.0
    public static let queueButtonHeight = 26.0
    public static let searchFieldTrailing = 182.0
    public static let searchFieldY = 10.0
    public static let searchFieldWidth = 170.0
    /// From the search field's visible right edge to the window's.
    public static let searchFieldRightGap = searchFieldTrailing - searchFieldWidth
    public static let searchFieldHeight = 24.0
    public static let searchButtonTrailing = 51.0
    public static let searchButtonY = 9.0
    public static let searchButtonWidth = 39.0
    public static let searchButtonHeight = 26.0
    public static let trailingControlsWithField = 194.0
    public static let trailingControlsWithButton = 63.0
    public static let trailingControlsEmpty = 12.0

    // Launch & debug window placement
    public static let launchTimeoutNanoseconds: UInt64 = 4_000_000_000
    public static let snapshotWindowOriginX = 120.0
    public static let snapshotWindowOriginY = 120.0
    public static let inactiveCompanionRect = (x: 1400.0, y: 120.0, width: 160.0, height: 120.0)
}
