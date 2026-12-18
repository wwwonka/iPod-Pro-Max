#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import SwiftCrossUI

// MARK: - Sticky Top Artist Heading

@MainActor final class ArtistTitleView: NSView {
    override var isFlipped: Bool { true }
    var contentWidth: CGFloat = 0 { didSet { if abs(contentWidth - oldValue) >= 0.5 { needsLayout = true } } }
    private let title = NSTextField(labelWithString: "")
    private var headingCapTop: CGFloat = 18
    private let divider = NSBox()
    private let summary = NSTextField(labelWithString: "")
    private let play = CircleButton(symbolName: "play.fill", size: 11, tint: .controlAccentColor)
    private let shuffle = CircleButton(symbolName: "shuffle", size: 11, tint: .controlAccentColor)
    let favorite = CircleButton(symbolName: "heart", size: 12, tint: .controlAccentColor)
    let filter = AlbumFilterButtonMac()
    let counter = NSTextField(labelWithString: "")
    private var favoriteSymbol: String?
    private var onToggle: () -> Void = {}
    private let more = CircleButton(symbolName: "ellipsis", size: 13, tint: .controlAccentColor)
    private var allowsPhotoSelection = false
    private var devices: [String] = []
    private var busy: Set<String> = []
    private let rowMenu = SongRowMenu()
    private var onPlay: () -> Void = {}
    private var onShuffle: () -> Void = {}
    private var onEnqueue: () -> Void = {}
    private var onChoosePhoto: () -> Void = {}
    private var onSend: (String) -> Void = { _ in }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = NSColor.labelColor.withAlphaComponent(0.10)
        summary.font = .systemFont(ofSize: 11, weight: .semibold)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        favorite.isHidden = true
        favorite.target = self
        favorite.action = #selector(toggleArtist)
        counter.font = .systemFont(ofSize: 12)
        counter.textColor = .secondaryLabelColor
        play.toolTip = "Play"
        shuffle.toolTip = "Shuffle"
        more.toolTip = "More"
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        for view: NSView in [title, divider, summary, play, shuffle, favorite, more, counter, filter] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            // The source-list's first heading may receive its Auto Layout frame later in this pass.
            DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
        }
    }

    @objc private func toggleArtist() { onToggle() }

    func updateBrowse(_ controls: BrowseControls) {
        onToggle = controls.onToggle
        filter.onChoice = controls.onChoice
        filter.browseTitle = controls.allTitle
        if filter.options != controls.options { filter.options = controls.options }
        let symbol = controls.favorite.map { $0 ? controls.icon.filled : controls.icon.outline }
        guard favoriteSymbol != symbol || counter.stringValue != (controls.counter ?? "")
            || counter.isHidden != (controls.counter == nil) else { return }
        favoriteSymbol = symbol
        counter.stringValue = controls.counter ?? ""
        counter.isHidden = controls.counter == nil
        favorite.isHidden = controls.favorite == nil
        if let marked = controls.favorite, let symbol {
            let glyph = albumSymbol(symbol, size: 12, weight: .bold)
            // Marked, the heart is a hole in the accent disc.
            favorite.image = marked ? nil : glyph
            favorite.knockout = marked ? glyph : nil
            favorite.fill = marked ? .controlAccentColor : nil
            let label = AlbumBrowserMenu.artistFavoriteLabel(marked)
            favorite.toolTip = label
            favorite.setAccessibilityLabel(label)
        }
        needsLayout = true
    }

    func configure(title artistName: String, summary summaryText: String, hasPlayableTracks: Bool,
                   allowsPhotoSelection: Bool, devices: [String], busy: Set<String>,
                   onPlay: @escaping () -> Void, onShuffle: @escaping () -> Void,
                   onEnqueue: @escaping () -> Void, onChoosePhoto: @escaping () -> Void,
                   onSend: @escaping (String) -> Void) {
        title.stringValue = artistName
        summary.stringValue = summaryText
        self.allowsPhotoSelection = allowsPhotoSelection
        self.devices = devices
        self.busy = busy
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onEnqueue = onEnqueue
        self.onChoosePhoto = onChoosePhoto
        self.onSend = onSend
        play.isEnabled = hasPlayableTracks
        shuffle.isEnabled = hasPlayableTracks
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local), local.x < bounds.width - 18 else { return nil }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        let effectiveWidth = contentWidth > 0 ? contentWidth : bounds.width
        let left = ArtistLayoutMetrics.leftMargin
        let right = effectiveWidth - ArtistLayoutMetrics.rightMargin
        let buttonSize = ArtistLayoutMetrics.actionSide
        let gap = ArtistLayoutMetrics.actionGap
        let buttons = [play, shuffle, favorite, more].filter { !$0.isHidden }
        let controlsWidth = CGFloat(buttons.count) * (buttonSize + gap) - gap
        let controlsX = max(left, right - controlsWidth)
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: left, y: 12, width: max(0, controlsX - left - 16), height: titleH)
        if let capTop = MacChrome.shared.sectionHeadingCapTop(in: self) { headingCapTop = capTop }
        let capOffset = title.firstBaselineOffsetFromTop - (title.font?.capHeight ?? 0)
        // A few points below the sidebar heading, so the block breathes under the toolbar.
        let drop: CGFloat = 6
        title.frame.origin.y = headingCapTop - capOffset + drop
        let buttonY = title.frame.midY - buttonSize / 2
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: controlsX + (buttonSize + gap) * CGFloat(index), y: buttonY,
                                  width: buttonSize, height: buttonSize)
        }
        divider.frame = NSRect(x: left, y: 54 + drop, width: max(0, right - left), height: 1)
        let sumH = ceil(summary.intrinsicContentSize.height)
        let midY = 64 + drop + sumH / 2
        let size = filter.intrinsicContentSize
        filter.frame = NSRect(x: right - size.width, y: midY - size.height / 2, width: size.width, height: size.height)
        let label = counter.intrinsicContentSize
        counter.frame = NSRect(x: filter.frame.minX - gap - label.width, y: midY - label.height / 2,
                               width: label.width, height: label.height)
        let end = counter.isHidden ? filter.frame.minX : counter.frame.minX
        summary.frame = NSRect(x: left, y: 64 + drop, width: max(0, end - gap - left), height: sumH)
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func moreClicked() {
        rowMenu.make(
            songs: [],
            context: .artistHeader(allowsPhotoSelection: allowsPhotoSelection, devices: devices, busyDevices: busy),
            actions: .init(
                play: { [weak self] _ in self?.onPlay() },
                shuffle: { [weak self] _ in self?.onShuffle() },
                playNext: { _ in },
                addToQueue: { [weak self] _ in self?.onEnqueue() },
                choosePhoto: { [weak self] in self?.onChoosePhoto() },
                send: { [weak self] device in self?.onSend(device) }
            )
        )?.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}
#endif
