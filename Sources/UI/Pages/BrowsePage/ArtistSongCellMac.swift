#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation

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
    let contentCard = SongCard { (ArtistLayoutMetrics.trackColumnLeft(for: $0) - 8, $0 - ArtistLayoutMetrics.rightMargin) }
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
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        duration.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        duration.alignment = .right
        more.isBordered = false; more.imagePosition = .imageOnly; more.refusesFirstResponder = true
        more.image = albumSymbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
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
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width)
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        let mid = bounds.midY
        favorite.frame = NSRect(x: left - 1, y: (mid - 8).rounded(), width: 16, height: 16)
        lead.frame = NSRect(x: left + 15, y: 0, width: 28, height: bounds.height)
        let moreX = max(left + 54, right - 25)
        more.frame = NSRect(x: moreX, y: (mid - 11).rounded(), width: 22, height: 22)
        let timeRight = max(left + 90, more.frame.minX - 10)
        let durH = ceil(duration.intrinsicContentSize.height)
        duration.frame = NSRect(x: timeRight - 56, y: (mid - durH / 2).rounded(), width: 56, height: durH)
        let titleX = left + 46
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: titleX, y: (mid - titleH / 2).rounded(), width: max(0, timeRight - 64 - titleX), height: titleH)
    }

    @objc private func showMore() { onMore(more) }
}
#endif
