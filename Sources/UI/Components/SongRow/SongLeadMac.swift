import AppLogic
#if canImport(AppKitBackend)
import AppKit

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
    let levels = AppModel.shared.player.spectrum?.levels(at: position)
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

/// What a song's row starts with: its track number or its cover, ▶ under the pointer, and bars while
/// it plays. Every list of songs uses this one.
@MainActor final class SongLead: NSView {
    enum Style: Equatable {
        case number
        case cover(radius: CGFloat)
    }
    var style: Style { didSet { if style != oldValue { needsLayout = true; refresh(animated: false) } } }
    var isCurrent = false { didSet { if isCurrent != oldValue { refresh(animated: window != nil) } } }
    var isPlaying = false { didSet { if isPlaying != oldValue { refresh(animated: window != nil) } } }
    var hovered = false { didSet { if hovered != oldValue { refresh(animated: window != nil) } } }
    /// Not on this computer: it can't play, so ▶ never shows.
    var isUnavailable = false { didSet { if isUnavailable != oldValue { refresh(animated: false) } } }
    /// On a selected row of the focused list: white over the highlight colour.
    var emphasized = false { didSet { if emphasized != oldValue { refresh(animated: false) } } }

    let number = NSTextField(labelWithString: "")
    let play = NSImageView()
    let bars = SongAudioBars()
    private let cover = NSImageView()
    private let artworkOnly: Bool
    /// Between the cover and the ▶ or bars, as in Apple Music: a translucent black veil.
    private let veil = NSView()
    private var coverURL: URL?
    private var coverSongID: String?
    private var coverTask: Task<Void, Never>?

    init(_ style: Style, artworkOnly: Bool = false) {
        self.style = style
        self.artworkOnly = artworkOnly
        super.init(frame: .zero)
        number.font = .monospacedDigitSystemFont(ofSize: PageMetrics.rowFontSize, weight: .regular)
        number.alignment = .center
        cover.imageScaling = .scaleProportionallyUpOrDown
        for view in [number, play, bars, cover, veil] as [NSView] { view.wantsLayer = true }
        cover.layer?.masksToBounds = true
        for view in [cover, veil] { view.layer?.cornerCurve = artworkOnly ? .circular : .continuous }
        veil.layer?.backgroundColor = NSColor.black.withAlphaComponent(PageMetrics.thumbVeilOpacity).cgColor
        veil.layer?.opacity = 0
        for view in [cover, veil, number, play, bars] as [NSView] { addSubview(view) }
        refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { coverTask?.cancel() }

    /// The row's table takes the clicks: this says whether one is on ▶.
    func playContains(_ point: NSPoint, from view: NSView) -> Bool {
        guard !isHidden, !play.isHidden else { return false }
        let target = style == .number ? play.frame.insetBy(dx: -8, dy: -8) : bounds
        return target.contains(convert(point, from: view))
    }

    // MARK: Cover

    /// Cached and downscaled. The same song whose cover changed keeps it on screen until the new one
    /// is ready, and fades only if the picture differs; another song starts with the placeholder.
    func showCover(_ url: URL?, songID: String, pixels: Int? = nil) {
        guard url != coverURL || songID != coverSongID || cover.image == nil else { return }
        let sameSong = !artworkOnly && songID == coverSongID && cover.image != nil && !AlbumArtwork.isPlaceholder(cover.image)
        coverTask?.cancel(); coverURL = url; coverSongID = songID
        let targetPixels = pixels ?? Int(PageMetrics.thumbSize * 2)
        if let url, let cached = ThumbnailStore.shared.cached(url, pixels: targetPixels) {
            if sameSong, cached.tiffRepresentation != cover.image?.tiffRepresentation { ImageDrop.crossfade(cover.layer) }
            cover.image = cached
            return
        }
        if !sameSong || url == nil { cover.image = AlbumArtwork.placeholder(for: self) }
        guard let url else { return }
        coverTask = Task { [weak self] in
            let image = await ThumbnailStore.shared.image(url, pixels: targetPixels)
            guard !Task.isCancelled, let self, self.coverURL == url, let image else { return }
            if sameSong { ImageDrop.crossfade(self.cover.layer) }
            self.cover.image = image
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if AlbumArtwork.isPlaceholder(cover.image) { cover.image = AlbumArtwork.placeholder(for: self) }
    }

    // MARK: Drawing

    override func layout() {
        super.layout()
        let middle = NSPoint(x: bounds.midX, y: bounds.midY)
        let height = ceil(number.intrinsicContentSize.height)
        number.frame = NSRect(x: 0, y: (middle.y - height / 2).rounded(), width: bounds.width, height: height)
        play.frame = NSRect(x: middle.x - 8, y: middle.y - 8, width: 16, height: 16)
        bars.frame = NSRect(x: middle.x - 7, y: middle.y - 7, width: 14, height: 14)
        cover.frame = bounds
        veil.frame = bounds
        if case .cover(let radius) = style { for view in [cover, veil] { view.layer?.cornerRadius = radius } }
    }

    private func refresh(animated: Bool) {
        if artworkOnly {
            number.isHidden = true; play.isHidden = true; bars.isHidden = true; veil.isHidden = true
            cover.isHidden = false
            return
        }
        let isCover = style != .number
        let showsBars = !isUnavailable && isCurrent && isPlaying && !hovered
        let showsPlay = !isUnavailable && hovered
        // Apple Music shows no mark on a paused current song: its number comes back.
        let showsNumber = !isCover && !showsPlay && !showsBars
        // Between a number and ▶ under the pointer, the change is immediate.
        let fades = animated && (isCurrent || isCover) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func show(_ view: NSView, _ isShown: Bool, changed: Bool = false) {
            guard view.isHidden == isShown || changed else { return }
            if fades {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.15
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                view.layer?.add(fade, forKey: kCATransition)
            }
            view.isHidden = !isShown
        }
        let symbolName = isCurrent && isPlaying ? "pause.fill" : "play.fill"
        let symbolChanged = play.identifier?.rawValue != symbolName
        if symbolChanged {
            play.image = symbol(symbolName, size: 12, weight: .bold)
            play.identifier = NSUserInterfaceItemIdentifier(symbolName)
            play.toolTip = symbolName == "pause.fill" ? "Pause" : "Play"
        }
        show(number, showsNumber)
        show(bars, showsBars)
        show(play, showsPlay, changed: symbolChanged && showsPlay)

        cover.isHidden = !isCover
        veil.isHidden = !isCover
        // It always fades in and out, even on a plain hover.
        if isCover, let layer = veil.layer {
            let opacity: Float = showsPlay || showsBars || (isCurrent && !isUnavailable) ? 1 : 0
            if layer.opacity != opacity {
                CATransaction.begin()
                CATransaction.setDisableActions(window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                CATransaction.setAnimationDuration(0.2)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
                layer.opacity = opacity
                CATransaction.commit()
            }
        }
        let highlight: NSColor = isCover ? .white : emphasized ? .alternateSelectedControlTextColor : .controlAccentColor
        bars.tint = highlight
        play.contentTintColor = highlight
        number.textColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }
}
#endif
