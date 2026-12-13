/// A section of the sidebar: a header that collapses it, then its rows.
public struct SidebarSection {
    public var title: String
    public var rows: [Row]

    public struct Row {
        public var title: String
        public var icon: String
        /// nil for placeholders ("No iPod connected", "New Playlist…"): dimmed, not selectable.
        public var item: SidebarItem?
        /// iPods: an eject button at the row's right, as in the Finder.
        public var ejectable = false
        public var isFolder = false
        public var children: [Row] = []
        /// Non-nil for subscribed playlists (`SUB-3`, `SUB-4`).
        public var subscriptionID: String? = nil
        public var sourcePluginID: String? = nil
        public var isSyncing = false
        public var hasError = false
        public var errorTooltip: String? = nil

        public init(title: String, icon: String, item: SidebarItem? = nil, ejectable: Bool = false,
                    isFolder: Bool = false, children: [Row] = [], subscriptionID: String? = nil,
                    sourcePluginID: String? = nil, isSyncing: Bool = false, hasError: Bool = false,
                    errorTooltip: String? = nil) {
            self.title = title
            self.icon = icon
            self.item = item
            self.ejectable = ejectable
            self.isFolder = isFolder
            self.children = children
            self.subscriptionID = subscriptionID
            self.sourcePluginID = sourcePluginID
            self.isSyncing = isSyncing
            self.hasError = hasError
            self.errorTooltip = errorTooltip
        }
    }

    public init(title: String, rows: [Row]) {
        self.title = title
        self.rows = rows
    }
}

/// Applies a persisted `SidebarItem.persistentName` order to a section's rows, keeping any new
/// items at the end and ignoring obsolete identifiers.
public func orderedSidebarRows(_ rows: [SidebarSection.Row], order: [String]?) -> [SidebarSection.Row] {
    guard let order, !order.isEmpty else { return rows }
    var byKey: [String: SidebarSection.Row] = [:]
    var unkeyed: [SidebarSection.Row] = []
    for row in rows {
        if let name = row.item?.persistentName { byKey[name] = row }
        else { unkeyed.append(row) }
    }
    var result: [SidebarSection.Row] = []
    result.reserveCapacity(rows.count)
    for name in order {
        if let row = byKey.removeValue(forKey: name) { result.append(row) }
    }
    for row in rows {
        if let name = row.item?.persistentName, byKey[name] != nil { result.append(row) }
    }
    result.append(contentsOf: unkeyed)
    return result
}
