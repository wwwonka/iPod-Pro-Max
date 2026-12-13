#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

@MainActor enum NativePlaybackReveal {
    static weak var active: TrackTable.Coordinator?
    enum Kind { case table, artist, album }
    private static var kind: Kind = .table
    private static var pending: String?
    static func request(_ id: String, kind: Kind = .table) { pending = id; self.kind = kind }
    static func applyArtist(_ coordinator: ArtistTrackList.Coordinator) {
        guard kind == .artist, let id = pending, let table = coordinator.table,
              let index = coordinator.entries.firstIndex(where: { if case .song(let row) = $0 { return row.id == id }; return false }) else { return }
        pending = nil
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        coordinator.syncSelectionCards()
        table.window?.makeFirstResponder(table)
        table.layoutSubtreeIfNeeded()
        if let scroll = table.enclosingScrollView {
            let rowRect = table.rect(ofRow: index)
            let visible = scroll.contentView.bounds
            let topInset = scroll.contentInsets.top
            if rowRect.minY < visible.minY + topInset {
                scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: rowRect.minY - topInset - 8))
                scroll.reflectScrolledClipView(scroll.contentView)
            } else if rowRect.maxY > visible.maxY {
                scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: rowRect.maxY - visible.height + 12))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        } else {
            table.scrollRowToVisible(index)
        }
    }
    static var pendingAlbumID: String? { kind == .album ? pending : nil }
    static func completeAlbum() { if kind == .album { pending = nil } }
    static func apply() {
        guard kind == .table, let id = pending, let active, active.isActive, let table = active.table,
              let index = active.rows.firstIndex(where: { $0.id == id }) else { return }
        pending = nil
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.window?.makeFirstResponder(table)
        table.scrollRowToVisible(index)
    }
}
#endif
