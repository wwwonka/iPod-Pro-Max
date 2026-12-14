#if canImport(AppKitBackend)
import AppKit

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
#endif
