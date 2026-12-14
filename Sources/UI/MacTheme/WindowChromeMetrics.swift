import Foundation

/// Visual metrics, timing constants, and header geometry for macOS window chrome and sidebar transitions.
public enum WindowChromeMetrics {
    public static let sidebarAnimationDuration = 0.32
    public static let sidebarPlusFadeOutDuration = 0.08
    public static let sidebarRetryDelay = 0.15
    public static let sidebarMaxRetries = 40
    public static let minSplitWidth = 500.0

    // Legacy overlay sidebar (`IPPM_LEGACY_SPLIT=1`)
    public static let legacySlideDuration = 0.3
    public static let legacySlideCompletionPad = 0.02
    public static let legacyLayoutObserverTimeout = 0.1
    public static let legacyReadyRetryDelay = 0.1
    public static let legacyReadyMaxAttempts = 100
    public static let legacyDragFinishSafetyDelay = 1.0
    public static let legacyMinColumnWidth = 150.0
    public static let legacyFallbackAreaWidth = 1100.0
    public static let legacyHandleWidth = 8.0

    // Player header trailing controls
    public static let queueButtonXGap = 8.0
    public static let queueButtonY = 9.0
    public static let queueButtonWidth = 39.0
    public static let queueButtonHeight = 26.0
    public static let searchFieldTrailing = 182.0
    public static let searchFieldY = 10.0
    public static let searchFieldWidth = 170.0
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
