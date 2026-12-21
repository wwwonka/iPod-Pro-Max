#if canImport(AppKitBackend)
import AppKit
import Foundation

extension GroupList {
    /// Music groups share the section's symbol. Podcast rows keep their original fallback.
    final class GroupAvatarView: ImageDropView {
        var sectionIcon: String? {
            didSet {
                guard sectionIcon != oldValue else { return }
                glyph.image = systemSymbol(sectionIcon ?? "mic", pointSize: sectionIcon == nil ? 14 : 16)
            }
        }

        private let photoLayer = CALayer()
        private let glyph = NSImageView()
        private var hasImage = false
        var emphasized = false { didSet { if emphasized != oldValue { updateAppearance() } } }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
            if #available(macOS 10.15, *) { layer?.cornerCurve = .circular }
            photoLayer.contentsGravity = .resizeAspectFill
            photoLayer.masksToBounds = true
            if #available(macOS 10.15, *) { photoLayer.cornerCurve = .circular }
            layer?.addSublayer(photoLayer)
            glyph.image = systemSymbol("mic", pointSize: 14)
            glyph.imageScaling = .scaleNone
            glyph.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glyph)
            NSLayoutConstraint.activate([
                glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
                glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            updateAppearance()
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateAppearance()
        }

        override func layout() {
            super.layout()
            let radius = min(bounds.width, bounds.height) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.cornerRadius = radius
            photoLayer.frame = bounds
            photoLayer.cornerRadius = radius
            photoLayer.contentsScale = window?.backingScaleFactor ?? 2
            CATransaction.commit()
        }

        func showPhoto(_ image: NSImage?, fade: Bool = false) {
            if fade { ImageDrop.crossfade(photoLayer) }
            let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            hasImage = (cg != nil)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            photoLayer.contentsScale = window?.backingScaleFactor ?? 2
            photoLayer.contents = cg
            CATransaction.commit()
            glyph.isHidden = hasImage
            updateAppearance()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateAppearance()
        }

        private func updateAppearance() {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if hasImage {
                layer?.backgroundColor = nil
            } else {
                layer?.backgroundColor = AlbumArtwork.placeholderBackgroundColor(dark: dark).cgColor
            }
            CATransaction.commit()
            if !hasImage {
                glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : AlbumArtwork.placeholderGlyphColor(dark: dark)
            }
        }
    }
}
#endif
