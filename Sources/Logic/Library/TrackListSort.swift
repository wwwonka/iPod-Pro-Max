import Foundation

/// A song list's sort, platform-neutral: which column, which direction, what a header click does,
/// how each kind of column compares, and which rows stay selected across a reload. The native
/// table (AppKit, GTK, WinUI) only shows the rows it gets, by index, and forwards header clicks.
public struct TrackListSort: Equatable, Sendable {
    /// How a column's values compare.
    public enum Kind: Sendable {
        /// Text in Finder order ("Track 2" before "Track 10").
        case text
        /// "m:ss" or "h:mm:ss".
        case duration
        /// A number; missing ones are 0 and sort first.
        case number
        /// A date; missing dates sort first.
        case date
    }

    /// The sorted column's index, nil for the list's own order.
    public private(set) var column: Int?
    public private(set) var ascending = true
    public init() {}

    public mutating func choose(column: Int?, ascending: Bool) {
        self.column = column
        self.ascending = column == nil || ascending
    }

    public mutating func apply(_ choice: AlbumBrowserMenu.Choice) {
        switch choice {
        case .trackColumn(let index): choose(column: index, ascending: ascending)
        case .ascending, .descending: choose(column: column, ascending: choice == .ascending)
        default: break
        }
    }

    /// A click on column `index`'s header: sort ascending, then descending, then (in a playlist,
    /// which has its own order) back to the list's order; elsewhere, ascending again.
    public mutating func clickHeader(_ index: Int, inPlaylist: Bool) {
        guard column == index else { column = index; ascending = true; return }
        if ascending { ascending = false }
        else if inPlaylist { reset() }
        else { ascending = true }
    }
    public mutating func reset() { column = nil; ascending = true }
    public var isSorted: Bool { column != nil }

    /// A column header's title, with the direction arrow on the sorted one.
    public func title(_ base: String, column index: Int) -> String {
        index == column ? base + (ascending ? " ↑" : " ↓") : base
    }

    /// `rows` sorted on the current column; equal values keep their list order. Unsorted: as is.
    /// Runs off the main thread for large lists.
    public func sorted<Row>(_ rows: [Row], kind: Kind, text: (Row) -> String, date: (Row) -> Date? = { _ in nil },
                            number: (Row) -> Int = { _ in 0 }) -> [Row] {
        guard column != nil else { return rows }
        let forward = ascending
        return rows.enumerated().sorted { a, b in
            let order: ComparisonResult
            switch kind {
            case .date:
                let l = date(a.element) ?? .distantPast, r = date(b.element) ?? .distantPast
                order = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case .number:
                let l = number(a.element), r = number(b.element)
                order = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case .duration:
                let l = Self.seconds(text(a.element)), r = Self.seconds(text(b.element))
                order = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case .text:
                order = text(a.element).localizedStandardCompare(text(b.element))
            }
            if order == .orderedSame { return a.offset < b.offset }
            return forward ? order == .orderedAscending : order == .orderedDescending
        }.map(\.element)
    }

    /// The positions in `rows` of the IDs that were selected before a reload.
    public static func reselect<Row>(_ selected: Set<String>, in rows: [Row], id: (Row) -> String) -> [Int] {
        guard !selected.isEmpty else { return [] }
        return rows.indices.filter { selected.contains(id(rows[$0])) }
    }

    static func seconds(_ value: String) -> Int {
        value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }
}

/// Which list view is showing tracks, so each list picks appropriate default columns and
/// remembers user column toggles independently.
public enum TrackListKind: String, CaseIterable, Sendable {
    case allSongs
    case recentMusic
    case favorites
    case playlist
    case album
    case podcasts
    case recentPodcasts
    case audiobooks
    case videos
    case tvShows
    case ipod

    public var showsListControls: Bool {
        self == .allSongs || self == .recentMusic || self == .favorites
    }

    /// Podcasts and the iPod rows don't carry the optional fields yet, so their lists never offer them.
    public var supportsOptionalColumns: Bool {
        switch self {
        case .podcasts, .recentPodcasts, .ipod: false
        default: true
        }
    }

