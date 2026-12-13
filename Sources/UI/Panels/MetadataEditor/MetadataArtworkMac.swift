#if canImport(AppKitBackend)
import AppKit
import CryptoKit
import Foundation
import iPodKit
import MediaKit

/// Interactive top-header artwork thumbnail: single-click highlights with an outer-to-inner accent frame,
/// Backspace removes artwork, and double-click opens an image file picker.
final class HeaderArtworkControl: NSView {
    let imageView = NSImageView()
    var onDoubleClick: (() -> Void)?
    var onDeleteArtwork: (() -> Void)?

    private let selectionBorderView = NSView()
    private var isSelected = false {
        didSet {
            if isSelected != oldValue {
                ArtworkDropContainer.animateSelectionBorder(selectionBorderView, selected: isSelected)
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 10
        selectionBorderView.layer?.borderWidth = 2.5
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),

            selectionBorderView.topAnchor.constraint(equalTo: topAnchor, constant: -3),
            selectionBorderView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 3),
            selectionBorderView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -3),
            selectionBorderView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 3),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        isSelected = false
        return super.resignFirstResponder()
    }

    func setImage(_ image: NSImage?, animated: Bool = false) {
        if animated && imageView.image !== image && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            imageView.layer?.add(fade, forKey: "headerArtworkFade")
        }
        imageView.image = image
    }

    func clearSelection() {
        isSelected = false
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isSelected = true
        if event.clickCount >= 2 {
            onDoubleClick?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if isSelected && (event.keyCode == 51 || event.keyCode == 117) {
            onDeleteArtwork?()
            return
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected { onDeleteArtwork?() }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected { onDeleteArtwork?() }
    }
}

/// Hosts the Apple Music-style Artwork tab: centered Album Artwork by default, smoothly sliding left to open
/// the vertical divider and Other Artwork drawer when multiple artworks exist or an image is dragged to the right side.
final class ArtworkTabHostView: NSView {
    let primaryDropBox = ArtworkDropContainer()

    var onDropArtwork: ((Data, Bool) -> Void)?
    var onSelectArtworkIndex: ((Int) -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onReturnToTabBar: (() -> Void)?
    var onDoubleClickPrimary: (() -> Void)?

    private let primaryContainer = NSView()
    private let albumHeaderLabel = NSTextField(labelWithString: "Album Artwork")
    private let dividerView = NSView()
    private let otherPanelContainer = NSView()
    private let otherHeaderLabel = NSTextField(labelWithString: "Other Artwork")
    private let otherScrollView = NSScrollView()
    private let otherStack = NSStackView()
    private let otherDragHighlightRing = NSView()

    private var otherWidthConstraint: NSLayoutConstraint!
    private var dividerWidthConstraint: NSLayoutConstraint!
    private var primaryCenterYConstraint: NSLayoutConstraint!
    private var dropHeightMaxConstraint: NSLayoutConstraint!
    private var thumbViews: [OtherArtworkThumbView] = []
    private var artworkCount = 0
    private var isMultiEdit = false
    private var selectedIndex = 0
    private var isDragPreviewRight = false
    private var isSplitOpen = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .tiff, .png])

        primaryContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(primaryContainer)

        albumHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        albumHeaderLabel.textColor = .labelColor
        albumHeaderLabel.alphaValue = 0
        albumHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        primaryContainer.addSubview(albumHeaderLabel)

        primaryDropBox.translatesAutoresizingMaskIntoConstraints = false
        primaryDropBox.onDeleteArtwork = { [weak self] in
            self?.onSelectArtworkIndex?(0)
            self?.onDeleteSelected?()
        }
        primaryDropBox.onReturnToTabBar = { [weak self] in
            self?.onReturnToTabBar?()
        }
        primaryDropBox.onSelectedChanged = { [weak self] selected in
            guard let self, selected else { return }
            self.selectedIndex = 0
            self.onSelectArtworkIndex?(0)
            self.updateThumbSelectionStates(selectedIndex: 0)
        }
        primaryDropBox.onDoubleClick = { [weak self] in
            self?.onDoubleClickPrimary?()
        }
        primaryContainer.addSubview(primaryDropBox)

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.separatorColor.cgColor
        dividerView.alphaValue = 0
        addSubview(dividerView)

        otherPanelContainer.translatesAutoresizingMaskIntoConstraints = false
        otherPanelContainer.wantsLayer = true
        otherPanelContainer.layer?.masksToBounds = false
        otherPanelContainer.alphaValue = 0
        addSubview(otherPanelContainer)

        otherHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        otherHeaderLabel.textColor = .labelColor
        otherHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        otherPanelContainer.addSubview(otherHeaderLabel)

        otherScrollView.borderType = .noBorder
        otherScrollView.drawsBackground = false
        otherScrollView.hasVerticalScroller = true
        otherScrollView.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        otherStack.orientation = .vertical
        otherStack.alignment = .centerX
        otherStack.spacing = 12
        otherStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(otherStack)
        otherScrollView.documentView = docView
        otherPanelContainer.addSubview(otherScrollView)

        otherDragHighlightRing.translatesAutoresizingMaskIntoConstraints = false
        otherDragHighlightRing.wantsLayer = true
        otherDragHighlightRing.alphaValue = 0
        otherDragHighlightRing.layer?.cornerRadius = 10
        otherDragHighlightRing.layer?.borderWidth = 2.5
        otherDragHighlightRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        otherDragHighlightRing.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        otherPanelContainer.addSubview(otherDragHighlightRing)

        dividerWidthConstraint = dividerView.widthAnchor.constraint(equalToConstant: 0)
        otherWidthConstraint = otherPanelContainer.widthAnchor.constraint(equalToConstant: 0)

        let dropWidthMax = primaryDropBox.widthAnchor.constraint(lessThanOrEqualTo: primaryContainer.widthAnchor, constant: -16)
        dropHeightMaxConstraint = primaryDropBox.heightAnchor.constraint(lessThanOrEqualTo: primaryContainer.heightAnchor, constant: -26)
        primaryCenterYConstraint = primaryDropBox.centerYAnchor.constraint(equalTo: primaryContainer.centerYAnchor, constant: 6)
        let dropPref = primaryDropBox.widthAnchor.constraint(equalToConstant: ArtworkDropContainer.boxSide)
        dropPref.priority = .defaultHigh

        NSLayoutConstraint.activate([
            primaryContainer.topAnchor.constraint(equalTo: topAnchor),
            primaryContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            primaryContainer.leadingAnchor.constraint(equalTo: leadingAnchor),

            dividerView.leadingAnchor.constraint(equalTo: primaryContainer.trailingAnchor, constant: 6),
            dividerView.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            dividerWidthConstraint,

            otherPanelContainer.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: 6),
            otherPanelContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            otherPanelContainer.topAnchor.constraint(equalTo: topAnchor),
            otherPanelContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            otherWidthConstraint,

            albumHeaderLabel.topAnchor.constraint(equalTo: primaryContainer.topAnchor, constant: 2),
            albumHeaderLabel.leadingAnchor.constraint(equalTo: primaryDropBox.leadingAnchor, constant: 6),

            primaryDropBox.centerXAnchor.constraint(equalTo: primaryContainer.centerXAnchor),
            primaryCenterYConstraint,
            primaryDropBox.widthAnchor.constraint(equalTo: primaryDropBox.heightAnchor),
            primaryDropBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            dropWidthMax,
            dropHeightMaxConstraint,
            dropPref,

            otherHeaderLabel.topAnchor.constraint(equalTo: otherPanelContainer.topAnchor, constant: 4),
            otherHeaderLabel.leadingAnchor.constraint(equalTo: otherPanelContainer.leadingAnchor, constant: 8),

            otherScrollView.topAnchor.constraint(equalTo: otherHeaderLabel.bottomAnchor, constant: 8),
            otherScrollView.bottomAnchor.constraint(equalTo: otherPanelContainer.bottomAnchor, constant: -8),
            otherScrollView.leadingAnchor.constraint(equalTo: otherPanelContainer.leadingAnchor),
            otherScrollView.trailingAnchor.constraint(equalTo: otherPanelContainer.trailingAnchor),

            docView.topAnchor.constraint(equalTo: otherScrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: otherScrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: otherScrollView.contentView.trailingAnchor),
            docView.widthAnchor.constraint(equalTo: otherScrollView.contentView.widthAnchor),

            otherStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 6),
            otherStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -6),
            otherStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 6),
            otherStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -6),

            otherDragHighlightRing.topAnchor.constraint(equalTo: otherScrollView.topAnchor),
            otherDragHighlightRing.bottomAnchor.constraint(equalTo: otherScrollView.bottomAnchor),
            otherDragHighlightRing.leadingAnchor.constraint(equalTo: otherScrollView.leadingAnchor, constant: 6),
            otherDragHighlightRing.trailingAnchor.constraint(equalTo: otherScrollView.trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func configure(artworks: [NSImage], selectedIndex: Int, isMultiEdit: Bool) {
        self.artworkCount = artworks.count
        self.isMultiEdit = isMultiEdit
        self.selectedIndex = selectedIndex

        for view in otherStack.arrangedSubviews {
            otherStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        thumbViews.removeAll()

        if artworks.count > 1 && !isMultiEdit {
            for idx in 1..<artworks.count {
                let thumb = OtherArtworkThumbView(image: artworks[idx], index: idx)
                thumb.onSelect = { [weak self] chosen in
                    guard let self else { return }
                    self.selectedIndex = chosen
                    self.primaryDropBox.clearSelection()
                    self.updateThumbSelectionStates(selectedIndex: chosen)
                    self.onSelectArtworkIndex?(chosen)
                }
                thumb.onDelete = { [weak self] chosen in
                    guard let self else { return }
                    self.onSelectArtworkIndex?(chosen)
                    self.onDeleteSelected?()
                }
                thumb.onReturnToTabBar = { [weak self] in
                    self?.onReturnToTabBar?()
                }
                thumbViews.append(thumb)
                otherStack.addArrangedSubview(thumb)
            }
        }
        updateThumbSelectionStates(selectedIndex: selectedIndex)
        updateSplitState(animated: window != nil)
    }

    func focusPrimaryArtwork() {
        clearOtherThumbSelections()
        primaryDropBox.selectArtwork()
        onSelectArtworkIndex?(0)
    }

    func clearSelection() {
        primaryDropBox.clearSelection()
        clearOtherThumbSelections()
    }

    private func clearOtherThumbSelections() {
        for thumb in thumbViews {
            thumb.setSelected(false, makeResponder: false)
        }
    }

    private func updateThumbSelectionStates(selectedIndex: Int) {
        for thumb in thumbViews {
            let match = (thumb.artworkIndex == selectedIndex)
            thumb.setSelected(match, makeResponder: match)
        }
        if selectedIndex != 0 {
            primaryDropBox.clearSelection()
        }
    }

    private func updateSplitState(animated: Bool) {
        let shouldOpen = !isMultiEdit && (artworkCount > 1 || (isDragPreviewRight && artworkCount >= 1))
        guard shouldOpen != isSplitOpen || !animated else { return }
        isSplitOpen = shouldOpen

        dividerWidthConstraint.constant = shouldOpen ? 1 : 0
        otherWidthConstraint.constant = shouldOpen ? 168 : 0

        let applyAlpha = {
            self.albumHeaderLabel.alphaValue = shouldOpen ? 1 : 0
            self.dividerView.alphaValue = shouldOpen ? 1 : 0
            self.otherPanelContainer.alphaValue = shouldOpen ? 1 : 0
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                ctx.allowsImplicitAnimation = true
                self.albumHeaderLabel.animator().alphaValue = shouldOpen ? 1 : 0
                self.dividerView.animator().alphaValue = shouldOpen ? 1 : 0
                self.otherPanelContainer.animator().alphaValue = shouldOpen ? 1 : 0
                self.layoutSubtreeIfNeeded()
            }
        } else {
            applyAlpha()
            layoutSubtreeIfNeeded()
        }
    }

    private func setOtherHighlight(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            otherDragHighlightRing.animator().alphaValue = highlighted ? 1 : 0
        }
    }

    private func isRightOtherArtworkZone(draggingInfo: NSDraggingInfo) -> Bool {
        guard artworkCount >= 1 && !isMultiEdit else { return false }
        let localX = convert(draggingInfo.draggingLocation, from: nil).x
        if artworkCount > 1 {
            return localX >= dividerView.frame.minX
        }
        // Single artwork: keep hysteresis thresholds strictly tied to bounds.width so
        // animating dividerView.frame.minX (~2/3 width) never flips the zone under a still cursor.
        let enterThreshold = bounds.width * 0.58
        let exitThreshold = bounds.width * 0.48
        return localX >= (isDragPreviewRight ? exitThreshold : enterThreshold)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ArtworkDropContainer.acceptsDrag(sender) else { return [] }
        updateDragZone(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ArtworkDropContainer.acceptsDrag(sender) else { return [] }
        updateDragZone(for: sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let addAsOther = isRightOtherArtworkZone(draggingInfo: sender)
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
        guard let data = ArtworkDropContainer.droppedImageData(from: sender.draggingPasteboard) else { return false }
        onDropArtwork?(data, addAsOther)
        return true
    }

    private func updateDragZone(for sender: NSDraggingInfo) {
        let rightZone = isRightOtherArtworkZone(draggingInfo: sender)
        if rightZone != isDragPreviewRight {
            isDragPreviewRight = rightZone
            updateSplitState(animated: true)
        }
        primaryDropBox.setDropHighlighted(!rightZone)
        setOtherHighlight(rightZone)
    }
}

/// Selectable thumbnail card inside the Other Artwork column with the same outer-to-inner selection border and Delete support.
private final class OtherArtworkThumbView: NSView {
    let artworkIndex: Int
    var onSelect: ((Int) -> Void)?
    var onDelete: ((Int) -> Void)?
    var onReturnToTabBar: (() -> Void)?

    private let imageView = NSImageView()
    private let selectionBorderView = NSView()
    private var isSelected = false {
        didSet {
            if isSelected != oldValue {
                ArtworkDropContainer.animateSelectionBorder(selectionBorderView, selected: isSelected)
            }
        }
    }

    init(image: NSImage, index: Int) {
        self.artworkIndex = index
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = false

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 8
        selectionBorderView.layer?.borderWidth = 3.0
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 120),
            heightAnchor.constraint(equalToConstant: 120),

            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            selectionBorderView.topAnchor.constraint(equalTo: topAnchor),
            selectionBorderView.bottomAnchor.constraint(equalTo: bottomAnchor),
            selectionBorderView.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionBorderView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }

    func setSelected(_ selected: Bool, makeResponder: Bool) {
        isSelected = selected
        if makeResponder {
            window?.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onSelect?(artworkIndex)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:
            if isSelected {
                onDelete?(artworkIndex)
                return
            }
        case 126: // Up arrow returns to section tabs
            onReturnToTabBar?()
            return
        default:
            break
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected { onDelete?(artworkIndex) }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected { onDelete?(artworkIndex) }
    }
}

/// Fixed square artwork well supporting smooth outer-to-inner frame-only selection + Backspace deletion,
/// and centering smaller images at native size.
final class ArtworkDropContainer: NSView {
    static let boxSide: CGFloat = 430

    let imageView = NSImageView()
    var onDeleteArtwork: (() -> Void)?
    var onReturnToTabBar: (() -> Void)?
    var onSelectedChanged: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?

    private let selectionBorderView = NSView()
    private let dragHighlightRing = NSView()
    private var imageWidthConstraint: NSLayoutConstraint!
    private var imageHeightConstraint: NSLayoutConstraint!
    private var lastImage: NSImage?
    private var lastIsPlaceholder = true
    private var isSelected = false { didSet { if isSelected != oldValue { animateSelectionRing(selected: isSelected) } } }

    override var acceptsFirstResponder: Bool { !lastIsPlaceholder && lastImage != nil }

    func selectArtwork() {
        guard !lastIsPlaceholder && lastImage != nil else { return }
        window?.makeFirstResponder(self)
        isSelected = true
        onSelectedChanged?(true)
    }

    override func resignFirstResponder() -> Bool {
        if !(window?.firstResponder is OtherArtworkThumbView) {
            isSelected = false
        }
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            if !lastIsPlaceholder && lastImage != nil {
                window?.makeFirstResponder(self)
                isSelected = true
                onSelectedChanged?(true)
            }
            onDoubleClick?()
            return
        }
        guard !lastIsPlaceholder && lastImage != nil else {
            isSelected = false
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        isSelected = true
        onSelectedChanged?(true)
    }

    override func keyDown(with event: NSEvent) {
        if isSelected && !lastIsPlaceholder && (event.keyCode == 51 || event.keyCode == 117) {
            onDeleteArtwork?()
            return
        }
        if event.keyCode == 126 { // Up arrow returns to section tabs
            onReturnToTabBar?()
            return
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected && !lastIsPlaceholder {
            onDeleteArtwork?()
        }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected && !lastIsPlaceholder {
            onDeleteArtwork?()
        }
    }

    func setImage(_ image: NSImage?, animated: Bool = false) {
        if animated && imageView.image !== image && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            imageView.layer?.add(fade, forKey: "headerArtworkFade")
        }
        imageView.image = image
    }

    func clearSelection() {
        isSelected = false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageAlignment = .alignCenter
        imageView.imageScaling = .scaleProportionallyDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        imageWidthConstraint = imageView.widthAnchor.constraint(equalToConstant: Self.boxSide - 8)
        imageHeightConstraint = imageView.heightAnchor.constraint(equalToConstant: Self.boxSide - 8)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageWidthConstraint,
            imageHeightConstraint,
        ])

        // Border-only animated selection ring surrounding the artwork (outer -> inner settle on click).
        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 10
        selectionBorderView.layer?.borderWidth = 3.0
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)
        NSLayoutConstraint.activate([
            selectionBorderView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor, constant: -4),
            selectionBorderView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 4),
            selectionBorderView.topAnchor.constraint(equalTo: imageView.topAnchor, constant: -4),
            selectionBorderView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 4),
        ])

        dragHighlightRing.translatesAutoresizingMaskIntoConstraints = false
        dragHighlightRing.wantsLayer = true
        dragHighlightRing.alphaValue = 0
        dragHighlightRing.layer?.cornerRadius = 10
        dragHighlightRing.layer?.borderWidth = 2.5
        dragHighlightRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        dragHighlightRing.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        addSubview(dragHighlightRing)
        NSLayoutConstraint.activate([
            dragHighlightRing.topAnchor.constraint(equalTo: topAnchor),
            dragHighlightRing.bottomAnchor.constraint(equalTo: bottomAnchor),
            dragHighlightRing.leadingAnchor.constraint(equalTo: leadingAnchor),
            dragHighlightRing.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setImage(_ image: NSImage?, isPlaceholder: Bool, animated: Bool = false) {
        let changed = (lastIsPlaceholder != isPlaceholder) || (lastImage !== image)
        lastImage = image
        lastIsPlaceholder = isPlaceholder
        if isPlaceholder || image == nil {
            isSelected = false
        }
        if animated && changed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            layer?.add(fade, forKey: "dropArtworkCrossfade")
        }
        imageView.layer?.backgroundColor = isPlaceholder ? NSColor.quaternaryLabelColor.cgColor : NSColor.clear.cgColor
        imageView.image = image
        updateImageConstraints()
    }

    override func layout() {
        super.layout()
        updateImageConstraints()
    }

    private func updateImageConstraints() {
        let rawSide = min(bounds.width, bounds.height) > 0 ? min(bounds.width, bounds.height) : Self.boxSide
        let containerSide = max(40, rawSide - 8)
        guard let image = lastImage, !lastIsPlaceholder else {
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = containerSide
            imageHeightConstraint.constant = containerSide
            return
        }
        let naturalSize = Self.naturalPointSize(of: image)
        if naturalSize.width > 0, naturalSize.height > 0,
           naturalSize.width < containerSide, naturalSize.height < containerSide {
            imageView.imageScaling = .scaleNone
            imageWidthConstraint.constant = naturalSize.width
            imageHeightConstraint.constant = naturalSize.height
        } else if naturalSize.width > 0, naturalSize.height > 0 {
            let scale = min(containerSide / naturalSize.width, containerSide / naturalSize.height)
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = (naturalSize.width * scale).rounded()
            imageHeightConstraint.constant = (naturalSize.height * scale).rounded()
        } else {
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = containerSide
            imageHeightConstraint.constant = containerSide
        }
    }

    private static func naturalPointSize(of image: NSImage) -> NSSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return NSSize(width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))
        }
        return image.size
    }

    private func animateSelectionRing(selected: Bool) {
        layoutSubtreeIfNeeded()
        Self.animateSelectionBorder(selectionBorderView, selected: selected)
    }

    static func animateSelectionBorder(_ borderView: NSView, selected: Bool) {
        borderView.layoutSubtreeIfNeeded()
        borderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        guard let layer = borderView.layer else { return }
        layer.removeAllAnimations()
        if selected {
            let bounds = borderView.bounds
            let cx = bounds.midX
            let cy = bounds.midY
            var outerTransform = CATransform3DMakeTranslation(cx, cy, 0)
            outerTransform = CATransform3DScale(outerTransform, 1.075, 1.075, 1)
            outerTransform = CATransform3DTranslate(outerTransform, -cx, -cy, 0)

            let timing = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            let scaleAnim = CABasicAnimation(keyPath: "transform")
            scaleAnim.fromValue = NSValue(caTransform3D: outerTransform)
            scaleAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            scaleAnim.duration = 0.26
            scaleAnim.timingFunction = timing

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.0
            fadeAnim.toValue = 1.0
            fadeAnim.duration = 0.22
            fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

            borderView.alphaValue = 1
            layer.transform = CATransform3DIdentity
            layer.add(scaleAnim, forKey: "outerToInnerBorder")
            layer.add(fadeAnim, forKey: "borderFadeIn")
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                borderView.animator().alphaValue = 0
            }
        }
    }

    func setDropHighlighted(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dragHighlightRing.animator().alphaValue = highlighted ? 1 : 0
        }
    }

    static func droppedImageData(from pasteboard: NSPasteboard) -> Data? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                let ext = url.pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "bmp", "gif"].contains(ext),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
                if #available(macOS 11, *),
                   let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                   type.conforms(to: .image),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
            }
        }
        return pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
    }

    static func acceptsDrag(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                let ext = url.pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "bmp", "gif"].contains(ext) {
                    return true
                }
                if #available(macOS 11, *),
                   let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                   type.conforms(to: .image) {
                    return true
                }
            }
        }
        return pb.availableType(from: [.png, .tiff]) != nil
    }
}

/// Encodes an image to JPEG (max 600 px) and stores it in `artworkFolder` under its SHA-1 key, returning the key.
enum MetadataArtworkSaver {
    static func saveCustomArtwork(_ data: Data, into artworkFolder: URL) -> String? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }

        let jpegData = out as Data
        let digest = Insecure.SHA1.hash(data: jpegData)
        let key = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
        let fileURL = artworkFolder.appendingPathComponent("\(key).jpg")
        do {
            try jpegData.write(to: fileURL, options: .atomic)
            return key
        } catch {
            return nil
        }
    }
}
#endif
