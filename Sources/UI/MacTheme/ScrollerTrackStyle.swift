import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where a scrollbar's track sits inside the rounded content panel: the one rule shared by the
/// floating scroller and the pages that keep a native one.
public enum ScrollerTrackStyle {
    /// Gap between the track and the right edge of its pane.
    public static let edgeInset = 0.0
    /// The band at a page's top right, kept clear of the track (the filter and sort controls).
    public static let topBand = 28.0

    /// The track's height span, `y` growing upward (window coordinates). It runs to the panel's
    /// edges and stops exactly at the lowest header above it; `panelMask` rounds its corners.
    public static func span(visible: ClosedRange<Double>, panel: ClosedRange<Double>,
                            headerBottoms: [Double]) -> (bottom: Double, top: Double) {
        let top = headerBottoms.reduce(min(visible.upperBound, panel.upperBound), min)
        let bottom = max(visible.lowerBound, panel.lowerBound)
        return (bottom, max(bottom, top))
    }

    #if canImport(CoreGraphics)
    /// What a scrollbar laid over the panel may paint: the rounded panel, given in the scrollbar's
    /// own coordinates.
    public static func panelMask(panel: CGRect, radius: Double) -> CGPath {
        let corner = max(0, min(CGFloat(radius), panel.width / 2, panel.height / 2))
        return CGPath(roundedRect: panel, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }
    #endif
}
