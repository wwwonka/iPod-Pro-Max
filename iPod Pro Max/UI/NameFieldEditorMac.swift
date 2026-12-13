#if canImport(AppKitBackend)
import AppKit

final class NameTextField: NSTextField {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
}

/// The cell owns its editor so the window's other text controls keep their standard behavior.
final class NameTextFieldCell: NSTextFieldCell {
    private lazy var nameEditor: NameFieldEditor = {
        let editor = NameFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        return editor
    }()
    override func fieldEditor(for controlView: NSView) -> NSTextView? { nameEditor }
}

final class NameFieldEditor: NSTextView {
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        NSCursor.arrow.set()
        return accepted
    }
    override func mouseEntered(with event: NSEvent) { cursor(at: convert(event.locationInWindow, from: nil)).set() }
    var textCursorRect: NSRect {
        guard !string.isEmpty, let layoutManager, let textContainer else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs), in: textContainer)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        return rect.intersection(visibleRect)
    }
    func cursor(at point: NSPoint) -> NSCursor { textCursorRect.contains(point) ? .iBeam : .arrow }
    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .arrow)
        let rect = textCursorRect
        if !rect.isEmpty && !rect.isNull { addCursorRect(rect, cursor: .iBeam) }
    }
    override func cursorUpdate(with event: NSEvent) { cursor(at: convert(event.locationInWindow, from: nil)).set() }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        cursor(at: convert(event.locationInWindow, from: nil)).set()
    }
    override func didChangeText() {
        super.didChangeText()
        window?.invalidateCursorRects(for: self)
    }
}
#endif
