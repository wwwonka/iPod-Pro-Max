#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: - Right-Column Song Row & Card Cell (AlbumPageMac Style)

@MainActor final class PlainArtistRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

@MainActor final class ArtistSongRowView: NSTableRowView {
    var hovered = false { didSet { if hovered != oldValue { cell?.hovered = hovered } } }
    var cell: ArtistSongCell? { numberOfColumns > 0 ? view(atColumn: 0) as? ArtistSongCell : nil }
    override var isSelected: Bool { didSet { cell?.selected = isSelected } }
    override var isEmphasized: Bool {
        didSet {
            cell?.contentCard.emphasized = isEmphasized
            cell?.refreshEmphasis()
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

@MainActor final class ArtistSongCell: NSTableCellView {
    let contentCard = SongCard { (ArtistLayoutMetrics.trackColumnLeft(for: $0) - ArtistLayoutMetrics.cardLeadingInset, $0 - ArtistLayoutMetrics.rightMargin) }
    let favorite = FavoriteButton()
    let lead = SongLead(.number)
    let title = NSTextField(labelWithString: "")
    let duration = NSTextField(labelWithString: "")
    let more = NSButton()
    var hovered = false { didSet { if hovered != oldValue { refresh() } } }
    var selected = false { didSet { refresh() } }
    var onMore: (NSView) -> Void = { _ in }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { refresh() }
    }

    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: ArtistLayoutMetrics.songFontSize)
        title.lineBreakMode = .byTruncatingTail
        duration.font = NSFont.monospacedDigitSystemFont(ofSize: ArtistLayoutMetrics.songFontSize, weight: .regular)
        duration.alignment = .right
        more.isBordered = false; more.imagePosition = .imageOnly; more.refusesFirstResponder = true
        more.image = albumSymbol("ellipsis", size: ArtistLayoutMetrics.songFontSize, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = SongMenu.moreHelp
        addSubview(contentCard)
        for view in [favorite, lead, title, duration, more] as [NSView] {
            contentCard.text.addSubview(view)
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentCard.layer?.removeAnimation(forKey: "scrollReveal")
        contentCard.text.layer?.removeAnimation(forKey: "scrollRevealText")
    }

    func animateScrollReveal() {
        addBottomToTopScrollReveal(to: contentCard, flipped: false, textLayer: contentCard.text.layer)
    }

    func show(_ song: TrackRow) {
        lead.isUnavailable = song.path == nil
        lead.number.stringValue = song.number
        title.stringValue = song.title
        duration.stringValue = song.duration
        refresh()
    }

    func refreshEmphasis() { refresh() }

    private func refresh() {
        contentCard.hovered = hovered
        contentCard.selected = selected
        let emphasized = selected && contentCard.emphasized
        favorite.updateContext(hovered: hovered, selected: selected)
        favorite.emphasized = emphasized
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : (lead.isUnavailable ? .secondaryLabelColor : .labelColor)
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        lead.hovered = hovered
        lead.emphasized = emphasized
        title.textColor = strong
        duration.textColor = soft
        more.contentTintColor = emphasized ? strong : (hovered ? .controlAccentColor : .secondaryLabelColor)
        more.isHidden = false
    }

    override func layout() {
        super.layout()
        contentCard.frame = bounds
        contentCard.text.frame = contentCard.bounds
        let frames = ArtistLayoutMetrics.songFrames(width: bounds.width, height: bounds.height, originY: bounds.minY,
                                                  titleHeight: ceil(title.intrinsicContentSize.height),
                                                  durationHeight: ceil(duration.intrinsicContentSize.height))
        func rect(_ frame: ArtistLayoutMetrics.Frame) -> NSRect {
            NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        }
        favorite.frame = rect(frames.favorite)
        lead.frame = rect(frames.lead)
        more.frame = rect(frames.more)
        duration.frame = rect(frames.duration)
        title.frame = rect(frames.title)
    }

    @objc private func showMore() { onMore(more) }
}
#endif
