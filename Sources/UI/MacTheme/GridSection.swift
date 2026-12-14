/// A page shown as a cover grid. Each section is one configuration of the same page: only its
/// key (for the saved zoom), its cover shape and what a click does differ.
public enum GridSection: String {
    case albums, games, playlists

    public var key: String { rawValue }
    public var defaultArtworkSize: Double { self == .games ? 200 : AlbumArtworkStyle.defaultGridSize }
    /// Cover height over width.
    public var artworkAspect: Double { self == .games ? 0.75 : 1 }

    public static let artworkSizeRange = 96.0...280.0
    public func artworkSize(in sizes: [String: Double]) -> Double {
        min(max(sizes[key] ?? defaultArtworkSize, Self.artworkSizeRange.lowerBound), Self.artworkSizeRange.upperBound)
    }
}
