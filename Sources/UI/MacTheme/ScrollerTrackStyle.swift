/// Where a scrollbar's track sits inside the rounded content panel: the one rule shared by the
/// floating scroller and the pages that keep a native one.
public enum ScrollerTrackStyle {
    /// Gap between the track and the right edge of its pane.
    public static let edgeInset = 3.0
    /// Room kept free of the panel's rounded corners (the panel's radius).
    public static let cornerInset = 13.0

    /// The track's height span, `y` growing upward (window coordinates). It stops exactly at the
    /// lowest header above it, and stays clear of the panel's corners where no header does.
    public static func span(visible: ClosedRange<Double>, panel: ClosedRange<Double>,
                            headerBottoms: [Double]) -> (bottom: Double, top: Double) {
        let top = headerBottoms.reduce(min(visible.upperBound, panel.upperBound - cornerInset), min)
        let bottom = max(visible.lowerBound, panel.lowerBound + cornerInset)
        return (bottom, max(bottom, top))
    }
}
