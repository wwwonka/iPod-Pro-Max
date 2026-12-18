import AppLogic
import Foundation
import MacTheme

#if canImport(AppKitBackend)
import AppKit

/// Builds an `NSMenu` from the platform-neutral `AlbumBrowserMenu` specification and routes
/// selected `AlbumBrowserMenu.Choice` values back to a single handler.
@MainActor
final class AlbumFilterMenuTarget: NSObject {
    final class ChoiceBox: NSObject {
        let choice: AlbumBrowserMenu.Choice
        init(_ choice: AlbumBrowserMenu.Choice) { self.choice = choice }
    }

    var onChoice: (AlbumBrowserMenu.Choice) -> Void

    init(onChoice: @escaping (AlbumBrowserMenu.Choice) -> Void) {
        self.onChoice = onChoice
    }

    @objc func selectItem(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ChoiceBox else { return }
        onChoice(box.choice)
    }

    func buildMenu(kind: PageLayout.GridKind, options: AlbumBrowserOptions, coverSize: Double) -> NSMenu {
        buildMenu(AlbumBrowserMenu.items(kind: kind, options: options, coverSize: coverSize))
    }

    func buildMenu(_ items: [AlbumBrowserMenu.Item]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        populate(menu, with: items)
        return menu
    }

    private func populate(_ menu: NSMenu, with items: [AlbumBrowserMenu.Item]) {
        for item in items {
            if item.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let menuItem = NSMenuItem(title: item.title, action: item.choice == nil ? nil : #selector(selectItem(_:)), keyEquivalent: "")
            menuItem.target = item.choice == nil ? nil : self
            menuItem.representedObject = item.choice.map(ChoiceBox.init)
            menuItem.state = item.checked ? .on : .off
            menuItem.isEnabled = item.enabled
            if !item.children.isEmpty {
                let submenu = NSMenu(title: item.title)
                submenu.autoenablesItems = false
                populate(submenu, with: item.children)
                menuItem.submenu = submenu
            }
            menu.addItem(menuItem)
        }
    }
}

/// Compact `line.3.horizontal.decrease` + `chevron.down` button of the grids' frosted bar.
@MainActor
final class AlbumFilterButtonMac: NSButton {
    var options = AlbumBrowserOptions() { didSet { updateTint() } }
    var browseTitle: String?
    var coverSize: Double = 160
    var kind: PageLayout.GridKind = .albums
    var onChoice: (AlbumBrowserMenu.Choice) -> Void = { _ in }

    private let iconView = NSImageView()
    private let chevronView = NSImageView()
    private let menuTarget = AlbumFilterMenuTarget { _ in }
    private var hovered = false
    private var trackingAreaRef: NSTrackingArea?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 34, height: 20))
        isBordered = false
        title = ""
        imagePosition = .noImage
        setButtonType(.momentaryChange)

        iconView.image = systemSymbol(AlbumBrowserMenu.buttonSymbol, description: AlbumBrowserMenu.buttonLabel, pointSize: 13)
        iconView.imageScaling = .scaleNone
        addSubview(iconView)

        chevronView.image = systemSymbol(AlbumBrowserMenu.chevronSymbol, description: nil, pointSize: 8)
        chevronView.imageScaling = .scaleNone
        addSubview(chevronView)

        target = self
        action = #selector(openMenu)
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 34, height: 20) }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isHighlighted ? 0.16 : hovered ? 0.09 : 0
        guard alpha > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(AlbumGridStyle.headerHighlight(in: bounds, panelRadius: CGFloat(floatingPanelRadius)))
        context.setFillColor(NSColor.labelColor.withAlphaComponent(alpha).cgColor)
        context.fillPath()
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 4, y: 0, width: 17, height: bounds.height)
        chevronView.frame = NSRect(x: 21, y: -1, width: 10, height: bounds.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateTint()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateTint()
        needsDisplay = true
    }

    private func updateTint() {
        let tint: NSColor = options.favoritesOnly ? .controlAccentColor : (hovered ? .labelColor : .secondaryLabelColor)
        iconView.contentTintColor = tint
        chevronView.contentTintColor = tint
    }

    @objc private func openMenu() {
        menuTarget.onChoice = onChoice
        let menu = browseTitle.map { menuTarget.buildMenu(AlbumBrowserMenu.browseItems(allTitle: $0, options: options)) }
            ?? menuTarget.buildMenu(kind: kind, options: options, coverSize: coverSize)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }
}
#endif
