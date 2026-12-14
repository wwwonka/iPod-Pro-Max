#if canImport(AppKitBackend)
import AppKit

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
#endif
