import Foundation

/// The artist page uses the same two columns at every width.
public enum ArtistLayoutMetrics {
    public static let actionSide: CGFloat = 28
    public static let actionGap: CGFloat = 8
    public static let leftMargin: CGFloat = 40
    public static let minCoverSide: CGFloat = 160
    public static let maxCoverSide: CGFloat = 260
    public static let columnGap: CGFloat = 28
    public static let rightMargin: CGFloat = 40
    /// The section controls take the header's top; the title, its buttons and the summary sit below.
    public static let titleCenterY: CGFloat = 67
    public static let minActionTop = CGFloat(53)
    public static let dividerY: CGFloat = 96
    public static let summaryY: CGFloat = 106
    public static let stickyHeaderHeight: CGFloat = 128
    public static let scrollFadeStartY: CGFloat = 114
    public static let scrollFadeEndY: CGFloat = 152
    public static let scrollTopInset: CGFloat = 152
    public static let albumHeaderHeight: CGFloat = 54
    public static let songHeight: CGFloat = 38
    public static let coverFooterGap: CGFloat = 8
    public static let footerHeight: CGFloat = 32
    public static let albumSpacing: CGFloat = 64
    public static let changeThreshold = 0.5
    public static let cardLeadingInset: CGFloat = 8
    public static let panelTopInset: CGFloat = 4
    public static let panelOverscan: CGFloat = 40
    public static let dragThreshold: CGFloat = 5
    public static let dragScale: CGFloat = 0.72
    public static let dragRadius: CGFloat = 5
    public static let dragOpacity = 0.82
    public static let menuGap: CGFloat = 4
    public static let songFontSize: CGFloat = 13
    public static let favoriteHitInset = (x: CGFloat(4), y: CGFloat(6))
    public static let moreHitInset: CGFloat = 4
    public static let defaultWidth = 600.0
    public static let defaultHeight = 400.0

    public static func coverSide(for tableWidth: CGFloat) -> CGFloat {
        guard tableWidth > 0 else { return minCoverSide }
        let usable = max(0, tableWidth - leftMargin - rightMargin - columnGap)
        return min(maxCoverSide, max(minCoverSide, (usable * 0.30).rounded()))
    }

    public static func trackColumnLeft(for tableWidth: CGFloat) -> CGFloat {
        leftMargin + coverSide(for: tableWidth) + columnGap
    }

    public static func minCoverBlockHeight(for tableWidth: CGFloat) -> CGFloat {
        coverSide(for: tableWidth) + coverFooterGap + footerHeight + 8
    }

    public static func spacerHeight(for trackCount: Int, tableWidth: CGFloat) -> CGFloat {
        let rightHeight = albumHeaderHeight + CGFloat(trackCount) * songHeight
        return max(0, minCoverBlockHeight(for: tableWidth) - rightHeight) + albumSpacing
    }

    public static func fadeStops(height: CGFloat) -> [(Double, CGFloat)] {
        let start = min(0.75, Double(scrollFadeStartY / height))
        let end = min(0.96, max(start + 0.02, Double(scrollFadeEndY / height)))
        let span = end - start
        return [(0, 0), (start, 0), (start + span * 0.16, 0.06),
                (start + span * 0.34, 0.25), (start + span * 0.52, 0.52),
                (start + span * 0.70, 0.78), (start + span * 0.86, 0.94), (end, 1), (1, 1)]
    }

    public typealias Frame = (x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)

    public static func songFrames(width: CGFloat, height: CGFloat, originY: CGFloat = 0, titleHeight: CGFloat, durationHeight: CGFloat)
        -> (favorite: Frame, lead: Frame, more: Frame, duration: Frame, title: Frame) {
        let left = trackColumnLeft(for: width)
        let right = width - rightMargin
        let mid = originY + height / 2
        let favorite: Frame = (x: left - 1, y: (mid - 8).rounded(), width: 16, height: 16)
        let lead: Frame = (x: left + 15, y: 0, width: 28, height: height)
        let moreX = max(left + 54, right - AlbumPageStyle.moreEndGap - AlbumPageStyle.moreSize)
        let more: Frame = (x: moreX, y: (mid - 11).rounded(), width: 22, height: 22)
        let timeRight = max(left + 90, more.x - 10)
        let duration: Frame = (x: timeRight - 56, y: (mid - durationHeight / 2).rounded(), width: 56, height: durationHeight)
        let titleX = left + 46
        let title: Frame = (x: titleX, y: (mid - titleHeight / 2).rounded(), width: max(0, timeRight - 64 - titleX), height: titleHeight)
        return (favorite, lead, more, duration, title)
    }
}
