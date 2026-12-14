import Testing
@testable import AppLogic

@Suite struct PlayerLCDMenuTests {
    @Test func modesKeepSelectionAndActivityOrder() {
        var activities = PlayerActivityList()
        activities.update(.init(id: "import", kind: .importing, title: "Importing"))
        let items = PlayerLCDMenu.modes(mode: .lyrics, hasTrack: false, activities: activities)
        #expect(items.prefix(4).allSatisfy { !$0.enabled && !$0.checked })
        #expect(items[4].title.isEmpty && items[4].action == nil)
        #expect(items.last?.action == .activity("import") && items.last?.checked == true)
        activities.select(nil)
        let playback = PlayerLCDMenu.modes(mode: .lyrics, hasTrack: true, activities: activities)
        #expect(playback[3].checked && playback[3].enabled)
    }

    @Test func trackMenuRespectsAvailabilityAndMediaKind() {
        #expect(PlayerLCDMenu.track(hasTrack: false, canReveal: false, favorite: nil, spoken: false, rate: 1).count == 1)
        let music = PlayerLCDMenu.track(hasTrack: true, canReveal: false, favorite: true, spoken: false, rate: 1)
        #expect(music.count == 3 && !music[0].enabled && !music[1].enabled)
        #expect(music[2].title == "Remove Favorite" && music[2].checked)
        let spoken = PlayerLCDMenu.track(hasTrack: true, canReveal: true, favorite: nil, spoken: true, rate: 1.25)
        #expect(spoken.last?.children.map(\.action) == [0.75, 1, 1.25, 1.5, 2].map { .rate($0) })
        #expect(spoken.last?.children.filter(\.checked).map(\.action) == [.rate(1.25)])
    }

    @Test func activityCancellationRequiresConfirmationOnlyForRunningSync() {
        var activity = PlayerActivity(id: "sync", kind: .sync, title: "Sync")
        #expect(PlayerLCDMenu.cancellation(activity) == .confirm)
        activity.state = .failed
        #expect(PlayerLCDMenu.cancellation(activity) == .dismiss)
        activity.state = .running; activity.kind = .download
        #expect(PlayerLCDMenu.cancellation(activity) == .cancel)
        #expect(PlayerLCDMenu.cancelSync.cancel == "Keep Synchronizing")
    }
}
