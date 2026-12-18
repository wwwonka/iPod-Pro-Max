import CoreGraphics
import MacTheme
import Testing

@Suite struct SectionControlsLayoutTests {
    private let closed = SectionControlsLayout(open: false), open = SectionControlsLayout(open: true)

    @Test func theClosedLoupeAndTheFieldEndWhereTheToolbarSearchDoes() {
        // From the window's right edge, whatever its width.
        let inWindow = SectionControlsStyle.trailingInset + SectionControlsStyle.pageRightGap
        for edge in [closed.loupe.maxX, open.field.maxX] {
            #expect(inWindow - edge == CGFloat(WindowChromeMetrics.searchFieldRightGap))
        }
    }

    @Test func theLoupeTravelsSidewaysAndUncoversTheFieldInStep() {
        #expect(open.field == closed.field && closed.glyph.minX == closed.loupe.minX && open.loupe.midY == open.field.midY)
        #expect(open.glyph.size == closed.glyph.size && open.glyph.minY == closed.glyph.minY)
        #expect(closed.loupe.minX - closed.menu.maxX == SectionControlsStyle.gap && open.field.minX - open.menu.maxX == SectionControlsStyle.gap)
        for seen in [closed.glyph.minX, -70, open.glyph.minX] {
            let offset = SectionControlsLayout.offset(seenAt: seen, restingAt: open.glyph.minX)
            #expect(open.glyph.minX + offset == seen && SectionControlsLayout.covered(glyphSeenAt: seen) == offset)
        }
        // Damped: the curve never passes its end.
        let curve = SectionControlsStyle.fieldCurve
        #expect((0...1).contains(curve.1) && (0...1).contains(curve.3))
    }
}
