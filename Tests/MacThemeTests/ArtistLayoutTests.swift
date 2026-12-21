import Foundation
import Testing
@testable import MacTheme

@Suite struct ArtistLayoutTests {
    @Test func coversStayBoundedAndMakeRoomForShortAlbums() {
        #expect(ArtistLayoutMetrics.coverSide(for: 0) == 160)
        #expect(ArtistLayoutMetrics.coverSide(for: 400) == 160)
        #expect(ArtistLayoutMetrics.coverSide(for: 1000) == 260)
        #expect(ArtistLayoutMetrics.spacerHeight(for: 1, tableWidth: 1000) == 280)
        #expect(ArtistLayoutMetrics.spacerHeight(for: 20, tableWidth: 1000) == 64)
        #expect(ArtistLayoutMetrics.trackColumnLeft(for: 1000) == 328)
        #expect(ArtistLayoutMetrics.leftMargin == AlbumPageStyle.margin)
        #expect(ArtistLayoutMetrics.rightMargin == AlbumPageStyle.margin)
    }

    @Test func fadeStopsStayOrderedAtEveryWindowHeight() {
        for height: CGFloat in [2, 80, 400, 1000] {
            let stops = ArtistLayoutMetrics.fadeStops(height: height)
            #expect(stops.first!.0 == 0 && stops.first!.1 == 0)
            #expect(stops.last!.0 == 1 && stops.last!.1 == 1)
            for (left, right) in zip(stops, stops.dropFirst()) {
                #expect(left.0 <= right.0 && left.1 <= right.1)
            }
        }
    }

    @Test func songControlsKeepTheirGapsAndRoundTheirVerticalPositions() {
        let frames = ArtistLayoutMetrics.songFrames(width: 1000, height: 38, titleHeight: 16, durationHeight: 16)
        #expect(frames.favorite == (x: CGFloat(327), y: CGFloat(11), width: CGFloat(16), height: CGFloat(16)))
        #expect(frames.lead.x + frames.lead.width == 371)
        #expect(frames.title.x == 374 && frames.title.x + frames.title.width == frames.duration.x - 8)
        #expect(frames.duration.x + frames.duration.width == frames.more.x - 10)
        let narrow = ArtistLayoutMetrics.songFrames(width: 100, height: 38, titleHeight: 16, durationHeight: 16)
        #expect(narrow.title.width == 0)
        let shifted = ArtistLayoutMetrics.songFrames(width: 1000, height: 38, originY: 4, titleHeight: 16, durationHeight: 16)
        #expect(shifted.title.y == frames.title.y + 4)
    }

    @Test func theMoreButtonKeepsTheSharedGapBeforeTheHighlightEnds() {
        let width: CGFloat = 900
        let frames = ArtistLayoutMetrics.songFrames(width: width, height: 30, titleHeight: 16, durationHeight: 14)
        #expect(width - ArtistLayoutMetrics.rightMargin - (frames.more.x + frames.more.width) == AlbumPageStyle.moreEndGap)
        #expect(AlbumPageStyle.moreCenterTrailing - AlbumPageStyle.moreSize / 2 == AlbumPageStyle.moreEndGap)
    }
}
