import AppLogic
import Testing

struct MetadataEditorPresentationTests {
    @Test func tabOrderAndTitles() {
        #expect(MetadataEditorTab.allCases.map(\.title) == ["Details", "Artwork", "Lyrics", "Options", "Sorting", "File"])
        #expect(MetadataEditorTab.allCases.map(\.rawValue) == Array(0..<6))
    }

    @Test func extendedLookupRequiresOptionInTheKeyWindowForOneTrack() {
        for keyWindow in [true, false] {
            for several in [true, false] {
                for option in [true, false] {
                    let hint = MetadataEditorPresentation.lookupHint(
                        tab: .lyrics, optionPressed: option, isKeyWindow: keyWindow, editsSeveralTracks: several
                    )
                    let extended = keyWindow && !several && option
                    #expect(hint == (extended ? .extended : .lyrics))
                    #expect(hint.accessibilityLabel == (extended ? "Extended Lookup" : "Fetch Lyrics"))
                    #expect(hint.hoverText == hint.accessibilityLabel)
                }
            }
        }
        let normal = MetadataEditorPresentation.lookupHint(
            tab: .details, optionPressed: false, isKeyWindow: true, editsSeveralTracks: false
        )
        #expect(normal.accessibilityLabel == "Lookup Metadata")
        #expect(normal.hoverText == "Auto-Fill Metadata")
    }
}
