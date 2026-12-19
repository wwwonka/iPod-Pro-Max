#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Plays `ScrollRevealSession` on a track table's rows, straight from its scroll events: no timer, and
/// nothing to undo in a row but its animations.
@MainActor final class TrackRowReveal {
    private var session = ScrollRevealSession<SongOccurrence>(threshold: RevealMotion.threshold)
    private var keys: [SongOccurrence] = []
    /// Entered by the last scroll event, before AppKit made their view.
    private var unmade: Set<SongOccurrence> = []
    private var unsettled = true

    /// The page was left, or the table shows another list.
    func beginVisit() {
        session.beginVisit()
        unsettled = true
    }

    /// The table was given other rows, or the same ones in another order.
    func install(_ rows: [TrackRow]) {
        keys = SongOccurrence.all(in: rows)
        unsettled = true
    }

    /// Once the rows and the scroll position are in place: what shows stays still.
    func settle(_ table: NSTableView) {
        guard unsettled, let bounds = table.enclosingScrollView?.contentView.bounds else { return }
        unsettled = false
        unmade = []
        table.enumerateAvailableRowViews { view, _ in Self.stop(view) }
        session.settle(top: bounds.minY, bottom: bounds.maxY, items: items(of: table, in: bounds))
    }

    func scrolled(_ table: NSTableView) {
        // Scrolled while its rows are being replaced, to reach the playing song for one.
        guard !unsettled, let bounds = table.enclosingScrollView?.contentView.bounds else { return }
        apply(session.scroll(top: bounds.minY, bottom: bounds.maxY, items: items(of: table, in: bounds)), in: table)
    }

    /// Enters these rows now, for something just added rather than scrolled to.
    func trigger(_ rows: IndexSet, in table: NSTableView) {
        apply(session.trigger(rows.compactMap { keys.indices.contains($0) ? keys[$0] : nil }), in: table)
    }

    /// AppKit made, or reused, the view of a row.
    func added(_ view: NSTableRowView, row: Int) {
        guard keys.indices.contains(row) else { return }
        if unmade.remove(keys[row]) != nil {
            Self.play(view)
        } else if session.isWaiting(keys[row]), let layer = view.layer {
            RevealMac.hold(layer)
        }
    }

    static func stop(_ view: NSTableRowView) {
        RevealMac.stop(view.layer)
        for cell in view.subviews { RevealMac.stop(cell.layer) }
    }

    static func play(_ view: NSTableRowView, reduceMotion: Bool? = nil) {
        guard let layer = view.layer else { return }
        let cells = view.subviews.filter { $0 is NSTableCellView }
        for cell in cells { cell.wantsLayer = true }
        RevealMac.play(RevealMotion.row.respecting(reduceMotion: reduceMotion ?? RevealMac.reducesMotion), on: layer,
                       texts: cells.compactMap(\.layer), downward: view.superview?.isFlipped ?? true)
    }

    private func apply(_ changes: ScrollRevealSession<SongOccurrence>.Changes, in table: NSTableView) {
        unmade = []
        guard !changes.isEmpty else { return }
        var views: [SongOccurrence: NSTableRowView] = [:]
        table.enumerateAvailableRowViews { [keys] view, row in
            if keys.indices.contains(row) { views[keys[row]] = view }
        }
        for key in changes.show { views[key].map(Self.stop) }
        for key in changes.wait { if let layer = views[key]?.layer { RevealMac.hold(layer) } }
        for key in changes.enter {
            if let view = views[key] { Self.play(view) } else { unmade.insert(key) }
        }
    }

    private func items(of table: NSTableView, in bounds: NSRect) -> [ScrollRevealSession<SongOccurrence>.Item] {
        let rows = table.rows(in: bounds)
        guard rows.length > 0 else { return [] }
        return (rows.location..<NSMaxRange(rows)).compactMap { row in
            guard keys.indices.contains(row) else { return nil }
            let rect = table.rect(ofRow: row)
            return .init(keys[row], top: rect.minY, bottom: rect.maxY)
        }
    }
}
#endif
