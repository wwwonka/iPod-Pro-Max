import Foundation

/// Where a section's `Filter` applies: a page of the sidebar, or the album or playlist opened in it.
public enum SectionScope: Hashable, Sendable {
    case page(String)
    case album(String)
    case playlist(String)

    public var isPlaylist: Bool { if case .playlist = self { true } else { false } }
    var isDetail: Bool { if case .page = self { false } else { true } }
}

/// What each section is filtered by: the text of its `Filter` field and, on an album or playlist page,
/// its `Only Favorites` (a grid or Browse view keeps its own with its sort options). Distinct from the
/// window's search, and never saved.
public struct SectionFilter: Equatable, Sendable {
    public static let label = "Filter"
    public static let clearLabel = "Clear Filter"

    private var orders: [SectionScope: CollectionOptions] = [:]

    public func collection(in scope: SectionScope) -> CollectionOptions {
        var options = orders[scope] ?? CollectionOptions()
        options.filterRevision = revision(in: scope)
        options.text = text(in: scope)
        options.favoritesOnly = favoritesOnly(in: scope)
        return options
    }

    mutating func choose(_ choice: AlbumBrowserMenu.Choice, in scope: SectionScope) {
        var options = collection(in: scope)
        options.apply(choice)
        setFavoritesOnly(options.favoritesOnly, in: scope)
        options.text = ""
        options.favoritesOnly = false
        orders[scope] = options.key == .order ? nil : options
    }

    private var resetSequence: UInt64 = 0
    private var allReset: UInt64 = 0
    private var scopeResets: [SectionScope: UInt64] = [:]
    public func revision(in scope: SectionScope) -> UInt64 { max(allReset, scopeResets[scope] ?? 0) }
    public mutating func resetText(in scope: SectionScope) {
        resetSequence &+= 1
        scopeResets[scope] = resetSequence
        texts[scope] = nil
    }

    private var texts: [SectionScope: String] = [:]
    private var favorites: Set<SectionScope> = []

    public init() {}

    /// The text as typed, spaces included.
    public func text(in scope: SectionScope) -> String { texts[scope] ?? "" }
    /// The text to look for: empty when it is only spaces.
    public func query(in scope: SectionScope) -> String { text(in: scope).trimmingCharacters(in: .whitespacesAndNewlines) }
    public func favoritesOnly(in scope: SectionScope) -> Bool { favorites.contains(scope) }

    /// Returns whether anything changed.
    @discardableResult
    public mutating func setText(_ text: String, in scope: SectionScope) -> Bool {
        guard text != self.text(in: scope) else { return false }
        texts[scope] = text.isEmpty ? nil : text
        return true
    }

    @discardableResult
    public mutating func setFavoritesOnly(_ on: Bool, in scope: SectionScope) -> Bool {
        guard on != favoritesOnly(in: scope) else { return false }
        if on { favorites.insert(scope) } else { favorites.remove(scope) }
        return true
    }

    mutating func clear(_ scope: SectionScope) {
        resetText(in: scope)
        favorites.remove(scope)
        orders[scope] = nil
    }

    /// Another page is shown: every section starts unfiltered again.
    public mutating func reset() {
        resetSequence &+= 1
        allReset = resetSequence
        scopeResets = [:]
        orders = [:]
        texts = [:]
        favorites = []
    }

    /// An album page is closed: the grid behind keeps its filter.
    public mutating func resetDetails() {
        let details = Set(texts.keys).union(orders.keys).union(favorites).union(scopeResets.keys).filter { $0.isDetail }
        for scope in details { resetText(in: scope) }
        orders = orders.filter { !$0.key.isDetail }
        texts = texts.filter { !$0.key.isDetail }
        favorites = favorites.filter { !$0.isDetail }
    }
}

/// Shared by navigation and a detail presented above a still-mounted grid.
@MainActor final class SectionFilterStore {
    var value = SectionFilter()
}