    /// Column identifiers hidden by default for this list kind. `"title"` is never hidden.
    public var defaultHiddenColumns: Set<String> { hiddenStandardColumns.union(TrackListColumns.optional) }

    private var hiddenStandardColumns: Set<String> {
        switch self {
        case .allSongs, .favorites, .ipod:
            return ["number", "dateAdded"]
        case .recentMusic:
            return ["number", "year"]
        case .playlist, .audiobooks:
            return ["year", "dateAdded"]
        case .album:
            return ["artist", "album", "year", "dateAdded"]
        case .podcasts:
            return ["artist", "album", "year"]
        case .recentPodcasts:
            return ["number", "artist", "year"]
        case .videos:
            return ["number", "album", "dateAdded"]
        case .tvShows:
            return ["artist", "dateAdded"]
        }
    }
}

/// Resolves visible/hidden columns per `TrackListKind`, keeping `"title"` locked visible, and
/// the columns' order: `"sync"` stays first, `"status"` and `"favorite"` stay last.
public enum TrackListColumns {
    /// Saved settings can't tell a column the user kept from one they never heard of, so these are
    /// hidden unless `shown` (`PortableSettings.shownTrackColumnsByList`) names them.
    static let optional = Set(trackColumns.filter(\.optional).map(\.id))

    /// The optional columns this list kind can actually fill.
    public static func availableOptional(for kind: TrackListKind) -> Set<String> {
        kind.supportsOptionalColumns ? optional : []
    }

    /// Whether `kind` can show `id`; optional columns are refused where rows don't carry them.
    public static func isAvailable(_ id: String, for kind: TrackListKind) -> Bool {
        kind.supportsOptionalColumns || !optional.contains(id)
    }

    public static func hiddenColumns(
        for kind: TrackListKind,
        overrides: [String: [String]],
        legacyHidden: [String]? = nil,
        shown: [String: [String]] = [:]
    ) -> Set<String> {
        let raw: Set<String>
        if let listOverride = overrides[kind.rawValue] {
            raw = Set(listOverride)
        } else if kind == .allSongs, let legacyHidden {
            raw = Set(legacyHidden)
        } else {
            raw = kind.defaultHiddenColumns
        }
        let visibleOptional = optional
            .intersection(shown[kind.rawValue] ?? [])
            .intersection(availableOptional(for: kind))
        return raw.union(optional).subtracting(visibleOptional).subtracting(["title"])
    }

    /// Every known column in display order, hidden ones included.
    public static func order(saved: [String]?) -> [String] {
        let known = Set(movableColumns)
        return ["sync"] + normalizedOrder(saved).filter(known.contains) + ["status", "favorite"]
    }

    /// The order to save once `id` is placed just left of `anchor` (last when nil), whatever
    /// hidden columns lie between. At the edges it stops inside the fixed columns. Nil when either can't be used.
    static func order(saved: [String]?, inserting id: String, before anchor: String?) -> [String]? {
        var order = normalizedOrder(saved)
        guard movableColumns.contains(id), anchor == nil || trackColumns.contains(where: { $0.id == anchor }) else { return nil }
        guard id != anchor else { return order }
        order.removeAll { $0 == id }
        let index = anchor == "sync" ? 0 : order.firstIndex { $0 == anchor } ?? order.endIndex
        order.insert(id, at: index)
        return order
    }

    /// The columns with a header title; the others are fixed at the edges and never saved.
    private static let movableColumns = trackColumns.filter { $0.sortKind != nil }.map(\.id)

    /// The movable columns of `saved`, each once, with the missing ones back beside their default
    /// neighbor. Columns only another version of the app knows keep their place.
    private static func normalizedOrder(_ saved: [String]?) -> [String] {
        var seen = Set(trackColumns.filter { $0.sortKind == nil }.map(\.id))
        var order = (saved ?? []).filter { seen.insert($0).inserted }
        var next = 0
        for id in movableColumns {
            if let index = order.firstIndex(of: id) {
                next = index + 1
            } else {
                order.insert(id, at: next)
                next += 1
            }
        }
        return order
    }
}
