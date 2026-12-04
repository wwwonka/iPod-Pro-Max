import Foundation

/// The timing of every View transition (see GLOSSARY.md), the same on every platform: each backend
/// plays these numbers with its own animation engine. Reduce Motion turns them into short fades.
public enum ViewTransitionTiming {
    /// The cover's flight from the grid to its page.
    public static let open = 0.46
    /// Back: a little quicker than going in.
    public static let close = 0.36
    /// The background (the grid) fading out, or back in.
    public static let backgroundFade = 0.26
    /// When the page's title, artist and buttons start fading in, after the flight began.
    public static let headerDelay = 0.16
    public static let headerFade = 0.28
    /// The first song's fade starts here; each next one `rowStagger` later.
    public static let firstRowDelay = 0.22
    public static let rowStagger = 0.035
    public static let rowFade = 0.34
    /// How far (points) a song rises while it fades in.
    public static let rowRise = 10.0
    /// Songs after this many appear with the last staggered one.
    public static let maxStaggeredRows = 16
    /// Everything on the page fading out before the cover flies back.
    public static let exitFade = 0.14
    /// Reduce Motion: a crossfade of this length replaces the movement.
    public static let reducedFade = 0.18
    /// Changing a Browse view's group: the albums fade and settle in.
    public static let groupFade = 0.22
    public static let groupRise = 6.0
    /// How visible the grid stays behind an open Album page: hidden, the page's blur covers it.
    public static let backgroundOpacity = 0.9
    /// The blur behind an Album page (points of radius): the grid stays faintly readable through it.
    public static let backdropBlur = 26.0
    /// The cover's colours arrive a little after the blur, more slowly.
    public static let artworkDelay = 0.14
    public static let artworkFade = 0.48
    /// The cover's flight between the grid and its page: eases in and out, anchored at its centre.
    public static let flightCurve = (0.42, 0.0, 0.2, 1.0)
    /// The curve of every other movement: a quick start that settles softly (cubic Bézier control points).
    public static let curve = (0.2, 0.9, 0.25, 1.0)

    /// The delay before song `index` (0-based) starts appearing.
    public static func rowDelay(_ index: Int) -> Double {
        firstRowDelay + Double(min(max(index, 0), maxStaggeredRows)) * rowStagger
    }
}
