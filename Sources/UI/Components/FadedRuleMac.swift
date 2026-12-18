#if canImport(AppKitBackend)
import AppKit

/// A hairline that fades out at both ends instead of stopping square.
final class FadedRule: NSView {
    static let locations: [NSNumber] = [0, 0.22, 0.78, 1]

    static func colors(dark: Bool) -> [NSColor] {
        let color = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.10 : 0.08)
        let clear = color.withAlphaComponent(0)
        return [clear, color, color, clear]
    }

    static func vertical(dark: Bool) -> NSGradient? {
        NSGradient(colors: colors(dark: dark), atLocations: locations.map { CGFloat($0.doubleValue) }, colorSpace: .deviceRGB)
    }

    private let gradient = CAGradientLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = Self.locations
        layer?.addSublayer(gradient)
        updateColors()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        gradient.colors = Self.colors(dark: dark).map(\.cgColor)
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}
#endif
