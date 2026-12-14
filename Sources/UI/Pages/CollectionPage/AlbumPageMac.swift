#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import SwiftCrossUI

@MainActor func playTracksInOrder(_ rows: [TrackRow], onPlay: (TrackRow, [TrackRow]) -> Void) {
    if let first = AppModel.shared.playback.first(of: rows, shuffled: false) { onPlay(first, rows) }
}

@MainActor func shuffleTracks(_ rows: [TrackRow], onPlay: (TrackRow, [TrackRow]) -> Void) {
    if let first = AppModel.shared.playback.first(of: rows, shuffled: true) { onPlay(first, rows) }
}

/// Apple Music's album page, measured on its screenshots (points, from the section's top-left
/// below the toolbar).
enum PageMetrics {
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

// MARK: - Page

/// The scrolling content: the album's header, then its songs, as one page.
@MainActor private final class PageContent: NSView {
    override var isFlipped: Bool { true }
}

/// The Album page: opened from a cover in the grid, over the grid (which stays as it was underneath,
/// scroll position included, and takes no clicks, scrolls or drags while the page is open).
/// The whole page scrolls; the back button stays. `AlbumPageTransition` animates it in and out.
@MainActor final class AlbumPageView: NSView {
    var onBack: () -> Void = {}
    var onCancel: () -> Void = {}
    var onCollectionMenu: ((NSMenu) -> Void)?
    /// Only the buttons: what else changes comes with `show`.
    func refreshDownloads() {
        table.refreshDownloads()
        let phase = onDownload == nil ? nil : downloadPhase()
        guard phase != downloadGlyph.phase else { return }
        let appears = (phase == nil) != (downloadGlyph.phase == nil)
        downloadGlyph.phase = phase
        downloadButton.isHidden = phase == nil
        downloadButton.toolTip = phase == .offered ? "Download All" : phase?.help
        downloadButton.setAccessibilityLabel(downloadButton.toolTip)
        if appears { needsLayout = true }
    }
    /// The whole playlist's download button, left of the others.
    var downloadPhase: () -> DownloadPhase? = { nil }
    var onDownload: (() -> Void)?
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
    var emptyState = PlaylistKind.standard.emptyState {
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
    weak var animationClock: CALayer?
    var transitionGeneration = 0
    var transitionMarkers: [CALayer] = []
    var flyingCover: CALayer?
    var flightStartRect: NSRect?
    var sourceLabels: [NSView] = []
    /// Space the toolbar covers at the top: the page starts below it.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }

    let cover = NSImageView()
    let coverShadow = NSView()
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
    private let downloadButton = CircleButton(symbolName: "")
    private let downloadGlyph = DownloadGlyph()
    var onRefresh: (() -> Void)? { didSet { refreshButton.isHidden = onRefresh == nil; needsLayout = true } }
    var onEdit: (() -> Void)? { didSet { editButton.isHidden = onEdit == nil; needsLayout = true } }
    func setRefreshing(_ refreshing: Bool) {
        refreshButton.toolTip = refreshing ? "Stop Refresh" : "Refresh Playlist"
        refreshButton.setAccessibilityLabel(refreshButton.toolTip)
    }
    let scroll = NSScrollView()
    private let content = PageContent()
    let table = SongTable()
    let footer = NSTextField(labelWithString: "")
    private let columnHeader = PlaylistColumnHeader()
    /// The song list, for the transitions.
    var songList: NSView { table }
    /// What covers the grid: a blur of it (faintly readable), a veil, then the cover's colours, all
    /// below the toolbar. They fade in with the opening and out on the way back.
    let backdrop = NSView()
    let veil = NSView()
    let backgroundArtwork = AlbumBackdropArtwork()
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
        downloadButton.target = self; downloadButton.action = #selector(downloadClicked)
        downloadGlyph.isOnColor = true
        downloadGlyph.setAccessibilityElement(false)
        downloadButton.addSubview(downloadGlyph)
        refreshButton.isHidden = true; editButton.isHidden = true; downloadButton.isHidden = true
        for view in [coverShadow, title, artist, details, notes, play, shuffle, more, refreshButton, editButton, downloadButton, table, footer] as [NSView] { content.addSubview(view) }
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
        AppModel.shared.appearance.didChange.observe(self) { [weak self] in self?.table.refreshFavorites() }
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
            let badge = AppModel.shared.plugins.plugins.first(where: { $0.id == plugin })?.badgeSVG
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
        if table.playlistMode { for button in [more, refreshButton, editButton, downloadButton] { button.fill = tint } }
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
        // Right to left from "…": edit (pencil), refresh, then download, as Apple Music lines them up.
        var nextX = more.frame.minX
        for button in [editButton, refreshButton, downloadButton] where !button.isHidden {
            nextX -= circle + PageMetrics.buttonGap
            button.frame = NSRect(x: nextX, y: more.frame.minY, width: circle, height: circle)
        }
        downloadGlyph.frame = downloadButton.bounds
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
    @objc private func downloadClicked() { onDownload?() }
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
    private func visibleSongEntries() -> [(Int, SongCard)] {
        layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        let visible = table.convert(scroll.contentView.bounds, from: scroll.contentView).intersection(table.bounds)
        guard !visible.isEmpty else { return [] }
        let range = table.rows(in: visible)
        guard range.location != NSNotFound, range.length > 0 else { return [] }
        var result: [(Int, SongCard)] = []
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
        playTracksInOrder(album.rows, onPlay: onPlay)
    }
    @objc private func shuffleAlbum() {
        guard let album else { return }
        shuffleTracks(album.rows, onPlay: onPlay)
    }
    @objc private func showAlbumMenu() {
        let menu = table.songMenu(songs: album?.rows ?? [])
        onCollectionMenu?(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}
#endif
