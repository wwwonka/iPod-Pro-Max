#if canImport(AppKitBackend)
import AppKit
import iPodKit
import SwiftCrossUI
import MediaKit

@MainActor func albumSymbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage? {
    guard #available(macOS 11, *) else { return nil }
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
}
@MainActor private func symbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage? {
    albumSymbol(name, size: size, weight: weight)
}

@MainActor func playTracksInOrder(_ rows: [TrackRow], artworkFolder: URL?, onPlay: (TrackRow, [TrackRow]) -> Void) {
    guard let first = rows.first(where: { $0.path != nil }) else { return }
    if PlaybackController.shared.shuffled { PlaybackController.shared.toggleShuffle() }
    PlayerArtwork.folder = artworkFolder
    onPlay(first, rows)
}

@MainActor func shuffleTracks(_ rows: [TrackRow], artworkFolder: URL?, onPlay: (TrackRow, [TrackRow]) -> Void) {
    guard let any = rows.filter({ $0.path != nil }).randomElement() else { return }
    if !PlaybackController.shared.shuffled { PlaybackController.shared.toggleShuffle() }
    PlayerArtwork.folder = artworkFolder
    onPlay(any, rows)
}

/// Apple Music's album page, measured on its screenshots (points, from the section's top-left
/// below the toolbar).
private enum PageMetrics {
    static let backSize: CGFloat = 24
    /// The back button sits as far from the section's top as from its left.
    static let backInset: CGFloat = 10
    static let margin: CGFloat = 40
    static let rightMargin: CGFloat = 40
    static let coverTop: CGFloat = 36
    static let coverMax: CGFloat = 270
    static let coverRadius: CGFloat = 10
    static let textGap: CGFloat = 34
    static let titleBaseline: CGFloat = 104
    static let artistBaseline: CGFloat = 135
    static let detailsBaseline: CGFloat = 159.5
    static let titleSize: CGFloat = 25
    static let detailsSize: CGFloat = 12
    static let buttonSize = NSSize(width: 100, height: 28)
    static let buttonGap: CGFloat = 10
    static let circleSize: CGFloat = 28
    static let listGap: CGFloat = 20
    static let rowHeight: CGFloat = 46
    static let cardRadius: CGFloat = 5
    /// Inside a song's card: the number's centre, the title's start, the time's end, the "…" centre.
    static let numberCenter: CGFloat = 20
    static let titleX: CGFloat = 44
    static let timeTrailing: CGFloat = 50
    static let moreCenterTrailing: CGFloat = 26
    /// The favorite sits in the margin left of the card.
    static let favoriteCenter: CGFloat = 26
    static let rowFontSize: CGFloat = 13
    static let bottomPadding: CGFloat = 40
    /// Playlists, as in Apple Music: a cover thumbnail instead of the number, then Song, Artist,
    /// Album and Time columns under a quiet heading row.
    static let thumbX: CGFloat = 8
    static let thumbSize: CGFloat = 36
    static let thumbRadius: CGFloat = 4
    /// The veil over a cover under its ▶ or bars (Apple Music's is about this dark).
    static let thumbVeilOpacity: CGFloat = 0.4
    static let headerHeight: CGFloat = 30
    static let headerFontSize: CGFloat = 11
}

/// Column starts inside a playlist song's card; the heading row and the cells share them.
private struct PlaylistColumns {
    let thumb: CGFloat, song: CGFloat, artist: CGFloat, album: CGFloat, timeRight: CGFloat
    init(card: NSRect) {
        thumb = card.minX + PageMetrics.thumbX
        song = thumb + PageMetrics.thumbSize + 12
        timeRight = card.maxX - PageMetrics.timeTrailing
        // Song, Artist and Album share what the time leaves, as Apple Music weighs them.
        let span = max(0, timeRight - 64 - song)
        artist = (song + span * 0.44).rounded()
        album = (song + span * 0.72).rounded()
    }
}

/// "Song  Artist  Album  Time" above a playlist's songs, aligned on the cells' columns.
@MainActor private final class PlaylistColumnHeader: NSView {
    private let labels = ["Song", "Artist", "Album", "Time"].map { title -> NSTextField in
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: PageMetrics.headerFontSize, weight: .medium)
        field.textColor = .secondaryLabelColor
        return field
    }
    private let rule = NSBox()
    override init(frame: NSRect) {
        super.init(frame: frame)
        labels[3].alignment = .right
        rule.boxType = .custom; rule.borderWidth = 0
        rule.fillColor = NSColor.labelColor.withAlphaComponent(0.08)
        labels.forEach(addSubview); addSubview(rule)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        let card = NSRect(x: PageMetrics.margin, y: 0, width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        let c = PlaylistColumns(card: card)
        let h = ceil(labels[0].intrinsicContentSize.height)
        let y = (bounds.height - h) / 2 - 2
        labels[0].frame = NSRect(x: c.thumb, y: y, width: c.artist - c.thumb - 12, height: h)
        labels[1].frame = NSRect(x: c.artist, y: y, width: c.album - c.artist - 12, height: h)
        labels[2].frame = NSRect(x: c.album, y: y, width: c.timeRight - 64 - c.album, height: h)
        labels[3].frame = NSRect(x: c.timeRight - 60, y: y, width: 60, height: h)
        rule.frame = NSRect(x: card.minX, y: bounds.height - 0.5, width: card.width, height: 0.5)
    }
}

/// The album's own colour (its cover's average, made calm and readable), as Apple Music tints the
/// artist and the Play and Shuffle buttons.
@MainActor private func albumTint(_ image: NSImage?) -> NSColor {
    guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .controlAccentColor }
    var pixel = [UInt8](repeating: 0, count: 4)
    guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .controlAccentColor }
    context.interpolationQuality = .medium
    context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let average = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    average.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    // A grey cover keeps a hint of blue, as Apple Music does; vivid ones are calmed down.
    let saturation = s < 0.08 ? 0.28 : min(max(s, 0.3), 0.55)
    if s < 0.08 { h = 0.58 }
    return NSColor(hue: h, saturation: saturation, brightness: 0.62, alpha: 1)
}

/// Play and Shuffle: a small filled pill in the album's colour, with a symbol and a title.
@MainActor private final class PillButton: NSButton {
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    private var hovered = false
    private var area: NSTrackingArea?
    init(title: String, symbolName: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 5
        image = symbol(symbolName, size: 11, weight: .bold)
        image?.isTemplate = true
        contentTintColor = .white
        imagePosition = .imageLeading
        imageHugsTitle = true
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let base = tint.withAlphaComponent(isHighlighted ? 0.7 : 1)
        layer?.backgroundColor = (hovered && !isHighlighted ? base.blended(withFraction: 0.12, of: .white) ?? base : base).cgColor
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
}

/// A round, quiet button ("…", ▶, 🔀), shared across album and artist headers.
@MainActor final class CircleButton: NSButton {
    /// When set, a filled disc in this colour with a white glyph, like the Play and Shuffle pills.
    var fill: NSColor? {
        didSet {
            contentTintColor = fill == nil ? baseTint : .white
            needsDisplay = true
        }
    }
    private var baseTint: NSColor = .secondaryLabelColor
    private var hovered = false
    private var area: NSTrackingArea?
    init(symbolName: String, size: CGFloat = 13, tint: NSColor = .secondaryLabelColor) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        image = albumSymbol(symbolName, size: size, weight: .bold)
        contentTintColor = tint
        baseTint = tint
        imagePosition = .imageOnly
    }
    /// The radius follows the size: a button laid out while hidden would otherwise stay square.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    /// Raised like the album covers; pressing sinks the button (shadow fades), release lifts it.
    private static let restingShadow: Float = 0.30
    private var pressed = false
    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        guard flag != pressed, let layer else { return }
        pressed = flag
        let target: Float = flag ? 0.06 : Self.restingShadow
        let fade = CABasicAnimation(keyPath: "shadowOpacity")
        fade.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        fade.toValue = target
        fade.duration = flag ? 0.08 : 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.shadowOpacity = target
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { layer.add(fade, forKey: "press") }
    }
    override func updateLayer() {
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        if !pressed { layer?.shadowOpacity = Self.restingShadow }
        layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        layer?.cornerRadius = bounds.height / 2
        if let fill {
            let base = fill.withAlphaComponent(isHighlighted ? 0.7 : 1)
            layer?.backgroundColor = (hovered && !isHighlighted ? base.blended(withFraction: 0.12, of: .white) ?? base : base).cgColor
        } else {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : hovered ? 0.12 : 0.07).cgColor
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
}

// MARK: - Songs

