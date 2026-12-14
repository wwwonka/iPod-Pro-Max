#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import iPodKit
import SwiftCrossUI

// MARK: - Left Cover Panel (Recycled per visible album)

@MainActor final class AlbumArtworkPanel: NSView {
    override var isFlipped: Bool { true }
    private let coverShadow = NSView()
    private let coverLayer = CALayer()
    private let coverView = ImageDropView()
    private let playButton = AlbumPlayButton()
    private let footer = NSTextField(wrappingLabelWithString: "")
    private(set) var configuredKey = ""
    private(set) var albumInfo: AlbumInfo?
    private(set) var displayedCoverImage: NSImage?
    private var artworkURL: URL?
    private var artworkTask: Task<Void, Never>?
    private var isShowingPlaceholder = true
    private var albumTrackIDs: Set<String> = []
    private var canPlay = false
    private var isHovered = false
    private var onPlay: () -> Void = {}
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        coverShadow.wantsLayer = true
        coverShadow.clipsToBounds = false
        coverView.wantsLayer = true
        coverView.layer?.masksToBounds = true
        coverLayer.contentsGravity = .resizeAspectFill
        coverLayer.masksToBounds = true
        if #available(macOS 10.15, *) { coverLayer.cornerCurve = .circular }
        coverView.layer?.addSublayer(coverLayer)
        coverShadow.addSubview(coverView)

        playButton.alphaValue = 0
        playButton.toolTip = "Play Album"
        coverView.addSubview(playButton)

        footer.wantsLayer = true
        footer.font = .systemFont(ofSize: 11, weight: .semibold)
        footer.textColor = .secondaryLabelColor
        footer.maximumNumberOfLines = 2
        footer.lineBreakMode = .byTruncatingTail

        addSubview(coverShadow)
        addSubview(footer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        configuredKey = ""
        albumInfo = nil
        displayedCoverImage = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkURL = nil
        albumTrackIDs.removeAll()
        canPlay = false
        isHovered = false
        isShowingPlaceholder = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverShadow.layer?.removeAnimation(forKey: "scrollReveal")
        footer.layer?.removeAnimation(forKey: "scrollReveal")
        coverLayer.contents = nil
        CATransaction.commit()
        playButton.alphaValue = 0
        playButton.reset()
    }

    func configure(key: String, album: AlbumInfo, folder: URL?, trackID: String?, playing: Bool, onPlay: @escaping () -> Void) {
        let previousURL = (configuredKey == key && !isShowingPlaceholder) ? artworkURL : nil
        configuredKey = key
        albumInfo = album
        self.onPlay = onPlay
        albumTrackIDs = Set(album.rows.map(\.id))
        let rows = album.rows
        coverView.onImageDrop = { [weak self] file in
            ImageDrop.setAlbumCover(file, rows: rows) { image in
                guard let self, self.configuredKey == key else { return }
                ImageDrop.crossfade(self.coverLayer)
                self.setCoverImage(image, isPlaceholder: false)
            }
        }
        canPlay = album.rows.contains { $0.path != nil }
        refreshPlayback(trackID: trackID, playing: playing, animated: false)
        updatePlayButtonVisibility(animated: false)
        footer.stringValue = uppercaseAlbumSummary(album.rows.count, durationMs: album.durationMs)
        let newURL = (album.artworkKey != nil && folder != nil) ? folder!.appendingPathComponent(album.artworkKey! + ".jpg", isDirectory: false) : nil
        artworkURL = newURL
        artworkTask?.cancel()
        let replacing = previousURL != nil && newURL != nil && previousURL != newURL
        if let newURL, let cached = ThumbnailStore.shared.cached(newURL, pixels: 520) {
            if replacing { ImageDrop.crossfade(coverLayer) }
            setCoverImage(cached, isPlaceholder: false)
            return
        }
        if !replacing { setCoverImage(AlbumArtwork.placeholder(for: self), isPlaceholder: true) }
        guard let newURL else { return }
        artworkTask = Task { [weak self] in
            let loaded = await ThumbnailStore.shared.image(newURL, pixels: 520)
            guard !Task.isCancelled, let self, self.configuredKey == key, self.artworkURL == newURL, let loaded else { return }
            if replacing { ImageDrop.crossfade(self.coverLayer) }
            self.setCoverImage(loaded, isPlaceholder: false)
        }
    }

