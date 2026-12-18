import CoreGraphics
import MacTheme
import Testing

@Suite struct SectionControlsLayoutTests {
    private let closed = SectionControlsLayout(open: false), open = SectionControlsLayout(open: true)

    @Test func theTrailingEdgeStaysPutAndTheLoupeOnlyTravelsSideways() {
        #expect(closed.loupe.maxX == 0 && open.loupe.maxX == 0)
        #expect(closed.field.maxX == 0 && open.field == closed.field)
        #expect(closed.glyph == closed.loupe)
        #expect(open.glyph.size == closed.glyph.size && open.glyph.minY == closed.glyph.minY)
        #expect(open.field.contains(open.glyph))
        #expect(closed.loupe.minX - closed.menu.maxX == 16 && open.field.minX - open.menu.maxX == 16)
    }

    @Test func aPartLeavesFromWhereItIsSeenAndTheFieldIsUncoveredInStep() {
        for seen in [closed.glyph.minX, -70, open.glyph.minX] {
            let offset = SectionControlsLayout.offset(seenAt: seen, restingAt: open.glyph.minX)
            #expect(open.glyph.minX + offset == seen)
            #expect(SectionControlsLayout.covered(glyphSeenAt: seen) == offset)
        }
        #expect(SectionControlsLayout.covered(glyphSeenAt: open.glyph.minX) == 0)
    }
}
