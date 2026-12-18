#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Only nearby covers have views. Parked panels keep their image/layer caches for the next album.
@MainActor final class ArtistAlbumPanels {
    private weak var table: ArtistTrackList.ArtistQueueTable?
    private(set) var activePanels: [Int: AlbumArtworkPanel] = [:]
    private var reusablePanels: [AlbumArtworkPanel] = []

    init(_ table: ArtistTrackList.ArtistQueueTable) { self.table = table }

    func reset() {
        for (_, panel) in activePanels { parkPanel(panel) }
        activePanels.removeAll()
    }

    func sync() {
        guard let table, let c = table.artistCoordinator, !c.albumSections.isEmpty else {
            reset()
            return
        }
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else {
            reset()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let firstRow = visible.location
        let lastRow = max(firstRow, NSMaxRange(visible) - 1)
        let firstAlbumRaw = c.albumIndex(atRow: firstRow)
        let lastAlbumRaw = c.albumIndex(atRow: lastRow)
        let minAlbum = max(0, (firstAlbumRaw >= 0 ? firstAlbumRaw : 0) - 1)
        let maxAlbum = min(c.albumSections.count - 1, max(minAlbum, lastAlbumRaw >= 0 ? lastAlbumRaw : c.albumSections.count - 1))
        let wanted = Set(minAlbum...maxAlbum)

        for key in Array(activePanels.keys) where !wanted.contains(key) {
            if let panel = activePanels.removeValue(forKey: key) { parkPanel(panel) }
        }
        let side = ArtistLayoutMetrics.coverSide(for: table.bounds.width)
        let (currentTrackID, isPlaying) = c.playbackState()
        for albumIndex in minAlbum...maxAlbum {
            let section = c.albumSections[albumIndex]
            let headerRect = table.rect(ofRow: section.headerRow)
            let frame = NSRect(
                x: ArtistLayoutMetrics.leftMargin,
                y: headerRect.minY + ArtistLayoutMetrics.panelTopInset,
                width: side,
                height: side + ArtistLayoutMetrics.coverFooterGap + ArtistLayoutMetrics.footerHeight
            )
            guard frame.intersects(table.visibleRect) || frame.maxY >= table.visibleRect.minY - ArtistLayoutMetrics.panelOverscan else {
                if let panel = activePanels.removeValue(forKey: albumIndex) { parkPanel(panel) }
                continue
            }
            let sectionKey = "\(c.artistID):\(albumIndex):\(section.album.id):\(section.album.artworkKey ?? "")"
            let panel: AlbumArtworkPanel
            let playAlbumAction: () -> Void = { [weak c] in
                guard let c else { return }
                if !c.onTogglePlayback(section.album.rows) {
                    playTracksInOrder(section.album.rows, onPlay: c.onPlay)
                }
            }
            let coverRows: () -> [TrackRow] = { [weak c] in c?.coverRows(section.album) ?? section.album.rows }
            if let existing = activePanels[albumIndex] {
                panel = existing
                if panel.configuredKey != sectionKey {
                    panel.configure(key: sectionKey, album: section.album, folder: c.artworkFolder,
                                    trackID: currentTrackID, playing: isPlaying, coverRows: coverRows, onPlay: playAlbumAction)
                }
            } else {
                panel = reusablePanels.popLast() ?? AlbumArtworkPanel()
                panel.configure(key: sectionKey, album: section.album, folder: c.artworkFolder,
                                trackID: currentTrackID, playing: isPlaying, coverRows: coverRows, onPlay: playAlbumAction)
                table.addSubview(panel)
                activePanels[albumIndex] = panel
            }
            if panel.frame != frame {
                panel.frame = frame
                panel.needsLayout = true
                panel.layoutSubtreeIfNeeded()
            }
        }
    }

    private func parkPanel(_ panel: AlbumArtworkPanel) {
        panel.prepareForReuse()
        panel.removeFromSuperview()
        reusablePanels.append(panel)
    }
}
#endif
