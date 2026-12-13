#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

extension MetadataEditorWindowController {
    // MARK: - Undo / Redo

    func captureSnapshot() -> EditorSnapshot {
        EditorSnapshot(
            draft: draft,
            multiTracks: multiTracks,
            dirtyFields: dirtyFields,
            multiArtworkByTrackID: multiArtworkByTrackID
        )
    }

    static func hasUndoableDifference(from a: EditorSnapshot, to b: EditorSnapshot) -> Bool {
        if a.dirtyFields != b.dirtyFields { return true }
        if a.multiTracks != b.multiTracks { return true }
        if a.multiArtworkByTrackID != b.multiArtworkByTrackID { return true }
        if a.draft?.track != b.draft?.track { return true }
        if a.draft?.artworks.count != b.draft?.artworks.count { return true }
        if a.draft?.artworks.map(\.data) != b.draft?.artworks.map(\.data) { return true }
        if a.draft?.resetPlayCount != b.draft?.resetPlayCount { return true }
        if a.draft?.hasStartTime != b.draft?.hasStartTime || a.draft?.startTimeMs != b.draft?.startTimeMs { return true }
        if a.draft?.hasStopTime != b.draft?.hasStopTime || a.draft?.stopTimeMs != b.draft?.stopTimeMs { return true }
        return false
    }

    func recordUndo(_ actionName: String, from previousSnapshot: EditorSnapshot? = nil) {
        guard !isApplyingUndo else { return }
        let snap = previousSnapshot ?? captureSnapshot()
        editorUndoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(snap, actionName: actionName)
        }
        editorUndoManager.setActionName(actionName)
    }

    private func restoreSnapshot(_ snapshot: EditorSnapshot, actionName: String) {
        let current = captureSnapshot()
        isApplyingUndo = true
        defer { isApplyingUndo = false }

        editorUndoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(current, actionName: actionName)
        }
        editorUndoManager.setActionName(actionName)

        autocompleteController.dismiss()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        if window?.firstResponder is NSTextView {
            window?.makeFirstResponder(tabBarContainer)
        }

        draft = snapshot.draft
        multiTracks = snapshot.multiTracks
        dirtyFields = snapshot.dirtyFields
        multiArtworkByTrackID = snapshot.multiArtworkByTrackID

        if isMultiEdit {
            populateMultiEditFields(tracks: multiTracks)
        } else {
            populateAllFields()
        }
        updateHeader()
        updateRatingAndFavorite()
        updateSortingPlaceholders()
        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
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

    @objc private func anyControlDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        pendingControlUndoSnapshot = (ObjectIdentifier(control), captureSnapshot())
    }

    @objc private func anyControlDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        syncFieldToDraft(control)
        if let pending = pendingControlUndoSnapshot, pending.fieldID == ObjectIdentifier(control) {
            let current = captureSnapshot()
            if Self.hasUndoableDifference(from: pending.snapshot, to: current) {
                recordUndo("Edit Metadata", from: pending.snapshot)
            }
            pendingControlUndoSnapshot = nil
        }
    }

    @objc private func anyTextViewDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        pendingTextViewUndoSnapshot = (ObjectIdentifier(tv), captureSnapshot())
    }

    @objc private func anyTextViewDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        commitTextViewsToDraft()
        if let pending = pendingTextViewUndoSnapshot, pending.viewID == ObjectIdentifier(tv) {
            let current = captureSnapshot()
            if Self.hasUndoableDifference(from: pending.snapshot, to: current) {
                recordUndo(tv === lyricsTextView ? "Edit Lyrics" : "Edit Comments", from: pending.snapshot)
            }
            pendingTextViewUndoSnapshot = nil
        }
    }
}
#endif
