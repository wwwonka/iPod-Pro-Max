#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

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
    let tint = AlbumPageStyle.tint(hue: h, saturation: s)
    return NSColor(hue: tint.hue, saturation: tint.saturation, brightness: tint.brightness, alpha: 1)
}

/// A template symbol drawn in one colour (text attachments don't tint templates).
@MainActor private func tintedTemplate(_ image: NSImage, _ color: NSColor) -> NSImage {
    NSImage(size: image.size, flipped: false) { rect in
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

/// Cover, title, artist credit, details, notes, and transport/collection buttons at the top of an album or playlist page.
@MainActor final class AlbumPageHeaderView: NSView {
    let cover = NSImageView()
    let coverShadow = NSView()
    private let title = LinkLabel(labelWithString: "")
    private let artist = LinkLabel(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    /// A playlist's description, up to three lines between the details and the buttons.
    private let notes = NSTextField(wrappingLabelWithString: "")
    private let play = PillButton(title: AlbumPageText.play, symbolName: "play.fill")
    private let shuffle = PillButton(title: AlbumPageText.shuffle, symbolName: "shuffle")
    private let more = CircleButton(symbolName: "ellipsis")
    /// Playlists only, left of "…": reload from the service, then edit name and cover.
    private let refreshButton = CircleButton(symbolName: "arrow.clockwise")
    private let editButton = CircleButton(symbolName: "pencil")
    private let downloadButton = CircleButton(symbolName: "")
    private let downloadGlyph = DownloadGlyph()
    private var placeholderSymbol: String?

    var playlistMode = false
    var onPlay: () -> Void = {}
    var onShuffle: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }
    var onRefresh: (() -> Void)? { didSet { refreshButton.isHidden = onRefresh == nil; needsLayout = true } }
    var onEdit: (() -> Void)? { didSet { editButton.isHidden = onEdit == nil; needsLayout = true } }
    var onDownload: (() -> Void)?

    func controlsFrame(preferred: CGFloat) -> CGRect {
        AlbumPageHeaderLayout.controlsFrame(width: bounds.width, preferred: preferred)
    }

    var headingViews: [NSView] { [title, artist, details, notes] }
    var transportViews: [NSView] { [play, shuffle] }
    var overflowView: NSView { more }
    var coverFrame: NSRect { AlbumPageStyle.coverFrame(width: bounds.width) }
    var tint: NSColor { play.tint }
    /// Where the lowest visible button ends, as last laid out.
    var actionsBottom: CGFloat {
        [play, shuffle, more, editButton, refreshButton, downloadButton].filter { !$0.isHidden }.map(\.frame.maxY).max() ?? 0
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        coverShadow.wantsLayer = true
        coverShadow.clipsToBounds = false
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = AlbumPageStyle.coverRadius
        cover.layer?.masksToBounds = true
        updateCoverBorder()
        coverShadow.addSubview(cover)
        title.font = .systemFont(ofSize: AlbumPageStyle.titleSize, weight: .bold)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.cell?.wraps = true
        title.cell?.truncatesLastVisibleLine = true
        artist.font = .systemFont(ofSize: AlbumPageStyle.titleSize, weight: .regular)
        artist.maximumNumberOfLines = 1
        artist.lineBreakMode = .byTruncatingTail
        details.font = .systemFont(ofSize: AlbumPageStyle.detailsSize, weight: .semibold)
        details.textColor = .secondaryLabelColor
        details.maximumNumberOfLines = 1
        details.lineBreakMode = .byTruncatingTail
        notes.font = .systemFont(ofSize: AlbumPageStyle.notesSize)
        notes.textColor = .secondaryLabelColor
        notes.maximumNumberOfLines = AlbumPageStyle.notesMaxLines
        notes.lineBreakMode = .byTruncatingTail
        notes.isSelectable = false
        notes.cell?.truncatesLastVisibleLine = true
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        more.toolTip = AlbumPageText.more
        refreshButton.target = self; refreshButton.action = #selector(refreshClicked)
        editButton.target = self; editButton.action = #selector(editClicked)
        refreshButton.toolTip = AlbumPageText.refresh(false); editButton.toolTip = AlbumPageText.edit
        editButton.setAccessibilityLabel(AlbumPageText.edit)
        downloadButton.target = self; downloadButton.action = #selector(downloadClicked)
        downloadGlyph.isOnColor = true
        downloadGlyph.setAccessibilityElement(false)
        downloadButton.addSubview(downloadGlyph)
        refreshButton.isHidden = true; editButton.isHidden = true; downloadButton.isHidden = true
        for view in [coverShadow, title, artist, details, notes, play, shuffle, more, refreshButton, editButton, downloadButton] as [NSView] {
            addSubview(view)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ album: AlbumInfo, words: AlbumPageText, image: NSImage?, sameAlbum: Bool) {
        title.setText(NSAttributedString(string: album.title, attributes: [.font: title.font ?? .systemFont(ofSize: AlbumPageStyle.titleSize), .foregroundColor: NSColor.labelColor]))
        // A service playlist's title opens it on the web.
        title.links = album.link.map { [(NSRange(location: 0, length: (album.title as NSString).length), $0)] } ?? []
        artist.stringValue = album.artist
        details.stringValue = words.details
        notes.stringValue = words.notes
        notes.isHidden = words.notes.isEmpty
        placeholderSymbol = album.placeholderSymbol
        if !sameAlbum || cover.image == nil { cover.image = image ?? AlbumArtwork.placeholder(symbol: placeholderSymbol, for: self) }
        let tint = albumTint(image ?? cover.image)
        let artistColor = tint.blended(withFraction: AlbumPageStyle.artistWhiteBlend, of: .white) ?? tint
        artist.textColor = artistColor
        artist.links = []
        if let plugin = album.sourcePluginID, let font = artist.font {
            // "[logo] Playlist by wwwonka": only the owner's name is a link, to their profile.
            let badge = AppModel.shared.plugins.plugins.first(where: { $0.id == plugin })?.badgeSVG
            let symbol = serviceLogo(pluginID: plugin, side: ceil(font.capHeight * AlbumPageStyle.creditLogoScale)) {
                subscriptionSidebarSymbol(pluginID: plugin, parsedBadge: badge, description: nil, pointSize: Double(font.capHeight))
            }
            let attachment = NSTextAttachment()
            attachment.image = tintedTemplate(symbol, artistColor)
            let side = symbol.size.height
            attachment.bounds = NSRect(x: 0, y: ((font.capHeight - side) / 2).rounded(), width: symbol.size.width, height: side)
            let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: artistColor]
            let text = NSMutableAttributedString(attachment: attachment)
            text.append(NSAttributedString(string: " ", attributes: plain))
            let offset = text.length
            text.append(NSAttributedString(string: words.artist, attributes: plain))
            if let range = words.ownerRange, let link = album.ownerLink {
                artist.links = [(NSRange(location: offset + range.location, length: range.length), link)]
            }
            artist.setText(text)
        }
        play.tint = tint; shuffle.tint = tint
        if playlistMode { for button in [more, refreshButton, editButton, downloadButton] { button.fill = tint } }
        needsLayout = true
    }

    func setPlayHidden(_ hidden: Bool) {
        play.isHidden = hidden
        shuffle.isHidden = hidden
    }

    func setRefreshing(_ refreshing: Bool) {
        refreshButton.toolTip = AlbumPageText.refresh(refreshing)
        refreshButton.setAccessibilityLabel(refreshButton.toolTip)
    }

    func refreshDownload(_ phase: DownloadPhase?) {
        guard phase != downloadGlyph.phase else { return }
        let appears = (phase == nil) != (downloadGlyph.phase == nil)
        downloadGlyph.isOnColor = phase != .downloaded
        downloadGlyph.phase = phase
        downloadButton.isHidden = phase == nil
        downloadButton.isEnabled = phase != .downloaded
        downloadButton.toolTip = AlbumPageText.download(phase)
        downloadButton.setAccessibilityLabel(downloadButton.toolTip)
        if appears { needsLayout = true }
    }

    func refreshPlaceholderIfNeeded() {
        if AlbumArtwork.isPlaceholder(cover.image) {
            cover.image = AlbumArtwork.placeholder(symbol: placeholderSymbol, for: self)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCoverBorder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateCoverBorder()
    }

    private func updateCoverBorder() {
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        cover.layer?.borderWidth = 1.0 / scale
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        cover.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        NSAppearance.current = saved
    }

    private func measuredHeight(_ field: NSTextField, width: CGFloat, empty: Bool) -> CGFloat {
        guard !empty, width > 0 else { return 0 }
        field.preferredMaxLayoutWidth = width
        return ceil(field.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    private func computeLayout(for width: CGFloat) -> AlbumPageHeaderLayout {
        let coverRect = AlbumPageStyle.coverFrame(width: width)
        let textX = coverRect.maxX + AlbumPageStyle.textGap
        let textWidth = max(0, width - textX - AlbumPageStyle.rightMargin)
        let titleEmpty = title.stringValue.isEmpty && title.attributedStringValue.length == 0
        let artistEmpty = artist.stringValue.isEmpty && artist.attributedStringValue.length == 0
        let visibleCircles = [more, editButton, refreshButton, downloadButton].filter { !$0.isHidden }
        return AlbumPageHeaderLayout(
            width: width,
            titleHeight: measuredHeight(title, width: textWidth, empty: titleEmpty),
            artistHeight: measuredHeight(artist, width: textWidth, empty: artistEmpty),
            detailsHeight: measuredHeight(details, width: textWidth, empty: details.stringValue.isEmpty),
            notesHeight: measuredHeight(notes, width: textWidth, empty: notes.isHidden || notes.stringValue.isEmpty),
            playWidth: play.intrinsicContentSize.width,
            shuffleWidth: shuffle.intrinsicContentSize.width,
            playVisible: !play.isHidden,
            circleCount: visibleCircles.count
        )
    }

    func fit(width: CGFloat) -> CGFloat {
        let height = computeLayout(for: width).headerHeight
        frame = NSRect(x: 0, y: 0, width: width, height: height)
        layoutSubtreeIfNeeded()
        return height
    }

    override func layout() {
        super.layout()
        let headerLayout = computeLayout(for: bounds.width)
        let c = headerLayout.cover
        coverShadow.frame = c
        cover.frame = coverShadow.bounds
        cover.layer?.cornerRadius = AlbumArtworkStyle.cornerRadius(width: c.width)
        cover.layer?.cornerCurve = .circular
        updateCoverBorder()
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: true, isPlaceholder: AlbumArtwork.isPlaceholder(cover.image))

        title.preferredMaxLayoutWidth = headerLayout.textWidth
        title.frame = headerLayout.title
        artist.preferredMaxLayoutWidth = headerLayout.textWidth
        artist.frame = headerLayout.artist
        details.frame = headerLayout.details
        notes.preferredMaxLayoutWidth = headerLayout.textWidth
        notes.frame = headerLayout.notes

        play.frame = headerLayout.play
        shuffle.frame = headerLayout.shuffle

        // Right to left from "…": edit (pencil), refresh, then download, as Apple Music lines them up.
        let visibleCircles = [more, editButton, refreshButton, downloadButton].filter { !$0.isHidden }
        for (button, rect) in zip(visibleCircles, headerLayout.circles) {
            button.frame = rect
        }
        downloadGlyph.frame = downloadButton.bounds
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func moreClicked() { onMore(more) }
    @objc private func refreshClicked() { onRefresh?() }
    @objc private func editClicked() { onEdit?() }
    @objc private func downloadClicked() { onDownload?() }
}
#endif
