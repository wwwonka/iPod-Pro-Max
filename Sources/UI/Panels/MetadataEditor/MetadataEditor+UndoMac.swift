#if canImport(AppKitBackend)
import AppKit
import Foundation

extension MetadataEditorWindowController {
    // MARK: - Undo / Redo

    /// Changes the draft, which can then be undone if it made a difference.
    func edit(_ actionName: String, _ change: (inout Draft) -> Void) {
        let before = draft
        var after = draft
        change(&after)
        draft = after
        if after != before { recordUndo(actionName, from: before) }
    }

    func recordUndo(_ actionName: String, from before: Draft) {
        guard !isApplyingUndo else { return }
        editorUndoManager.registerUndo(withTarget: self) { $0.restore(before, actionName: actionName) }
        editorUndoManager.setActionName(actionName)
    }

    private func restore(_ restored: Draft, actionName: String) {
        let current = draft
        editorUndoManager.registerUndo(withTarget: self) { $0.restore(current, actionName: actionName) }
        editorUndoManager.setActionName(actionName)

        isApplyingUndo = true
        defer { isApplyingUndo = false }
        autocompleteController.dismiss()
        pendingUndo = nil
        pendingSliderUndo = nil
        if window?.firstResponder is NSTextView {
            window?.makeFirstResponder(tabBarContainer)
        }
        draft = restored
        populateAllFields()
        updateNavButtons()
    }

    @discardableResult
    func performEditorUndo() -> Bool {
        guard editorUndoManager.canUndo else { return false }
        editorUndoManager.undo()
        return true
    }

    @discardableResult
    func performEditorRedo() -> Bool {
        guard editorUndoManager.canRedo else { return false }
        editorUndoManager.redo()
        return true
    }

    func observeEditingForUndo() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyControlDidBeginEditing(_:)),
            name: NSControl.textDidBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyControlDidEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidBeginEditing(_:)),
            name: NSText.didBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidChange(_:)),
            name: NSText.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidEndEditing(_:)),
            name: NSText.didEndEditingNotification,
            object: nil
        )
    }

    @objc private func anyTextViewDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView, tv === commentsTextView else { return }
        updateCommentsHeight()
    }

    func updateCommentsHeight() {
        guard let layoutManager = commentsTextView.layoutManager,
              let textContainer = commentsTextView.textContainer,
              let commentsHeightConstraint else { return }
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let inset = commentsTextView.textContainerInset
        let contentHeight = ceil(usedRect.height + inset.height * 2 + 2)
        let clamped = min(110, max(22, contentHeight))
        if abs(commentsHeightConstraint.constant - clamped) > 0.5 {
            commentsHeightConstraint.constant = clamped
        }
        let needsScroll = contentHeight > 110
        if commentsScrollView?.hasVerticalScroller != needsScroll {
            commentsScrollView?.hasVerticalScroller = needsScroll
        }
    }

    /// Everything typed in a field or text view is undone at once.
    @objc private func anyControlDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        pendingUndo = (ObjectIdentifier(control), draft)
    }

    @objc private func anyControlDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        syncFieldToDraft(control)
        finishPendingUndo(of: control, "Edit Metadata")
    }

    @objc private func anyTextViewDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        pendingUndo = (ObjectIdentifier(tv), draft)
    }

    @objc private func anyTextViewDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        commitTextViewsToDraft()
        finishPendingUndo(of: tv, tv === lyricsTextView ? "Edit Lyrics" : "Edit Comments")
    }

    func finishPendingUndo(of editor: AnyObject, _ actionName: String) {
        guard let pending = pendingUndo, pending.editor == ObjectIdentifier(editor) else { return }
        if pending.draft != draft { recordUndo(actionName, from: pending.draft) }
        pendingUndo = nil
    }
}
#endif
