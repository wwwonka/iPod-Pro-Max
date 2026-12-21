#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// The empty state of a cover grid, drawn under its bar: it takes no clicks.
@MainActor final class GridEmptyCover: NSView {
    private let state = PlaylistEmptyStateView()
    var content: EmptyStateContent {
        get { state.content }
        set { state.content = newValue; needsLayout = true }
    }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(state)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        state.place(width: bounds.width, topMin: 0, availableHeight: bounds.height)
    }
}
#endif
