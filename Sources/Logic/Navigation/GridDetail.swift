/// A playlist opened from its tile in a grid, and the grid as it was then: Back returns to exactly that.
public struct GridDetail: Equatable, Sendable {
    public struct Origin: Equatable, Sendable {
        public let page: SidebarItem
        /// The folder open in the grid; nil at its top level.
        public let folder: String?
        public let search: String
        public let filter: SectionFilter
    }

    public let playlistID: String
    public let origin: Origin
}
