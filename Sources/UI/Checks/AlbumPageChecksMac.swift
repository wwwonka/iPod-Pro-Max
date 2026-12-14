#if APP_CHECKS
#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

@MainActor func checkNativeAlbumPage() {
    let songs = (0..<30).map { TrackRow(id: "page-song-\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)", year: "2026", duration: "3:00", path: "/fixture/\($0).mp3") }
    let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 680))
    let window = NSWindow(contentRect: page.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = page
    page.topInset = 44
    var favoriteIDs: [String] = []
    page.show(AlbumInfo(id: "page", title: "Album", year: "2026", rows: songs, durationMs: 0), image: nil, folder: nil, onPlay: { _, _ in }, onToggleFavorite: { ids, _ in favoriteIDs = ids })
    page.layoutSubtreeIfNeeded()
    precondition(page.backdrop.frame.minY == page.topInset, "The backdrop must start below the toolbar")
    precondition(page.backdrop.backgroundArtwork.frame == page.backdrop.bounds, "The artwork must fill the entire backdrop")
    let coverFrame = page.coverFrame
    page.setFrameSize(NSSize(width: 800, height: 500))
    page.layoutSubtreeIfNeeded()
    precondition(page.coverFrame == coverFrame, "A vertical resize must not resize or move the cover")
    precondition(page.backdrop.backgroundArtwork.frame == page.backdrop.bounds,
                 "The artwork must immediately follow the full height on vertical resize")
    precondition(page.backdrop.backgroundArtwork.layer?.animation(forKey: "bounds") == nil && page.backdrop.backgroundArtwork.layer?.animation(forKey: "position") == nil,
                 "Live resize must not start a geometry animation")
    precondition(abs(page.coverFrame.width - 259.2) < 0.01, "The cover follows the reference proportions at narrower widths")
    precondition(page.table.rowHeight == 46, "Songs retain the reference's airy row spacing")
    let grid = NSView()
    var tileHidden = false
    AlbumPageTransition.open(page, in: page, grid: grid, from: .zero, image: nil, hideTileCover: { tileHidden = $0 }, done: {})
    precondition(tileHidden, "The tile cover stays hidden in the short-fade path too")
    let visible = page.visibleSongRows()
    precondition(!visible.isEmpty && visible.allSatisfy { $0.alphaValue == 1 }, "Short fades must leave every visible song revealed")
    let first = page.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! SongCell
    first.favorite.performClick(nil)
    precondition(favoriteIDs == [songs[0].id], "The favorite button must route to the library action")
    page.table.selectRowIndexes(IndexSet(integersIn: 1...3), byExtendingSelection: false)
    page.table.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
    let middle = page.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as! SongCell
    precondition(middle.entranceContent.joinsAbove && middle.entranceContent.joinsBelow,
                 "Adjacent selected songs must share their inner edges")
    let selected = page.table.selectedRowIndexes
    _ = page.table.songMenu(songs: [songs[8]])
    precondition(page.table.selectedRowIndexes == selected, "A contextual song menu must not change selection")
    first.lead.isCurrent = true; first.lead.isPlaying = true; first.hovered = true
    precondition(first.lead.play.toolTip == "Pause" && first.lead.bars.isHidden)
    first.hovered = false
    precondition(!first.lead.bars.isHidden && first.lead.number.isHidden)
    first.hovered = true; first.lead.isPlaying = false
    precondition(first.lead.number.isHidden && first.lead.bars.isHidden && !first.lead.play.isHidden && first.lead.play.toolTip == "Play",
                 "Pausing the current track keeps Play visible")
    first.hovered = false
    precondition(!first.lead.number.isHidden && first.lead.bars.isHidden && first.lead.play.isHidden,
                 "Paused current track restores its number when unhovered")
    var backs = 0
    page.table.onCancel = { backs += 1 }
    page.table.handleEscape()
    precondition(page.table.selectedRowIndexes.isEmpty && backs == 0, "First Escape must only deselect")
    page.table.handleEscape()
    precondition(backs == 1, "Second Escape returns to the grid")
    AlbumPageTransition.enter(first.entranceContent, delay: 0)
    let cardEntry = first.entranceContent.layer?.animation(forKey: "enter")
    let textEntry = first.entranceContent.text.layer?.animation(forKey: "enterText")
    precondition((textEntry?.beginTime ?? 0) - (cardEntry?.beginTime ?? 0) > 0.02, "The card must precede its text")
    window.orderOut(nil)
    log("PASS: Album page geometry, vertical resize, short fade and favorite routing")
}

@MainActor func checkAlbumDeferredRows() async {
    let rows = (0..<120).map { TrackRow(id: "late-\($0)", title: "Song \($0)", artist: "Artist", album: "Album", number: "\($0 + 1)", year: "", duration: "3:00") }
    let page = AlbumPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 460))
    let window = NSWindow(contentRect: page.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = page
    page.topInset = 44
    page.show(AlbumInfo(id: "late", title: "Album", year: "", rows: rows, durationMs: 0), image: nil, folder: nil, onPlay: { _, _ in })
    page.layoutSubtreeIfNeeded()
    let grid = NSView()
    AlbumPageTransition.open(page, in: page, grid: grid, from: NSRect(x: 500, y: 320, width: 172, height: 172), image: nil, hideTileCover: { _ in }, done: {})
    for offset in [0.0, 500.0, 1800.0, 3400.0, 0.0] {
        page.scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        page.scroll.reflectScrolledClipView(page.scroll.contentView)
        page.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 30_000_000)
        let visible = page.table.rows(in: page.table.visibleRect)
        precondition(visible.length > 0, "A short viewport must still lay out its visible songs")
        page.table.enumerateAvailableRowViews { rowView, _ in
            guard let cell = rowView.view(atColumn: 0) as? SongCell else { return }
            precondition(cell.entranceContent.alphaValue == 1 && cell.entranceContent.text.alphaValue == 1,
                         "Recycled and late-created song cells must never retain a hidden model")
        }
    }
    AlbumPageTransition.cancel(page, grid: grid)
    window.orderOut(nil)
    log("PASS: late/recycled song rows stay visible in a short scrolling viewport")
}

@MainActor func checkDetachedAlbumEntranceClock() {
    let root = CALayer()
    let now = CACurrentMediaTime()
    root.beginTime = now
    root.timeOffset = now - 20
    let content = SongCard { (0, $0) }
    content.frame = NSRect(x: 0, y: 0, width: 800, height: 46)
    content.wantsLayer = true
    content.layoutSubtreeIfNeeded()
    AlbumPageTransition.enter(content, delay: 0.1, clock: root)
    let card = content.layer?.animation(forKey: "enter")
    let text = content.text.layer?.animation(forKey: "enterText")
    let expected = root.convertTime(CACurrentMediaTime(), from: nil)
    precondition((content.layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0) - expected > 19,
                 "The regression fixture must really have a detached clock twenty seconds ahead")
    precondition(abs((card?.beginTime ?? 0) - expected - 0.1) < 0.05,
                 "A detached row must start on the host clock, not twenty seconds in its future")
    precondition(abs((text?.beginTime ?? 0) - expected - 0.1 - ViewTransitionTiming.rowTextLead) < 0.05)
    log("PASS: detached song card/text entries use the album clock after accumulated slow motion")
}
#endif
#endif
