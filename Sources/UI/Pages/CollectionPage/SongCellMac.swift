#if canImport(AppKitBackend)
import AppKit
import AppLogic
import iPodKit
import MediaKit
import SwiftCrossUI

/// The card and its controls travel together. AppKit only lays out their outer cell.
@MainActor final class SongContent: NSView {
    let text = NSView()
    private let hoverLayer = CALayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        hoverLayer.opacity = 0
        layer?.addSublayer(hoverLayer)
        text.wantsLayer = true
        addSubview(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        text.frame = bounds
        let rect = NSRect(x: PageMetrics.margin, y: 0,
                          width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        syncHoverCardLayer(hoverLayer, in: self, rect: rect, cornerRadius: PageMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        let rect = NSRect(x: PageMetrics.margin, y: 0,
                          width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        syncHoverCardLayer(hoverLayer, in: self, rect: rect, cornerRadius: PageMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: false)
    }
    func syncHover(animated: Bool) {
        let rect = NSRect(x: PageMetrics.margin, y: 0,
                          width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        syncHoverCardLayer(hoverLayer, in: self, rect: rect, cornerRadius: PageMetrics.cardRadius,
                           hovered: hovered, selected: selected, animated: animated)
    }
    var isCard = false { didSet { needsDisplay = true } }
    var hovered = false { didSet { if hovered != oldValue { syncHover(animated: window != nil) } } }
    var selected = false { didSet { if selected != oldValue { syncHover(animated: false); needsDisplay = true } } }
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    var joinsAbove = false { didSet { needsDisplay = true } }
    var joinsBelow = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        var rect = NSRect(x: PageMetrics.margin, y: 0,
                          width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        let color: NSColor
        if selected { color = trackSelectionColor(emphasized: emphasized) }
        else { color = NSColor.labelColor.withAlphaComponent(isCard ? 0.035 : 0) }
        color.setFill()
        NSBezierPath(rect: bounds).addClip()
        if selected {
            if joinsAbove { rect.size.height += PageMetrics.cardRadius }
            if joinsBelow { rect.origin.y -= PageMetrics.cardRadius; rect.size.height += PageMetrics.cardRadius }
        }
        NSBezierPath(roundedRect: rect, xRadius: PageMetrics.cardRadius, yRadius: PageMetrics.cardRadius).fill()
    }
}

/// Number (▶ on hover), title, time and "…" inside the card; the favorite in the margin.
@MainActor final class SongCell: NSTableCellView {
    let entranceContent = SongContent()
    let number = NSTextField(labelWithString: "")
    let play = NSImageView()
    let bars = SongAudioBars()
    var isCurrent = false { didSet { if isCurrent != oldValue { refresh(animated: window != nil) } } }
    var isPlaying = false { didSet { if isPlaying != oldValue { refresh(animated: window != nil) } } }
    let name = NSTextField(labelWithString: "")
    let time = NSTextField(labelWithString: "")
    let artistField = NSTextField(labelWithString: "")
    let albumField = NSTextField(labelWithString: "")
    let thumb = NSImageView()
    /// Between the cover and the ▶ / bars, as in Apple Music: a translucent black veil.
    private let thumbShade = NSView()
    private var thumbURL: URL?
    private var thumbTask: Task<Void, Never>?
    var playlistMode = false { didSet { if playlistMode != oldValue { needsLayout = true; refresh(animated: false) } } }
    let favorite = NSButton()
    let more = NSButton()
    var isFavorite = false { didSet { refresh(animated: false) } }
    var hovered = false { didSet { if hovered != oldValue { refresh(animated: window != nil) } } }
    var selected = false { didSet { refresh(animated: false) } }
    var onFavorite: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        number.font = NSFont.monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        number.alignment = .center
        number.wantsLayer = true
        play.wantsLayer = true
        bars.wantsLayer = true
        name.font = .systemFont(ofSize: PageMetrics.rowFontSize)
        name.lineBreakMode = .byTruncatingTail
        for field in [artistField, albumField] {
            field.font = .systemFont(ofSize: PageMetrics.rowFontSize)
            field.lineBreakMode = .byTruncatingTail
        }
        thumb.wantsLayer = true
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.layer?.cornerRadius = PageMetrics.thumbRadius
        thumb.layer?.cornerCurve = .continuous
        thumb.layer?.masksToBounds = true
        thumbShade.wantsLayer = true
        thumbShade.layer?.backgroundColor = NSColor.black.withAlphaComponent(PageMetrics.thumbVeilOpacity).cgColor
        thumbShade.layer?.cornerRadius = PageMetrics.thumbRadius
        thumbShade.layer?.cornerCurve = .continuous
        thumbShade.layer?.opacity = 0
        time.font = NSFont.monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        time.alignment = .right
        play.image = symbol("play.fill", size: 12, weight: .bold)
        favorite.isBordered = false; favorite.imagePosition = .imageOnly; favorite.refusesFirstResponder = true
        favorite.target = self; favorite.action = #selector(toggleFavorite)
        more.isBordered = false; more.imagePosition = .imageOnly
        more.image = symbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
        entranceContent.wantsLayer = true
        addSubview(entranceContent)
        for view in [thumb, thumbShade, number, play, bars, name, artistField, albumField, time, favorite, more] as [NSView] { entranceContent.text.addSubview(view) }
        refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { thumbTask?.cancel() }

    func show(_ row: TrackRow, favorite: Bool, folder: URL? = nil) {
        number.stringValue = row.number
        name.stringValue = row.title
        time.stringValue = row.duration
        artistField.stringValue = row.artist
        albumField.stringValue = row.album
        if playlistMode { loadThumb(row.artworkKey.flatMap { folder?.appendingPathComponent($0 + ".jpg") }, songID: row.id) }
        isFavorite = favorite
        refresh(animated: false)
    }

    func refreshEmphasis() { refresh(animated: false) }

    /// Cached, downscaled cover; a reused cell drops the previous song's request.
    /// The same song whose cover file changed (a playlist refresh) keeps its cover on screen until
    /// the new one is ready, and fades only if the picture differs; another song starts blank.
    private func loadThumb(_ url: URL?, songID: String) {
        guard url != thumbURL || thumb.image == nil else { return }
        let sameSong = songID == thumbSongID && thumb.image != nil && !AlbumArtwork.isPlaceholder(thumb.image)
        thumbTask?.cancel(); thumbURL = url; thumbSongID = songID
        let pixels = Int(PageMetrics.thumbSize * 2)
        if let url, let cached = ThumbnailStore.shared.cached(url, pixels: pixels) {
            if sameSong, cached.tiffRepresentation != thumb.image?.tiffRepresentation { ImageDrop.crossfade(thumb.layer) }
            thumb.image = cached; return
        }
        if !sameSong || url == nil { thumb.image = AlbumArtwork.placeholder(for: self) }
        guard let url else { return }
        thumbTask = Task { [weak self] in
            let image = await ThumbnailStore.shared.image(url, pixels: pixels)
            guard !Task.isCancelled, let self, self.thumbURL == url, let image else { return }
            if sameSong { ImageDrop.crossfade(self.thumb.layer) }
            self.thumb.image = image
        }
    }
    private var thumbSongID: String?

    private func refresh(animated: Bool = false) {
        entranceContent.hovered = hovered
        entranceContent.selected = selected
        let emphasized = selected && entranceContent.emphasized
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        updateTrackLeadingIndicator(
            number: number,
            play: play,
            bars: bars,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            hovered: hovered,
            symbolSize: 12,
            soft: soft,
            playTint: playlistMode ? .white : emphasized ? strong : .controlAccentColor,
            barsAccent: playlistMode ? .white : emphasized ? strong : .controlAccentColor,
            animated: animated
        )
        // Over a cover, the ▶ and the bars sit on a darkened thumbnail; there is no number.
        thumb.isHidden = !playlistMode
        artistField.isHidden = !playlistMode
        albumField.isHidden = !playlistMode
        if playlistMode {
            number.isHidden = true
            // The dark veil sits under the ▶ on hover and under the playing song's bars; it always
            // fades in and out, even on a plain hover toggle.
            thumbShade.isHidden = false
            let veil: Float = (!play.isHidden || !bars.isHidden || isCurrent) ? 1 : 0
            if let layer = thumbShade.layer, layer.opacity != veil {
                CATransaction.begin()
                CATransaction.setDisableActions(window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                CATransaction.setAnimationDuration(0.2)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
                layer.opacity = veil
                CATransaction.commit()
            }
        } else {
            thumbShade.isHidden = true
        }
        artistField.textColor = soft
        albumField.textColor = soft
        name.textColor = strong
        time.textColor = soft
        more.contentTintColor = emphasized ? strong : .controlAccentColor
        favorite.image = symbol(favoriteSymbol(isFavorite), size: 12, weight: .medium)
        favorite.contentTintColor = .controlAccentColor
        favorite.isHidden = !(hovered || isFavorite)
        favorite.toolTip = isFavorite ? "Remove from Favorites" : "Add to Favorites"
    }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { refresh(animated: false) } }

    override func layout() {
        super.layout()
        entranceContent.frame = bounds
        entranceContent.text.frame = entranceContent.bounds
        let card = NSRect(x: PageMetrics.margin, y: 0, width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        let mid = bounds.midY
        func line(_ field: NSTextField, x: CGFloat, width: CGFloat) {
            let h = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: x, y: (mid - h / 2).rounded(), width: max(0, width), height: h)
        }
        line(number, x: card.minX + PageMetrics.numberCenter - 14, width: 28)
        play.frame = NSRect(x: card.minX + PageMetrics.numberCenter - 8, y: mid - 8, width: 16, height: 16)
        bars.frame = NSRect(x: card.minX + PageMetrics.numberCenter - 7, y: mid - 7, width: 14, height: 14)
        let trailingMoreX = card.maxX - PageMetrics.moreCenterTrailing - 11
        more.frame = NSRect(x: trailingMoreX, y: mid - 11, width: 22, height: 22)
        let timeRight = more.frame.minX - 10
        line(time, x: timeRight - 60, width: 60)
        if playlistMode {
            let c = PlaylistColumns(card: card)
            let side = PageMetrics.thumbSize
            thumb.frame = NSRect(x: c.thumb, y: (mid - side / 2).rounded(), width: side, height: side)
            thumbShade.frame = thumb.frame
            play.frame = NSRect(x: thumb.frame.midX - 8, y: mid - 8, width: 16, height: 16)
            bars.frame = NSRect(x: thumb.frame.midX - 7, y: mid - 7, width: 14, height: 14)
            line(name, x: c.song, width: c.artist - 12 - c.song)
            line(artistField, x: c.artist, width: c.album - 12 - c.artist)
            line(albumField, x: c.album, width: c.timeRight - 64 - c.album)
        } else {
            line(name, x: card.minX + PageMetrics.titleX, width: timeRight - 70 - (card.minX + PageMetrics.titleX))
        }
        more.frame = NSRect(x: card.maxX - PageMetrics.moreCenterTrailing - 11, y: mid - 11, width: 22, height: 22)
        favorite.frame = NSRect(x: PageMetrics.favoriteCenter - 10, y: mid - 10, width: 20, height: 20)
    }

    @objc private func toggleFavorite() { onFavorite() }
    @objc private func showMore() { onMore(more) }
}
#endif
