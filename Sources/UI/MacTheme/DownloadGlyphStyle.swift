/// The download button of the Mac: ↓, then a turning open ring while it connects, then a grey ring
/// that fills with the highlight colour around a stop square. The same everywhere a song or a
/// playlist can be downloaded.
public enum DownloadGlyphStyle {
    /// In a song's row and in a page's round button alike.
    public static let side = 16.0
    public static let ringWidth = 2.0
    public static let stopSide = 5.0
    public static let stopRadius = 1.0
    public static let arrowSize = 12.0
    /// How much of the ring is drawn while it connects, and how long it takes to turn around.
    public static let openRing = 0.78
    public static let turn = 1.0
    /// The ring catches up over the time between two reports, so it never jumps.
    public static let catchUp = 0.5
    /// The empty part of the ring, over a list or over a colour.
    public static let trackOpacity = 0.20
    public static let trackOpacityOnColor = 0.35
    /// From the glyph's centre to the end of the song's time, at its right.
    public static let beforeTime = 62.0
}
