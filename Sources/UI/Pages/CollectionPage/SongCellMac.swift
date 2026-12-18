#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Number or cover (▶ on hover), title, time and "…" inside the card; the favorite in the margin.
@MainActor final class SongCell: NSTableCellView {
    let entranceContent = SongCard { (PageMetrics.margin, $0 - PageMetrics.rightMargin) }
    let lead = SongLead(.number)
    let name = NSTextField(labelWithString: "")
    let time = NSTextField(labelWithString: "")
    let artistField = NSTextField(labelWithString: "")
    let albumField = NSTextField(labelWithString: "")
    /// Left of the time, for a song that isn't on this computer.
    let download = DownloadGlyph()
    var playlistMode = false {
        didSet {
            guard playlistMode != oldValue else { return }
            lead.style = playlistMode ? .cover(radius: PageMetrics.thumbRadius) : .number
            needsLayout = true
            refresh()
        }
    }
    let favorite = NSButton()
    let more = NSButton()
    var isFavorite = false { didSet { refresh() } }
    var hovered = false { didSet { if hovered != oldValue { refresh() } } }
    var selected = false { didSet { refresh() } }
    var onFavorite: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for field in [name, artistField, albumField] {
            field.font = .systemFont(ofSize: PageMetrics.rowFontSize)
            field.lineBreakMode = .byTruncatingTail
        }
        time.font = NSFont.monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        time.alignment = .right
        favorite.isBordered = false; favorite.imagePosition = .imageOnly; favorite.refusesFirstResponder = true
        favorite.target = self; favorite.action = #selector(toggleFavorite)
        more.isBordered = false; more.imagePosition = .imageOnly
        more.image = symbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
        addSubview(entranceContent)
        for view in [lead, name, artistField, albumField, download, time, favorite, more] as [NSView] { entranceContent.text.addSubview(view) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ row: TrackRow, favorite: Bool, folder: URL? = nil) {
        lead.number.stringValue = row.number
        name.stringValue = row.title
        time.stringValue = row.duration
        artistField.stringValue = row.artist
        albumField.stringValue = row.album
        if playlistMode { lead.showCover(row.artworkKey.flatMap { folder?.appendingPathComponent($0 + ".jpg") }, songID: row.id) }
        isFavorite = favorite
        refresh()
    }

    func show(_ phase: DownloadPhase?) {
        guard phase != download.phase else { return }
        download.phase = phase
        refresh()
    }

    func refreshEmphasis() { refresh() }

    private func refresh() {
        entranceContent.hovered = hovered
        entranceContent.selected = selected
        let emphasized = selected && entranceContent.emphasized
        lead.hovered = hovered
        lead.emphasized = emphasized
        download.isOnColor = emphasized
        download.isHidden = download.phase.map { $0.needsPointer && !hovered } ?? true
        let isAway = download.phase != nil
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : isAway ? .secondaryLabelColor : .labelColor
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        artistField.isHidden = !playlistMode
        albumField.isHidden = !playlistMode
        artistField.textColor = soft
        albumField.textColor = soft
        name.textColor = strong
        time.textColor = soft
        more.contentTintColor = emphasized ? strong : .controlAccentColor
        favorite.image = symbol(favoriteSymbol(isFavorite), size: 12, weight: .medium)
        favorite.contentTintColor = .controlAccentColor
        favorite.isHidden = isAway || !SongFavorite.isVisible(active: isFavorite, hovered: hovered, selected: selected)
        favorite.toolTip = isFavorite ? "Remove from Favorites" : "Add to Favorites"
    }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { refresh() } }

    override func layout() {
        super.layout()
        entranceContent.frame = bounds
        entranceContent.text.frame = entranceContent.bounds
        let card = entranceContent.cardRect, mid = bounds.midY
        func line(_ field: NSTextField, x: CGFloat, width: CGFloat) {
            let h = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: x, y: (mid - h / 2).rounded(), width: max(0, width), height: h)
        }
        more.frame = NSRect(x: card.maxX - PageMetrics.moreCenterTrailing - 11, y: mid - 11, width: 22, height: 22)
        let timeRight = more.frame.minX - 10, side = DownloadGlyphStyle.side
        line(time, x: timeRight - 60, width: 60)
        download.frame = NSRect(x: timeRight - DownloadGlyphStyle.beforeTime - side / 2, y: (mid - side / 2).rounded(), width: side, height: side)
        if playlistMode {
            let c = PlaylistColumns(card: card), side = PageMetrics.thumbSize
            lead.frame = NSRect(x: c.thumb, y: (mid - side / 2).rounded(), width: side, height: side)
            line(name, x: c.song, width: c.artist - 12 - c.song)
            line(artistField, x: c.artist, width: c.album - 12 - c.artist)
            line(albumField, x: c.album, width: c.albumRight - c.album)
        } else {
            lead.frame = NSRect(x: card.minX + PageMetrics.numberCenter - 14, y: 0, width: 28, height: bounds.height)
            line(name, x: card.minX + PageMetrics.titleX, width: timeRight - 70 - (card.minX + PageMetrics.titleX))
        }
        favorite.frame = NSRect(x: PageMetrics.favoriteCenter - 10, y: mid - 10, width: 20, height: 20)
    }

    @objc private func toggleFavorite() { onFavorite() }
    @objc private func showMore() { onMore(more) }
}
#endif
