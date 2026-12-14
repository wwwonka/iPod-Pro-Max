#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Coalesces scroll events and reveals each row once. A reset invalidates pending callbacks.
@MainActor final class ArtistScrollReveal {
    private weak var table: ArtistTrackList.ArtistQueueTable?
    private let panels: () -> [Int: AlbumArtworkPanel]
    private var revealedRows: Set<Int> = []
    private var revealedAlbumIndices: Set<Int> = []
    private var scrollRevealArmed = false
    private var revealScheduled = false
    private var isRevealing = false
    private var revealGeneration = 0

    init(_ table: ArtistTrackList.ArtistQueueTable, panels: @escaping () -> [Int: AlbumArtworkPanel]) {
        self.table = table
        self.panels = panels
    }

    func reset() {
        revealGeneration &+= 1
        let gen = revealGeneration
        scrollRevealArmed = false
        revealScheduled = false
        revealedRows.removeAll()
        revealedAlbumIndices.removeAll()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.revealGeneration == gen else { return }
            self.seedVisibleElements()
            self.scrollRevealArmed = true
        }
    }

    private func unmaskedVisibleRect() -> NSRect {
        var area = table?.visibleRect ?? .zero
        let cutoff = ArtistLayoutMetrics.scrollFadeStartY
        if area.height > cutoff {
            area.origin.y += cutoff
            area.size.height -= cutoff
        }
        return area
    }

    func seedVisibleElements() {
        guard let table else { return }
        let area = unmaskedVisibleRect()
        let visible = table.rows(in: area)
        if visible.length > 0 {
            for row in visible.location..<NSMaxRange(visible) {
                revealedRows.insert(row)
            }
        }
        for (albumIndex, panel) in panels() where panel.frame.intersects(area) {
            revealedAlbumIndices.insert(albumIndex)
        }
    }

    func schedule() {
        guard scrollRevealArmed, !revealScheduled, !isRevealing else { return }
        revealScheduled = true
        let gen = revealGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.revealGeneration == gen else { return }
            self.revealScheduled = false
            self.revealNewlyVisibleElements()
        }
    }

    private func revealNewlyVisibleElements() {
        guard let table else { return }
        guard scrollRevealArmed, table.window?.inLiveResize != true else {
            seedVisibleElements()
            return
        }
        isRevealing = true
        defer { isRevealing = false }
        table.layoutSubtreeIfNeeded()
        let area = unmaskedVisibleRect()
        let visible = table.rows(in: area)
        if visible.length > 0, let c = table.artistCoordinator {
            for row in visible.location..<NSMaxRange(visible) where !revealedRows.contains(row) && c.entries.indices.contains(row) {
                switch c.entries[row] {
                case .spacer:
                    revealedRows.insert(row)
                case .song:
                    guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ArtistSongCell else { continue }
                    revealedRows.insert(row)
                    cell.animateScrollReveal()
                case .album:
                    guard let header = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AlbumHeaderCell else { continue }
                    revealedRows.insert(row)
                    header.animateScrollReveal()
                }
            }
        }
        for (albumIndex, panel) in panels() where !revealedAlbumIndices.contains(albumIndex) && panel.frame.intersects(area) {
            revealedAlbumIndices.insert(albumIndex)
            panel.animateScrollReveal()
        }
    }
}
#endif
