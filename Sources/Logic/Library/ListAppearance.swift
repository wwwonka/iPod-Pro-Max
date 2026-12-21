import Foundation
import LibraryKit

/// The icon favorites are drawn with, chosen in Settings.
public enum FavoriteIcon: String, CaseIterable {
    case heart, star

    public var title: String { self == .heart ? "Heart" : "Star" }
    /// SF Symbol of a favorite, and of a song that isn't one.
    public var filled: String { rawValue + ".fill" }
    public var outline: String { rawValue }
    /// Plain characters, for rows drawn as one line of text.
    public var filledCharacter: String { self == .heart ? "♥" : "★" }
}

/// What every list view shares: the favorite icon, the visible columns and the favorites being
/// written. Event-driven: the native tables subscribe and refresh only their visible cells, so a
/// change never re-renders the SwiftCrossUI tree or re-indexes the library. Values are read from
/// `settings.json` once per library (by `AppModel`) and written through
/// `PortablePreferences`.
@MainActor
public final class ListAppearance {
    public let didChange = ChangeSignal()

    public private(set) var favoriteArtists: Set<String> = []

    public func toggleArtist(_ name: String) {
        let key = BrowseIndex.artistKey(name)
        guard !key.isEmpty else { return }
        let adding = favoriteArtists.insert(key).inserted
        if !adding { favoriteArtists.remove(key) }
        if let store {
            PortablePreferences.shared.change(in: store) {
                if adding { $0.favoriteArtists.insert(key) } else { $0.favoriteArtists.remove(key) }
            }
        }
        didChange.send()
    }

    public private(set) var favoriteIcon = FavoriteIcon.heart
    /// Identifiers of the hidden columns for the default list (`All Songs`), kept for callers without a kind.
    public var hiddenColumns: Set<String> { hiddenColumns(for: .allSongs) }
    private var hiddenColumnsByList: [TrackListKind: Set<String>] = [:]
    private var widthsByList: [String: [String: Double]] = [:]

    /// As saved, so columns and lists this version doesn't know survive; see `columnOrder(for:)`.
    private var orderByList: [String: [String]] = [:]

    /// Every column in display order, hidden ones included; `hiddenColumns(for:)` tells which show.
    public func columnOrder(for kind: TrackListKind) -> [String] {
        TrackListColumns.order(saved: orderByList[kind.rawValue])
    }

    public func columnWidths(for kind: TrackListKind) -> [String: Double] {
        widthsByList[kind.rawValue] ?? [:]
    }

    public func setColumnWidths(_ widths: [String: Double], for kind: TrackListKind) {
        guard widths != columnWidths(for: kind) else { return }
        widthsByList[kind.rawValue] = widths
        if let store {
            PortablePreferences.shared.change(in: store) { $0.trackColumnWidthsByList[kind.rawValue] = widths }
        }
        didChange.send()
    }

    /// Columns hidden until the user asks for them.
    static let defaultHiddenColumns: Set<String> = TrackListKind.allSongs.defaultHiddenColumns

    public func hiddenColumns(for kind: TrackListKind) -> Set<String> {
        hiddenColumnsByList[kind] ?? kind.defaultHiddenColumns
    }

    /// Favorites clicked but not saved yet: shown at once, dropped when the write ends.
    private var pendingFavorites: [String: Bool] = [:]
    private var favoriteWrites = 0

    private var store: PortableLibraryStore?
    private var loadedStore: URL?
    /// The library's saved choices. Only the first read of a library counts: later ones could be
    /// older than a change still waiting to be written.
    func load(_ settings: PortableSettings?, store: PortableLibraryStore) {
        self.store = store
        guard loadedStore != store.data.url else { return }
        loadedStore = store.data.url
        let icon = FavoriteIcon(rawValue: settings?.favoriteIcon ?? "") ?? .heart
        var loadedByList: [TrackListKind: Set<String>] = [:]
        let overrides = settings?.hiddenTrackColumnsByList ?? [:]
        let shown = settings?.shownTrackColumnsByList ?? [:]
        for kind in TrackListKind.allCases {
            let resolved = TrackListColumns.hiddenColumns(for: kind, overrides: overrides, legacyHidden: settings?.hiddenTrackColumns, shown: shown)
            if overrides[kind.rawValue] != nil || shown[kind.rawValue] != nil || (kind == .allSongs && settings?.hiddenTrackColumns != nil) {
                loadedByList[kind] = resolved
            }
        }
        let artists = settings?.favoriteArtists ?? []
        let widths = settings?.trackColumnWidthsByList ?? [:]
        let order = settings?.trackColumnOrderByList ?? [:]
        guard order != orderByList || widths != widthsByList || artists != favoriteArtists || icon != favoriteIcon || loadedByList != hiddenColumnsByList else { return }
        orderByList = order
        widthsByList = widths
        favoriteArtists = artists
        favoriteIcon = icon
        hiddenColumnsByList = loadedByList
        didChange.send()
    }

