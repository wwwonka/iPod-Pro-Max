#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ClickToDeselectView: NSView {
    var onClickOutside: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClickOutside?()
        super.mouseDown(with: event)
    }
}

/// Bottom-bar icon button that renders via an internal `NSImageView` (supporting SF Symbol `.appear`
/// transitions like MediaRail pinned icons), reports hover states, and forwards right-click context actions.
/// The bottom bar's buttons all share one square, so their glyphs line up on one centre line.
enum MetadataEditorMetrics {
    static let actionButton = NSSize(width: 28, height: 28)
}

/// NSWindow subclass forwarding Cmd+Z / Cmd+Shift+Z and Edit menu Undo/Redo actions cleanly to Get Info's UndoManager.
final class MetadataEditorWindow: NSWindow {
    var onUndo: (() -> Bool)?
    var onRedo: (() -> Bool)?
    var canUndoExternal: (() -> Bool)?
    var canRedoExternal: (() -> Bool)?
    var undoTitleExternal: (() -> String)?
    var redoTitleExternal: (() -> String)?
    var onPreviousTrack: (() -> Bool)?
    var onNextTrack: (() -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command && !(firstResponder is NSTextView) {
                if event.keyCode == 123 {
                    _ = onPreviousTrack?()
                    return true
                } else if event.keyCode == 124 {
                    _ = onNextTrack?()
                    return true
                }
            }
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                if flags == .command {
                    if let tv = firstResponder as? NSTextView, tv.undoManager?.canUndo == true {
                        return super.performKeyEquivalent(with: event)
                    }
                    if onUndo?() == true { return true }
                } else if flags == [.command, .shift] {
                    if let tv = firstResponder as? NSTextView, tv.undoManager?.canRedo == true {
                        return super.performKeyEquivalent(with: event)
                    }
                    if onRedo?() == true { return true }
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc func undo(_ sender: Any?) {
        _ = onUndo?()
    }

    @objc func redo(_ sender: Any?) {
        _ = onRedo?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) {
            let enabled = canUndoExternal?() ?? false
            if let menuItem = item as? NSMenuItem {
                let name = undoTitleExternal?() ?? ""
                menuItem.title = name.isEmpty ? "Undo" : "Undo \(name)"
            }
            return enabled
        }
        if item.action == #selector(redo(_:)) {
            let enabled = canRedoExternal?() ?? false
            if let menuItem = item as? NSMenuItem {
                let name = redoTitleExternal?() ?? ""
                menuItem.title = name.isEmpty ? "Redo" : "Redo \(name)"
            }
            return enabled
        }
        return super.validateUserInterfaceItem(item)
    }
}
#endif
