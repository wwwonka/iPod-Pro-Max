/// Selection shared by album and game grids, including a menu's temporary selection.
public struct AlbumSelection {
    public private(set) var ids: Set<String> = []
    public private(set) var contextMenuOpen = false
    private var anchor: String?
    private var intent = false
    private var temporaryContextSelection = false

    public init() {}

    public func showsRing(selectsOnClick: Bool) -> Bool {
        intent || selectsOnClick || ids.count > 1 || contextMenuOpen
    }

    public mutating func retain(_ valid: Set<String>) { ids.formIntersection(valid) }

    public mutating func activate(_ id: String) {
        anchor = id
        if !intent { ids = [id] }
    }

    /// Clears the single-item highlight used to open a page, without changing an explicit selection.
    @discardableResult public mutating func clearTransientActivation() -> Bool {
        guard !intent else { return false }
        let changed = !ids.isEmpty
        ids = []
        anchor = nil
        return changed
    }

    public mutating func toggle(_ id: String) {
        intent = true
        anchor = id
        if !ids.insert(id).inserted { ids.remove(id) }
    }

    /// Returns whether the rings need refreshing, including the first explicit selection.
    @discardableResult public mutating func set(_ selected: Set<String>) -> Bool {
        let changed = ids != selected || !intent
        intent = true
        ids = selected
        return changed
    }

    public mutating func extend(to id: String, in ordered: [String]) {
        intent = true
        ids = AlbumSelectionRules.range(in: ordered, from: anchor, to: id, addingTo: ids)
        if anchor == nil { anchor = id }
    }

    @discardableResult public mutating func prepareMenu(at id: String?) -> Bool {
        temporaryContextSelection = id.map { !(ids.count > 1 && ids.contains($0)) } ?? false
        if temporaryContextSelection, let id { return set([id]) }
        return false
    }

    public mutating func openMenu() { contextMenuOpen = true }
    public mutating func refuseMenu() { temporaryContextSelection = false }

    /// A menu on one album clears its temporary ring; a menu on a group keeps the group.
    @discardableResult public mutating func closeMenu() -> Bool {
        guard contextMenuOpen || temporaryContextSelection else { return false }
        contextMenuOpen = false
        if temporaryContextSelection {
            temporaryContextSelection = false
            intent = false
            ids = []
        }
        return true
    }
}