    func refreshPlayback(trackID: String?, playing: Bool, animated: Bool) {
        let isAlbumPlaying = playing && (trackID.map { albumTrackIDs.contains($0) } ?? false)
        playButton.setPlaying(isAlbumPlaying, animated: animated)
    }

    func hitCoverImage(at pointInTable: NSPoint, in tableView: NSTableView) -> Bool {
        let local = convert(pointInTable, from: tableView)
        return NSRect(x: 0, y: 0, width: bounds.width, height: bounds.width).contains(local)
    }

    private func setCoverImage(_ image: NSImage, isPlaceholder: Bool) {
        isShowingPlaceholder = isPlaceholder
        displayedCoverImage = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverLayer.contentsScale = window?.backingScaleFactor ?? 2
        coverLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.commit()
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: false, isPlaceholder: isPlaceholder)
        // Slightly higher above the page than in the grid: a wider, lower shadow.
        coverShadow.layer?.shadowRadius = CGFloat(AlbumArtworkStyle.gridShadowRadius) * 1.35
        coverShadow.layer?.shadowOffset = CGSize(width: 0, height: AlbumArtworkStyle.gridShadowOffset * 1.4)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if isShowingPlaceholder { setCoverImage(AlbumArtwork.placeholder(for: self), isPlaceholder: true) }
    }

    override func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        super.layout()
        let side = bounds.width
        let coverRect = NSRect(x: 0, y: 0, width: side, height: side)
        coverShadow.frame = coverRect
        coverView.frame = coverShadow.bounds
        let radius = AlbumArtworkStyle.cornerRadius(width: side)
        coverView.layer?.cornerRadius = radius
        if #available(macOS 10.15, *) { coverView.layer?.cornerCurve = .circular }
        coverLayer.frame = coverView.bounds
        coverLayer.cornerRadius = radius
        coverLayer.contentsScale = window?.backingScaleFactor ?? 2
        AlbumArtwork.styleShadow(coverShadow.layer, expanded: false, isPlaceholder: isShowingPlaceholder)

        let btnSize = min(64, max(46, (side * 0.28).rounded()))
        let playRect = NSRect(x: ((side - btnSize) / 2).rounded(), y: ((side - btnSize) / 2).rounded(),
                              width: btnSize, height: btnSize)
        playButton.frame = playRect
        // The press animation scales around the centre (anchor 0.5). Place the layer from whatever
        // anchor it has: resetting only the anchor left it shifted by half its size, up and right.
        if let layer = playButton.layer {
            layer.position = CGPoint(x: playRect.minX + layer.anchorPoint.x * playRect.width,
                                     y: playRect.minY + layer.anchorPoint.y * playRect.height)
        }
        footer.frame = NSRect(x: 0, y: side + ArtistLayoutMetrics.coverFooterGap, width: side, height: ArtistLayoutMetrics.footerHeight)
        refreshTrackingAreas(side: side)
    }

    func animateScrollReveal() {
        for target in [coverShadow, footer] as [NSView] {
            addBottomToTopScrollReveal(to: target, flipped: true)
        }
    }

    func handlePlayButtonMouseDown(with event: NSEvent, in tableView: NSTableView) -> Bool {
        guard canPlay, playButton.alphaValue > 0.05 else { return false }
        let local = coverView.convert(event.locationInWindow, from: nil)
        guard playButton.frame.insetBy(dx: -4, dy: -4).contains(local) else { return false }
        playButton.trackMouseClick(with: event) { onPlay() }
        return true
    }

    private func updatePlayButtonVisibility(animated: Bool) {
        let target: CGFloat = (isHovered && canPlay) ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                playButton.animator().alphaValue = target
            }
        } else {
            playButton.alphaValue = target
        }
    }

    private func refreshTrackingAreas(side: CGFloat) {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: NSRect(x: 0, y: 0, width: side, height: side),
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
        if let window, side > 0 {
            let pt = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = NSRect(x: 0, y: 0, width: side, height: side).contains(pt)
            if inside != isHovered {
                isHovered = inside
                if !inside { playButton.resetHover() }
                updatePlayButtonVisibility(animated: false)
            }
        }
    }
    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updatePlayButtonVisibility(animated: true)
    }
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        playButton.resetHover()
        updatePlayButtonVisibility(animated: true)
    }
}

// MARK: - Right-Column Album Header

