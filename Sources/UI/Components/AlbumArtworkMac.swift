#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme
import iPodKit

/// Sober flat placeholders per session, shared across album grid, detail page and artist avatars.
@MainActor enum AlbumArtwork {
    private static var placeholders: [Bool: NSImage] = [:]

    static func placeholderBackgroundColor(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.11)
             : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.34)
    }

    static func placeholderGlyphColor(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.36)
             : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.32)
    }

    static func drawPlaceholderGlyph(in rect: NSRect, dark: Bool, fraction: CGFloat = 0.56, symbol: String? = nil) {
        let glyph = systemSymbol(symbol ?? SidebarItem.music.icon, pointSize: 210)
        let glyphColor = placeholderGlyphColor(dark: dark)
        let tinted = NSImage(size: glyph?.size ?? NSSize(width: 240, height: 240), flipped: false) { r in
            glyph?.draw(in: r)
            glyphColor.setFill()
            r.fill(using: .sourceIn)
            return true
        }
        let size = tinted.size
        let maxSide = rect.width * fraction
        let scale = min(maxSide / max(size.width, 1), maxSide / max(size.height, 1))
        let w = size.width * scale
        let h = size.height * scale
        // The note leans right and needs a nudge; other symbols (the folder) sit truly centred.
        let opticalOffset = symbol == nil ? -rect.width * 0.022 : 0
        tinted.draw(in: NSRect(x: rect.midX - w / 2 + opticalOffset, y: rect.midY - h / 2, width: w, height: h))
    }

    static func placeholder(dark: Bool) -> NSImage {
        if let image = placeholders[dark] { return image }
        let background = placeholderBackgroundColor(dark: dark)
        let image = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            background.setFill()
            rect.fill()
            drawPlaceholderGlyph(in: rect, dark: dark)
            return true
        }
        image.accessibilityDescription = "Album artwork"
        placeholders[dark] = image
        return image
    }
    static func isPlaceholder(_ image: NSImage?) -> Bool {
        placeholders.values.contains { $0 === image } || symbolPlaceholders.values.contains { $0 === image }
    }
    /// A cover with no artwork showing a given symbol (a folder, a playlist): one image per symbol
    /// and appearance, shared by every view that shows it.
    private static var symbolPlaceholders: [String: NSImage] = [:]
    static func placeholder(symbol: String?, for view: NSView) -> NSImage {
        guard let symbol else { return placeholder(for: view) }
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = symbol + (dark ? ":dark" : ":light")
        if let image = symbolPlaceholders[key] { return image }
        let background = placeholderBackgroundColor(dark: dark)
        let image = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            background.setFill()
            rect.fill()
            drawPlaceholderGlyph(in: rect, dark: dark, fraction: 0.5, symbol: symbol)
            return true
        }
        image.accessibilityDescription = symbol == "folder" ? "Playlist folder" : "Playlist"
        symbolPlaceholders[key] = image
        return image
    }
    static func folderPlaceholder(for view: NSView) -> NSImage { placeholder(symbol: "folder", for: view) }
    static func placeholder(for view: NSView) -> NSImage {
        placeholder(dark: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    private static let placeholderShadowLayerName = "albumPlaceholderShadow"

    static func syncPlaceholderShadow(_ layer: CALayer, opacity: Float, radius: CGFloat, offset: CGSize, cornerRadius: CGFloat) {
        let shadowLayer: CALayer
        if let existing = layer.sublayers?.first(where: { $0.name == placeholderShadowLayerName }) {
            shadowLayer = existing
        } else {
            let created = CALayer()
            created.name = placeholderShadowLayerName
            created.zPosition = -1
            created.masksToBounds = false
            layer.addSublayer(created)
            shadowLayer = created
        }
        shadowLayer.isHidden = false
        shadowLayer.frame = layer.bounds
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = opacity
        shadowLayer.shadowRadius = radius
        shadowLayer.shadowOffset = offset
        shadowLayer.shadowPath = CGPath(roundedRect: shadowLayer.bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        let maskLayer = (shadowLayer.mask as? CAShapeLayer) ?? CAShapeLayer()
        let pad = max(140, ceil(radius * 3 + abs(offset.height) + 32))
        maskLayer.frame = shadowLayer.bounds.insetBy(dx: -pad, dy: -pad)
        maskLayer.fillRule = .evenOdd
        let path = CGMutablePath()
        path.addRect(maskLayer.bounds)
        path.addRoundedRect(
            in: CGRect(x: pad, y: pad, width: shadowLayer.bounds.width, height: shadowLayer.bounds.height),
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius
        )
        maskLayer.path = path
        if shadowLayer.mask !== maskLayer { shadowLayer.mask = maskLayer }
    }

    static func styleShadow(_ layer: CALayer?, expanded: Bool, isPlaceholder: Bool = false) {
        guard let layer else { return }
        let radius = AlbumArtworkStyle.cornerRadius(width: layer.bounds.width)
        let opacity = expanded ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        let shadowRadius = expanded ? AlbumArtworkStyle.detailShadowRadius : AlbumArtworkStyle.gridShadowRadius
        let shadowOffset = CGSize(width: 0, height: expanded ? AlbumArtworkStyle.detailShadowOffset : AlbumArtworkStyle.gridShadowOffset)
        layer.shadowOpacity = opacity
        layer.shadowRadius = shadowRadius
        layer.shadowOffset = shadowOffset
        layer.shadowPath = CGPath(roundedRect: layer.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if isPlaceholder {
            // Keep interior transparent (no black bleed behind translucent glass) while casting
            // the full exterior shadow halo via a cutout-masked sublayer.
            layer.shadowColor = NSColor.clear.cgColor
            syncPlaceholderShadow(layer, opacity: opacity, radius: shadowRadius, offset: shadowOffset, cornerRadius: radius)
        } else {
            layer.shadowColor = NSColor.black.cgColor
            layer.sublayers?.first(where: { $0.name == placeholderShadowLayerName })?.isHidden = true
        }
    }
}
#endif