/// A song's row: its card (every other row), the hover highlight and the selection, drawn inside
/// the card's bounds; the margin on the left holds the favorite.
@MainActor private final class SongRowView: NSTableRowView {
    var hovered = false { didSet { if hovered != oldValue { cell?.hovered = hovered } } }
    var cell: SongCell? { numberOfColumns > 0 ? view(atColumn: 0) as? SongCell : nil }
    override var isSelected: Bool { didSet { cell?.selected = isSelected } }
    override var isEmphasized: Bool {
        didSet {
            cell?.entranceContent.emphasized = isEmphasized
            cell?.refreshEmphasis()
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// The card and its controls travel together. AppKit only lays out their outer cell.
@MainActor private final class SongContent: NSView {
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

/// Four bands of the existing cached stereo analysis, with no decoder or per-row timer.
@MainActor final class SongAudioBars: NSView {
    var levels: [Float] = [0, 0, 0, 0] { didSet { needsDisplay = true } }
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        tint.setFill()
        for index in 0..<4 {
            let height = 2 + CGFloat(max(0, min(1, levels[index]))) * max(0, bounds.height - 2)
            NSBezierPath(roundedRect: NSRect(x: CGFloat(index) * 4, y: 0, width: 2, height: height), xRadius: 1, yRadius: 1).fill()
        }
    }
}

@MainActor func songAudioBarLevels(at position: Double) -> [Float] {
    let levels = PlayerDisplayController.shared.spectrum?.levels(at: position)
        ?? [Float](repeating: 0, count: 32)
    let time = ProcessInfo.processInfo.systemUptime
    return (0..<4).map { group in
        let bands = (group * 4)..<(group * 4 + 4)
        let energy = bands.map { max(levels[$0], levels[$0 + 16]) }.reduce(0, +) / Float(bands.count)
        let phase = time * 4.2 + Double(group) * 1.8
        let breathing = 0.40 + 0.19 * sin(phase) + 0.045 * sin(time * 5.6 + Double(group))
        return Float(breathing) + energy * 0.12
    }
}

@MainActor
func trackSelectionColor(emphasized: Bool) -> NSColor {
    emphasized
        ? .selectedContentBackgroundColor.withAlphaComponent(0.85)
        : .labelColor.withAlphaComponent(0.11)
}

@MainActor
func syncHoverCardLayer(
    _ hoverLayer: CALayer,
    in view: NSView,
    rect: NSRect,
    cornerRadius: CGFloat,
    hovered: Bool,
    selected: Bool,
    animated: Bool
) {
    let saved = NSAppearance.current
    NSAppearance.current = view.effectiveAppearance
    let bgColor = NSColor.labelColor.withAlphaComponent(0.085).cgColor
    NSAppearance.current = saved

    let targetOpacity: Float = (hovered && !selected) ? 1 : 0
    let current = hoverLayer.presentation()?.opacity ?? hoverLayer.opacity
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    hoverLayer.frame = rect
    hoverLayer.cornerRadius = cornerRadius
    if #available(macOS 10.15, *) { hoverLayer.cornerCurve = .continuous }
    hoverLayer.backgroundColor = bgColor
    hoverLayer.opacity = targetOpacity
    CATransaction.commit()
    guard animated, abs(current - targetOpacity) > 0.001,
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = current
    fade.toValue = targetOpacity
    fade.duration = targetOpacity > 0 ? 0.07 : 0.13
    fade.timingFunction = CAMediaTimingFunction(name: targetOpacity > 0 ? .easeOut : .easeInEaseOut)
    hoverLayer.add(fade, forKey: "hoverFade")
}

@MainActor
func updateTrackLeadingIndicator(
    number: NSTextField,
    play: NSImageView,
    bars: SongAudioBars,
    isCurrent: Bool,
    isPlaying: Bool,
    hovered: Bool,
    unavailable: Bool = false,
    symbolSize: CGFloat,
    soft: NSColor,
    playTint: NSColor,
    barsAccent: NSColor,
    animated: Bool
) {
    let showBars = !unavailable && isCurrent && isPlaying && !hovered
    // Apple Music shows no speaker on a paused current track: the number comes back.
    let showSpeaker = false
    let showIcon = !unavailable && (hovered || showSpeaker)
    let showNumber = !showIcon && !showBars
    let symbolName = showSpeaker ? "speaker.fill" : (isCurrent && isPlaying ? "pause.fill" : "play.fill")
    let nextToolTip = (isCurrent && isPlaying && hovered) ? "Pause" : "Play"
    let symbolChanged = play.identifier?.rawValue != symbolName
    let wasNumberVisible = !number.isHidden
    let wasIconVisible = !play.isHidden
    let isNumberToPlayHoverToggle = !isCurrent && ((wasNumberVisible && showIcon) || (wasIconVisible && showNumber))
    let allowFade = animated && !isNumberToPlayHoverToggle

    func transition(_ view: NSView) {
        guard allowFade, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        view.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.15
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(fade, forKey: kCATransition)
    }

    if number.isHidden != !showNumber {
        transition(number)
        number.isHidden = !showNumber
    }
    if bars.isHidden != !showBars {
        transition(bars)
        bars.isHidden = !showBars
    }
    if play.isHidden != !showIcon || symbolChanged {
        transition(play)
        play.isHidden = !showIcon
        play.image = symbol(symbolName, size: symbolSize, weight: .bold)
        play.identifier = NSUserInterfaceItemIdentifier(symbolName)
        play.toolTip = nextToolTip
    }
    bars.tint = barsAccent
    number.textColor = soft
    play.contentTintColor = playTint
}

/// Number (▶ on hover), title, time and "…" inside the card; the favorite in the margin.
@MainActor private final class SongCell: NSTableCellView {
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

/// The page's song list: hover, double-click to play, drag, ⌘I and the context menu.
@MainActor private final class SongTable: MusicTrackTable, NSTableViewDataSource, NSTableViewDelegate {
    var rows: [TrackRow] = []
    var folder: URL?
    var playlistMode = false
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var onToggleFavorite: (([String], Bool) -> Void)?
    var onRowAdded: (NSTableRowView, Int) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    private var songHoverRow = -1
    private var area: NSTrackingArea?
    private var dragPayload: String?
    private var menuSongs: [TrackRow]?
    private var playbackToken: SwiftCrossUI.Cancellable?
    private var spectrumToken: SwiftCrossUI.Cancellable?
    private var spectrumLink: LCDSpectrumDisplayLink?
    private var visibilityObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: .init("song"))
        addTableColumn(column)
        headerView = nil
        rowHeight = PageMetrics.rowHeight
        intercellSpacing = .zero
        backgroundColor = .clear
        allowsMultipleSelection = true
        columnAutoresizingStyle = .noColumnAutoresizing
        selectionHighlightStyle = .regular
        focusRingType = .none
        if #available(macOS 11, *) { style = .plain }
        dataSource = self; delegate = self
        target = self; doubleAction = #selector(playClicked)
        setDraggingSourceOperationMask(.copy, forLocal: true)
        setDraggingSourceOperationMask(.copy, forLocal: false)
        wantsLayer = true
        playbackToken = PlaybackController.shared.didChange.observe { [weak self] in self?.refreshPlayback() }
        spectrumToken = PlayerDisplayController.shared.didChange.observe { [weak self] in self?.refreshSpectrumLink() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        spectrumLink?.stop()
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
        visibilityObserver = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSpectrumLink() }
            }
        }
        refreshPlayback()
    }
    func refreshPlayback() {
        let playback = PlaybackController.shared
        enumerateAvailableRowViews { view, row in
            guard self.rows.indices.contains(row), let cell = view.view(atColumn: 0) as? SongCell else { return }
            cell.isCurrent = self.rows[row].id == playback.track?.id
            cell.isPlaying = playback.playing && cell.isCurrent
        }
        refreshSpectrumLink()
    }
    func refreshSpectrumLink() {
        let player = PlaybackController.shared
        let index = player.track.flatMap { track in rows.firstIndex { $0.id == track.id } }
        let cell = index.flatMap { view(atColumn: 0, row: $0, makeIfNecessary: false) as? SongCell }
        let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            && cell.map { !$0.bars.isHidden && $0.convert($0.bounds, to: self).intersects(visibleRect) } == true
        guard visible, player.playing else { spectrumLink?.stop(); return }
        if spectrumLink == nil { spectrumLink = LCDSpectrumDisplayLink { [weak self] in self?.updateAudioBars() } }
        spectrumLink?.start(reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        updateAudioBars()
    }
    private func updateAudioBars() {
        guard PlaybackController.shared.playing, let id = PlaybackController.shared.track?.id,
              let index = rows.firstIndex(where: { $0.id == id }),
              let cell = view(atColumn: 0, row: index, makeIfNecessary: false) as? SongCell else { spectrumLink?.stop(); return }
        cell.bars.levels = songAudioBarLevels(at: PlaybackController.shared.exactPosition)
    }

    func show(_ rows: [TrackRow]) {
        guard !self.rows.sameStorage(as: rows) && self.rows != rows else { return }
        let selection = selectedRowIndexes
        self.rows = rows; reloadData()
        selectRowIndexes(IndexSet(selection.filter { rows.indices.contains($0) }), byExtendingSelection: false)
    }
    func refreshFavorites() {
        enumerateAvailableRowViews { view, row in
            guard self.rows.indices.contains(row) else { return }
            (view.view(atColumn: 0) as? SongCell)?.isFavorite = ListAppearance.shared.isFavorite(self.rows[row])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SongRowView()
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("songCell")
        let cell = makeView(withIdentifier: id, owner: nil) as? SongCell ?? { let c = SongCell(frame: .zero); c.identifier = id; return c }()
        let song = rows[row]
        cell.entranceContent.layer?.removeAnimation(forKey: "enter")
        cell.entranceContent.text.layer?.removeAnimation(forKey: "enterText")
        cell.entranceContent.alphaValue = 1
        cell.entranceContent.text.alphaValue = 1
        cell.playlistMode = playlistMode
        cell.show(song, favorite: ListAppearance.shared.isFavorite(song), folder: folder)
        if let key = song.subscriptionKey, let state = coordinator?.subscriptionStates[key], song.path == nil {
            let status = subscriptionStatusPresentation(for: state)
            cell.time.stringValue = status.text
            cell.toolTip = status.tooltip
        } else { cell.toolTip = nil }
        cell.entranceContent.isCard = row % 2 == 0
        cell.hovered = row == songHoverRow
        cell.isCurrent = song.id == PlaybackController.shared.track?.id
        cell.isPlaying = cell.isCurrent && PlaybackController.shared.playing
        cell.entranceContent.joinsAbove = (row > 0 && selectedRowIndexes.contains(row - 1))
        cell.entranceContent.joinsBelow = selectedRowIndexes.contains(row + 1)
            cell.onFavorite = { [weak self, weak cell] in
                guard let self, let cell else { return }
                let index = self.row(for: cell)
                guard self.rows.indices.contains(index) else { return }
                let now = !ListAppearance.shared.isFavorite(self.rows[index])
                cell.isFavorite = now
                self.onToggleFavorite?([self.rows[index].id], now)
            }
            cell.onMore = { [weak self, weak cell] anchor in
            guard let self, let cell else { return }
            let index = self.row(for: cell)
            guard index >= 0 else { return }
            if self.coordinator != nil, !self.selectedRowIndexes.contains(index) {
                self.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
            let songs = self.selectedRowIndexes.contains(index) ? self.selectedSongs() : [self.rows[index]]
            self.songMenu(songs: songs).popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
        }
        return cell
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        if let rowView = rowView as? SongRowView {
            rowView.hovered = row == songHoverRow
            rowView.cell?.selected = rowView.isSelected
            rowView.cell?.entranceContent.emphasized = rowView.isEmphasized
            rowView.cell?.refreshEmphasis()
        }
        onRowAdded(rowView, row)
        refreshSpectrumLink()
    }

    // Hover
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next); area = next
    }
    override func mouseMoved(with event: NSEvent) { setHovered(row(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(-1) }
    func refreshHover() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovered(visibleRect.contains(point) ? row(at: point) : -1)
        refreshSpectrumLink()
    }
    private func setHovered(_ row: Int) {
        guard row != songHoverRow else { return }
        if songHoverRow >= 0, songHoverRow < numberOfRows { (rowView(atRow: songHoverRow, makeIfNecessary: false) as? SongRowView)?.hovered = false }
        songHoverRow = row
        if row >= 0, row < numberOfRows { (rowView(atRow: row, makeIfNecessary: false) as? SongRowView)?.hovered = true }
        refreshSpectrumLink()
    }

    // A click on ♥/★ toggles favorite, ··· opens menu, ▶ plays at once; a double-click anywhere plays.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        if clicked >= 0, let cell = view(atColumn: 0, row: clicked, makeIfNecessary: false) as? SongCell {
            if !cell.favorite.isHidden, cell.favorite.bounds.insetBy(dx: -4, dy: -4).contains(cell.favorite.convert(point, from: self)) {
                cell.favorite.performClick(nil); return
            }
            if cell.more.bounds.contains(cell.more.convert(point, from: self)) {
                cell.more.performClick(nil); return
            }
            if event.clickCount == 1, !cell.play.isHidden, cell.play.frame.insetBy(dx: -8, dy: -8).contains(cell.convert(point, from: self)) {
                play(clicked)
                return
            }
        }
        super.mouseDown(with: event)
    }
    @objc private func playClicked() { play(clickedRow) }
    private func play(_ index: Int) {
        guard rows.indices.contains(index), rows[index].path != nil else { return }
        if PlaybackController.shared.track?.id == rows[index].id { PlaybackController.shared.toggle(); return }
        PlayerArtwork.folder = folder
        onPlay(rows[index], rows)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        coordinator?.tableViewSelectionDidChange(notification)
        enumerateAvailableRowViews { view, row in
            guard let cell = view.view(atColumn: 0) as? SongCell else { return }
            cell.selected = self.selectedRowIndexes.contains(row)
            cell.entranceContent.joinsAbove = (row > 0 && self.selectedRowIndexes.contains(row - 1))
            cell.entranceContent.joinsBelow = self.selectedRowIndexes.contains(row + 1)
        }
    }

