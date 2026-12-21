#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import AppLogic

/// The favorite icon of a row, shared by the song lists: outlined and discreet, stronger under
/// the pointer, filled in the accent color for a favorite. A click toggles the favorite and
/// nothing else: the table neither selects the row nor starts a drag from a button.
final class FavoriteButton: NSButton {
    private static var images: [String: NSImage] = [:]
    private var isFavorite: Bool?
    private var rowHovered = false, rowSelected = false
    private var hovered = false
    private var symbol = ""
    private var onToggle: () -> Void = {}
    var emphasized = false { didSet { if emphasized != oldValue { tint() } } }

    init() {
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        setButtonType(.momentaryChange)
        focusRingType = .none
        refusesFirstResponder = true
        target = self
        action = #selector(clicked)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ isFavorite: Bool, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        self.isFavorite = isFavorite
        updateVisibility()
        let name = favoriteSymbol(isFavorite)
        if name != symbol {
            symbol = name
            // One image per icon for every row.
            if Self.images[name] == nil { Self.images[name] = systemSymbol(name, pointSize: 11) }
            image = Self.images[name]
            toolTip = isFavorite ? "Remove from Favorites" : "Add to Favorites"
            setAccessibilityLabel(toolTip)
        }
        tint()
    }

    func clear() {
        isFavorite = nil
        isHidden = true
        onToggle = {}
    }

    func updateContext(hovered: Bool, selected: Bool) {
        rowHovered = hovered
        rowSelected = selected
        updateVisibility()
    }

    private func updateVisibility() {
        isHidden = isFavorite.map { !SongFavorite.isVisible(active: $0, hovered: rowHovered, selected: rowSelected) } ?? true
    }

    private func tint() {
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor
            : isFavorite == true ? .controlAccentColor : (hovered ? .secondaryLabelColor : .tertiaryLabelColor)
        if contentTintColor != color { contentTintColor = color }
    }

    @objc private func clicked() { onToggle() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; tint() }
    override func mouseExited(with event: NSEvent) { hovered = false; tint() }
}
#endif