@MainActor final class AlbumHeaderCell: NSTableCellView {
    override var isFlipped: Bool { true }
    private let contentWrap = FlippedHeaderContentView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let play = CircleButton(symbolName: "play.fill", size: 11, tint: .controlAccentColor)
    private let shuffle = CircleButton(symbolName: "shuffle", size: 11, tint: .controlAccentColor)
    private let more = CircleButton(symbolName: "ellipsis", size: 13, tint: .controlAccentColor)
    private var albumRows: [TrackRow] = []
    private var albumTrackIDs: [String] = []
    private var devices: [String] = []
    private var busy: Set<String> = []
    private var onPlay: () -> Void = {}
    private var onShuffle: () -> Void = {}
    private var onEnqueue: () -> Void = {}
    private var onSend: (String) -> Void = { _ in }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentWrap.wantsLayer = true
        addSubview(contentWrap)
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 11, weight: .semibold)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        play.toolTip = "Play Album"
        shuffle.toolTip = "Shuffle Album"
        more.toolTip = "More"
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        for view: NSView in [title, subtitle, play, shuffle, more] { contentWrap.addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        clearScrollReveal()
    }

    func clearScrollReveal() {
        contentWrap.layer?.removeAnimation(forKey: "scrollReveal")
    }

    func animateScrollReveal() {
        addBottomToTopScrollReveal(to: contentWrap, flipped: true)
    }

    func configure(album: AlbumInfo, showArtist: Bool = false, devices: [String], busy: Set<String>,
                   onPlay: @escaping () -> Void, onShuffle: @escaping () -> Void,
                   onEnqueue: @escaping () -> Void, onSend: @escaping (String) -> Void) {
        title.stringValue = album.title
        let subParts: [String] = [
            (showArtist && !album.artist.isEmpty) ? album.artist.uppercased() : nil,
            album.genre?.isEmpty == false ? album.genre!.uppercased() : nil,
            album.year.isEmpty ? nil : album.year,
        ].compactMap { $0 }
        subtitle.stringValue = subParts.joined(separator: " · ")
        subtitle.isHidden = subtitle.stringValue.isEmpty
        self.devices = devices
        self.busy = busy
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onEnqueue = onEnqueue
        self.onSend = onSend
        let playable = album.rows.contains { $0.path != nil }
        play.isEnabled = playable
        shuffle.isEnabled = playable
        albumRows = album.rows
        albumTrackIDs = album.rows.map(\.id)
        refreshSyncState()
    }

    func refreshSyncState() {}

    override func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        super.layout()
        contentWrap.frame = bounds
        let left = ArtistLayoutMetrics.trackColumnLeft(for: bounds.width)
        let right = bounds.width - ArtistLayoutMetrics.rightMargin
        let buttonSize: CGFloat = 28
        let buttonGap: CGFloat = 8
        let controlsWidth = buttonSize * 3 + buttonGap * 2
        let controlsX = max(left, right - controlsWidth)
        let titleWidth = max(0, controlsX - left - 12)
        title.frame = NSRect(x: left, y: 2, width: titleWidth, height: 24)
        subtitle.frame = NSRect(x: left, y: 28, width: titleWidth, height: 15)
        let buttonY: CGFloat = 4
        play.frame = NSRect(x: controlsX, y: buttonY, width: buttonSize, height: buttonSize)
        shuffle.frame = NSRect(x: controlsX + buttonSize + buttonGap, y: buttonY, width: buttonSize, height: buttonSize)
        more.frame = NSRect(x: controlsX + (buttonSize + buttonGap) * 2, y: buttonY, width: buttonSize, height: buttonSize)
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func enqueueClicked() { onEnqueue() }
    @objc private func sendClicked(_ sender: NSMenuItem) {
        if let device = sender.representedObject as? String { onSend(device) }
    }
    @objc private func moreClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (label, sel) in [("Play Album", #selector(playClicked)), ("Shuffle Album", #selector(shuffleClicked)), ("Add to Queue", #selector(enqueueClicked))] {
            let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let info = TrackInfoCommand.menuItem(for: albumRows)
        let batch = BatchLookupCommand.menuItem(for: albumRows)
        if info != nil || batch != nil {
            menu.addItem(.separator())
            if let batch { menu.addItem(batch) }
            if let info { menu.addItem(info) }
        }
        if !devices.isEmpty {
            menu.addItem(.separator())
            for device in devices {
                let label = devices.count > 1 ? "Send Album to \(device)" : "Send Album to iPod"
                let item = NSMenuItem(title: label, action: #selector(sendClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                item.isEnabled = !busy.contains(device)
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

private final class FlippedHeaderContentView: NSView {
    override var isFlipped: Bool { true }
}
#endif
