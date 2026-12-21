import Foundation

/// The timing of every View transition (see GLOSSARY.md), the same on every platform: each backend
/// plays these numbers with its own animation engine. Reduce Motion turns them into short fades.
public enum ViewTransitionTiming {
    /// The cover's flight from the grid to its page.
    public static let open = 0.50
    /// Back: a little quicker than going in.
    public static let close = 0.42
    /// The background (the grid) fading out, or back in.
    public static let backgroundFade = 0.26
    /// Begin replacing the blurred grid once the cover is well into its flight.
    public static let gridFadeDelay = 0.18
    /// When the page's title, artist and buttons start fading in, after the flight began.
    public static let headerDelay = 0.16
    public static let headerFade = 0.28
    /// All songs visible in the viewport arrive together.
    public static let firstRowDelay = 0.28
    public static let rowStagger = 0.0
    public static let rowFade = 0.32
    /// How far (points) a song rises while it fades in.
    public static let rowRise = 5.0
    /// The same for a song scrolled to: further, to be seen over the movement of the list.
    public static let scrollRise = 8.0
    /// Let the card settle into view just before its typography.
    public static let rowTextLead = 0.035
    /// Kept as a bound for shared row-delay callers; rows currently arrive together.
    public static let maxStaggeredRows = 16
    /// Everything on the page fading out before the cover flies back.
    public static let exitFade = 0.14
    /// Reduce Motion: a crossfade of this length replaces the movement.
    public static let reducedFade = 0.18
    /// Changing a Browse view's group: the albums fade and settle in.
    public static let groupFade = 0.22
    public static let groupRise = 6.0
    /// How visible the grid stays behind an open Album page: hidden, the page's blur covers it.
    public static let backgroundOpacity = 0.0
    /// The blur behind an Album page (points of radius): the grid stays faintly readable through it.
    public static let backdropBlur = 26.0
    /// The cover's colours arrive a little after the blur, more slowly.
    public static let artworkDelay = 0.20
    public static let artworkFade = 0.48
    /// A short lift followed by a long, gentle landing, without spring or overshoot.
    public static let flightCurve = (0.24, 0.0, 0.16, 1.0)
    /// The curve of every other movement: a quick start that settles softly (cubic Bézier control points).
    public static let curve = (0.25, 0.1, 0.25, 1.0)
    /// Shared Get Info / modal panel zoom-in entrance (reused across macOS, Windows, and Linux backends).
    public static let modalOpenDuration = 0.34
    public static let modalInitialScale = 0.93
    public static let modalOpenCurve = (0.16, 1.0, 0.3, 1.0)

    /// A single delay for the visible batch, including rows revealed together by scrolling.
    public static func rowDelay(_ index: Int) -> Double {
        firstRowDelay + Double(min(max(index, 0), maxStaggeredRows)) * rowStagger
    }
    /// Longer journeys get more breathing room, without a spring or a sudden high-speed sweep.
    public static func flightDuration(distance: Double, opening: Bool) -> Double {
        let base = opening ? open : close
        let extra = min(opening ? 0.28 : 0.20, max(0, distance - 180) * 0.00028)
        return base + extra
    }
    public static func rowDelay(_ index: Int, flightDuration: Double) -> Double {
        rowDelay(index) * max(0, flightDuration) / open
    }
    /// Play and Shuffle arrive a beat after the heading, with the first songs rather than after them.
    public static func transportDelay(flightDuration: Double) -> Double {
        max(flightDuration * 0.5, rowDelay(0, flightDuration: flightDuration))
    }
    public static func overflowDelay(flightDuration: Double) -> Double {
        transportDelay(flightDuration: flightDuration) + flightDuration * 0.10
    }

}
