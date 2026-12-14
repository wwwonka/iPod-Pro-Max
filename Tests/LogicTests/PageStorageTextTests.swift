import Testing
@testable import AppLogic

@Suite struct PageStorageTextTests {
    @Test func warningsAndLegendDetailsKeepTheirPunctuation() {
        var storage = PageStorage(total: 0, segments: [], legend: [], totalLabel: nil, warning: nil)
        #expect(storage.warningText.isEmpty)
        storage.warning = "Could not read contents"
        #expect(storage.warningText == "⚠︎ Could not read contents")
        var item = PageStorage.Legend(tone: .accent, name: "Music", value: "1 GB", detail: nil)
        #expect(item.detailText == nil)
        item.detail = "42 songs"
        #expect(item.detailText == "(42 songs)")
        item.detail = ""
        #expect(item.detailText == "()")
    }
}
