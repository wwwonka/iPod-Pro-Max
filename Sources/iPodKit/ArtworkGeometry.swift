import Foundation

/// Visible artwork inside the square cover slots used by the grid and detail page.
public enum ArtworkGeometry {
    /// Fraction of the square's width occupied by an aspect-fitted image.
    public static func fittedWidthFraction(imageWidth: Double, imageHeight: Double) -> Double {
        guard imageWidth.isFinite, imageHeight.isFinite, imageWidth > 0, imageHeight > 0 else { return 1 }
        return min(1, imageWidth / imageHeight)
    }
}
