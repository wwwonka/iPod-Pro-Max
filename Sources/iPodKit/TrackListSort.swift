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
        /// A date; missing dates sort first.
        case date
    }

    /// The sorted column's index, nil for the list's own order.
    public private(set) var column: Int?
    public private(set) var ascending = true
    public init() {}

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
    public func sorted<Row>(_ rows: [Row], kind: Kind, text: (Row) -> String, date: (Row) -> Date? = { _ in nil }) -> [Row] {
        guard column != nil else { return rows }
        let forward = ascending
        return rows.enumerated().sorted { a, b in
            let order: ComparisonResult
            switch kind {
            case .date:
                let l = date(a.element) ?? .distantPast, r = date(b.element) ?? .distantPast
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
