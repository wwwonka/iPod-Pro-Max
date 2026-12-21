public enum TrackTableGeometry {
    /// A row's card keeps `cardMargin` to the list's visible edges: the panel's border takes 1.5 pt of the
    /// page on the right, and the system leaves `systemTop` between the header and the first row.
    public static let cardMargin = 8.0
    public static let cardLeading = cardMargin
    public static let cardTrailing = cardMargin + 1.5
    public static let systemTop = 5.0
    /// Empty space under the header's plate, part of the header view.
    public static let underHeader = cardMargin - systemTop
    public static let spacing = 6.0
    public static let headerPadding = 6.0
    public static let controlSize = 16.0
    public static let syncWidthRange = 16.0 ... 32.0
    /// The column titles' row, and the whole header when nothing sits above them.
    public static let headerHeight = 28.0
    /// The header of a list with section controls: one plate, the controls above the titles.
    public static let controlsHeaderHeight = 46.0
    /// Column dividers fade out halfway up the plate.
    public static func dividerHeight(plate: Double) -> Double { plate / 2 }
    public static let headerTextTop = 12.0
    public static let headerTextBottom = 3.0
    /// While a column is dragged, the others fade so its text reads above theirs, and slide to make room.
    public static let dragNeighborOpacity = 0.35
    public static let columnSlide = 0.18
}
