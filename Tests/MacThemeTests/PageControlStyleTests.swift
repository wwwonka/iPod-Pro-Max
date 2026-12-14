import Testing
@testable import MacTheme

@Suite struct PageControlStyleTests {
    @Test func editorLeavesRoomForControlsAndBoundsLongNames() {
        let empty = PageControlStyle.nameWidths(measured: 0)
        #expect(empty.text == 72 && empty.editor == 379)
        let fractional = PageControlStyle.nameWidths(measured: 320.1)
        #expect(fractional.text == 325 && fractional.editor == 384)
        let long = PageControlStyle.nameWidths(measured: 2000)
        #expect(long.text == 520 && long.editor == 579)
    }
}
