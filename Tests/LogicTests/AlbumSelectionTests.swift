import Testing
@testable import AppLogic

@Suite struct AlbumSelectionTests {
    @Test func openingAnAlbumSetsTheRangeAnchorWithoutARing() {
        var selection = AlbumSelection()
        selection.activate("b")
        #expect(selection.ids == ["b"])
        #expect(!selection.showsRing(selectsOnClick: false))
        #expect(selection.showsRing(selectsOnClick: true))
        selection.extend(to: "d", in: ["a", "b", "c", "d"])
        #expect(selection.ids == ["b", "c", "d"])
        #expect(selection.showsRing(selectsOnClick: false))
    }

    @Test func togglingUpdatesTheAnchorAndRetainingKeepsItsIdentity() {
        var selection = AlbumSelection()
        selection.set(["a"])
        selection.toggle("b")
        selection.toggle("b")
        #expect(selection.ids == ["a"])
        selection.extend(to: "d", in: ["a", "b", "c", "d"])
        #expect(selection.ids == ["a", "b", "c", "d"])
        selection.retain(["a", "d"])
        #expect(selection.ids == ["a", "d"])
        selection.extend(to: "d", in: ["d", "a"])
        #expect(selection.ids == ["a", "d"])
    }

    @Test func explicitSelectionRefreshesOnceEvenWhenTheIDsAreUnchanged() {
        var selection = AlbumSelection()
        selection.activate("a")
        let first = selection.set(["a"])
        let repeated = selection.set(["a"])
        #expect(first && !repeated)
        #expect(selection.showsRing(selectsOnClick: false))
    }

    @Test func closingAnOpenedAlbumClearsOnlyItsTransientHighlight() {
        var selection = AlbumSelection()
        selection.activate("opened")
        #expect(selection.ids == ["opened"])
        let cleared = selection.clearTransientActivation()
        #expect(cleared)
        #expect(selection.ids.isEmpty)
        let clearedAgain = selection.clearTransientActivation()
        #expect(!clearedAgain)

        selection.set(["explicit-a", "explicit-b"])
        selection.activate("opened")
        #expect(selection.ids == ["explicit-a", "explicit-b"])
        let preserved = selection.clearTransientActivation()
        #expect(!preserved)
        #expect(selection.ids == ["explicit-a", "explicit-b"])
    }

    @Test func aSingleAlbumMenuClearsItsTemporarySelection() {
        var selection = AlbumSelection()
        selection.set(["a", "b"])
        let changed = selection.prepareMenu(at: "c")
        #expect(changed)
        selection.openMenu()
        #expect(selection.ids == ["c"] && selection.contextMenuOpen)
        let closed = selection.closeMenu()
        #expect(closed)
        #expect(selection.ids.isEmpty && !selection.contextMenuOpen)
        #expect(!selection.showsRing(selectsOnClick: false))
        let repeated = selection.closeMenu()
        #expect(!repeated)
    }

    @Test func groupAndEmptySpaceMenusKeepTheSelection() {
        for clicked in ["b", nil] as [String?] {
            var selection = AlbumSelection()
            selection.set(["a", "b"])
            selection.prepareMenu(at: clicked)
            selection.openMenu()
            selection.closeMenu()
            #expect(selection.ids == ["a", "b"])
        }
    }

    @Test func aRefusedMenuDoesNotClearSelectionLater() {
        var selection = AlbumSelection()
        selection.prepareMenu(at: "a")
        selection.refuseMenu()
        let closed = selection.closeMenu()
        #expect(!closed)
        #expect(selection.ids == ["a"])
    }
}
