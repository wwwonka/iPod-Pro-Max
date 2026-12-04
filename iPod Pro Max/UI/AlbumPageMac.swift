#if canImport(AppKitBackend)
import AppKit
import CoreImage
import iPodKit

@MainActor private func symbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage? {
    guard #available(macOS 11, *) else { return nil }
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

/// `IPPM_QA_SLOWMO=4` plays every View transition four times slower, to look at it.
@MainActor private let slowmo = ProcessInfo.processInfo.environment["IPPM_QA_SLOWMO"].flatMap(Double.init) ?? 1
@MainActor private func t(_ seconds: Double) -> Double { seconds * slowmo }

/// Apple Music's album page, measured on its screenshots (points, from the section's top-left
/// below the toolbar).
private enum PageMetrics {
    static let backSize: CGFloat = 24
    /// The back button sits as far from the section's top as from its left.
    static let backInset: CGFloat = 6
    static let margin: CGFloat = 33.5
    static let rightMargin: CGFloat = 32.5
    static let coverTop: CGFloat = 30.5
    static let coverMax: CGFloat = 222
    static let coverRadius: CGFloat = 5
    static let textGap: CGFloat = 28.5
    static let titleBaseline: CGFloat = 87
    static let artistBaseline: CGFloat = 112
    static let detailsBaseline: CGFloat = 131.5
    static let titleSize: CGFloat = 25
    static let detailsSize: CGFloat = 12
    static let buttonSize = NSSize(width: 82, height: 22.5)
    static let buttonGap: CGFloat = 8.5
    static let circleSize: CGFloat = 23
    static let listGap: CGFloat = 17.5
    static let rowHeight: CGFloat = 38
    static let cardRadius: CGFloat = 5
    /// Inside a song's card: the number's centre, the title's start, the time's end, the "…" centre.
    static let numberCenter: CGFloat = 16.5
    static let titleX: CGFloat = 36.5
    static let timeTrailing: CGFloat = 40.5
    static let moreCenterTrailing: CGFloat = 21.5
    /// The favorite sits in the margin left of the card.
    static let favoriteCenter: CGFloat = 22.5
    static let rowFontSize: CGFloat = 13
    static let bottomPadding: CGFloat = 40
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
        layer?.cornerRadius = 4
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

/// A round, quiet button ("…"), as Apple Music has at the right of the album's buttons.
@MainActor private final class CircleButton: NSButton {
    private var hovered = false
    private var area: NSTrackingArea?
    init(symbolName: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        image = symbol(symbolName, size: 13, weight: .bold)
        contentTintColor = .secondaryLabelColor
        imagePosition = .imageOnly
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = bounds.height / 2
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : hovered ? 0.12 : 0.07).cgColor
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
    var isCard = false { didSet { needsDisplay = true } }
    var hovered = false { didSet { if hovered != oldValue { needsDisplay = true; cell?.hovered = hovered } } }
    var cell: SongCell? { numberOfColumns > 0 ? view(atColumn: 0) as? SongCell : nil }
    var cardRect: NSRect {
        NSRect(x: PageMetrics.margin, y: 0, width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
    }
    override var isSelected: Bool { didSet { cell?.selected = isSelected } }
    override func drawBackground(in dirtyRect: NSRect) {
        let fill: CGFloat = hovered ? 0.085 : isCard ? 0.035 : 0
        guard fill > 0 else { return }
        NSColor.labelColor.withAlphaComponent(fill).setFill()
        NSBezierPath(roundedRect: cardRect, xRadius: PageMetrics.cardRadius, yRadius: PageMetrics.cardRadius).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {
        let color: NSColor = isEmphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor
        color.setFill()
        NSBezierPath(roundedRect: cardRect, xRadius: PageMetrics.cardRadius, yRadius: PageMetrics.cardRadius).fill()
    }
}

/// Number (▶ on hover), title, time and "…" inside the card; the favorite in the margin.
@MainActor private final class SongCell: NSTableCellView {
    let number = NSTextField(labelWithString: "")
    let play = NSImageView()
    let name = NSTextField(labelWithString: "")
    let time = NSTextField(labelWithString: "")
    let favorite = NSButton()
    let more = NSButton()
    var isFavorite = false { didSet { refresh() } }
    var hovered = false { didSet { refresh() } }
    var selected = false { didSet { refresh() } }
    var onFavorite: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        number.font = NSFont.monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        number.alignment = .center
        name.font = .systemFont(ofSize: PageMetrics.rowFontSize)
        name.lineBreakMode = .byTruncatingTail
        time.font = NSFont.monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        time.alignment = .right
        play.image = symbol("play.fill", size: 12, weight: .bold)
        favorite.isBordered = false; favorite.imagePosition = .imageOnly
        favorite.target = self; favorite.action = #selector(toggleFavorite)
        more.isBordered = false; more.imagePosition = .imageOnly
        more.image = symbol("ellipsis", size: 13, weight: .bold)
        more.target = self; more.action = #selector(showMore)
        more.toolTip = "More"
        for view in [number, play, name, time, favorite, more] as [NSView] { addSubview(view) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ row: TrackRow, favorite: Bool) {
        number.stringValue = row.number
        name.stringValue = row.title
        time.stringValue = row.duration
        isFavorite = favorite
    }

    private func refresh() {
        let emphasized = selected && backgroundStyle == .emphasized
        let strong: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let soft: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        number.isHidden = hovered
        play.isHidden = !hovered
        number.textColor = soft
        name.textColor = strong
        time.textColor = soft
        play.contentTintColor = emphasized ? strong : .controlAccentColor
        more.contentTintColor = emphasized ? strong : .controlAccentColor
        favorite.image = symbol(favoriteSymbol(isFavorite), size: 12, weight: .medium)
        favorite.contentTintColor = .controlAccentColor
        favorite.isHidden = !(hovered || isFavorite)
        favorite.toolTip = isFavorite ? "Remove from Favorites" : "Add to Favorites"
    }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { refresh() } }

    override func layout() {
        super.layout()
        let card = NSRect(x: PageMetrics.margin, y: 0, width: max(0, bounds.width - PageMetrics.margin - PageMetrics.rightMargin), height: bounds.height)
        let mid = bounds.midY
        func line(_ field: NSTextField, x: CGFloat, width: CGFloat) {
            let h = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: x, y: (mid - h / 2).rounded(), width: max(0, width), height: h)
        }
        line(number, x: card.minX + PageMetrics.numberCenter - 14, width: 28)
        play.frame = NSRect(x: card.minX + PageMetrics.numberCenter - 8, y: mid - 8, width: 16, height: 16)
        let timeRight = card.maxX - PageMetrics.timeTrailing
        line(time, x: timeRight - 60, width: 60)
        line(name, x: card.minX + PageMetrics.titleX, width: timeRight - 70 - (card.minX + PageMetrics.titleX))
        more.frame = NSRect(x: card.maxX - PageMetrics.moreCenterTrailing - 11, y: mid - 11, width: 22, height: 22)
        favorite.frame = NSRect(x: PageMetrics.favoriteCenter - 10, y: mid - 10, width: 20, height: 20)
    }

    @objc private func toggleFavorite() { onFavorite() }
    @objc private func showMore() { onMore(more) }
}

/// The page's song list: hover, double-click to play, drag, ⌘I and the context menu.
@MainActor private final class SongTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    var rows: [TrackRow] = []
    var folder: URL?
    var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    var onToggleFavorite: (([String], Bool) -> Void)?
    var onRowAdded: (NSTableRowView, Int) -> Void = { _, _ in }
    private var hoveredRow = -1
    private var area: NSTrackingArea?
    private var dragPayload: String?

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
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ rows: [TrackRow]) { self.rows = rows; reloadData() }
    func refreshFavorites() {
        enumerateAvailableRowViews { view, row in
            guard self.rows.indices.contains(row) else { return }
            (view.view(atColumn: 0) as? SongCell)?.isFavorite = ListAppearance.shared.isFavorite(self.rows[row])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = SongRowView()
        view.isCard = row % 2 == 0
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("songCell")
        let cell = makeView(withIdentifier: id, owner: nil) as? SongCell ?? { let c = SongCell(frame: .zero); c.identifier = id; return c }()
        let song = rows[row]
        cell.show(song, favorite: ListAppearance.shared.isFavorite(song))
        cell.hovered = row == hoveredRow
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
            if !self.selectedRowIndexes.contains(index) { self.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
            self.songMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
        }
        return cell
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? SongRowView)?.hovered = row == hoveredRow
        onRowAdded(rowView, row)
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
    }
    private func setHovered(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows { (rowView(atRow: hoveredRow, makeIfNecessary: false) as? SongRowView)?.hovered = false }
        hoveredRow = row
        if row >= 0, row < numberOfRows { (rowView(atRow: row, makeIfNecessary: false) as? SongRowView)?.hovered = true }
    }

    // A click on ▶ plays at once; a double-click anywhere plays.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        if event.clickCount == 1, clicked >= 0, let cell = view(atColumn: 0, row: clicked, makeIfNecessary: false) as? SongCell,
           !cell.play.isHidden, cell.play.frame.insetBy(dx: -8, dy: -8).contains(cell.convert(point, from: self)) {
            play(clicked)
            return
        }
        super.mouseDown(with: event)
    }
    @objc private func playClicked() { play(clickedRow) }
    private func play(_ index: Int) {
        guard rows.indices.contains(index), rows[index].path != nil else { return }
        PlayerArtwork.folder = folder
        onPlay(rows[index], rows)
    }

    // Selection, ⌘I and menus
    func selectedSongs() -> [TrackRow] {
        TrackInfoSelection.songs([selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }])
    }
    override func becomeFirstResponder() -> Bool {
        TrackInfoCommand.register { [weak self] in self?.selectedSongs() ?? [] }
        return super.becomeFirstResponder()
    }
    override func keyDown(with event: NSEvent) {
        if TrackInfoCommand.handle(event, selectedSongs) { return }
        if event.keyCode == 36 || event.keyCode == 76, let first = selectedRowIndexes.first { play(first); return }  // Return
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        guard clicked >= 0 else { return nil }
        if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
        return songMenu()
    }
    func songMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [("Play Next", #selector(playNext)), ("Add to Queue", #selector(addToQueue))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        if let info = TrackInfoCommand.menuItem(for: selectedSongs()) { menu.addItem(.separator()); menu.addItem(info) }
        return menu
    }
    @objc private func playNext() { enqueue(next: true) }
    @objc private func addToQueue() { enqueue(next: false) }
    private func enqueue(next: Bool) {
        PlayerArtwork.folder = folder
        PlaybackController.shared.enqueue(selectedSongs(), next: next)
    }

    // Drag
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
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
        dragPayload = nil
        TrackDrag.end()
    }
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
    /// Space the toolbar covers at the top: the page starts below it.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }

    let cover = NSImageView()
    private let coverShadow = NSView()
    let backButton = ToolbarPlaybackButton()
    private let title = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    private let play = PillButton(title: "Play", symbolName: "play.fill")
    private let shuffle = PillButton(title: "Shuffle", symbolName: "shuffle")
    private let more = CircleButton(symbolName: "ellipsis")
    let scroll = NSScrollView()
    private let content = PageContent()
    fileprivate let table = SongTable()
    /// The song list, for the transitions.
    var songList: NSView { table }
    /// What covers the grid: a blur of it (faintly readable), a veil, then the cover's colours, all
    /// below the toolbar. They fade in with the opening and out on the way back.
    let backdrop = NSView()
    let veil = NSView()
    let backgroundArtwork = NSImageView()
    private let backgroundMask = CAGradientLayer()
    private var blurTask: Task<Void, Never>?
    private(set) var album: AlbumInfo?
    private var onPlay: (TrackRow, [TrackRow]) -> Void = { _, _ in }
    /// Songs that have already made their entrance: scrolling back doesn't replay it.
    private var shownRows = Set<Int>()
    /// After the opening, songs scrolled into view make the same entrance.
    var animatesNewRows = false
    /// While the opening runs, rows made outside it wait hidden.
    var holdsNewRows = false

    /// Everything of the header that fades in once the cover is on its way.
    var headerViews: [NSView] { [backButton, title, artist, details, play, shuffle, more] }
    static var coverRadius: CGFloat { PageMetrics.coverRadius }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        backdrop.wantsLayer = true
        backdrop.layerUsesCoreImageFilters = true
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.name = "blur"
            blur.setDefaults()
            blur.setValue(ViewTransitionTiming.backdropBlur, forKey: kCIInputRadiusKey)
            backdrop.backgroundFilters = [blur]
        }
        backdrop.layer?.masksToBounds = true
        veil.wantsLayer = true
        backgroundArtwork.imageScaling = .scaleProportionallyUpOrDown
        backgroundArtwork.imageAlignment = .alignTopLeft
        backgroundArtwork.wantsLayer = true
        backgroundArtwork.layer?.masksToBounds = true
        backgroundMask.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0.6).cgColor, NSColor.clear.cgColor]
        backgroundMask.locations = [0.0, 0.4, 1.0]
        backgroundMask.startPoint = CGPoint(x: 0, y: 1)
        backgroundMask.endPoint = CGPoint(x: 0.9, y: 0.1)
        backgroundArtwork.layer?.mask = backgroundMask
        backdrop.addSubview(veil)
        backdrop.addSubview(backgroundArtwork)
        addSubview(backdrop)
        coverShadow.wantsLayer = true
        coverShadow.shadow = {
            let s = NSShadow(); s.shadowBlurRadius = 18; s.shadowOffset = NSSize(width: 0, height: -6)
            s.shadowColor = NSColor.black.withAlphaComponent(0.35); return s
        }()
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
        play.target = self; play.action = #selector(playAlbum)
        shuffle.target = self; shuffle.action = #selector(shuffleAlbum)
        more.target = self; more.action = #selector(showAlbumMenu)
        more.toolTip = "More"
        for view in [coverShadow, title, artist, details, play, shuffle, more, table] as [NSView] { content.addSubview(view) }
        table.onRowAdded = { [weak self] view, row in self?.rowAdded(view, row) }
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.table.refreshHover() }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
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

    func show(_ album: AlbumInfo, image: NSImage?, folder: URL?, onPlay: @escaping (TrackRow, [TrackRow]) -> Void,
              onToggleFavorite: (([String], Bool) -> Void)? = nil) {
        let sameAlbum = self.album?.id == album.id
        self.album = album; self.onPlay = onPlay
        table.folder = folder; table.onPlay = onPlay; table.onToggleFavorite = onToggleFavorite
        title.stringValue = album.title
        artist.stringValue = album.artist
        var parts: [String] = []
        if let genre = album.genre, !genre.isEmpty { parts.append(genre) }
        if !album.year.isEmpty { parts.append(album.year) }
        details.stringValue = parts.joined(separator: " · ")
        if !sameAlbum || cover.image == nil { cover.image = image ?? symbol("music.note", size: 64) }
        let tint = albumTint(image ?? cover.image)
        artist.textColor = tint.blended(withFraction: 0.25, of: .white) ?? tint
        play.tint = tint; shuffle.tint = tint
        table.show(album.rows)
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
            let fade = CATransition(); fade.type = .fade; fade.duration = t(ViewTransitionTiming.artworkFade)
            self.backgroundArtwork.layer?.add(fade, forKey: "arrive")
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }
    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func applyAppearance() {
        veil.layer?.backgroundColor = (isDark ? NSColor.black.withAlphaComponent(0.5) : NSColor.white.withAlphaComponent(0.55)).cgColor
        if backgroundArtwork.alphaValue > 0 { backgroundArtwork.alphaValue = artworkOpacity }
    }
    var artworkOpacity: CGFloat { isDark ? 0.5 : 0.42 }

    /// The cover's place, in this view's coordinates (it scrolls with the page).
    var coverFrame: NSRect { content.convert(coverRect, to: self) }
    private var coverRect: NSRect {
        let width = scroll.contentView.bounds.width
        let side = min(PageMetrics.coverMax, max(140, (width - PageMetrics.margin - PageMetrics.rightMargin) * 0.32))
        return NSRect(x: PageMetrics.margin, y: PageMetrics.coverTop, width: side, height: side)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        backdrop.frame = NSRect(x: 0, y: topInset, width: bounds.width, height: max(0, bounds.height - topInset))
        veil.frame = backdrop.bounds
        // Sized by the width only, so a vertical resize never rescales the cover's colours.
        let side = max(360, bounds.width * 0.62)
        backgroundArtwork.frame = NSRect(x: 0, y: backdrop.bounds.height - side, width: side, height: side)
        backgroundMask.frame = backgroundArtwork.bounds
        backButton.frame = NSRect(x: PageMetrics.backInset, y: topInset + PageMetrics.backInset, width: PageMetrics.backSize, height: PageMetrics.backSize)
        if scroll.frame != bounds { scroll.frame = bounds }
        if scroll.contentInsets.top != topInset {
            scroll.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scroll.scrollerInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        layoutContent()
    }

    private func layoutContent() {
        let width = scroll.contentView.bounds.width
        let c = coverRect
        coverShadow.frame = c
        cover.frame = coverShadow.bounds
        let x = c.maxX + PageMetrics.textGap
        let textWidth = max(0, width - x - PageMetrics.rightMargin - PageMetrics.circleSize - 12)
        func place(_ field: NSTextField, baseline: CGFloat) {
            let font = field.font ?? .systemFont(ofSize: 13)
            let height = ceil(font.ascender - font.descender + 2)
            field.frame = NSRect(x: x - 2, y: (c.minY + baseline - font.ascender - 1).rounded(), width: textWidth, height: height)
        }
        place(title, baseline: PageMetrics.titleBaseline)
        place(artist, baseline: PageMetrics.artistBaseline)
        place(details, baseline: PageMetrics.detailsBaseline)
        let b = PageMetrics.buttonSize
        play.frame = NSRect(x: x, y: c.maxY - b.height, width: b.width, height: b.height)
        shuffle.frame = NSRect(x: play.frame.maxX + PageMetrics.buttonGap, y: c.maxY - b.height, width: b.width, height: b.height)
        let circle = PageMetrics.circleSize
        more.frame = NSRect(x: width - PageMetrics.rightMargin - circle, y: play.frame.midY - circle / 2, width: circle, height: circle)
        let listTop = c.maxY + PageMetrics.listGap
        let listHeight = CGFloat(table.numberOfRows) * PageMetrics.rowHeight
        table.tableColumns.first?.width = width
        table.frame = NSRect(x: 0, y: listTop, width: width, height: listHeight)
        let height = max(listTop + listHeight + PageMetrics.bottomPadding, scroll.contentView.bounds.height - topInset)
        let size = NSSize(width: width, height: height)
        if content.frame.size != size { content.setFrameSize(size) }
    }

    @discardableResult func revealTrack(_ id: String) -> Bool {
        guard let index = table.rows.firstIndex(where: { $0.id == id }) else { return false }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        return true
    }

    /// The songs on screen now, first to last; marked as having made their entrance.
    func visibleSongRows() -> [NSView] {
        layoutSubtreeIfNeeded()
        let visible = table.convert(scroll.contentView.bounds, from: scroll.contentView)
        let range = table.rows(in: visible)
        guard range.length > 0 else { return [] }
        let indices = Array(range.location..<(range.location + range.length))
        shownRows.formUnion(indices)
        return indices.compactMap { table.rowView(atRow: $0, makeIfNecessary: true) }
    }

    private func rowAdded(_ view: NSTableRowView, _ row: Int) {
        guard !shownRows.contains(row) else { return }
        if animatesNewRows {
            shownRows.insert(row)
            AlbumPageTransition.enter(view, delay: 0)
        } else if holdsNewRows {
            view.alphaValue = 0
        }
    }

    // The grid underneath takes nothing while the page is open: no clicks, scrolls or drags.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(table) }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { goBack(); return }  // Escape
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { goBack() }

    @objc private func goBack() { onBack() }
    @objc private func playAlbum() {
        guard let album, let first = album.rows.first(where: { $0.path != nil }) else { return }
        if PlaybackController.shared.shuffled { PlaybackController.shared.toggleShuffle() }
        PlayerArtwork.folder = table.folder
        onPlay(first, album.rows)
    }
    @objc private func shuffleAlbum() {
        guard let album, let any = album.rows.filter({ $0.path != nil }).randomElement() else { return }
        if !PlaybackController.shared.shuffled { PlaybackController.shared.toggleShuffle() }
        PlayerArtwork.folder = table.folder
        onPlay(any, album.rows)
    }
    @objc private func showAlbumMenu() {
        table.selectAll(nil)
        table.songMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

// MARK: - Transitions

/// Plays the View transitions between the album grid and an Album page with `ViewTransitionTiming`.
/// The cover flies as one layer anchored at its centre: its centre travels while it scales, so the
/// movement stays continuous from the tile to the page and back, with an ease-in-ease-out.
@MainActor enum AlbumPageTransition {
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static func curve(_ c: (Double, Double, Double, Double)) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }
    private static var settle: CAMediaTimingFunction { curve(ViewTransitionTiming.curve) }
    private static var flight: CAMediaTimingFunction { curve(ViewTransitionTiming.flightCurve) }

    private static func after(_ delay: Double, _ work: @escaping @MainActor () -> Void) {
        if delay <= 0 { work(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + t(delay)) { MainActor.assumeIsolated { work() } }
    }

    /// Fades a view's layer between two opacities, keeping the end value.
    private static func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0, timing: CAMediaTimingFunction? = nil) {
        view.wantsLayer = true
        view.alphaValue = from
        after(delay) {
            guard let layer = view.layer else { view.alphaValue = to; return }
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = from
            animation.toValue = to
            animation.duration = t(duration)
            animation.timingFunction = timing ?? settle
            view.alphaValue = to
            layer.add(animation, forKey: "fade")
        }
    }

    /// The backdrop's blur radius, from one value to another (the blur grows or melts away).
    private static func blur(_ page: AlbumPageView, from: Double, to: Double, duration: Double) {
        guard let layer = page.backdrop.layer else { return }
        let animation = CABasicAnimation(keyPath: "backgroundFilters.blur.inputRadius")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = t(duration)
        animation.timingFunction = settle
        layer.setValue(to, forKeyPath: "backgroundFilters.blur.inputRadius")
        layer.add(animation, forKey: "blur")
    }

    /// A layer showing `image` at `rect` (host coordinates), drawn above everything in `host`.
    private static func flyingLayer(_ image: NSImage?, at rect: NSRect, in host: NSView) -> CALayer {
        host.wantsLayer = true
        let layer = CALayer()
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.contentsScale = host.window?.backingScaleFactor ?? 2
        layer.bounds = CGRect(origin: .zero, size: rect.size)
        layer.position = CGPoint(x: rect.midX, y: rect.midY)
        layer.cornerRadius = AlbumPageView.coverRadius
        layer.masksToBounds = true
        layer.zPosition = 1000
        host.layer?.addSublayer(layer)
        return layer
    }

    /// Moves the layer's centre to `to`'s centre while scaling it to `to`'s size, as one movement.
    private static func fly(_ layer: CALayer, to: NSRect, duration: Double, completion: @escaping @MainActor () -> Void) {
        let size = layer.bounds.size
        let scale = size.width > 0 ? to.width / size.width : 1
        let fromPosition = layer.position, fromTransform = layer.transform
        let toPosition = CGPoint(x: to.midX, y: to.midY), toTransform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = toPosition
        layer.transform = toTransform
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { completion() } }
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: fromPosition)
        position.toValue = NSValue(point: toPosition)
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: toTransform)
        let group = CAAnimationGroup()
        group.animations = [position, transform]
        group.duration = t(duration)
        group.timingFunction = flight
        layer.add(group, forKey: "flight")
        CATransaction.commit()
    }

    /// Grid → page. `from` is the tile's cover in `host` coordinates; `grid` fades out behind.
    static func open(_ page: AlbumPageView, in host: NSView, grid: NSView, from: NSRect, image: NSImage?,
                     hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        page.holdsNewRows = true
        let rows = page.visibleSongRows()
        let headers = page.headerViews
        if reduceMotion || from.isEmpty {
            fade(page, from: 0, to: 1, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.reducedFade)
            page.backgroundArtwork.alphaValue = page.artworkOpacity
            page.holdsNewRows = false; page.animatesNewRows = true
            after(ViewTransitionTiming.reducedFade) { done() }
            return
        }
        let target = page.convert(page.coverFrame, to: host)
        // The layer has the page cover's size and starts scaled down to the tile's.
        let layer = flyingLayer(image ?? page.cover.image, at: target, in: host)
        let startScale = target.width > 0 ? from.width / target.width : 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: from.midX, y: from.midY)
        layer.transform = CATransform3DMakeScale(startScale, startScale, 1)
        CATransaction.commit()
        page.cover.alphaValue = 0
        hideTileCover(true)
        for view in headers { view.alphaValue = 0 }
        for row in rows { row.alphaValue = 0 }
        // The album stays "in hand": its tile's cover remains hidden until the page closes.
        fly(layer, to: target, duration: ViewTransitionTiming.open) {
            page.cover.alphaValue = 1
            layer.removeFromSuperlayer()
        }
        // The background: the grid blurs away under a veil, then the cover's colours arrive.
        fade(page.veil, from: 0, to: 1, duration: ViewTransitionTiming.backgroundFade)
        blur(page, from: 0, to: ViewTransitionTiming.backdropBlur, duration: ViewTransitionTiming.backgroundFade * 1.4)
        fade(page.backgroundArtwork, from: 0, to: page.artworkOpacity, duration: ViewTransitionTiming.artworkFade,
             delay: ViewTransitionTiming.artworkDelay, timing: CAMediaTimingFunction(name: .easeOut))
        fade(grid, from: grid.alphaValue, to: CGFloat(ViewTransitionTiming.backgroundOpacity), duration: ViewTransitionTiming.backgroundFade)
        for view in headers { fade(view, from: 0, to: 1, duration: ViewTransitionTiming.headerFade, delay: ViewTransitionTiming.headerDelay) }
        // First to last, each rising a little from below into its place.
        for (index, row) in rows.enumerated() { enter(row, delay: ViewTransitionTiming.rowDelay(index)) }
        let end = max(ViewTransitionTiming.open, ViewTransitionTiming.rowDelay(rows.count) + ViewTransitionTiming.rowFade)
        after(ViewTransitionTiming.rowDelay(rows.count)) { page.holdsNewRows = false; page.animatesNewRows = true }
        after(end) { done() }
    }

    /// Page → grid: the page fades, the cover flies back to `to` (the tile, `host` coordinates).
    static func close(_ page: AlbumPageView, in host: NSView, grid: NSView, to: NSRect?,
                      hideTileCover: @escaping (Bool) -> Void, done: @escaping () -> Void) {
        page.animatesNewRows = false
        guard !reduceMotion, let to, !to.isEmpty else {
            fade(page, from: 1, to: 0, duration: ViewTransitionTiming.reducedFade)
            fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.reducedFade)
            after(ViewTransitionTiming.reducedFade) { done() }
            return
        }
        let layer = flyingLayer(page.cover.image, at: page.convert(page.coverFrame, to: host), in: host)
        page.cover.alphaValue = 0
        hideTileCover(true)
        for view in page.headerViews + [page.songList] {
            fade(view, from: view.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade)
        }
        fade(page.backgroundArtwork, from: page.backgroundArtwork.alphaValue, to: 0, duration: ViewTransitionTiming.exitFade * 1.5)
        fade(page.veil, from: 1, to: 0, duration: ViewTransitionTiming.close)
        blur(page, from: ViewTransitionTiming.backdropBlur, to: 0, duration: ViewTransitionTiming.close)
        fade(grid, from: grid.alphaValue, to: 1, duration: ViewTransitionTiming.close)
        fly(layer, to: to, duration: ViewTransitionTiming.close) {
            hideTileCover(false)
            layer.removeFromSuperlayer()
            done()
        }
    }

    /// A song fading in while it moves up a little from below into its place, straight up.
    static func enter(_ view: NSView, delay: Double) {
        view.wantsLayer = true
        view.alphaValue = 0
        after(delay) {
            guard let layer = view.layer else { view.alphaValue = 1; return }
            // Screen "down" in this layer's space: a flipped layer grows downwards.
            let down: CGFloat = layer.contentsAreFlipped() ? 1 : -1
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = ViewTransitionTiming.rowRise * down
            move.toValue = 0
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [move, appear]
            group.duration = t(ViewTransitionTiming.rowFade)
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.3, 1)
            view.alphaValue = 1
            layer.add(group, forKey: "enter")
        }
    }
}
#endif
