#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import SwiftCrossUI

/// Stands in front of SwiftCrossUI's `NSSplitViewResizingDelegate`: the divider stops at 128 pt, the
/// sidebar collapses past half that width, can reopen in the same gesture, and a completed
/// collapse restores the previous width when reopened. Everything else is SwiftCrossUI's own behavior, forwarded untouched.
@MainActor
final class SidebarSplitDelegateProxy: NSObject, NSSplitViewDelegate {
    private static let narrowest: CGFloat = 128
    private weak var target: NSSplitViewDelegate?
    private weak var chrome: MacChrome?
    var widthBeforeDrag: CGFloat?
    var inDefaultDetent = false
    private var collapsedSavedWidth: CGFloat?

    init(target: NSSplitViewDelegate, chrome: MacChrome) {
        self.target = target
        self.chrome = chrome
    }

    /// SwiftCrossUI lifts its bounds while it opens or closes the sidebar itself (the slide, or at once
    /// inside an update): it then returns the proposed minimum as is. Asked with a value no layout
    /// produces, the answer tells which case this is.
    private func boundsLifted(in splitView: NSSplitView) -> Bool {
        guard let target else { return false }
        let probe: CGFloat = -4096
        return target.splitView?(splitView, constrainMinCoordinate: probe, ofSubviewAt: 0) == probe
    }

    /// AppKit is tracking a divider drag (it fetches the events itself, inside `mouseDown`).
    private func userIsDragging(_ splitView: NSSplitView) -> Bool {
        guard let type = NSApp.currentEvent?.type, type == .leftMouseDragged || type == .leftMouseDown else { return false }
        return !boundsLifted(in: splitView)
    }

    /// Only a drag collapses the pane: AppKit does it at half the minimum width (64 pt).
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        subview === splitView.subviews.first && !boundsLifted(in: splitView)
    }

    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
                   forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        guard dividerIndex == 0, let split = splitView as? NSCustomSplitView,
              split.dividerDragEnabled, split.isSidebarOpen else { return .zero }
        let top = CGFloat(titleBarHeight)
        let area = NSRect(x: 0, y: split.isFlipped ? top : 0,
                          width: split.bounds.width, height: max(0, split.bounds.height - top))
        let target = NSRect(x: drawnRect.midX - MacSplitEdgeMetrics.hitWidth / 2,
                            y: drawnRect.minY, width: MacSplitEdgeMetrics.hitWidth, height: drawnRect.height)
        return target.intersection(area)
    }

    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        target?.splitView?(splitView, shouldAdjustSizeOfSubview: view) ?? true
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let base = target?.splitView?(splitView, constrainMinCoordinate: proposedMinimumPosition, ofSubviewAt: dividerIndex) ?? proposedMinimumPosition
        guard dividerIndex == 0, !boundsLifted(in: splitView) else { return base }
        return max(Self.narrowest, base)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        target?.splitView?(splitView, constrainMaxCoordinate: proposedMaximumPosition, ofSubviewAt: dividerIndex) ?? proposedMaximumPosition
    }

    func splitView(_ splitView: NSSplitView, constrainSplitPosition proposedPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        guard dividerIndex == 0 else { return proposedPosition }
        guard userIsDragging(splitView) else { return proposedPosition }
        if proposedPosition >= 193 && proposedPosition <= 213 {
            if !inDefaultDetent {
                inDefaultDetent = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return CGFloat(sidebarWidth)
        }
        inDefaultDetent = false
        return proposedPosition
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        target?.splitView?(splitView, resizeSubviewsWithOldSize: oldSize)
    }

    func splitViewWillResizeSubviews(_ notification: Notification) {
        if widthBeforeDrag == nil,
           let split = notification.object as? NSSplitView,
           let pane = split.subviews.first,
           !pane.isHidden,
           pane.frame.width >= Self.narrowest,
           userIsDragging(split) {
            chrome?.setSidebarAnimationActive(false, in: split as? NSCustomSplitView)
            widthBeforeDrag = pane.frame.width
        }
        target?.splitViewWillResizeSubviews?(notification)
    }

    func dividerDragEnded(in split: NSCustomSplitView) {
        let saved = collapsedSavedWidth ?? widthBeforeDrag
        collapsedSavedWidth = nil; widthBeforeDrag = nil; inDefaultDetent = false
        guard !split.isSidebarOpen else { return }
        chrome?.finishSidebarCollapsedByDrag(in: split, restoringWidth: saved)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard let chrome, chrome.isSidebarAvailable,
              let split = notification.object as? NSCustomSplitView,
              let pane = split.subviews.first,
              !boundsLifted(in: split) else {
            target?.splitViewDidResizeSubviews?(notification)
            return
        }

        if pane.isHidden, chrome.isSidebarVisible {
            // AppKit has just collapsed the pane under the drag (< 64 px).
            collapsedSavedWidth = widthBeforeDrag
            widthBeforeDrag = nil
            inDefaultDetent = false
            chrome.sidebarDidCollapseByDrag(in: split)
            target?.splitViewDidResizeSubviews?(notification)
            return
        }

        if !pane.isHidden, !chrome.isSidebarVisible, collapsedSavedWidth != nil {
            // User dragged back right past 64 px before releasing: reopen live.
            widthBeforeDrag = collapsedSavedWidth
            collapsedSavedWidth = nil
            chrome.sidebarDidReopenByDrag(in: split)
        }

        target?.splitViewDidResizeSubviews?(notification)
    }
}
#endif
