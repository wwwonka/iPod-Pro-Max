#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Owns the page's glass, masks, and one cancellable blurred-cover request.
@MainActor final class AlbumPageBackdrop: NSView {
    let veil = NSView()
    let backgroundArtwork = AlbumBackdropArtwork()
    let gridBlur = NSVisualEffectView()
    private let backgroundMask = CAGradientLayer()
    private let backgroundRightMask = CAGradientLayer()
    private var blurTask: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // The desktop shows through, blurred, as on the window's other glass: the page isn't an
        // opaque sheet over it. The cover's blurred colours lie on top of that glass.
        gridBlur.material = .underWindowBackground
        gridBlur.blendingMode = .behindWindow
        gridBlur.state = .active
        gridBlur.autoresizingMask = [.width, .height]
        addSubview(gridBlur)
        layer?.masksToBounds = true
        veil.wantsLayer = true
        // Multiply a top/bottom fade by a separate right-edge fade. Each mask follows the
        // viewport, so all three edges stay soft at every window size.
        backgroundMask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        backgroundMask.locations = AlbumPageStyle.backdropStops.map { NSNumber(value: $0) }
        backgroundMask.startPoint = CGPoint(x: 0.5, y: 0)
        backgroundMask.endPoint = CGPoint(x: 0.5, y: 1)
        backgroundRightMask.colors = [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        backgroundRightMask.locations = AlbumPageStyle.backdropRightStops.map { NSNumber(value: $0) }
        backgroundRightMask.startPoint = CGPoint(x: 0, y: 0.5)
        backgroundRightMask.endPoint = CGPoint(x: 1, y: 0.5)
        backgroundMask.mask = backgroundRightMask
        backgroundArtwork.layer?.mask = backgroundMask
        addSubview(veil)
        addSubview(backgroundArtwork)
        refreshAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { blurTask?.cancel() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        gridBlur.frame = bounds
        veil.frame = bounds
        // Resize the cached image on the compositor; live resize never decodes or blurs it.
        backgroundArtwork.frame = bounds
        backgroundMask.frame = backgroundArtwork.bounds
        backgroundRightMask.frame = backgroundArtwork.bounds
    }

    func showArtwork(_ album: AlbumInfo, folder: URL?) {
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

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    func refreshAppearance() {
        veil.layer?.backgroundColor = NSColor.black.withAlphaComponent(GlassDepth.tintAlpha(for: .content, dark: isDark)).cgColor
        if backgroundArtwork.alphaValue > 0 { backgroundArtwork.alphaValue = artworkOpacity }
    }
    var artworkOpacity: CGFloat { isDark ? AlbumPageStyle.darkArtworkOpacity : AlbumPageStyle.lightArtworkOpacity }
}
#endif
