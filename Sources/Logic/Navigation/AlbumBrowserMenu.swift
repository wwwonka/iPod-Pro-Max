import Foundation

/// Platform-neutral specification of the Apple Music-style Albums filter/sort/view options menu.
public enum AlbumBrowserMenu {
    public enum Choice: Equatable, Sendable {
        case allAlbums
        case onlyFavorites
        case primary(AlbumSortKey)
        case secondary(AlbumSortKey)
        case ascending
        case descending
        case coverSize(Double)
    }

    public struct Item: Equatable, Sendable {
        public var title: String
        public var choice: Choice?
        public var checked: Bool
        public var enabled: Bool
        public var isSeparator: Bool
        public var children: [Item]

        public init(
            title: String,
            choice: Choice? = nil,
            checked: Bool = false,
            enabled: Bool = true,
            isSeparator: Bool = false,
            children: [Item] = []
        ) {
            self.title = title
            self.choice = choice
            self.checked = checked
            self.enabled = enabled
            self.isSeparator = isSeparator
            self.children = children
        }

        public static var separator: Item { Item(title: "", isSeparator: true) }
    }

    public static let buttonSymbol = "line.3.horizontal.decrease"
    public static let chevronSymbol = "chevron.down"
    public static let headerTitle = "Albums"

    public static let coverSizePresets: [(title: String, size: Double)] = [
        ("Small 128", 128),
        ("Medium 160", 160),
        ("Large 224", 224),
        ("Extra Large 280", 280),
    ]

    public static func items(options: AlbumBrowserOptions, coverSize: Double) -> [Item] {
        var sortChildren: [Item] = AlbumSortKey.allCases.map { key in
            Item(title: key.menuTitle, choice: .primary(key), checked: options.primary == key)
        }
        sortChildren.append(.separator)
        sortChildren.append(contentsOf: AlbumSortKey.allCases.map { key in
            let sameAsPrimary = options.primary == key
            return Item(
                title: key.menuTitle,
                choice: .secondary(key),
                checked: !sameAsPrimary && options.secondary == key,
                enabled: !sameAsPrimary
            )
        })
        sortChildren.append(.separator)
        sortChildren.append(Item(title: AlbumSortDirection.ascending.menuTitle, choice: .ascending, checked: options.direction == .ascending))
        sortChildren.append(Item(title: AlbumSortDirection.descending.menuTitle, choice: .descending, checked: options.direction == .descending))

        let coverItems = coverSizePresets.map { preset in
            Item(title: preset.title, choice: .coverSize(preset.size), checked: abs(coverSize - preset.size) < 0.5)
        }

        return [
            Item(title: "All Albums", choice: .allAlbums, checked: !options.favoritesOnly),
            Item(title: "Only Favorites", choice: .onlyFavorites, checked: options.favoritesOnly),
            .separator,
            Item(title: "Sort Options", children: sortChildren),
            Item(title: "Show View Options", children: [
                Item(title: "Cover Size", children: coverItems),
            ]),
        ]
    }

    /// Applies a menu choice to `options`. Returns `true` if `options` changed (cover size is handled separately).
    @discardableResult
    public static func apply(_ choice: Choice, to options: inout AlbumBrowserOptions) -> Bool {
        let before = options
        switch choice {
        case .allAlbums:
            options.favoritesOnly = false
        case .onlyFavorites:
            options.favoritesOnly = true
        case .primary(let key):
            options.primary = key
            if options.secondary == key { options.secondary = nil }
        case .secondary(let key):
            guard key != options.primary else { return false }
            options.secondary = key
        case .ascending:
            options.direction = .ascending
        case .descending:
            options.direction = .descending
        case .coverSize:
            return false
        }
        return options != before
    }
}
