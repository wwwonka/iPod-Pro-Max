import CoreGraphics
import Foundation

/// Apple Music's album page, measured on its screenshots (points, from the section's top-left
/// below the toolbar).
public enum AlbumPageStyle {
    public static let backSize: CGFloat = 24
    /// The back button sits as far from the section's top as from its left.
    public static let backInset: CGFloat = 10
    public static let margin: CGFloat = 40
    public static let rightMargin: CGFloat = 40
    public static let coverTop: CGFloat = 36
    public static let coverMax: CGFloat = 270
    public static let coverRadius: CGFloat = 10
    public static let textGap: CGFloat = 34
    public static let titleSize: CGFloat = 25
    public static let detailsSize: CGFloat = 12
    public static let buttonHeight: CGFloat = 28
    public static let buttonMinWidth: CGFloat = 96
    public static let buttonHorizontalPadding: CGFloat = 32
    public static let buttonGap: CGFloat = 10
    public static let circleSize: CGFloat = 28
    public static let listGap: CGFloat = 20
    public static let rowHeight: CGFloat = 46
    public static let cardRadius: CGFloat = 5
    /// Inside a song's card: the number's centre, the title's start, the time's end, the "…" centre.
    public static let numberCenter: CGFloat = 20
    public static let titleX: CGFloat = 44
    public static let timeTrailing: CGFloat = 50
    /// Space between the "…" button's trailing edge and the end of the row's highlight, in every track list.
    public static let moreEndGap: CGFloat = 20
    public static let moreSize: CGFloat = 22
    public static let moreCenterTrailing: CGFloat = moreEndGap + moreSize / 2
    /// The favorite sits in the margin left of the card.
    public static let favoriteCenter: CGFloat = 26
    public static let rowFontSize: CGFloat = 13
    public static let bottomPadding: CGFloat = 40
    /// Playlists, as in Apple Music: a cover thumbnail instead of the number, then Song, Artist,
    /// Album and Time columns under a quiet heading row.
    public static let thumbX: CGFloat = 8
    public static let thumbSize: CGFloat = 36
    public static let thumbRadius: CGFloat = 4
    /// The veil over a cover under its ▶ or bars (Apple Music's is about this dark).
    public static let thumbVeilOpacity: CGFloat = 0.4
    public static let headerHeight: CGFloat = 30
    public static let headerFontSize: CGFloat = 11

    public static let notesSize: CGFloat = 14
    public static let notesMaxLines = 3
    public static let footerSize: CGFloat = 11
    public static let emptyTitleSize: CGFloat = 17
    public static let emptyTextSize: CGFloat = 13
    public static let emptySymbolSize = 44.0
    public static let coverMin: CGFloat = 160
    public static let coverWidthFraction: CGFloat = 0.36
    public static let darkArtworkOpacity: CGFloat = 0.18
    public static let lightArtworkOpacity: CGFloat = 0.14
    public static let creditLogoScale: CGFloat = 1.15
    public static let artistWhiteBlend: CGFloat = 0.25
    public static let textTrailingGap: CGFloat = 12
    public static let textInset: CGFloat = 2
    public static let titleToArtistGap: CGFloat = 4
    public static let artistToDetailsGap: CGFloat = 4
    public static let notesGap: CGFloat = 9
    public static let textToButtonsGap: CGFloat = 12
    public static let notesBottomGap: CGFloat = 8
    public static let columnHeaderGap: CGFloat = 4
    public static let playlistFooterGap: CGFloat = 28
    public static let albumFooterGap: CGFloat = 16
    public static let emptyMaxTextWidth: CGFloat = 400
    public static let emptySideMargins: CGFloat = 40
    public static let emptyGap: CGFloat = 10
    public static let emptyIconSize: CGFloat = 56
    public static let emptyMinimumTop: CGFloat = 44
    public static let emptyBottomInset: CGFloat = 66
    public static let backdropStops = [0.0, 0.20, 0.86, 1.0]
    public static let backdropRightStops = [0.0, 0.30, 1.0]

    public static func tint(hue: CGFloat, saturation: CGFloat) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        (saturation < 0.08 ? 0.58 : hue, saturation < 0.08 ? 0.28 : min(max(saturation, 0.3), 0.55), 0.62)
    }

    public static func coverFrame(width: CGFloat) -> CGRect {
        let side = min(coverMax, max(coverMin, (width - margin - rightMargin) * coverWidthFraction))
        return CGRect(x: margin, y: coverTop, width: side, height: side)
    }
}
