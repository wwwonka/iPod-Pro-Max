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

/// Compact `line.3.horizontal.decrease` + `chevron.down` button of a section's controls.
@MainActor
final class AlbumFilterButtonMac: SectionBarButtonMac {
    var options = AlbumBrowserOptions() { didSet { updateTint() } }
    var trackItems: (() -> [AlbumBrowserMenu.Item])?
    var browseTitle: String?
    var coverSize: Double = 160
    var kind: PageLayout.GridKind = .albums
    var onChoice: (AlbumBrowserMenu.Choice) -> Void = { _ in }

    let iconView = NSImageView()
    let chevronView = NSImageView()
    private let menuTarget = AlbumFilterMenuTarget { _ in }

    init() {
        super.init(width: SectionControlsStyle.menuWidth)
        iconView.image = systemSymbol(AlbumBrowserMenu.buttonSymbol, description: AlbumBrowserMenu.buttonLabel, pointSize: SectionControlsStyle.menuSymbolSize)
        iconView.imageScaling = .scaleNone
        addSubview(iconView)

        chevronView.image = systemSymbol(AlbumBrowserMenu.chevronSymbol, description: nil, pointSize: SectionControlsStyle.chevronSymbolSize, weight: .semibold)
        chevronView.imageScaling = .scaleNone
        addSubview(chevronView)

        setAccessibilityLabel(AlbumBrowserMenu.buttonLabel)
        target = self
        action = #selector(openMenu)
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        iconView.frame = SectionControlsStyle.menuIcon
        chevronView.frame = SectionControlsStyle.menuChevron
    }

    override func updateTint() {
        let tint: NSColor = options.favoritesOnly ? .controlAccentColor : (hovered ? .labelColor : .secondaryLabelColor)
        iconView.contentTintColor = tint
        chevronView.contentTintColor = tint
    }

    @objc private func openMenu() {
        menuTarget.onChoice = onChoice
        let menu = trackItems.map { menuTarget.buildMenu($0()) }
            ?? browseTitle.map { menuTarget.buildMenu(AlbumBrowserMenu.browseItems(allTitle: $0, options: options)) }
            ?? menuTarget.buildMenu(kind: kind, options: options, coverSize: coverSize)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }
}
#endif
