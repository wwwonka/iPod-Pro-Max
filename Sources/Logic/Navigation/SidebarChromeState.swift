import Foundation

/// State machine for the sidebar's availability, open/closed preference, early pre-restore
/// overrides, persisted width, and drag-to-collapse transitions.
public struct SidebarChromeState: Equatable, Sendable {
    public static let narrowest = 128.0
    public static let snapShutBelow = 64.0
    public static let snapOpenAbove = 80.0
    public static let defaultMaxWidth = 400.0
    public static let minContentWidth = 760.0

    public var isOpen = true
    public var isAvailable = true
    public var wantsAvailable = true
    public private(set) var preferencesRestored = false
    public private(set) var changedBeforeRestore = false
    public private(set) var widthBeforeRestore: Double?
    public private(set) var pendingWidth: Double?
    public var persistedWidth: Double

    public init(defaultWidth: Double = 203.0) {
        self.persistedWidth = defaultWidth
    }

    public var isShown: Bool { isOpen && isAvailable }

    public static func clampWidth(_ width: Double, maxWidth: Double = defaultMaxWidth) -> Double {
        min(max(width, narrowest), maxWidth)
    }

    public static func clampLegacyDragWidth(
        _ x: Double,
        areaWidth: Double,
        maxWidth: Double = defaultMaxWidth,
        panelMargin: Double
    ) -> Double {
        let upper = max(narrowest, min(maxWidth, areaWidth - minContentWidth - panelMargin))
        return min(max(x, narrowest), upper).rounded()
    }

    @discardableResult
    public mutating func toggle() -> Bool {
        if !preferencesRestored { changedBeforeRestore = true }
        isOpen.toggle()
        return isOpen
    }

    public mutating func setAtOnce(open: Bool) {
        if !preferencesRestored { changedBeforeRestore = true }
        isOpen = open
    }

    /// Reconciles late-arriving preferences with any user action made before settings loaded.
    public mutating func restore(
        open: Bool,
        width: Double?
    ) -> (isOpen: Bool, initialWidth: Double?, flushWidth: Double?) {
        if !changedBeforeRestore { isOpen = open }
        preferencesRestored = true
        let initialWidth = widthBeforeRestore ?? width
        let flushWidth = widthBeforeRestore
        widthBeforeRestore = nil
        return (isOpen, initialWidth, flushWidth)
    }

    public mutating func beginPersistence(width: Double?) {
        pendingWidth = width
    }

    public mutating func takePendingClampedWidth(maxWidth: Double = defaultMaxWidth) -> Double? {
        guard let width = pendingWidth else { return nil }
        pendingWidth = nil
        let clamped = Self.clampWidth(width, maxWidth: maxWidth)
        persistedWidth = clamped
        return clamped
    }

    public mutating func recordDragWidth(_ rawWidth: Double) -> Double {
        let value = rawWidth.rounded()
        persistedWidth = value
        if !preferencesRestored { widthBeforeRestore = value }
        return value
    }

    /// The divider was dragged past half the narrowest width and collapsed the pane.
    @discardableResult
    public mutating func collapseByDrag() -> Bool {
        guard isOpen else { return false }
        if !preferencesRestored { changedBeforeRestore = true }
        isOpen = false
        return true
    }

    /// The user dragged back right past the collapse threshold before releasing.
    @discardableResult
    public mutating func reopenByDrag() -> Bool {
        guard !isOpen else { return false }
        isOpen = true
        return true
    }

    /// Finalizes a drag-collapse once the tracking pass ends, saving the pre-drag width for reopening.
    public mutating func finishCollapsedByDrag(restoringWidth width: Double?) -> Double? {
        guard !isOpen else { return nil }
        guard let width, width >= Self.narrowest else { return nil }
        let value = width.rounded()
        persistedWidth = value
        if !preferencesRestored { widthBeforeRestore = value }
        return value
    }
}
