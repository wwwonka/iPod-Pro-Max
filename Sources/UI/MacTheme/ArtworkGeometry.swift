import Foundation

/// Square artwork slots show the whole image, including landscape videos and vertical Shorts.
public enum ArtworkGeometry {
    /// Center the image and leave the unused part of the slot transparent.
    public static func fittedRect(image: CGSize, in bounds: CGRect) -> CGRect {
        guard image.width.isFinite, image.height.isFinite, image.width > 0, image.height > 0,
              bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        let width = image.width * scale
        let height = image.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }

    /// Fraction of the square's width occupied by an aspect-fitted image.
    public static func fittedWidthFraction(imageWidth: Double, imageHeight: Double) -> Double {
        guard imageWidth.isFinite, imageHeight.isFinite, imageWidth > 0, imageHeight > 0 else { return 1 }
        return fittedRect(image: CGSize(width: imageWidth, height: imageHeight), in: CGRect(x: 0, y: 0, width: 1, height: 1)).width
    }
}
