#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// The card of a song's row, and its controls in `text`: they travel together, AppKit only lays out
/// their outer cell. A tint on every other row, a highlight under the pointer, the selection colour on
/// selected ones. Layers rather than `draw(_:)`, so a page full of new rows costs no CPU drawing.
@MainActor final class SongCard: NSView {
    let text = NSView()
    var isCard = false { didSet { if isCard != oldValue { syncCard() } } }
    var hovered = false { didSet { if hovered != oldValue { syncHover(animated: window != nil) } } }
    var selected = false { didSet { if selected != oldValue { syncHover(animated: false); syncCard() } } }
    var emphasized = false { didSet { if emphasized != oldValue { syncCard() } } }
    var joinsAbove = false { didSet { if joinsAbove != oldValue { syncCard() } } }
    var joinsBelow = false { didSet { if joinsBelow != oldValue { syncCard() } } }
    var cornerRadius: CGFloat = PageMetrics.cardRadius { didSet { if cornerRadius != oldValue { syncCard(); syncHover(animated: false) } } }
    /// Where the card sits in a row this wide: from its left edge to its right one.
    private let span: (CGFloat) -> (left: CGFloat, right: CGFloat)
    /// The row's cut-out; the tinted card is the layer inside it.
    private let cardLayer = CALayer()
    private let hoverLayer = CALayer()

    init(span: @escaping (CGFloat) -> (left: CGFloat, right: CGFloat)) {
        self.span = span
        super.init(frame: .zero)
        wantsLayer = true
        hoverLayer.opacity = 0
        layer?.addSublayer(cardLayer)
        layer?.addSublayer(hoverLayer)
        text.wantsLayer = true
        addSubview(text)
    }
    required init?(coder: NSCoder) { fatalError() }

    var cardRect: NSRect {
        let (left, right) = span(bounds.width)
        return right > left ? NSRect(x: left, y: 0, width: right - left, height: bounds.height) : .zero
    }
    override func layout() {
        super.layout()
        text.frame = bounds
        syncCard()
        syncHover(animated: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncCard()
        syncHover(animated: false)
    }

    /// A selected card next to another selected one runs past the row, which cuts it: no rounded
    /// corners between them.
    private func syncCard() {
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        let color = selected ? trackSelectionColor(emphasized: emphasized) : .labelColor.withAlphaComponent(isCard ? 0.035 : 0)
        let fill = color.cgColor
        NSAppearance.current = saved

        var rect = cardRect
        if selected, joinsAbove { rect.size.height += cornerRadius }
        if selected, joinsBelow { rect.origin.y -= cornerRadius; rect.size.height += cornerRadius }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let card = cardLayer.sublayers?.first ?? {
            let card = CALayer()
            cardLayer.addSublayer(card)
            cardLayer.masksToBounds = true
            return card
        }()
        cardLayer.frame = bounds
        card.frame = rect
        card.cornerRadius = cornerRadius
        if #available(macOS 10.15, *) { card.cornerCurve = .continuous }
        card.backgroundColor = fill
        CATransaction.commit()
    }

    private func syncHover(animated: Bool) {
        let saved = NSAppearance.current
        NSAppearance.current = effectiveAppearance
        let bgColor = NSColor.labelColor.withAlphaComponent(0.085).cgColor
        NSAppearance.current = saved

        let targetOpacity: Float = (hovered && !selected) ? 1 : 0
        let current = hoverLayer.presentation()?.opacity ?? hoverLayer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverLayer.frame = cardRect
        hoverLayer.cornerRadius = cornerRadius
        if #available(macOS 10.15, *) { hoverLayer.cornerCurve = .continuous }
        hoverLayer.backgroundColor = bgColor
        hoverLayer.opacity = targetOpacity
        CATransaction.commit()
        guard animated, abs(current - targetOpacity) > 0.001,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current
        fade.toValue = targetOpacity
        fade.duration = targetOpacity > 0 ? 0.07 : 0.13
        fade.timingFunction = CAMediaTimingFunction(name: targetOpacity > 0 ? .easeOut : .easeInEaseOut)
        hoverLayer.add(fade, forKey: "hoverFade")
    }
}
#endif
