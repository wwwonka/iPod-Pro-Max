import AppLogic
import Foundation
import SwiftCrossUI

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

    func buildMenu(options: AlbumBrowserOptions, coverSize: Double) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        populate(menu, with: AlbumBrowserMenu.items(options: options, coverSize: coverSize))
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

/// Compact `line.3.horizontal.decrease` + `chevron.down` button for the Albums frosted bar.
@MainActor
final class AlbumFilterButtonMac: NSButton {
    var options = AlbumBrowserOptions() { didSet { updateTint() } }
    var coverSize: Double = 160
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
        wantsLayer = true
        layer?.cornerRadius = 5
        setButtonType(.momentaryChange)

        iconView.image = systemSymbol(AlbumBrowserMenu.buttonSymbol, description: "Filter and Sort Albums", pointSize: 13)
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
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : hovered ? 0.09 : 0).cgColor
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 4, y: 0, width: 17, height: bounds.height)
        chevronView.frame = NSRect(x: 21, y: 1, width: 10, height: bounds.height)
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
        let menu = menuTarget.buildMenu(options: options, coverSize: coverSize)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 4 : -4), in: self)
    }
}
#endif

/// Cross-platform toolbar control for `.albumFilter` (hidden on macOS where `TranslucentPageHeaderBar` owns it).
struct AlbumFilterButton: View {
    var options: AlbumBrowserOptions
    var onToggleFavorites: () -> Void

    var body: some View {
        #if canImport(AppKitBackend)
        EmptyView()
        #else
        Button(action: onToggleFavorites) {
            Symbol(name: AlbumBrowserMenu.buttonSymbol, size: 20, pointSize: 15,
                   tint: options.favoritesOnly ? .primary : .secondary)
        }
        .buttonStyle(.borderless)
        .titleBarControl()
        #endif
    }
}