    func handleEscape() {
        if !selectedRowIndexes.isEmpty { deselectAll(nil) }
        else { onCancel() }
    }
    override func cancelOperation(_ sender: Any?) { handleEscape() }
    // Selection, ⌘I and menus
    func selectedSongs() -> [TrackRow] {
        TrackInfoSelection.songs([selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }])
    }
    override func becomeFirstResponder() -> Bool {
        TrackInfoCommand.register({ [weak self] in self?.selectedSongs() ?? [] },
                                  listing: { [weak self] in self.map { TrackInfoSelection.songs([$0.rows]) } ?? [] })
        return super.becomeFirstResponder()
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { handleEscape(); return }
        if TrackInfoCommand.handle(event, selectedSongs) { return }
        if event.keyCode == 36 || event.keyCode == 76, let first = selectedRowIndexes.first { play(first); return }  // Return
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if coordinator != nil { return super.menu(for: event) }
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        guard clicked >= 0 else { return nil }
        if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
        return songMenu()
    }
    func songMenu(songs: [TrackRow]? = nil) -> NSMenu {
        let targets = songs ?? selectedSongs()
        if coordinator != nil, !rows.isEmpty {
            if songs?.count == rows.count { selectAll(nil) }
            return menuForRow(selectedRowIndexes.first ?? 0) ?? NSMenu()
        }
        menuSongs = targets
        let menu = NSMenu()
        for (title, action) in [("Play Next", #selector(albumPagePlayNext)), ("Add to Queue", #selector(albumPageAddToQueue))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        let info = TrackInfoCommand.menuItem(for: targets)
        let batch = BatchLookupCommand.menuItem(for: targets)
        if info != nil || batch != nil {
            menu.addItem(.separator())
            if let batch { menu.addItem(batch) }
            if let info { menu.addItem(info) }
        }
        return menu
    }
    @objc private func albumPagePlayNext() { enqueue(next: true) }
    @objc private func albumPageAddToQueue() { enqueue(next: false) }
    private func enqueue(next: Bool) {
        PlayerArtwork.folder = folder
        PlaybackController.shared.enqueue(menuSongs ?? selectedSongs(), next: next)
    }

    // Drag
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if let coordinator { return coordinator.tableView(tableView, pasteboardWriterForRow: row) }
        guard rows.indices.contains(row) else { return nil }
        if dragPayload == nil {
            let indexes = selectedRowIndexes.contains(row) ? selectedRowIndexes : IndexSet(integer: row)
            dragPayload = TrackDrag.begin(indexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
        }
        guard let dragPayload else { return nil }
        let item = NSPasteboardItem()
        item.setString(dragPayload, forType: .string)
        return item
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        coordinator?.tableView(tableView, draggingSession: session, endedAt: screenPoint, operation: operation)
        dragPayload = nil
        TrackDrag.end()
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        coordinator?.tableView(tableView, validateDrop: info, proposedRow: row, proposedDropOperation: operation) ?? []
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation operation: NSTableView.DropOperation) -> Bool {
        coordinator?.tableView(tableView, acceptDrop: info, row: row, dropOperation: operation) ?? false
    }
}

// MARK: - Page

/// The scrolling content: the album's header, then its songs, as one page.
@MainActor private final class PageContent: NSView {
    override var isFlipped: Bool { true }
}

/// A compositor-backed image, cropped proportionally to fill the viewport at every size.
@MainActor fileprivate final class AlbumBackdropArtwork: NSView {
    var image: NSImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = image
            CATransaction.commit()
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// The Album page: opened from a cover in the grid, over the grid (which stays as it was underneath,
/// scroll position included, and takes no clicks, scrolls or drags while the page is open).
/// The whole page scrolls; the back button stays. `AlbumPageTransition` animates it in and out.
@MainActor final class AlbumPageView: NSView {
    var onBack: () -> Void = {}
    var onCancel: () -> Void = {}
    var onCollectionMenu: ((NSMenu) -> Void)?
    func refreshPlaylistStatuses() { table.reloadData() }
    func configurePlaylist(_ context: TrackTable.Coordinator) {
        table.coordinator = context
        context.table = table
        table.registerForDraggedTypes([.string])
        if !table.playlistMode {
            table.playlistMode = true
            content.addSubview(columnHeader)
            needsLayout = true
        }
        backButton.isHidden = true
        gridBlur.isHidden = true
        backdrop.alphaValue = 1
        // No grid underneath to hide: the page sits on the content glass itself, like Artists.
        veil.isHidden = true
        backgroundArtwork.alphaValue = artworkOpacity
    }
    /// Shown instead of the list, the column header and the count when a playlist has no songs.
    /// The section empty state (symbol, title, message), as the other sections show it.
    var emptyState: (icon: String, title: String, message: String) = ("music.note.list", "Empty Playlist", "") {
        didSet {
            emptyIcon.image = systemSymbol(emptyState.icon, pointSize: 44)
            emptyIcon.image?.isTemplate = true
            emptyTitle.stringValue = emptyState.title
            emptyText.stringValue = emptyState.message
        }
    }
    private let emptyLabel = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyText = NSTextField(wrappingLabelWithString: "")
    private var isEmptyPlaylist: Bool { table.playlistMode && (album?.rows.isEmpty ?? false) }
    fileprivate weak var animationClock: CALayer?
    fileprivate var transitionGeneration = 0
    fileprivate var transitionMarkers: [CALayer] = []
    fileprivate var flyingCover: CALayer?
    fileprivate var flightStartRect: NSRect?
    fileprivate var sourceLabels: [NSView] = []
    /// Space the toolbar covers at the top: the page starts below it.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }

    let cover = NSImageView()
    fileprivate let coverShadow = NSView()
    let backButton = ToolbarPlaybackButton()
    private let title = LinkLabel(labelWithString: "")
    private let artist = LinkLabel(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    /// A playlist's description, up to three lines between the details and the buttons.
    private let notes = NSTextField(wrappingLabelWithString: "")
    private let play = PillButton(title: "Play", symbolName: "play.fill")
    private let shuffle = PillButton(title: "Shuffle", symbolName: "shuffle")
    private let more = CircleButton(symbolName: "ellipsis")
    /// Playlists only, left of "…": reload from the service, then edit name and cover.
    private let refreshButton = CircleButton(symbolName: "arrow.clockwise")
    private let editButton = CircleButton(symbolName: "pencil")
    var onRefresh: (() -> Void)? { didSet { refreshButton.isHidden = onRefresh == nil; needsLayout = true } }
    var onEdit: (() -> Void)? { didSet { editButton.isHidden = onEdit == nil; needsLayout = true } }
    func setRefreshing(_ refreshing: Bool) {
        refreshButton.toolTip = refreshing ? "Stop Refresh" : "Refresh Playlist"
        refreshButton.setAccessibilityLabel(refreshButton.toolTip)
    }
    let scroll = NSScrollView()
    private let content = PageContent()
    fileprivate let table = SongTable()
    fileprivate let footer = NSTextField(labelWithString: "")
    private let columnHeader = PlaylistColumnHeader()
    /// The song list, for the transitions.
    var songList: NSView { table }
    /// What covers the grid: a blur of it (faintly readable), a veil, then the cover's colours, all
    /// below the toolbar. They fade in with the opening and out on the way back.
    let backdrop = NSView()
    let veil = NSView()
    fileprivate let backgroundArtwork = AlbumBackdropArtwork()
    let gridBlur = NSVisualEffectView()
    private let backgroundMask = CAGradientLayer()
    private let backgroundRightMask = CAGradientLayer()
    private var blurTask: Task<Void, Never>?
    private var scrollObserver: NSObjectProtocol?
    private(set) var album: AlbumInfo?
    private var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// Songs that have already made their entrance: scrolling back doesn't replay it.
    private var shownRows = Set<Int>()
    /// After the opening, songs scrolled into view make the same entrance.
    var animatesNewRows = false {
        didSet { if animatesNewRows { scheduleVisibleSongs() } }
    }
    private var revealScheduled = false

    /// Everything of the header that fades in once the cover is on its way.
    var headingViews: [NSView] { [backButton, title, artist, details, notes] }
    var transportViews: [NSView] { [play, shuffle] }
    var overflowView: NSView { more }
    var headerViews: [NSView] { headingViews + transportViews + [more] }
    var maskedHeaderViews: [NSView] { [title, artist, details, notes] + transportViews + [more] }
    static var coverRadius: CGFloat { PageMetrics.coverRadius }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        backdrop.wantsLayer = true
        // The desktop shows through, blurred, as on the window's other glass: the page isn't an
        // opaque sheet over it. The cover's blurred colours lie on top of that glass.
        gridBlur.material = .underWindowBackground
        gridBlur.blendingMode = .behindWindow
        gridBlur.state = .active
        gridBlur.autoresizingMask = [.width, .height]
        backdrop.addSubview(gridBlur)
        backdrop.layer?.masksToBounds = true
        veil.wantsLayer = true
        // Multiply a top/bottom fade by a separate right-edge fade. Each mask follows the
        // viewport, so all three edges stay soft at every window size.
        backgroundMask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        backgroundMask.locations = [0.0, 0.20, 0.86, 1.0]
        backgroundMask.startPoint = CGPoint(x: 0.5, y: 0)
        backgroundMask.endPoint = CGPoint(x: 0.5, y: 1)
        backgroundRightMask.colors = [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        backgroundRightMask.locations = [0.0, 0.30, 1.0]
        backgroundRightMask.startPoint = CGPoint(x: 0, y: 0.5)
        backgroundRightMask.endPoint = CGPoint(x: 1, y: 0.5)
        backgroundMask.mask = backgroundRightMask
        backgroundArtwork.layer?.mask = backgroundMask
        backdrop.addSubview(veil)
        backdrop.addSubview(backgroundArtwork)
        addSubview(backdrop)
        coverShadow.wantsLayer = true
        coverShadow.clipsToBounds = false
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = PageMetrics.coverRadius
        cover.layer?.masksToBounds = true
        coverShadow.addSubview(cover)
        title.font = .systemFont(ofSize: PageMetrics.titleSize, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        artist.font = .systemFont(ofSize: PageMetrics.titleSize, weight: .regular)
        artist.lineBreakMode = .byTruncatingTail
        details.font = .systemFont(ofSize: PageMetrics.detailsSize, weight: .semibold)
        details.textColor = .secondaryLabelColor
        details.lineBreakMode = .byTruncatingTail
        notes.font = .systemFont(ofSize: 14)
        notes.textColor = .secondaryLabelColor
        notes.maximumNumberOfLines = 3
        notes.lineBreakMode = .byTruncatingTail
        notes.isSelectable = false
        notes.cell?.truncatesLastVisibleLine = true
        play.target = self; play.action = #selector(playAlbum)
        shuffle.target = self; shuffle.action = #selector(shuffleAlbum)
        more.target = self; more.action = #selector(showAlbumMenu)
        more.toolTip = "More"
        footer.font = .systemFont(ofSize: 11, weight: .semibold)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        refreshButton.target = self; refreshButton.action = #selector(refreshClicked)
        editButton.target = self; editButton.action = #selector(editClicked)
        refreshButton.toolTip = "Refresh Playlist"; editButton.toolTip = "Edit Playlist"
        editButton.setAccessibilityLabel("Edit Playlist")
        refreshButton.isHidden = true; editButton.isHidden = true
        for view in [coverShadow, title, artist, details, notes, play, shuffle, more, refreshButton, editButton, table, footer] as [NSView] { content.addSubview(view) }
        table.onRowAdded = { [weak self] view, row in self?.rowAdded(view, row) }
        table.onCancel = { [weak self] in self?.onCancel() }
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.table.refreshHover(); self?.scheduleVisibleSongs() }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        ContentReflectionView.register(scroll, includesToolbar: true)
        backButton.isBordered = false
        backButton.imageScaling = .scaleNone
        backButton.setSymbol("chevron.left", size: 13, animated: false)
        backButton.setAccessibilityLabel("Back")
        backButton.toolTip = "Back"
        backButton.target = self; backButton.action = #selector(goBack)
        addSubview(backButton)
        ListAppearance.shared.observe(self) { [weak self] in self?.table.refreshFavorites() }
        applyAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        blurTask?.cancel()
    }

    /// A source list's gap between a row's icon and its title.
    static let iconTextGap: CGFloat = 6

    /// A template symbol drawn in one colour (text attachments don't tint templates).
    static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    func show(_ album: AlbumInfo, image: NSImage?, folder: URL?, onPlay: @escaping (TrackRow, [TrackRow]) -> Void,
              onToggleFavorite: (([String], Bool) -> Void)? = nil) {
        let sameAlbum = self.album?.id == album.id
        self.album = album; self.onPlay = onPlay
        table.folder = folder; table.onPlay = onPlay; table.onToggleFavorite = onToggleFavorite
        title.setText(NSAttributedString(string: album.title, attributes: [.font: title.font ?? .systemFont(ofSize: PageMetrics.titleSize), .foregroundColor: NSColor.labelColor]))
        // A service playlist's title opens it on the web.
        title.links = album.link.map { [(NSRange(location: 0, length: (album.title as NSString).length), $0)] } ?? []
        artist.stringValue = album.artist
        var parts: [String] = []
        if let genre = album.genre, !genre.isEmpty { parts.append(genre) }
        if !album.year.isEmpty { parts.append(album.year) }
        details.stringValue = parts.joined(separator: " · ")
        notes.stringValue = album.notes ?? ""
        notes.isHidden = (album.notes ?? "").isEmpty
        placeholderSymbol = album.placeholderSymbol
        if !sameAlbum || cover.image == nil { cover.image = image ?? AlbumArtwork.placeholder(symbol: placeholderSymbol, for: self) }
        let tint = albumTint(image ?? cover.image)
        let artistColor = tint.blended(withFraction: 0.25, of: .white) ?? tint
        artist.textColor = artistColor
        artist.links = []
        if let plugin = album.sourcePluginID, let font = artist.font {
            // "[logo] Playlist by wwwonka": only the owner's name is a link, to their profile.
            let badge = PluginController.shared.plugins.first(where: { $0.id == plugin })?.badgeSVG
            let symbol = serviceLogo(pluginID: plugin, side: ceil(font.capHeight * 1.15)) {
                subscriptionSidebarSymbol(pluginID: plugin, parsedBadge: badge, description: nil, pointSize: Double(font.capHeight))
            }
            let attachment = NSTextAttachment()
            attachment.image = Self.tinted(symbol, artistColor)
            let side = symbol.size.height
            attachment.bounds = NSRect(x: 0, y: ((font.capHeight - side) / 2).rounded(), width: symbol.size.width, height: side)
            let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: artistColor]
            let text = NSMutableAttributedString(attachment: attachment)
            // A clear gap between the logo and the word, as in the sidebar.
            // A real space between the logo and the word.
            text.append(NSAttributedString(string: " ", attributes: plain))
            text.append(NSAttributedString(string: album.artist, attributes: plain))
            if let owner = album.ownerName, !owner.isEmpty {
                text.append(NSAttributedString(string: " by ", attributes: plain))
                let start = text.length
                text.append(NSAttributedString(string: owner, attributes: plain))
                if let link = album.ownerLink { artist.links.append((NSRange(location: start, length: owner.utf16.count), link)) }
            }
            artist.setText(text)
        }
        play.tint = tint; shuffle.tint = tint
        if table.playlistMode { for button in [more, refreshButton, editButton] { button.fill = tint } }
        table.show(album.rows)
        let empty = isEmptyPlaylist
        for view: NSView in [columnHeader, footer, play, shuffle, table] { view.isHidden = empty }
        emptyLabel.isHidden = !empty
        if empty, emptyLabel.superview == nil {
            emptyIcon.contentTintColor = .secondaryLabelColor
            emptyTitle.font = .systemFont(ofSize: 17, weight: .bold)
            emptyTitle.alignment = .center
            emptyText.font = .systemFont(ofSize: 13)
            emptyText.textColor = .secondaryLabelColor
            emptyText.alignment = .center
            for view in [emptyIcon, emptyTitle, emptyText] as [NSView] { emptyLabel.addSubview(view) }
            content.addSubview(emptyLabel)
        }
        let songs = songCount(album.rows.count)
        if let durationText = formattedAlbumDuration(durationMs: album.durationMs, fullUnits: true) {
            footer.stringValue = "\(songs), \(durationText)".uppercased()
        } else {
            footer.stringValue = songs.uppercased()
        }
        if !sameAlbum { showBlurredArtwork(album, folder: folder) }
        needsLayout = true
    }

    private func showBlurredArtwork(_ album: AlbumInfo, folder: URL?) {
        blurTask?.cancel()
        guard let key = album.artworkKey, let folder else { backgroundArtwork.image = nil; return }
        let url = folder.appendingPathComponent(key + ".jpg")
        if let cached = BlurredArtworkCache.shared.cached(url) { backgroundArtwork.image = cached; return }
        blurTask = Task { [weak self] in
            let blurred = await BlurredArtworkCache.shared.image(for: url)
            guard !Task.isCancelled, let self, let blurred else { return }
            self.backgroundArtwork.image = blurred
            let fade = CATransition(); fade.type = .fade; fade.duration = ViewTransitionTiming.artworkFade
            self.backgroundArtwork.layer?.add(fade, forKey: "arrive")
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        if AlbumArtwork.isPlaceholder(cover.image) { cover.image = AlbumArtwork.placeholder(symbol: placeholderSymbol, for: self) }
    }
    private var placeholderSymbol: String?
    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func applyAppearance() {
        veil.layer?.backgroundColor = NSColor.black.withAlphaComponent(GlassDepth.tintAlpha(for: .content, dark: isDark)).cgColor
        if backgroundArtwork.alphaValue > 0 { backgroundArtwork.alphaValue = artworkOpacity }
    }
    var artworkOpacity: CGFloat { isDark ? 0.18 : 0.14 }

    /// The cover's place, in this view's coordinates (it scrolls with the page).
    var coverFrame: NSRect { content.convert(coverRect, to: self) }
    private var coverRect: NSRect {
        let width = scroll.contentView.bounds.width
        let side = min(PageMetrics.coverMax, max(160, (width - PageMetrics.margin - PageMetrics.rightMargin) * 0.36))
        return NSRect(x: PageMetrics.margin, y: PageMetrics.coverTop, width: side, height: side)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        backdrop.frame = NSRect(x: 0, y: topInset, width: bounds.width, height: max(0, bounds.height - topInset))
        gridBlur.frame = backdrop.bounds
        veil.frame = backdrop.bounds
        // Resize the existing cached image immediately; no decoding, blur work or implicit
        // animation during live resize. Aspect fill covers the entire area below the toolbar.
        backgroundArtwork.frame = backdrop.bounds
        backgroundMask.frame = backgroundArtwork.bounds
        backgroundRightMask.frame = backgroundArtwork.bounds
        backButton.frame = NSRect(x: PageMetrics.backInset, y: topInset + PageMetrics.backInset, width: PageMetrics.backSize, height: PageMetrics.backSize)
        if scroll.frame != bounds { scroll.frame = bounds }
        if scroll.contentInsets.top != topInset {
            scroll.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scroll.scrollerInsets = .init() // contentInsets already offsets the scroller below the toolbar.
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        scroll.layoutSubtreeIfNeeded()
        layoutContent()
        scheduleVisibleSongs()
        ContentReflectionView.refreshToolbarMask()
    }

    private func layoutContent() {
        let width = scroll.contentView.bounds.width
        let c = coverRect
        coverShadow.frame = c
        cover.frame = coverShadow.bounds
        cover.layer?.cornerRadius = AlbumArtworkStyle.cornerRadius(width: c.width)
        cover.layer?.cornerCurve = .circular
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: true, isPlaceholder: AlbumArtwork.isPlaceholder(cover.image))
        let x = c.maxX + PageMetrics.textGap
        let textWidth = max(0, width - x - PageMetrics.rightMargin - PageMetrics.circleSize - 12)
        let baselineOffset = (c.height - PageMetrics.coverMax) * 0.38
        func place(_ field: NSTextField, baseline: CGFloat) {
            let font = field.font ?? .systemFont(ofSize: 13)
            let height = ceil(font.ascender - font.descender + 2)
            field.frame = NSRect(x: x - 2, y: (c.minY + baseline + baselineOffset - font.ascender - 1).rounded(), width: textWidth, height: height)
        }
        place(title, baseline: PageMetrics.titleBaseline)
        place(artist, baseline: PageMetrics.artistBaseline)
        place(details, baseline: PageMetrics.detailsBaseline)
        if !notes.isHidden {
            // Right under the last line shown (no empty details line in between).
            let above = (details.stringValue.isEmpty ? artist : details).frame.maxY
            let top = above + 9
            let bottom = c.maxY - PageMetrics.buttonSize.height - 8
            notes.preferredMaxLayoutWidth = textWidth
            let fitted = min(max(0, bottom - top), ceil(notes.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
            notes.frame = NSRect(x: x - 2, y: top, width: textWidth, height: fitted)
        }
        let b = PageMetrics.buttonSize
        play.frame = NSRect(x: x, y: c.maxY - b.height, width: b.width, height: b.height)
        shuffle.frame = NSRect(x: play.frame.maxX + PageMetrics.buttonGap, y: c.maxY - b.height, width: b.width, height: b.height)
        let circle = PageMetrics.circleSize
        more.frame = NSRect(x: width - PageMetrics.rightMargin - circle, y: play.frame.midY - circle / 2, width: circle, height: circle)
        // Right to left from "…": edit (pencil), then refresh, as Apple Music lines them up.
        var nextX = more.frame.minX
        for button in [editButton, refreshButton] where !button.isHidden {
            nextX -= circle + PageMetrics.buttonGap
            button.frame = NSRect(x: nextX, y: more.frame.minY, width: circle, height: circle)
        }
        var listTop = c.maxY + PageMetrics.listGap
        if table.playlistMode {
            columnHeader.frame = NSRect(x: 0, y: listTop, width: width, height: PageMetrics.headerHeight)
            listTop += PageMetrics.headerHeight + 4
        }
        let listHeight = CGFloat(table.numberOfRows) * PageMetrics.rowHeight
        table.tableColumns.first?.width = width
        table.frame = NSRect(x: 0, y: listTop, width: width, height: listHeight)
        // A little more room after the last song in playlists before "45 SONGS, 3 HOURS".
        let footerTop = listTop + listHeight + (table.playlistMode ? 28 : 16)
        let footerHeight = ceil(footer.intrinsicContentSize.height)
        footer.frame = NSRect(x: PageMetrics.margin, y: footerTop, width: max(0, width - PageMetrics.margin - PageMetrics.rightMargin), height: footerHeight)
        if isEmptyPlaylist {
            // The title and message are centred in the space under the header; the symbol sits
            // above them (10 pt apart), never closer to the header than a symbol's height.
            let textWidth = min(400, width - 40)
            let titleH = ceil(emptyTitle.intrinsicContentSize.height)
            let textH = ceil(emptyText.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
            let words = titleH + 10 + textH
            let total = 56 + 10 + words
            let below = scroll.contentView.bounds.height - topInset - c.maxY
            let y = c.maxY + max(44, ((below - words) / 2).rounded() - 66)
            emptyLabel.frame = NSRect(x: 0, y: y, width: width, height: total)
            emptyIcon.frame = NSRect(x: (width - 56) / 2, y: total - 56, width: 56, height: 56)
            emptyTitle.frame = NSRect(x: 0, y: textH + 10, width: width, height: titleH)
            emptyText.frame = NSRect(x: (width - textWidth) / 2, y: 0, width: textWidth, height: textH)
        }
        // An empty playlist is just its header and its message, with the page's margin below.
        let contentBottom = isEmptyPlaylist ? emptyLabel.frame.maxY + PageMetrics.bottomPadding : footerTop + footerHeight + PageMetrics.bottomPadding
        let height = max(contentBottom, scroll.contentView.bounds.height - topInset)
        let size = NSSize(width: width, height: height)
        if content.frame.size != size { content.setFrameSize(size) }
    }

    @objc private func refreshClicked() { onRefresh?() }
    @objc private func editClicked() { onEdit?() }

    @discardableResult func revealTrack(_ id: String) -> Bool {
        guard let index = table.rows.firstIndex(where: { $0.id == id }) else { return false }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        table.window?.makeFirstResponder(table)
        table.layoutSubtreeIfNeeded()
        table.scrollRowToVisible(index)
        return true
    }

    /// Resolve geometry after AppKit lays out its scroll view. Never leave a row's model
    /// opacity at zero: only finite presentation animations may hide an entering row.
    private func visibleSongEntries() -> [(Int, SongContent)] {
        layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        let visible = table.convert(scroll.contentView.bounds, from: scroll.contentView).intersection(table.bounds)
        guard !visible.isEmpty else { return [] }
        let range = table.rows(in: visible)
        guard range.location != NSNotFound, range.length > 0 else { return [] }
        var result: [(Int, SongContent)] = []
        for index in range.location..<min(table.numberOfRows, NSMaxRange(range)) {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true) as? SongCell else { continue }
            cell.entranceContent.alphaValue = 1
            cell.entranceContent.text.alphaValue = 1
            result.append((index, cell.entranceContent))
        }
        return result
    }
    func visibleSongRows() -> [NSView] {
        let entries = visibleSongEntries()
        shownRows.formUnion(entries.map { $0.0 })
        return entries.map { $0.1 }
    }
    private func rowAdded(_ view: NSTableRowView, _ row: Int) {
        if let content = (view as? SongRowView)?.cell?.entranceContent {
            content.alphaValue = 1
            content.text.alphaValue = 1
        }
        if animatesNewRows { scheduleVisibleSongs() }
    }
    private func scheduleVisibleSongs() {
        guard animatesNewRows, !revealScheduled else { return }
        revealScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.revealScheduled = false
            guard self.animatesNewRows else { return }
            let entries = self.visibleSongEntries()
            for (row, view) in entries where !self.shownRows.contains(row) {
                self.shownRows.insert(row)
                AlbumPageTransition.enter(view, delay: 0, clock: self.animationClock)
            }
        }
    }

    func visibleSongPresentationIssues() -> [String] {
        let entries = visibleSongEntries()
        guard !entries.isEmpty else { return table.numberOfRows > 0 ? ["No visible song cells"] : [] }
        var issues: [String] = []
        for (row, content) in entries {
            for (name, view) in [("card", content as NSView), ("text", content.text)] {
                if view.layer?.presentation() == nil {
                    issues.append("row \(row) \(name): no presentation layer after opening")
                }
                var current: NSView? = view
                while let candidate = current, candidate !== self.superview {
                    if candidate.isHidden || candidate.alphaValue < 0.95 {
                        issues.append("row \(row) \(name): hidden model in \(type(of: candidate))")
                    }
                    if let layer = candidate.layer {
                        let local = layer.convertTime(CACurrentMediaTime(), from: nil)
                        for key in ["enter", "enterText", "fade"] {
                            if let animation = layer.animation(forKey: key), animation.beginTime > local + 0.05 {
                                issues.append("row \(row) \(name): \(key) incorrectly scheduled in the future")
                            }
                        }
                    }
                    if let layer = candidate.layer, let presented = layer.presentation(), presented.opacity < 0.95 {
                        let local = layer.convertTime(CACurrentMediaTime(), from: nil)
                        issues.append("row \(row) \(name): presented opacity \(presented.opacity), local \(local), animations \(layer.animationKeys() ?? [])")
                    }
                    if candidate === self { break }
                    current = candidate.superview
                }
            }
        }
        return issues
    }

    // The grid underneath takes nothing while the page is open: no clicks, scrolls or drags.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(table) }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) { scroll.scrollWheel(with: event) }
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { table.handleEscape(); return }  // Escape
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { table.handleEscape() }

    @objc private func goBack() { onBack() }
    @objc private func playAlbum() {
        guard let album else { return }
        playTracksInOrder(album.rows, artworkFolder: table.folder, onPlay: onPlay)
    }
    @objc private func shuffleAlbum() {
        guard let album else { return }
        shuffleTracks(album.rows, artworkFolder: table.folder, onPlay: onPlay)
    }
    @objc private func showAlbumMenu() {
        let menu = table.songMenu(songs: album?.rows ?? [])
        onCollectionMenu?(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

// MARK: - Transitions

/// Plays the View transitions between the album grid and an Album page with `ViewTransitionTiming`.
/// The cover flies as one layer anchored at its centre: its centre travels while it scales, so the
/// movement stays continuous from the tile to the page and back, with an ease-in-ease-out.
/// Core Animation calls this for the actual animation end, including inherited clock speed.
/// Clear the callback on cancellation too, so a removed layer cannot retain its page.
@MainActor private final class AlbumAnimationCompletion: NSObject, CAAnimationDelegate {
    private var completion: (() -> Void)?
    init(_ completion: @escaping () -> Void) { self.completion = completion }
    nonisolated func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        MainActor.assumeIsolated {
            let completion = self.completion
            self.completion = nil
            if flag { completion?() }
        }
    }
}

@MainActor enum AlbumPageTransition {
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static func curve(_ c: (Double, Double, Double, Double)) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }
    private static var settle: CAMediaTimingFunction { curve(ViewTransitionTiming.curve) }
    private static var flight: CAMediaTimingFunction { curve(ViewTransitionTiming.flightCurve) }

    /// Explicit local start times and animation delegates keep deadlines reliable after every
    /// replay, including when the host clock has already been slowed down or rebased.
    private static func after(_ delay: Double, in host: NSView, page: AlbumPageView, _ work: @escaping @MainActor () -> Void) {
        guard delay > 0, let parent = host.layer else { work(); return }
        let generation = page.transitionGeneration
        let marker = CALayer()
        marker.name = "albumTransitionDeadline"
        marker.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        marker.opacity = 1
        parent.addSublayer(marker)
        page.transitionMarkers.append(marker)
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = delay
        animation.beginTime = marker.convertTime(CACurrentMediaTime(), from: nil)
        animation.delegate = AlbumAnimationCompletion { [weak page] in
            marker.removeFromSuperlayer()
            page?.transitionMarkers.removeAll { $0 === marker }
            guard page?.transitionGeneration == generation else { return }
            work()
        }
        marker.add(animation, forKey: "deadline")
    }

    /// Remove an abandoned transition; user Escape uses the animated return instead.
    static func cancel(_ page: AlbumPageView, grid: NSView, restoreGrid: Bool = true) {
        page.transitionGeneration += 1
        page.animatesNewRows = false
        for marker in page.transitionMarkers { marker.removeAllAnimations(); marker.removeFromSuperlayer() }
        page.transitionMarkers.removeAll()
        page.flyingCover?.removeAllAnimations()
        page.flyingCover?.removeFromSuperlayer()
        page.flyingCover = nil
        page.coverShadow.alphaValue = 1
        page.cover.alphaValue = 1
        func clear(_ view: NSView) {
            if view.layer?.mask?.name == "albumFlightTextMask" { view.layer?.mask = nil }
            for key in ["fade", "enter", "enterText", "arrive"] { view.layer?.removeAnimation(forKey: key) }
            for child in view.subviews { clear(child) }
        }
        clear(page)
        grid.layer?.removeAnimation(forKey: "fade")
        if restoreGrid {
            grid.alphaValue = 1
            for label in page.sourceLabels { label.layer?.removeAnimation(forKey: "fade"); label.alphaValue = 1 }
        }
    }

    /// Delays and fades both run in local layer time. The visible model is never held at zero
    /// while waiting for a wall-clock callback, so live speed changes keep every phase together.
    private static func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0, timing: CAMediaTimingFunction? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer else { view.alphaValue = to; return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.beginTime = AlbumTransitionClock.animationTime(for: view) + delay
        animation.fillMode = .backwards
        animation.timingFunction = timing ?? settle
        view.alphaValue = to
        layer.add(animation, forKey: "fade")
    }

    private static func arrive(_ view: NSView, delay: Double, duration: Double, rise: CGFloat = 4) {
        view.wantsLayer = true
        guard let layer = view.layer else { view.alphaValue = 1; return }
        view.alphaValue = 1
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0; opacity.toValue = 1
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = (view.superview?.isFlipped == true ? 1 : -1) * rise
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = reduceMotion ? [opacity] : [opacity, move]
        group.duration = reduceMotion ? ViewTransitionTiming.reducedFade : duration
        group.animations?.forEach { $0.duration = group.duration }
        group.beginTime = AlbumTransitionClock.animationTime(for: view) + (reduceMotion ? 0 : delay)
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "fade")
    }

    /// A layer showing `image` at `rect` (host coordinates), drawn above everything in `host`.
    fileprivate static func flyingLayer(_ image: NSImage?, at rect: NSRect, in host: NSView) -> CALayer {
        host.wantsLayer = true
        let layer = CALayer()
        layer.name = "albumFlyingCover"
        layer.bounds = CGRect(origin: .zero, size: rect.size)
        layer.position = CGPoint(x: rect.midX, y: rect.midY)
        let artwork = CALayer()
        artwork.contents = image
        artwork.contentsGravity = .resizeAspect
        artwork.contentsScale = host.window?.backingScaleFactor ?? 2
        artwork.frame = layer.bounds
        artwork.cornerRadius = AlbumArtworkStyle.cornerRadius(width: rect.width)
        artwork.cornerCurve = .circular
        artwork.masksToBounds = true
        layer.addSublayer(artwork)
        AlbumArtwork.styleShadow(layer, expanded: true, isPlaceholder: AlbumArtwork.isPlaceholder(image))
        layer.zPosition = 1000
        host.layer?.addSublayer(layer)
        return layer
    }

    /// The text is revealed only to the right of the flying cover. The mask follows the
    /// same right-edge interpolation as position + scale, entirely on the render server.
    fileprivate static func maskText(_ views: [NSView], from: NSRect, to: NSRect, in host: NSView, duration: Double, imageSize: NSSize? = nil) {
        let fraction = imageSize.map { ArtworkGeometry.fittedWidthFraction(imageWidth: $0.width, imageHeight: $0.height) } ?? 1
        let sourceEdge = from.maxX - from.width * (1 - fraction) / 2
        let targetEdge = to.maxX - to.width * (1 - fraction) / 2
        let feather: CGFloat = 28
        let width = max(host.bounds.width * 3, 1)
        for view in views {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let start = view.convert(NSPoint(x: sourceEdge, y: from.midY), from: host).x
            let end = view.convert(NSPoint(x: targetEdge, y: to.midY), from: host).x
            let mask = CAGradientLayer()
            mask.name = "albumFlightTextMask"
            mask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor]
            mask.locations = [0, NSNumber(value: Double(feather / width)), 1]
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.bounds = CGRect(x: 0, y: 0, width: width, height: view.bounds.height + 12)
            mask.position = CGPoint(x: end + width / 2, y: view.bounds.midY)
            layer.mask = mask
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = start + width / 2
            move.toValue = mask.position.x
            move.duration = duration
            move.beginTime = AlbumTransitionClock.animationTime(for: view)
            move.timingFunction = flight
            mask.add(move, forKey: "flightReveal")
        }
    }

    /// Moves the layer's centre to `to`'s centre while scaling it to `to`'s size, as one movement.
    fileprivate static func fly(_ layer: CALayer, to: NSRect, duration: Double, expanding: Bool, completion: @escaping @MainActor () -> Void) {
        let size = layer.bounds.size
        let scale = size.width > 0 ? to.width / size.width : 1
        let fromPosition = layer.position, fromTransform = layer.transform
        let toPosition = CGPoint(x: to.midX, y: to.midY), toTransform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = toPosition
        layer.transform = toTransform
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: fromPosition)
        position.toValue = NSValue(point: toPosition)
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: toTransform)
        let group = CAAnimationGroup()
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = layer.shadowOpacity
        shadow.toValue = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        let blur = CABasicAnimation(keyPath: "shadowRadius")
        blur.fromValue = layer.shadowRadius
        let endRadius = (expanding ? AlbumArtworkStyle.detailShadowRadius : AlbumArtworkStyle.gridShadowRadius) / max(scale, 0.001)
        blur.toValue = endRadius
        let offset = CABasicAnimation(keyPath: "shadowOffset")
        offset.fromValue = NSValue(size: layer.shadowOffset)
        let endOffset = CGSize(width: 0, height: (expanding ? AlbumArtworkStyle.detailShadowOffset : AlbumArtworkStyle.gridShadowOffset) / max(scale, 0.001))
        offset.toValue = NSValue(size: endOffset)
        layer.shadowOpacity = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        layer.shadowRadius = endRadius
        layer.shadowOffset = endOffset
        group.animations = [position, transform, shadow, blur, offset]
        group.duration = duration
        group.animations?.forEach { $0.duration = duration }
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.timingFunction = flight
        group.delegate = AlbumAnimationCompletion(completion)
        layer.add(group, forKey: "flight")
        if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
            let subGroup = CAAnimationGroup()
            let subShadow = CABasicAnimation(keyPath: "shadowOpacity")
            subShadow.fromValue = placeholderShadow.shadowOpacity
            subShadow.toValue = layer.shadowOpacity
            let subBlur = CABasicAnimation(keyPath: "shadowRadius")
            subBlur.fromValue = placeholderShadow.shadowRadius
            subBlur.toValue = endRadius
            let subOffset = CABasicAnimation(keyPath: "shadowOffset")
            subOffset.fromValue = NSValue(size: placeholderShadow.shadowOffset)
            subOffset.toValue = NSValue(size: endOffset)
            placeholderShadow.shadowOpacity = layer.shadowOpacity
            placeholderShadow.shadowRadius = endRadius
            placeholderShadow.shadowOffset = endOffset
            subGroup.animations = [subShadow, subBlur, subOffset]
            subGroup.duration = duration
            subGroup.animations?.forEach { $0.duration = duration }
            subGroup.beginTime = group.beginTime
            subGroup.timingFunction = flight
            placeholderShadow.add(subGroup, forKey: "flightShadow")
        }
        CATransaction.commit()
    }

    /// Grid → page. `from` is the tile's cover in `host` coordinates; `grid` fades out behind.
    /// The album page simply fades in over the grid, and out again; the cover's flight from its tile
    /// (below) is kept for when that comes back.
    static let simpleFade = true

    static func open(_ page: AlbumPageView, in host: NSView, grid: NSView, from: NSRect, image: NSImage?,
                     tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        page.transitionGeneration += 1
        let generation = page.transitionGeneration
        page.sourceLabels = tileLabels
        let rows = page.visibleSongRows()
        let headers = page.headerViews
        if reduceMotion || (from.isEmpty && !simpleFade) {
            hideTileCover(true)
            for row in rows { row.alphaValue = 1 }
            fade(page, from: 0, to: 1, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.reducedFade)
            page.backgroundArtwork.alphaValue = page.artworkOpacity
            page.animatesNewRows = true
            after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
            return
        }
        // Sober: the page's cover rises in place where the tile's would fly to it; everything else
        // arrives in the same sequence either way.
        var duration = 0.4
        if simpleFade {
            hideTileCover(true)
            for label in tileLabels { fade(label, from: label.alphaValue, to: 0, duration: 0.2) }
            arrive(page.coverShadow, delay: 0.06, duration: 0.38, rise: 8)
        } else {
            let target = page.convert(page.coverFrame, to: host)
            duration = ViewTransitionTiming.flightDuration(distance: Double(hypot(target.midX - from.midX, target.midY - from.midY)), opening: true)
            // The layer has the page cover's size and starts scaled down to the tile's.
            let layer = flyingLayer(image ?? page.cover.image, at: target, in: host)
            page.flyingCover = layer
            page.flightStartRect = from
            let startScale = target.width > 0 ? from.width / target.width : 1
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.position = CGPoint(x: from.midX, y: from.midY)
            layer.transform = CATransform3DMakeScale(startScale, startScale, 1)
            layer.shadowOpacity = AlbumArtworkStyle.gridShadowOpacity
            layer.shadowRadius = AlbumArtworkStyle.gridShadowRadius / max(startScale, 0.001)
            layer.shadowOffset = CGSize(width: 0, height: AlbumArtworkStyle.gridShadowOffset / max(startScale, 0.001))
            if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
                placeholderShadow.shadowOpacity = layer.shadowOpacity
                placeholderShadow.shadowRadius = layer.shadowRadius
                placeholderShadow.shadowOffset = layer.shadowOffset
            }
            CATransaction.commit()
            page.coverShadow.alphaValue = 0
            page.cover.alphaValue = 0
            hideTileCover(true)
            for label in tileLabels { fade(label, from: label.alphaValue, to: 0, duration: duration * 0.65) }
            for view in headers { view.alphaValue = 0 }
            maskText(page.maskedHeaderViews, from: from, to: target, in: host, duration: duration, imageSize: (image ?? page.cover.image)?.size)
            // The album stays "in hand": its tile's cover remains hidden until the page closes.
            fly(layer, to: target, duration: duration, expanding: true) { [weak page] in
                guard let page, page.transitionGeneration == generation else { return }
                page.flyingCover = nil
                page.flightStartRect = nil
                page.cover.alphaValue = 1
                page.coverShadow.alphaValue = 1
                for view in page.headerViews { view.layer?.mask = nil }
                layer.removeFromSuperlayer()
            }
        }
        // The background: the grid blurs away under a veil, then the cover's colours arrive.
        fade(page.veil, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.gridBlur, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        fade(page.backgroundArtwork, from: 0, to: page.artworkOpacity, duration: ViewTransitionTiming.artworkFade,
             delay: ViewTransitionTiming.artworkDelay, timing: CAMediaTimingFunction(name: .easeOut))
        fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.backgroundFade, delay: ViewTransitionTiming.gridFadeDelay)
        for view in page.headingViews { arrive(view, delay: duration * 0.24, duration: ViewTransitionTiming.headerFade, rise: 3) }
        for view in page.transportViews { arrive(view, delay: ViewTransitionTiming.transportDelay(flightDuration: duration), duration: 0.26) }
        arrive(page.overflowView, delay: ViewTransitionTiming.overflowDelay(flightDuration: duration), duration: 0.26, rise: 3)
        // One quiet entrance for the entire visible batch, with the card just ahead of text.
        for (index, row) in rows.enumerated() { enter(row, delay: ViewTransitionTiming.rowDelay(index, flightDuration: duration), clock: page.animationClock) }
        arrive(page.footer, delay: ViewTransitionTiming.rowDelay(rows.count, flightDuration: duration), duration: ViewTransitionTiming.rowFade, rise: 4)
        page.animatesNewRows = true
        let end = max(duration, ViewTransitionTiming.overflowDelay(flightDuration: duration) + 0.26)
        after(ViewTransitionTiming.rowDelay(rows.count, flightDuration: duration), in: host, page: page) { page.animatesNewRows = true }
        after(end, in: host, page: page) { done() }
    }

    /// Page → grid: the page fades, the cover flies back to `to` (the tile, `host` coordinates).
    static func close(_ page: AlbumPageView, in host: NSView, grid: NSView, to: NSRect?,
                      tileLabels: [NSView] = [], hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        AlbumTransitionClock.attach(to: host)
        page.animationClock = host.layer
        let currentFlight = page.flyingCover?.presentation()
        let start = currentFlight?.frame ?? page.flightStartRect ?? page.convert(page.coverFrame, to: host)
        let shadowOpacity = currentFlight?.shadowOpacity ?? AlbumArtworkStyle.detailShadowOpacity
        let shadowScale = currentFlight.map { abs($0.transform.m11) } ?? 1
        let shadowRadius = (currentFlight?.shadowRadius ?? CGFloat(AlbumArtworkStyle.detailShadowRadius)) * shadowScale
        let shadowOffset = currentFlight?.shadowOffset ?? CGSize(width: 0, height: AlbumArtworkStyle.detailShadowOffset)
        func freeze(_ view: NSView) {
            let layer = view.layer
            let fade = layer?.animation(forKey: "fade")
            let opacity = (fade as? CAAnimationGroup)?.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "opacity" }
            let initial = ((fade as? CABasicAnimation)?.fromValue ?? opacity?.fromValue) as? NSNumber
            let pendingRow = layer?.animation(forKey: "enter") != nil || layer?.animation(forKey: "enterText") != nil
            view.alphaValue = CGFloat(layer?.presentation()?.opacity ?? initial?.floatValue ?? (pendingRow ? 0 : Float(view.alphaValue)))
            for child in view.subviews { freeze(child) }
        }
        freeze(page)
        freeze(grid)
        cancel(page, grid: grid, restoreGrid: false)
        let generation = page.transitionGeneration
        page.animatesNewRows = false
        guard !reduceMotion, !simpleFade, let to, !to.isEmpty else {
            fade(page, from: 1, to: 0, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.reducedFade)
            after(ViewTransitionTiming.reducedFade, in: host, page: page) { done() }
            return
        }
        let layer = flyingLayer(page.cover.image, at: start, in: host)
        layer.shadowOpacity = shadowOpacity
        layer.shadowRadius = shadowRadius
        layer.shadowOffset = CGSize(width: shadowOffset.width * shadowScale, height: shadowOffset.height * shadowScale)
        if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
            placeholderShadow.shadowOpacity = layer.shadowOpacity
            placeholderShadow.shadowRadius = layer.shadowRadius
            placeholderShadow.shadowOffset = layer.shadowOffset
        }
        page.flyingCover = layer
        page.flightStartRect = start
        page.coverShadow.alphaValue = 0
        page.cover.alphaValue = 0
        hideTileCover(true)
        for view in page.headerViews + [page.songList, page.footer] {
            fade(view, from: view.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade)
        }
        fade(page.backgroundArtwork, from: page.backgroundArtwork.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade * 1.5)
        fade(page.veil, from: page.veil.alphaValue, to: 0, duration: ViewTransitionTiming.close)
        fade(page.gridBlur, from: page.gridBlur.alphaValue, to: 0, duration: ViewTransitionTiming.close)
        fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.close)
        let duration = ViewTransitionTiming.flightDuration(distance: Double(hypot(to.midX - start.midX, to.midY - start.midY)), opening: false)
        for label in tileLabels { fade(label, from: 0, to: 1, duration: duration * 0.16, delay: duration * 0.84) }
        fly(layer, to: to, duration: duration, expanding: false) { [weak page] in
            guard let page, page.transitionGeneration == generation else { return }
            page.flyingCover = nil
            hideTileCover(false)
            layer.removeFromSuperlayer()
            done()
        }
    }

    /// AppKit owns the row and cell layers. Only animate the cell's dedicated content layer;
    /// keeping the model visible and filling backwards prevents delayed rows flashing on layout.
    static func enter(_ view: NSView, delay: Double, clock: CALayer? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        view.alphaValue = 1
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        // The content's parent is an unflipped NSTableCellView; down is negative Y.
        move.fromValue = -ViewTransitionTiming.rowRise
        move.toValue = 0
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        let group = CAAnimationGroup()
        group.animations = reduceMotion ? [appear] : [move, appear]
        group.duration = (reduceMotion ? ViewTransitionTiming.reducedFade : ViewTransitionTiming.rowFade)
        group.animations?.forEach { $0.duration = group.duration }
        group.beginTime = AlbumTransitionClock.animationTime(for: view, reference: clock) + (reduceMotion ? 0 : delay)
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "enter")
        if let content = view as? SongContent, let text = content.text.layer {
            content.text.alphaValue = 1
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            let lead = reduceMotion ? 0 : ViewTransitionTiming.rowTextLead
            appear.duration = max(0.1, group.duration - lead)
            appear.beginTime = AlbumTransitionClock.animationTime(for: content.text, reference: clock) + (reduceMotion ? 0 : delay) + lead
            appear.fillMode = .backwards
            appear.timingFunction = group.timingFunction
            text.add(appear, forKey: "enterText")
        }
    }
}
/// Sample real presentation layers on a paused local clock, rather than waiting a minute
/// for each slow-motion fixture. The gradient boundary must stay on the cover at every frame.
@MainActor func checkAlbumFlightMaskGeometry() async {
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 650))
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    AlbumTransitionClock.attach(to: host)
    guard let root = host.layer else { preconditionFailure("Missing album host layer") }
    let text = NSTextField(labelWithString: "A title across the diagonal flight")
    text.frame = NSRect(x: 345, y: 400, width: 500, height: 30)
    host.addSubview(text)
    let detail = NSRect(x: 40, y: 300, width: 270, height: 270)
    let grid = NSRect(x: 690, y: 30, width: 146, height: 146)
    for rate in [0.01, 0.25, 1.0] {
        for size in [NSSize(width: 320, height: 180), NSSize(width: 180, height: 320)] {
            for opening in [true, false] {
                AlbumTransitionClock.setRate(rate, on: root)
                let now = root.convertTime(CACurrentMediaTime(), from: nil)
                CATransaction.begin(); CATransaction.setDisableActions(true)
                root.speed = 0; root.timeOffset = now
                CATransaction.commit()
                let source = opening ? grid : detail, target = opening ? detail : grid
                let cover = AlbumPageTransition.flyingLayer(NSImage(size: size), at: source, in: host)
                precondition(cover.sublayers?.first?.contentsGravity == .resizeAspect,
                             "Non-square art must use the same aspect-fit as grid and detail")
                AlbumPageTransition.maskText([text], from: source, to: target, in: host, duration: 0.7, imageSize: size)
                AlbumPageTransition.fly(cover, to: target, duration: 0.7, expanding: opening, completion: {})
                let landingBlur = cover.shadowRadius * abs(cover.transform.m11)
                let expectedBlur = opening ? AlbumArtworkStyle.detailShadowRadius : AlbumArtworkStyle.gridShadowRadius
                precondition(abs(landingBlur - expectedBlur) < 0.001, "Flight shadow must match the destination surface")
                for progress in [0.08, 0.25, 0.5, 0.8, 0.96] {
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    root.timeOffset = now + 0.7 * progress
                    CATransaction.commit(); CATransaction.flush()
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    guard let visibleCover = cover.presentation(), let visibleMask = text.layer?.mask?.presentation() else {
                        preconditionFailure("The flight and reveal need rendered presentation layers")
                    }
                    let boundary = visibleMask.frame.minX + text.frame.minX
                    let fraction = ArtworkGeometry.fittedWidthFraction(imageWidth: size.width, imageHeight: size.height)
                    let edge = visibleCover.frame.maxX - visibleCover.frame.width * (1 - fraction) / 2
                    precondition(abs(boundary - edge) < 1.5,
                                 "The text reveal must follow the diagonal cover at every playback speed")
                    let visibleRadius = (cover.sublayers?.first?.cornerRadius ?? 0) * abs(visibleCover.transform.m11)
                    precondition(abs(visibleRadius - AlbumArtworkStyle.cornerRadius(width: visibleCover.frame.width)) < 0.001,
                                 "Corners must remain continuous from grid through the flight to detail, in both directions")
                }
                cover.removeAllAnimations(); cover.removeFromSuperlayer()
                text.layer?.mask = nil
            }
        }
    }
    log("PASS: right-edge masks, proportional corners and landing shadows on portrait/landscape flights both ways at 0.01x, 0.25x and 1x")
}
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
    precondition(page.backgroundArtwork.frame == page.backdrop.bounds, "The artwork must fill the entire backdrop")
    let coverFrame = page.coverFrame
    page.setFrameSize(NSSize(width: 800, height: 500))
    page.layoutSubtreeIfNeeded()
    precondition(page.coverFrame == coverFrame, "A vertical resize must not resize or move the cover")
    precondition(page.backgroundArtwork.frame == page.backdrop.bounds,
                 "The artwork must immediately follow the full height on vertical resize")
    precondition(page.backgroundArtwork.layer?.animation(forKey: "bounds") == nil && page.backgroundArtwork.layer?.animation(forKey: "position") == nil,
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
    first.isCurrent = true; first.isPlaying = true; first.hovered = true
    precondition(first.play.toolTip == "Pause" && first.bars.isHidden)
    first.hovered = false
    precondition(!first.bars.isHidden && first.number.isHidden)
    first.hovered = true; first.isPlaying = false
    precondition(first.number.isHidden && first.bars.isHidden && !first.play.isHidden && first.play.toolTip == "Play",
                 "Pausing the current track keeps Play visible")
    first.hovered = false
    precondition(first.number.isHidden && first.bars.isHidden && !first.play.isHidden && first.play.identifier?.rawValue == "speaker.fill",
                 "Paused current track shows speaker.fill when unhovered")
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
    let content = SongContent(frame: NSRect(x: 0, y: 0, width: 800, height: 46))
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

/// A label whose parts can be links: each underlines under the pointer and opens on click
/// (a service playlist's name and its owner). Without links it is a plain label.
final class LinkLabel: NSTextField {
    var links: [(range: NSRange, url: URL)] = [] { didSet { window?.invalidateCursorRects(for: self); hovered = nil } }
    private var base = NSAttributedString()
    private var hovered: Int? { didSet { if hovered != oldValue { restyle() } } }
    private var tracking: NSTrackingArea?

    func setText(_ text: NSAttributedString) { base = text; hovered = nil; attributedStringValue = text }

    /// The link under a point, laid out as the field draws its single line.
    private func linkIndex(at point: NSPoint) -> Int? {
        guard !links.isEmpty, let cell else { return nil }
        let rect = cell.drawingRect(forBounds: bounds)
        let storage = NSTextStorage(attributedString: attributedStringValue)
        let layout = NSLayoutManager(); storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: rect.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 2; container.maximumNumberOfLines = 1
        layout.addTextContainer(container)
        let local = NSPoint(x: point.x - rect.minX, y: isFlipped ? point.y - rect.minY : rect.maxY - point.y)
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local) else { return nil }
        let char = layout.characterIndexForGlyph(at: glyph)
        return links.firstIndex { NSLocationInRange(char, $0.range) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        hovered = linkIndex(at: convert(event.locationInWindow, from: nil))
        (hovered == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
    }
    override func mouseExited(with event: NSEvent) { hovered = nil; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) {
        guard let index = linkIndex(at: convert(event.locationInWindow, from: nil)) else { super.mouseDown(with: event); return }
        NSWorkspace.shared.open(links[index].url)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { links.isEmpty ? nil : super.hitTest(point) }
    private func restyle() {
        guard base.length > 0 else { return }
        let text = NSMutableAttributedString(attributedString: base)
        if let hovered, links.indices.contains(hovered) {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: links[hovered].range)
        }
        attributedStringValue = text
    }
}
#endif
