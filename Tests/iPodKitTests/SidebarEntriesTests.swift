import Foundation
import Testing
@testable import iPodKit

@Suite struct SidebarEntriesTests {
    @Test func defaultsHideOptionalEntries() {
        #expect(SidebarEntries.visible(hidden: nil) == ["recentMusic", "artists", "albums", "music", "favorites"])
    }
    @Test func toggleShowsAndHides() {
        let shown = SidebarEntries.toggling("classical", hidden: nil)
        #expect(SidebarEntries.isVisible("classical", hidden: shown))
        let hidden = SidebarEntries.toggling("artists", hidden: shown)
        #expect(!SidebarEntries.isVisible("artists", hidden: hidden))
    }
    @Test func lastVisibleEntryStays() {
        let all = ["a", "b"]
        let hidden = SidebarEntries.toggling("a", in: all, hidden: [])
        #expect(SidebarEntries.toggling("b", in: all, hidden: hidden) == ["a"])
    }
    @Test func hiddenSelectionFallsBackToAlbums() {
        let hidden = SidebarEntries.toggling("artists", hidden: nil)
        #expect(SidebarEntries.replacement(for: "artists", hidden: hidden) == "albums")
        #expect(SidebarEntries.replacement(for: "albums", hidden: hidden) == nil)
    }
}

@Suite struct ViewTransitionTimingTests {
    @Test func longFlightsGetBoundedBreathingRoom() {
        let near = ViewTransitionTiming.flightDuration(distance: 100, opening: true)
        let far = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(far > near)
        #expect(ViewTransitionTiming.flightDuration(distance: 100_000, opening: true) <= 0.8)
        #expect(ViewTransitionTiming.flightDuration(distance: 1000, opening: false) < far)
    }
    @Test func songsPrecedeTransportControls() {
        #expect(ViewTransitionTiming.rowTextLead > 0)
        #expect(ViewTransitionTiming.rowTextLead < ViewTransitionTiming.rowFade)
        let duration = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(ViewTransitionTiming.rowDelay(0, flightDuration: duration) < duration)
        for distance in [0.0, 500, 2000] {
            let flight = ViewTransitionTiming.flightDuration(distance: distance, opening: true)
            let songsEnd = ViewTransitionTiming.rowDelay(0, flightDuration: flight) + ViewTransitionTiming.rowFade
            #expect(ViewTransitionTiming.transportDelay(flightDuration: flight) >= songsEnd)
            #expect(ViewTransitionTiming.overflowDelay(flightDuration: flight) > ViewTransitionTiming.transportDelay(flightDuration: flight))
        }
    }
    @Test func visibleRowsArriveTogether() {
        #expect(ViewTransitionTiming.rowDelay(0) == ViewTransitionTiming.firstRowDelay)
        #expect(ViewTransitionTiming.rowDelay(1) == ViewTransitionTiming.rowDelay(0))
        #expect(ViewTransitionTiming.rowDelay(100) == ViewTransitionTiming.rowDelay(ViewTransitionTiming.maxStaggeredRows))
    }
}

@Suite struct ArtworkGeometryTests {
    @Test func portraitAndLandscapeKeepTheirAspect() {
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 100, imageHeight: 200) == 0.5)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 200, imageHeight: 100) == 1)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 200, imageHeight: 200) == 1)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 0, imageHeight: 0) == 1)
    }
}

@Suite struct AlbumArtworkStyleTests {
    @Test func cornerRadiusSurvivesEveryZoomScale() {
        for width in [110.0, 146, 160, 230, 270, 280] {
            let scale = width / 270
            #expect(abs(AlbumArtworkStyle.cornerRadius(width: 270) * scale - AlbumArtworkStyle.cornerRadius(width: width)) < 0.00001)
        }
    }
    @Test func compactRowsFillWidthWithoutWideGutters() {
        for width in [400.0, 800, 1000, 1400] {
            let columns = AlbumArtworkStyle.columns(width: width, requestedSize: AlbumArtworkStyle.defaultGridSize)
            let side = AlbumArtworkStyle.fittedGridSize(width: width, requestedSize: AlbumArtworkStyle.defaultGridSize)
            let occupied = Double(columns) * side + Double(columns - 1) * AlbumArtworkStyle.gridGap + 2 * AlbumArtworkStyle.gridMargin
            #expect(occupied <= width)
            #expect(width - occupied < Double(columns))
            #expect(side >= AlbumArtworkStyle.defaultGridSize)
        }
    }
}
