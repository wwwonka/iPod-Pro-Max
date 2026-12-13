#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import iPodKit
import SwiftCrossUI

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

@MainActor final class ArtistSongCard: NSView {
    let text = NSView()
    private let hoverLayer = CALayer()
    var isCard = false { didSet { needsDisplay = true } }
    var hovered = false { didSet { if hovered != oldValue { syncHover(animated: window != nil) } } }
    var selected = false { didSet { if selected != oldValue { syncHover(animated: false); needsDisplay = true } } }
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    var joinsAbove = false { didSet { needsDisplay = true } }
    var joinsBelow = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        hoverLayer.opacity = 0
        layer?.addSublayer(hoverLayer)
        text.wantsLayer = true
        addSubview(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var cardRect: NSRect {
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width) - 8
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        return right > left ? NSRect(x: left, y: 0, width: right - left, height: bounds.height) : .zero
    }
    override func layout() {
        super.layout()
        text.frame = bounds
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    func syncHover(animated: Bool) {
        syncHoverCardLayer(hoverLayer, in: self, rect: cardRect, cornerRadius: ArtistLayoutMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: animated)
    }

    override func draw(_ dirtyRect: NSRect) {
        var rect = cardRect
        guard rect.width > 0 else { return }
        let color: NSColor
        if selected { color = trackSelectionColor(emphasized: emphasized) }
        else { color = NSColor.labelColor.withAlphaComponent(isCard ? 0.035 : 0) }
        color.setFill()
        NSBezierPath(rect: bounds).addClip()
        if selected {
            if joinsAbove { rect.size.height += ArtistLayoutMetrics.cardRadius }
            if joinsBelow { rect.origin.y -= ArtistLayoutMetrics.cardRadius; rect.size.height += ArtistLayoutMetrics.cardRadius }
        }
        NSBezierPath(roundedRect: rect, xRadius: ArtistLayoutMetrics.cardRadius, yRadius: ArtistLayoutMetrics.cardRadius).fill()
    }
}

@MainActor final class ArtistSongCell: NSTableCellView {
    let contentCard = ArtistSongCard()
    let favorite = FavoriteButton()
    let number = NSTextField(labelWithString: "")
    let play = NSImageView()
    let bars = SongAudioBars()
        let title = NSTextField(labelWithString: "")
    let duration = NSTextField(labelWithString: "")
    let more = NSButton()
    var isCurrent = false { didSet { if isCurrent != oldValue { refresh(animated: window != nil) } } }
    var isPlaying = false { didSet { if isPlaying != oldValue { refresh(animated: window != nil) } } }
    var hovered = false { didSet { if hovered != oldValue { refresh(animated: window != nil) } } }
    var selected = false { didSet { refresh(animated: false) } }
    var onMore: (NSView) -> Void = { _ in }
    private var unavailable = false

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { refresh(animated: false) }
    }

    init() {
        super.init(frame: .zero)
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        number.alignment = .center
        number.wantsLayer = true
        play.wantsLayer = true
        bars.wantsLayer = true
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        duration.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        duration.alignment = .right
        play.image = albumSymbol("play.fill", size: 11, weight: .bold)
        more.isBordered = false; more.imagePosition = .imageOnly; more.refusesFirstResponder = true
        more.image = albumSymbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
        contentCard.wantsLayer = true
        addSubview(contentCard)
        for view in [favorite, number, play, bars, title, duration, more] as [NSView] {
            contentCard.text.addSubview(view)
        }
        refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentCard.layer?.removeAnimation(forKey: "scrollReveal")
        contentCard.text.layer?.removeAnimation(forKey: "scrollRevealText")
        number.layer?.removeAnimation(forKey: kCATransition)
        play.layer?.removeAnimation(forKey: kCATransition)
        bars.layer?.removeAnimation(forKey: kCATransition)
    }

    func animateScrollReveal() {
        addBottomToTopScrollReveal(to: contentCard, flipped: false, textLayer: contentCard.text.layer)
    }

    func show(_ song: TrackRow) {
        unavailable = (song.path == nil)
        number.stringValue = song.number
        title.stringValue = song.title
        duration.stringValue = song.duration
        refresh(animated: false)
    }

    func refreshEmphasis() { refresh(animated: false) }

    private func refresh(animated: Bool = false) {
        contentCard.hovered = hovered
        contentCard.selected = selected
        let emphasized = selected && contentCard.emphasized
        favorite.emphasized = emphasized
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : (unavailable ? .secondaryLabelColor : .labelColor)
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        updateTrackLeadingIndicator(
            number: number,
            play: play,
            bars: bars,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            hovered: hovered,
            unavailable: unavailable,
            symbolSize: 11,
            soft: soft,
            playTint: emphasized ? strong : .controlAccentColor,
            barsAccent: emphasized ? strong : .controlAccentColor,
            animated: animated
        )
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
        let numH = ceil(number.intrinsicContentSize.height)
        number.frame = NSRect(x: left + 17, y: (mid - numH / 2).rounded(), width: 24, height: numH)
        play.frame = NSRect(x: left + 22, y: (mid - 7).rounded(), width: 14, height: 14)
        bars.frame = NSRect(x: left + 22, y: (mid - 7).rounded(), width: 14, height: 14)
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
