#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

final class AccessibleAlbumTileView: NSView {
    var onPress: () -> Void = {}
    var onUpdateTrackingAreas: () -> Void = {}
    var onAppearanceChanged: () -> Void = {}
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); onAppearanceChanged() }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        onUpdateTrackingAreas()
    }
}

final class AlbumTile: NSCollectionViewItem {
    /// Keys of the glides to a new column, several of which can be running.
    static let glidePrefix = "glide"
    var isGliding: Bool { view.layer?.animationKeys()?.contains { $0.hasPrefix(Self.glidePrefix) } == true }
    var onActivate: () -> Void = {}
    var onPlayAlbum: () -> Void = {}
    var onHoverChange: (AlbumTile, Bool, Bool) -> Void = { _, _, _ in }
    private let selectionRing = NSView()
    private let shadow = NSView()
    var compact = true
    var transitionArtwork: NSImage? { cover.image }
    private var placeholderSymbol: String?
    private var fallbackArtwork: NSImage? {
        compact ? AlbumArtwork.placeholder(symbol: placeholderSymbol, for: view) : systemSymbol("square.stack", pointSize: AlbumGridStyle.gameTilePlaceholderSize)
    }
    private let cover = NSImageView()
    private let coverDrop = ImageDropView()
    private let playButton = AlbumPlayButton()
    private let albumTitle = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private var task: Task<Void, Never>?
    private var trackingArea: NSTrackingArea?
    private(set) var albumID = ""
    private var artworkURL: URL?
    private var hasRealArtwork = false {
        didSet {
            if compact, hasRealArtwork != oldValue {
                AlbumArtwork.styleShadow(shadow.layer, expanded: false, isPlaceholder: !hasRealArtwork)
            }
        }
    }
    private var canPlay = false
    private var tileSelected = false
    private var isHovered = false
    private var interactionBlocked = false
    private var isDraggingHidden = false
    private var coverInTransition = false
    var displayedArtwork: (URL, NSImage)? {
        guard hasRealArtwork, let artworkURL, let image = cover.image else { return nil }
        return (artworkURL, image)
    }
    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func viewDidLayout() {
        super.viewDidLayout()
        let frames = AlbumTileLayout(size: view.bounds.size, compact: compact)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        shadow.frame = frames.shadow
        selectionRing.frame = frames.selection
        cover.frame = shadow.bounds
        coverDrop.frame = shadow.bounds
        if compact {
            let radius = AlbumArtworkStyle.cornerRadius(width: shadow.bounds.width)
            cover.layer?.cornerRadius = radius
            cover.layer?.cornerCurve = .circular
            selectionRing.layer?.cornerRadius = radius + AlbumGridStyle.ringWidth
            AlbumArtwork.styleShadow(shadow.layer, expanded: false, isPlaceholder: !hasRealArtwork)
        } else {
            shadow.layer?.shadowOpacity = AlbumGridStyle.gameShadowOpacity
            shadow.layer?.shadowRadius = AlbumGridStyle.gameShadowRadius
            shadow.layer?.shadowOffset = CGSize(width: 0, height: AlbumGridStyle.gameShadowOffset)
            cover.layer?.cornerRadius = AlbumGridStyle.gameCornerRadius
            selectionRing.layer?.cornerRadius = AlbumGridStyle.gameRingRadius
            shadow.layer?.shadowPath = CGPath(roundedRect: shadow.bounds, cornerWidth: AlbumGridStyle.gameCornerRadius, cornerHeight: AlbumGridStyle.gameCornerRadius, transform: nil)
        }
        coverDrop.wantsLayer = true
        coverDrop.layer?.cornerRadius = cover.layer?.cornerRadius ?? 0
        updateCoverBorder()
        playButton.frame = frames.play
        albumTitle.frame = frames.title
        artist.frame = frames.artist
        refreshTrackingArea()
        if isHovered && !cursorInsideArtwork() {
            onHoverChange(self, false, false)
        }
    }
    private func refreshTrackingArea() {
        guard trackingArea?.rect != shadow.frame else { return }
        if let trackingArea { view.removeTrackingArea(trackingArea) }
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if isHovered && cursorInsideArtwork() { options.insert(.assumeInside) }
        let area = NSTrackingArea(
            rect: shadow.frame,
            options: options,
            owner: self,
            userInfo: nil
        )
        view.addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) {
        onHoverChange(self, true, true)
    }
    override func mouseExited(with event: NSEvent) {
        onHoverChange(self, false, true)
    }
    private func cursorInsideArtwork() -> Bool {
        guard let window = view.window else { return false }
        let pt = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return shadow.frame.contains(pt)
    }
    func containsArtworkPoint(_ pointInCollectionView: NSPoint, in collectionView: NSCollectionView) -> Bool {
        let pt = view.convert(pointInCollectionView, from: collectionView)
        return shadow.frame.contains(pt)
    }
    func applyHovered(_ hovered: Bool, animated: Bool) {
        if !hovered { playButton.resetHover() }
        guard isHovered != hovered else { return }
        isHovered = hovered
        updatePlayButtonVisibility(animated: animated)
    }
    func forceMouseExited() {
        onHoverChange(self, false, true)
    }
    func hitTestPlayButton(_ pointInCollectionView: NSPoint, in collectionView: NSCollectionView) -> Bool {
        guard canPlay && !interactionBlocked && !isDraggingHidden && playButton.alphaValue > 0.05 else { return false }
        let pt = view.convert(pointInCollectionView, from: collectionView)
        return playButton.frame.insetBy(dx: -AlbumGridStyle.playHitInset, dy: -AlbumGridStyle.playHitInset).contains(pt)
    }
    func setPlayButtonPressed(_ pressed: Bool) {
        playButton.setPressed(pressed)
    }
    func setAlbumPlaying(_ playing: Bool, animated: Bool) {
        playButton.setPlaying(playing, animated: animated)
    }
    /// The cover's frame in `view`'s coordinates (the View transition flies from or to it).
    func coverRect(in other: NSView) -> NSRect { self.view.convert(shadow.frame, to: other) }
    /// Hidden while its copy flies to or from the Album page.
    var transitionLabels: [NSView] { [albumTitle, artist] }
    func setCoverHidden(_ hidden: Bool) {
        coverInTransition = hidden
        if hidden {
            for target in [shadow, albumTitle, artist] { target.layer?.removeAnimation(forKey: "scrollReveal") }
        }
        shadow.alphaValue = hidden ? 0 : 1; playButton.isHidden = hidden
        if !hidden {
            for label in transitionLabels { label.layer?.removeAnimation(forKey: "fade"); label.alphaValue = 1 }
        }
    }
    func animateScrollReveal() {
        guard !coverInTransition, !isDraggingHidden else { return }
        for target in [shadow, albumTitle, artist] as [NSView] {
            addBottomToTopScrollReveal(to: target, flipped: false, rise: AlbumGridStyle.scrollRise, duration: AlbumGridStyle.scrollDuration)
        }
    }
    var ringAllowed = true
    var ringEmphasized = true
    func setSelected(_ selected: Bool) {
        tileSelected = selected
        view.setAccessibilitySelected(selected)
        view.setAccessibilityExpanded(selected)
        updateTileAppearance(animated: false)
    }
    func setInteractionBlocked(_ blocked: Bool) {
        interactionBlocked = blocked
        updatePlayButtonVisibility(animated: false)
    }
    func setDraggingHidden(_ hidden: Bool) {
        isDraggingHidden = hidden
        updateTileAppearance(animated: true)
        updatePlayButtonVisibility(animated: false)
    }
    private func updatePlayButtonVisibility(animated: Bool) {
        let show = isHovered && canPlay && !interactionBlocked && !isDraggingHidden && !coverInTransition
        let target: CGFloat = show ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = AlbumGridStyle.tileFade
                playButton.animator().alphaValue = target
            }
        } else {
            playButton.alphaValue = target
        }
    }
    private func updateCoverBorder() {
        let scale = max(1.0, view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        cover.layer?.borderWidth = 1.0 / scale
        let saved = NSAppearance.current
        NSAppearance.current = view.effectiveAppearance
        cover.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        NSAppearance.current = saved
    }

    private func currentRingColor() -> CGColor {
        let saved = NSAppearance.current
        NSAppearance.current = view.effectiveAppearance
        let color = (ringEmphasized ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(AlbumGridStyle.dimRing)).cgColor
        NSAppearance.current = saved
        return color
    }
    private func updateTileAppearance(animated: Bool) {
        let showBorder = tileSelected && ringAllowed && !isDraggingHidden
        let ringAlpha: CGFloat = showBorder ? 1 : 0
        let ringColor = currentRingColor()
        let textAlpha: CGFloat = 1
        let coverAlpha: CGFloat = coverInTransition ? 0 : isDraggingHidden ? AlbumGridStyle.draggedCover : 1
        if animated {
            selectionRing.layer?.borderColor = ringColor
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = AlbumGridStyle.tileFade
                selectionRing.animator().alphaValue = ringAlpha
                if !coverInTransition {
                    albumTitle.animator().alphaValue = textAlpha
                    artist.animator().alphaValue = textAlpha
                }
                shadow.animator().alphaValue = coverAlpha
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionRing.layer?.borderColor = ringColor
            selectionRing.layer?.removeAllAnimations()
            selectionRing.alphaValue = ringAlpha
            if !coverInTransition {
                albumTitle.alphaValue = textAlpha
                artist.alphaValue = textAlpha
            }
            shadow.alphaValue = coverAlpha
            CATransaction.commit()
        }
    }
    override func loadView() {
        let accessibleView = AccessibleAlbumTileView(frame: NSRect(x: 0, y: 0, width: 172, height: 222))
        accessibleView.setAccessibilityElement(true)
        accessibleView.setAccessibilityRole(.button)
        accessibleView.onPress = { [weak self] in self?.onActivate() }
        accessibleView.onUpdateTrackingAreas = { [weak self] in self?.refreshTrackingArea() }
        accessibleView.onAppearanceChanged = { [weak self] in
            guard let self else { return }
            self.updateTileAppearance(animated: false)
            self.updateCoverBorder()
            if !self.hasRealArtwork {
                self.cover.image = self.fallbackArtwork
            }
        }
        accessibleView.clipsToBounds = false
        view = accessibleView
        accessibleView.wantsLayer = true
        selectionRing.frame = NSRect(x: 0, y: 50, width: 172, height: 172)
        selectionRing.wantsLayer = true
        selectionRing.layer?.cornerRadius = AlbumGridStyle.gameRingRadius
        selectionRing.layer?.borderWidth = AlbumGridStyle.ringWidth
        selectionRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionRing.alphaValue = 0
        cover.frame = NSRect(x: 0, y: 0, width: 166, height: 166)
        cover.imageScaling = .scaleProportionallyUpOrDown
        shadow.wantsLayer = true
        shadow.clipsToBounds = false
        shadow.layer?.shadowColor = NSColor.black.cgColor; shadow.layer?.shadowOpacity = AlbumGridStyle.gameShadowOpacity
        shadow.layer?.shadowRadius = AlbumGridStyle.gameShadowRadius; shadow.layer?.shadowOffset = CGSize(width: 0, height: AlbumGridStyle.gameShadowOffset)
        cover.wantsLayer = true; cover.layer?.cornerRadius = AlbumGridStyle.gameCornerRadius; cover.layer?.masksToBounds = true
        updateCoverBorder()
        shadow.addSubview(cover)
        coverDrop.passesClicksThrough = true
        coverDrop.autoresizingMask = [.width, .height]
        shadow.addSubview(coverDrop)
        playButton.alphaValue = 0
        albumTitle.frame = NSRect(x: 0, y: 25, width: 172, height: 19)
        artist.frame = NSRect(x: 0, y: 6, width: 172, height: 17)
        albumTitle.font = .systemFont(ofSize: AlbumGridStyle.titleFontSize, weight: .semibold)
        artist.font = .systemFont(ofSize: AlbumGridStyle.artistFontSize); artist.textColor = .secondaryLabelColor
        for field in [albumTitle, artist] { field.lineBreakMode = .byTruncatingTail }
        for child in [selectionRing, shadow, playButton, albumTitle, artist] { view.addSubview(child) }
    }
    func show(
        _ album: AlbumInfo,
        folder: URL?,
        selected: Bool,
        isPlaying: Bool = false,
        interactionBlocked: Bool = false,
        draggingHidden: Bool = false,
        retained: NSImage? = nil,
        coverRows: [TrackRow]? = nil
    ) {
        _ = view
        let previousURL = albumID == album.id && hasRealArtwork ? artworkURL : nil
        albumID = album.id; task?.cancel()
        // A dropped cover is for the whole album, filtered grid or not.
        let rows = coverRows ?? album.rows
        coverDrop.onImageDrop = rows.isEmpty ? nil : { [weak self] file in
            let id = album.id
            ImageDrop.setAlbumCover(file, rows: rows) { image in
                guard let self, self.albumID == id else { return }
                ImageDrop.crossfade(self.cover.layer)
                self.cover.image = image
                self.hasRealArtwork = true
            }
        }
        canPlay = !album.rows.isEmpty
        tileSelected = selected
        self.interactionBlocked = interactionBlocked
        isDraggingHidden = draggingHidden
        let nextHovered = !interactionBlocked && cursorInsideArtwork()
        isHovered = nextHovered
        if nextHovered { onHoverChange(self, true, false) }
        playButton.setPlaying(isPlaying, animated: false)
        updateTileAppearance(animated: false)
        updatePlayButtonVisibility(animated: false)
        albumTitle.stringValue = album.title; artist.stringValue = album.artist
        placeholderSymbol = album.placeholderSymbol
        view.setAccessibilityLabel("\(album.title), \(album.artist)")
        view.setAccessibilitySelected(selected)
        view.setAccessibilityExpanded(selected)
        guard let key = album.artworkKey, let folder else {
            artworkURL = nil; hasRealArtwork = false
            cover.image = fallbackArtwork; return
        }
        let url = folder.appendingPathComponent(key + ".jpg")
        artworkURL = url
        // The same album with a new cover (one was dropped on it): keep the old one until the new one fades in.
        let replacing = previousURL != nil && previousURL != url
        if let image = retained ?? ThumbnailStore.shared.cached(url, pixels: AlbumGridStyle.thumbnailPixels) {
            if replacing { ImageDrop.crossfade(cover.layer) }
            hasRealArtwork = true; cover.image = image; return
        }
        if !replacing {
            hasRealArtwork = false
            cover.image = fallbackArtwork
        }
        task = Task { [weak self] in
            let image = await ThumbnailStore.shared.image(url, pixels: AlbumGridStyle.thumbnailPixels)
            guard !Task.isCancelled, let self, self.albumID == album.id else { return }
            if let image {
                if replacing { ImageDrop.crossfade(self.cover.layer) }
                self.cover.image = image; self.hasRealArtwork = true
            }
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        // A reused tile is another item: it must not inherit a glide.
        for key in view.layer?.animationKeys() ?? [] where key.hasPrefix(Self.glidePrefix) { view.layer?.removeAnimation(forKey: key) }
        task?.cancel()
        albumID = ""
        artworkURL = nil
        hasRealArtwork = false
        canPlay = false
        tileSelected = false
        isHovered = false
        interactionBlocked = false
        isDraggingHidden = false
        coverInTransition = false
        playButton.alphaValue = 0
        playButton.reset()
        albumTitle.alphaValue = 1
        artist.alphaValue = 1
        shadow.alphaValue = 1
        for target in [shadow, albumTitle, artist] { target.layer?.removeAnimation(forKey: "scrollReveal") }
        selectionRing.alphaValue = 0
        cover.image = nil
    }
}
#endif
