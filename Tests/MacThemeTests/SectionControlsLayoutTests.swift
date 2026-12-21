import CoreGraphics
import MacTheme
import Testing

@Suite struct SectionControlsLayoutTests {
    private let closed = SectionControlsLayout(open: false), open = SectionControlsLayout(open: true)

    @Test func theClosedLoupeAndTheFieldEndJustInsideTheToolbarSearch() {
        // From the window's right edge, whatever its width.
        let inWindow = SectionControlsStyle.trailingInset + SectionControlsStyle.pageRightGap
        for edge in [closed.loupe.maxX, open.field.maxX] {
            #expect(inWindow - edge == CGFloat(WindowChromeMetrics.searchFieldRightGap) + SectionControlsStyle.searchInset)
        }
        #expect(SectionControlsStyle.inset + closed.loupe.midY == SectionControlsStyle.bandHeight / 2)
    }

    @Test func theFieldGrowsOutOfTheLoupesHighlight() {
        #expect(closed.loupe.size == CGSize(width: 22, height: 20))
        #expect(open.field == closed.field && open.field.minY == closed.loupe.minY && open.field.height == closed.loupe.height)
        #expect(open.glyph.size == closed.glyph.size && open.glyph.minY == closed.glyph.minY)
        #expect(closed.loupe.minX - closed.menu.maxX == SectionControlsStyle.gap && open.field.minX - open.menu.maxX == SectionControlsStyle.gap)
        for seen in [closed.glyph.minX, -70, open.glyph.minX] {
            // The loupe is always as far inside the field's leading edge.
            #expect(open.field.minX + SectionControlsLayout.travel(glyphSeenAt: seen) == seen)
        }
        #expect(open.field.width - SectionControlsLayout.travel(glyphSeenAt: closed.glyph.minX) == closed.loupe.width)
        // Damped: the curve never passes its end.
        let curve = SectionControlsStyle.fieldCurve
        #expect((0...1).contains(curve.1) && (0...1).contains(curve.3))
    }
}
