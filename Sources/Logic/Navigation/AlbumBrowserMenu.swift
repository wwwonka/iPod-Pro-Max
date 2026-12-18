import Foundation

/// Platform-neutral specification of the Apple Music-style filter/sort/view options menu of the cover grids.
public enum AlbumBrowserMenu {
    public enum Choice: Equatable, Sendable {
        case showAll
        case onlyFavorites
        case trackColumn(Int)
        case collection(CollectionOptions.Key)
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

    public static func artistFavoriteLabel(_ marked: Bool) -> String { marked ? "Undo Favorite" : "Favorite" }

    /// Accessibility label of the button that opens the menu.
    public static let buttonLabel = "Filter and Sort"
    public static let buttonSymbol = "line.3.horizontal.decrease"
    public static let chevronSymbol = "chevron.down"

    public static let coverSizePresets: [(title: String, size: Double)] = [
        ("Small 128", 128),
        ("Medium 160", 160),
        ("Large 224", 224),
        ("Extra Large 280", 280),
    ]

    public static func trackItems(kind: TrackListKind, favoritesOnly: Bool, sort: TrackListSort,
                                  visible: Set<Int>) -> [Item] {
        let keys = trackColumns.indices.compactMap { index -> Item? in
            guard visible.contains(index), trackColumns[index].sortKind != nil else { return nil }
            return Item(title: trackColumns[index].menuTitle, choice: .trackColumn(index), checked: sort.column == index)
        }
        let directions: [Item] = [
            .separator,
            Item(title: "Ascending", choice: .ascending, checked: sort.ascending, enabled: sort.isSorted),
            Item(title: "Descending", choice: .descending, checked: !sort.ascending, enabled: sort.isSorted)
        ]
        let filters: [Item] = kind == .favorites
            ? [Item(title: "All Favorites", choice: .showAll, checked: true)]
            : [Item(title: "All Songs", choice: .showAll, checked: !favoritesOnly),
               Item(title: "Only Favorites", choice: .onlyFavorites, checked: favoritesOnly)]
        return filters + [.separator, Item(title: "Sort Options", children: keys + directions)]
    }

    public static func browseItems(allTitle: String, options: AlbumBrowserOptions) -> [Item] {
        let keys: [AlbumSortKey] = [.title, .genre, .year, .rating]
        let sort = keys.map { key in
            Item(title: key == .rating ? "Rating" : key.menuTitle, choice: .primary(key), checked: options.primary == key)
        }
        return [
            Item(title: allTitle, choice: .showAll, checked: !options.favoritesOnly),
            Item(title: "Only Favorites", choice: .onlyFavorites, checked: options.favoritesOnly),
            .separator,
            Item(title: "Sort Options", children: sort + directions(options))
        ]
    }

    private static func directions(_ options: AlbumBrowserOptions) -> [Item] {
        [.separator,
         Item(title: AlbumSortDirection.ascending.menuTitle, choice: .ascending, checked: options.direction == .ascending),
         Item(title: AlbumSortDirection.descending.menuTitle, choice: .descending, checked: options.direction == .descending)]
    }

    public static func items(kind: PageLayout.GridKind = .albums, options: AlbumBrowserOptions,
                             coverSize: Double) -> [Item] {
        let keys = AlbumSortKey.keys(for: kind)
        var sortChildren: [Item] = keys.map { key in
            Item(title: key.menuTitle, choice: .primary(key), checked: options.primary == key)
        }
        // The library order never ties, so it is not offered as a tie-breaker.
        let secondaryKeys = keys.filter { $0 != .order }
        if secondaryKeys.count > 1 {
            sortChildren.append(.separator)
            sortChildren.append(contentsOf: secondaryKeys.map { key in
                // The library order never ties: under it a second key would change nothing.
                let usable = options.primary != key && options.primary != .order
                return Item(
                    title: key.menuTitle,
                    choice: .secondary(key),
                    checked: usable && options.secondary == key,
                    enabled: usable
                )
            })
        }
        sortChildren += directions(options)

        let coverItems = coverSizePresets.map { preset in
            Item(title: preset.title, choice: .coverSize(preset.size), checked: abs(coverSize - preset.size) < 0.5)
        }

        let filters: [Item] = switch kind {
        case .albums:
            [Item(title: "All Albums", choice: .showAll, checked: !options.favoritesOnly),
             Item(title: "Only Favorites", choice: .onlyFavorites, checked: options.favoritesOnly),
             .separator]
        case .playlists:
            [Item(title: "All Playlists", choice: .showAll, checked: true), .separator]
        case .games:
            []
        }
        return filters + [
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
        case .showAll:
            options.favoritesOnly = false
        case .onlyFavorites:
            options.favoritesOnly = true
        case .primary(let key):
            options.primary = key
            if options.secondary == key { options.secondary = nil }
        case .secondary(let key):
            guard key != options.primary, options.primary != .order else { return false }
            options.secondary = key
        case .ascending:
            options.direction = .ascending
        case .descending:
            options.direction = .descending
        case .coverSize, .trackColumn, .collection:
            return false
        }
        return options != before
    }
}
