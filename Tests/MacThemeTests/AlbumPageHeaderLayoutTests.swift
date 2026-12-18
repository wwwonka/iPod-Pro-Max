import CoreGraphics
import Testing
@testable import MacTheme

@Suite struct AlbumPageHeaderLayoutTests {
    private func assertValidLayout(
        _ layout: AlbumPageHeaderLayout,
        width: CGFloat,
        hasDetails: Bool = true,
        hasNotes: Bool = true
    ) {
        let controls = AlbumPageHeaderLayout.controlsFrame(width: width, preferred: 290)
        #expect(controls.minY == 8 && controls.maxY == 26)
        #expect(controls.maxY <= layout.title.minY)
        for circle in layout.circles { #expect(controls.maxY <= circle.minY) }
        let maxRight = width - AlbumPageStyle.rightMargin
        #expect(layout.cover.minX == AlbumPageStyle.margin)
        #expect(layout.cover.maxX <= maxRight)
        #expect(layout.headerHeight >= layout.cover.maxY)

        var textRects: [CGRect] = [layout.title, layout.artist]
        if hasDetails { textRects.append(layout.details) }
        if hasNotes { textRects.append(layout.notes) }

        for rect in textRects {
            #expect(rect.height > 0)
            #expect(rect.minX >= layout.cover.maxX)
            #expect(rect.maxX <= maxRight)
            #expect(!rect.intersects(layout.cover))
        }

        for pair in zip(textRects, textRects.dropFirst()) {
            #expect(pair.0.maxY <= pair.1.minY)
            #expect(!pair.0.intersects(pair.1))
        }

        let lastTextMaxY = textRects.map(\.maxY).max() ?? 0
        var buttonRects: [CGRect] = []
        if layout.play != .zero { buttonRects.append(layout.play) }
        if layout.shuffle != .zero { buttonRects.append(layout.shuffle) }
        buttonRects.append(contentsOf: layout.circles)

        for button in buttonRects {
            #expect(button.minX >= layout.cover.maxX)
            #expect(button.maxX <= maxRight)
            #expect(button.minY > lastTextMaxY)
            #expect(button.maxY <= layout.headerHeight)
            #expect(!button.intersects(layout.cover))
        }

        for i in 0..<buttonRects.count {
            for j in (i + 1)..<buttonRects.count {
                #expect(!buttonRects[i].intersects(buttonRects[j]))
            }
        }
    }

    @Test func singleAndTwoLineTitlesWithLargeCover() {
        let single = AlbumPageHeaderLayout(
            width: 1000,
            titleHeight: 31,
            artistHeight: 31,
            detailsHeight: 16,
            notesHeight: 0,
            playWidth: 96,
            shuffleWidth: 104,
            circleCount: 1
        )
        #expect(single.cover.width == 270)
        assertValidLayout(single, width: 1000, hasDetails: true, hasNotes: false)

        let twoLine = AlbumPageHeaderLayout(
            width: 1000,
            titleHeight: 62,
            artistHeight: 31,
            detailsHeight: 16,
            notesHeight: 0,
            playWidth: 96,
            shuffleWidth: 104,
            circleCount: 1
        )
        #expect(twoLine.cover.width == 270)
        #expect(twoLine.title.height == 62)
        assertValidLayout(twoLine, width: 1000, hasDetails: true, hasNotes: false)
    }

    @Test func omitsEmptyDetailsGapAndHandlesZeroAndThreeLineNotes() {
        let withoutDetails = AlbumPageHeaderLayout(
            width: 1000,
            titleHeight: 31,
            artistHeight: 31,
            detailsHeight: 0,
            notesHeight: 54,
            playWidth: 96,
            shuffleWidth: 104,
            circleCount: 3
        )
        #expect(withoutDetails.details.height == 0)
        #expect(withoutDetails.notes.minY - withoutDetails.artist.maxY == AlbumPageStyle.notesGap)
        assertValidLayout(withoutDetails, width: 1000, hasDetails: false, hasNotes: true)

        let noNotes = AlbumPageHeaderLayout(
            width: 1000,
            titleHeight: 31,
            artistHeight: 31,
            detailsHeight: 16,
            notesHeight: 0,
            playWidth: 96,
            shuffleWidth: 104,
            circleCount: 1
        )
        #expect(noNotes.notes.height == 0)
        assertValidLayout(noNotes, width: 1000, hasDetails: true, hasNotes: false)
    }

    @Test func compactWidth500With160CoverAndTallTextNeverOverlapsOrExceedsMargin() {
        let compact = AlbumPageHeaderLayout(
            width: 500,
            titleHeight: 62,
            artistHeight: 31,
            detailsHeight: 16,
            notesHeight: 54,
            playWidth: 96,
            shuffleWidth: 96,
            circleCount: 4
        )
        #expect(compact.cover.width == 160)
        #expect(compact.headerHeight > compact.cover.maxY)
        assertValidLayout(compact, width: 500, hasDetails: true, hasNotes: true)
    }

    @Test func sweepsWidthsFrom500To1200AcrossBothCoverBounds() {
        for width in stride(from: 500.0, through: 1200.0, by: 50.0) {
            for titleH in [31.0, 62.0] {
                for notesH in [0.0, 54.0] {
                    let layout = AlbumPageHeaderLayout(
                        width: CGFloat(width),
                        titleHeight: CGFloat(titleH),
                        artistHeight: 31,
                        detailsHeight: 16,
                        notesHeight: CGFloat(notesH),
                        playWidth: 96,
                        shuffleWidth: 108,
                        circleCount: 2
                    )
                    assertValidLayout(layout, width: CGFloat(width), hasDetails: true, hasNotes: notesH > 0)
                }
            }
        }
    }
}