    public func setFavoriteIcon(_ icon: FavoriteIcon) {
        guard icon != favoriteIcon else { return }
        favoriteIcon = icon
        if let store { PortablePreferences.shared.change(in: store) { $0.favoriteIcon = icon.rawValue } }
        didChange.send()
    }

    public func setColumn(_ id: String, hidden: Bool, for kind: TrackListKind = .allSongs) {
        guard TrackListColumns.isAvailable(id, for: kind) else { return }
        var current = hiddenColumns(for: kind)
        guard hidden != current.contains(id) else { return }
        if hidden { current.insert(id) } else { current.remove(id) }
        hiddenColumnsByList[kind] = current
        if let store {
            PortablePreferences.shared.change(in: store) { [current] in $0.setHiddenColumns(current, for: kind) }
        }
        didChange.send()
    }

    /// Restore only this list kind's visible columns to their built-in defaults.
    public func restoreDefaultColumns(for kind: TrackListKind) {
        hiddenColumnsByList[kind] = kind.defaultHiddenColumns
        if let store {
            PortablePreferences.shared.change(in: store) { settings in
                settings.hiddenTrackColumnsByList.removeValue(forKey: kind.rawValue)
                settings.shownTrackColumnsByList.removeValue(forKey: kind.rawValue)
                if kind == .allSongs { settings.hiddenTrackColumns = nil }
            }
        }
        didChange.send()
    }

    /// Shows column `id` just left of column `anchor`, or last when nil: one change to the lists and one to the
    /// settings, so neither is ever seen moved but hidden, or shown in its old place. True when it was hidden: a
    /// new column, which reveals itself, rather than one that moves.
    @discardableResult
    public func insertColumn(_ id: String, before anchor: String?, for kind: TrackListKind) -> Bool {
        guard TrackListColumns.isAvailable(id, for: kind),
              let order = TrackListColumns.order(saved: orderByList[kind.rawValue], inserting: id, before: anchor) else { return false }
        var hidden = hiddenColumns(for: kind)
        let shown = hidden.remove(id) != nil
        let moved = TrackListColumns.order(saved: order) != columnOrder(for: kind)
        guard shown || moved else { return false }
        if moved { orderByList[kind.rawValue] = order }
        if shown { hiddenColumnsByList[kind] = hidden }
        if let store {
            PortablePreferences.shared.change(in: store) { [hidden] in
                if moved { $0.trackColumnOrderByList[kind.rawValue] = order }
                if shown { $0.setHiddenColumns(hidden, for: kind) }
            }
        }
        didChange.send()
        return shown
    }

    // MARK: Favorites being written

    public func isFavorite(_ row: TrackRow) -> Bool { pendingFavorites[row.id] ?? row.isFavorite }

    /// Shows the new state right away; `endFavoriteWrite` follows once the library is saved.
    public func beginFavoriteWrite(_ ids: [String], favorite: Bool) {
        favoriteWrites += 1
        for id in ids { pendingFavorites[id] = favorite }
        didChange.send()
    }

    /// After a successful write the reindexed rows carry the state and reload the tables by
    /// themselves; after a failed one the cells go back to what is saved.
    public func endFavoriteWrite(saved: Bool) {
        favoriteWrites = max(0, favoriteWrites - 1)
        guard favoriteWrites == 0, !pendingFavorites.isEmpty else { return }
        pendingFavorites.removeAll()
        if !saved { didChange.send() }
    }
}

private extension PortableSettings {
    /// Optional columns are saved when shown, the others when hidden. Optional columns only another
    /// version knows, and those a list kind can't show, stay as they were saved. All Songs also keeps
    /// the key older versions read.
    mutating func setHiddenColumns(_ hidden: Set<String>, for kind: TrackListKind) {
        let optional = TrackListColumns.optional
        let unavailable = optional.subtracting(TrackListColumns.availableOptional(for: kind))
        let ids = hidden.subtracting(optional).sorted()
        hiddenTrackColumnsByList[kind.rawValue] = ids
        let existing = Set(shownTrackColumnsByList[kind.rawValue] ?? [])
        let shown = existing.subtracting(optional)
            .union(optional.subtracting(hidden))
            .union(existing.intersection(unavailable))
        shownTrackColumnsByList[kind.rawValue] = shown.isEmpty ? nil : shown.sorted()
        if kind == .allSongs { hiddenTrackColumns = ids }
    }
}
