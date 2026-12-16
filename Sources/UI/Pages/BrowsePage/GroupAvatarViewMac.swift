#if canImport(AppKitBackend)
import AppKit
import Foundation

extension GroupList {
    /// True aspect-fill circle avatar: either cropped photo, gray mic disc, or stand mic for the all-items entry.
    final class GroupAvatarView: ImageDropView {
        private static let allSymbol = systemSymbol("microphone.dynamic.on.stand", pointSize: 20)
        private static let fallbackSymbol = systemSymbol("mic", pointSize: 14)

        private let photoLayer = CALayer()
        private let glyph = NSImageView()
        private var isAll = false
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
            glyph.image = Self.fallbackSymbol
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

        func showAllEntry() {
            isAll = true
            hasImage = false
            CATransaction.begin(); CATransaction.setDisableActions(true)
            photoLayer.contents = nil
            CATransaction.commit()
            glyph.image = Self.allSymbol
            glyph.isHidden = false
            updateAppearance()
        }

        func showPhoto(_ image: NSImage?, fade: Bool = false) {
            if fade { ImageDrop.crossfade(photoLayer) }
            isAll = false
            let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            hasImage = (cg != nil)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            photoLayer.contentsScale = window?.backingScaleFactor ?? 2
            photoLayer.contents = cg
            CATransaction.commit()
            if cg != nil {
                glyph.isHidden = true
            } else {
                glyph.image = Self.fallbackSymbol
                glyph.isHidden = false
            }
            updateAppearance()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateAppearance()
        }

        private func updateAppearance() {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if isAll || hasImage {
                layer?.backgroundColor = nil
            } else {
                layer?.backgroundColor = AlbumArtwork.placeholderBackgroundColor(dark: dark).cgColor
            }
            CATransaction.commit()
            if isAll {
                glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
            } else if !hasImage {
                glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : AlbumArtwork.placeholderGlyphColor(dark: dark)
            }
        }
    }
}
#endif
