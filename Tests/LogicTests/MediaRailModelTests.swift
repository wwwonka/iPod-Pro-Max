import Foundation
import Testing
@testable import AppLogic

@Suite struct MediaRailModelTests {
    @Test func closingMoreSectionsSuppressesImmediateReopen() {
        // Use the reference date to pin the exact floating-point boundary.
        let close = Date(timeIntervalSinceReferenceDate: 0)
        var model = makeModel().model
        #expect(model.canOpenMoreSections(at: close))
        model.moreSectionsDidClose(at: close)
        #expect(!model.canOpenMoreSections(at: close))
        #expect(!model.canOpenMoreSections(at: close.addingTimeInterval(0.3)))
        #expect(model.canOpenMoreSections(at: close.addingTimeInterval(0.31)))
    }

    private func makeModel(
        railItems: [SidebarItem] = [.music, .podcasts, .audiobooks, .photos, .videos, .games],
        hiddenItems: [SidebarItem] = [],
        swipesToDevice: Bool = false
    ) -> (model: MediaRailModel, savedOrder: () -> [[SidebarItem]], savedHidden: () -> [[SidebarItem]]) {
        var orders: [[SidebarItem]] = []
        var hidden: [[SidebarItem]] = []
        let model = MediaRailModel(
            railItems: railItems,
            hiddenItems: hiddenItems,
            swipesToDevice: swipesToDevice,
            saveOrder: { orders.append($0) },
            saveHidden: { hidden.append($0) }
        )
        return (model, { orders }, { hidden })
    }

    @Test func hideAndRestoreMainSection() {
        var (model, orders, hidden) = makeModel(railItems: [.music, .podcasts, .games])
        model.show(.podcasts)
        let first = model.hideMainSection(.podcasts)
        #expect(first.removed)
        #expect(first.replacement == .music)
        #expect(model.railItems == [.music, .games])
        #expect(model.hiddenItems == [.podcasts])
        #expect(orders().last == [.music, .games])
        #expect(hidden().last == [.podcasts])

        // The last remaining main section cannot be hidden.
        let last = model.hideMainSection(.music)
        #expect(!last.removed && last.replacement == nil)
        #expect(model.railItems == [.music, .games])

        let restored = model.showHiddenSection(.podcasts)
        #expect(restored)
        #expect(model.railItems == [.music, .podcasts, .games])
        #expect(model.hiddenItems.isEmpty)
    }

    @Test func pinUnpinAndResetOrder() {
        var (model, orders, _) = makeModel(railItems: [.videos, .music])
        #expect(model.canResetOrder)
        let pinned = model.setPinned(.games, true)
        #expect(pinned)
        let pinnedAgain = model.setPinned(.games, true)
        #expect(!pinnedAgain)
        #expect(model.railItems == [.videos, .music, .games])
        let unpinned = model.setPinned(.games, false)
        #expect(unpinned)
        #expect(model.railItems == [.videos, .music])

        model.resetOrder()
        #expect(model.railItems == [.music, .videos])
        #expect(!model.canResetOrder)
        #expect(orders().last == [.music, .videos])
    }

    @Test func sectionSteppingAndPosition() {
        var (model, _, _) = makeModel(railItems: [.music, .podcasts, .games], swipesToDevice: false)
        model.devices = ["ipod-1"]
        model.show(.albums) // belongs to .music
        #expect(model.section(steppedBy: -1) == nil)
        #expect(model.section(steppedBy: 1) == .podcasts)
        #expect(model.sectionPosition?.index == 0 && model.sectionPosition?.count == 3)

        model.beginSelection(.podcasts)
        #expect(model.currentSection == .podcasts)
        #expect(model.section(steppedBy: 1) == .games)
        model.show(.podcasts)
        #expect(model.pendingSection == nil)
    }

    @Test func reorderBoundsStayWithinMainOrExtrasGroup() {
        let (model, _, _) = makeModel(railItems: [.music, .podcasts, .games, .files])
        #expect(model.libraryCount == 2)
        #expect(model.reorderBounds(forSlot: 0) == 0...1)
        #expect(model.reorderBounds(forSlot: 1) == 0...1)
        #expect(model.reorderBounds(forSlot: 2) == 2...3)
        #expect(model.reorderBounds(forSlot: 3) == 2...3)
        #expect(model.reorderBounds(forSlot: 99) == nil)
    }

    @Test func deviceSelectionAndMenuActions() {
        var (model, _, _) = makeModel()
        #expect(model.dropDeviceID() == nil)
        model.devices = ["d1", "d2"]
        model.show(.music)
        #expect(model.activeDeviceID() == "d1")
        #expect(model.dropDeviceID() == "d1")
        #expect(model.deviceLabel(names: ["d1": "Classic", "d2": "Mini"]) == "Classic")
        model.show(.device("d2"))
        #expect(model.activeDeviceID() == "d2")
        #expect(model.isSelected(isDeviceSlot: true, item: nil))
        #expect(!model.isSelected(isDeviceSlot: false, item: .music))

        let actions = model.deviceMenuActions(canReveal: false)
        #expect(actions.map(\.kind) == [.sync, .revealInFinder, .getInfo, .separator, .eject])
        #expect(!actions[0].enabled && !actions[1].enabled && actions[2].enabled && actions[4].enabled)
        #expect(model.buttonContextAction(for: .music)?.title == "Hide \u{201C}Music\u{201D}")
        #expect(model.buttonContextAction(for: .games)?.title == "Unpin from Sidebar")
    }
}
