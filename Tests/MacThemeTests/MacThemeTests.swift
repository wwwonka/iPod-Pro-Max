import Testing
@testable import MacTheme

@Suite struct ViewTransitionTimingTests {
    @Test func longFlightsGetBoundedBreathingRoom() {
        let near = ViewTransitionTiming.flightDuration(distance: 100, opening: true)
        let far = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(far > near)
        #expect(ViewTransitionTiming.flightDuration(distance: 100_000, opening: true) <= 0.8)
        #expect(ViewTransitionTiming.flightDuration(distance: 1000, opening: false) < far)
    }
    @Test func transportControlsArriveWithTheFirstSongs() {
        #expect(ViewTransitionTiming.rowTextLead > 0)
        #expect(ViewTransitionTiming.rowTextLead < ViewTransitionTiming.rowFade)
        let duration = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(ViewTransitionTiming.rowDelay(0, flightDuration: duration) < duration)
        for distance in [0.0, 500, 2000] {
            let flight = ViewTransitionTiming.flightDuration(distance: distance, opening: true)
            let firstSong = ViewTransitionTiming.rowDelay(0, flightDuration: flight)
            let transport = ViewTransitionTiming.transportDelay(flightDuration: flight)
            #expect(transport >= firstSong && transport < firstSong + ViewTransitionTiming.rowFade)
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
    @Test func coversKeepTheirSizeAndTheGapsFillTheRow() {
        for width in [400.0, 800, 1000, 1400] {
            for isAlbums in [true, false] {
                let grid = AlbumGridLayout(width: width, artworkSize: 160, isAlbums: isAlbums)
                let occupied = Double(grid.columns) * grid.tileWidth + Double(grid.columns - 1) * grid.columnGap
                #expect(grid.tileWidth == 160)
                #expect(grid.columnGap >= grid.rowGap)
                #expect(abs(occupied - (width - 2 * AlbumArtworkStyle.gridMargin)) < 0.001)
            }
        }
    }
    @Test func aNarrowGridShrinksItsOnlyColumn() {
        let grid = AlbumGridLayout(width: 148, artworkSize: 160)
        #expect(grid.columns == 1 && grid.tileWidth == 100)
        #expect(grid.tileHeight == 100 + AlbumArtworkStyle.gridCaption)
    }
}

@Suite struct TransportSymbolStyleTests {
    @Test func waveStepsAndWipeBoundsStayPositive() {
        #expect(TransportSymbolStyle.waveStep > 0 && TransportSymbolStyle.waveFade > TransportSymbolStyle.waveStep)
        #expect(TransportSymbolStyle.slashDuration > 0 && TransportSymbolStyle.unmuteWaveDelay < 1)
        #expect(TransportSymbolStyle.firstWaveX < TransportSymbolStyle.secondWaveX)
        #expect(TransportSymbolStyle.secondWaveX < TransportSymbolStyle.thirdWaveX)
        #expect(TransportSymbolStyle.maskHalfExtent > TransportSymbolStyle.wipeSpan)
    }
}
