#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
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
    private let more = CircleButton(symbolName: "ellipsis", size: 13, tint: .controlAccentColor)
    private var allowsPhotoSelection = false
    private var devices: [String] = []
    private var busy: Set<String> = []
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
        play.toolTip = "Play"
        shuffle.toolTip = "Shuffle"
        more.toolTip = "More"
        play.target = self; play.action = #selector(playClicked)
        shuffle.target = self; shuffle.action = #selector(shuffleClicked)
        more.target = self; more.action = #selector(moreClicked)
        for view: NSView in [title, divider, summary, play, shuffle, more] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            // The source-list's first heading may receive its Auto Layout frame later in this pass.
            DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
        }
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
        let buttonSize: CGFloat = 28
        let gap: CGFloat = 8
        let controlsWidth = buttonSize * 3 + gap * 2
        let controlsX = max(left, right - controlsWidth)
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: left, y: 12, width: max(0, controlsX - left - 16), height: titleH)
        if let capTop = MacChrome.shared.sectionHeadingCapTop(in: self) { headingCapTop = capTop }
        let capOffset = title.firstBaselineOffsetFromTop - (title.font?.capHeight ?? 0)
        // A few points below the sidebar heading, so the block breathes under the toolbar.
        let drop: CGFloat = 6
        title.frame.origin.y = headingCapTop - capOffset + drop
        let buttonY = title.frame.midY - buttonSize / 2
        play.frame = NSRect(x: controlsX, y: buttonY, width: buttonSize, height: buttonSize)
        shuffle.frame = NSRect(x: controlsX + buttonSize + gap, y: buttonY, width: buttonSize, height: buttonSize)
        more.frame = NSRect(x: controlsX + (buttonSize + gap) * 2, y: buttonY, width: buttonSize, height: buttonSize)
        divider.frame = NSRect(x: left, y: 54 + drop, width: max(0, right - left), height: 1)
        let sumH = ceil(summary.intrinsicContentSize.height)
        summary.frame = NSRect(x: left, y: 64 + drop, width: max(0, right - left), height: sumH)
    }

    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func enqueueClicked() { onEnqueue() }
    @objc private func photoClicked() { onChoosePhoto() }
    @objc private func sendClicked(_ sender: NSMenuItem) {
        if let device = sender.representedObject as? String { onSend(device) }
    }
    @objc private func moreClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (label, sel) in [("Play", #selector(playClicked)), ("Shuffle", #selector(shuffleClicked)), ("Add to Queue", #selector(enqueueClicked))] {
            let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if allowsPhotoSelection {
            menu.addItem(.separator())
            let photo = NSMenuItem(title: "Choose Artist Photo…", action: #selector(photoClicked), keyEquivalent: "")
            photo.target = self
            menu.addItem(photo)
        }
        if !devices.isEmpty {
            menu.addItem(.separator())
            for device in devices {
                let label = devices.count > 1 ? "Send to \(device)" : "Send to iPod"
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
#endif
