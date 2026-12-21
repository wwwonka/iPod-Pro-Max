import Testing
@testable import AppLogic

@Suite struct SidebarRulesTests {
    @Test func dragEligibility() {
        #expect(!SidebarRules.canDrag(siblingCount: 1, inFolder: false, isPlaylist: false))
        #expect(SidebarRules.canDrag(siblingCount: 1, inFolder: false, isPlaylist: true))
        #expect(SidebarRules.canDrag(siblingCount: 2, inFolder: false, isPlaylist: false))
        #expect(SidebarRules.canDrag(siblingCount: 1, inFolder: true, isPlaylist: false))
    }

    @Test func horizontalIntent() {
        #expect(!SidebarRules.isHorizontalIntent(dx: 20, dy: 0))
        #expect(SidebarRules.isHorizontalIntent(dx: -40, dy: 10))
        #expect(!SidebarRules.isHorizontalIntent(dx: 40, dy: 30))
    }

    @Test func insideGroup() {
        #expect(SidebarRules.isInsideGroup(pointerY: 1000, top: 100, bottom: 200, rowHeight: 28, groupIsFolder: false))
        #expect(!SidebarRules.isInsideGroup(pointerY: 1000, top: 100, bottom: 200, rowHeight: 28, groupIsFolder: true))
        #expect(SidebarRules.isInsideGroup(pointerY: 210, top: 100, bottom: 200, rowHeight: 28, groupIsFolder: true))
        #expect(!SidebarRules.isInsideGroup(pointerY: 80, top: 100, bottom: 200, rowHeight: 28, groupIsFolder: false))
    }

    @Test func nearestInsertion() {
        let spans: [(minY: Double, maxY: Double)] = [(0, 28), (28, 56), (56, 84)]
        #expect(SidebarRules.nearestInsertion(spans: spans, to: 3)! == (0, 0))
        #expect(SidebarRules.nearestInsertion(spans: spans, to: 50)! == (2, 56))
        #expect(SidebarRules.nearestInsertion(spans: spans, to: 500)! == (3, 84))
        #expect(SidebarRules.nearestInsertion(spans: [], to: 0) == nil)
    }

    @Test func nearestSlot() {
        #expect(SidebarRules.nearestSlot(midY: 5, heights: [28, 56, 28], top: 0) == 0)
        #expect(SidebarRules.nearestSlot(midY: 60, heights: [28, 56, 28], top: 0) == 1)
        #expect(SidebarRules.nearestSlot(midY: 999, heights: [28, 56, 28], top: 0) == 2)
        #expect(SidebarRules.nearestSlot(midY: 0, heights: [], top: 0) == nil)
    }

    @Test func reorderPlaylistWithinGroup() {
        var drag = SidebarDragSession(count: 4, start: 1, playlistID: "p", movable: true)
        let r1 = drag.hover(.group(slot: 3)); #expect(r1)
        #expect(drag.slots == [0, 2, 3, 1] && drag.current == 3)
        let r2 = drag.hover(.group(slot: 3)); #expect(!r2, "Same slot: nothing to animate")
        #expect(drag.finish() == .reorder(from: 1, to: 3))
        var children = ["a", "p", "c", "d"]
        SidebarDragSession.apply(drag.finish(), to: &children)
        #expect(children == ["a", "c", "d", "p"])
    }

    @Test func releaseWithoutMovingDoesNothing() {
        let drag = SidebarDragSession(count: 3, start: 1, playlistID: nil, movable: false)
        #expect(drag.finish() == .none)
    }

    @Test func playlistNeverTakesAFolderSlot() {
        var drag = SidebarDragSession(count: 3, start: 0, playlistID: "p", movable: true, folders: [2])
        let r3 = drag.hover(.group(slot: 2)); #expect(!r3)
        #expect(drag.finish() == .none)
        // A plain row (not a playlist) may pass a folder.
        var other = SidebarDragSession(count: 3, start: 0, playlistID: nil, movable: false, folders: [2])
        let r4 = other.hover(.group(slot: 2)); #expect(r4)
    }

    @Test func leavingTheGroupRestoresItsOrder() {
        var drag = SidebarDragSession(count: 3, start: 0, playlistID: "p", movable: true)
        drag.hover(.group(slot: 2))
        let r5 = drag.hover(.folder("f")); #expect(r5, "Order animates back")
        #expect(drag.inOriginalOrder)
        #expect(drag.finish() == .moveToFolder(playlistID: "p", folderID: "f", index: nil))
        drag.hover(.folderGap(folderID: "f", index: 2))
        #expect(drag.finish() == .moveToFolder(playlistID: "p", folderID: "f", index: 2))
        drag.hover(.topLevelGap(0))
        #expect(drag.finish() == .moveToFolder(playlistID: "p", folderID: nil, index: 0))
        drag.hover(.device("iPod"))
        #expect(drag.finish() == .sendToDevice(playlistID: "p", deviceID: "iPod"))
    }

    @Test func folderGoesToAnIPodButNotIntoAFolder() {
        var drag = SidebarDragSession(count: 2, start: 0, playlistID: "folder", movable: false)
        drag.hover(.folder("f"))
        #expect(drag.target == .none && drag.finish() == .none)
        drag.hover(.device("iPod"))
        #expect(drag.finish() == .sendToDevice(playlistID: "folder", deviceID: "iPod"))
    }

    @Test func onlyPlaylistsGoToAnIPod() {
        var drag = SidebarDragSession(count: 2, start: 0, playlistID: nil, movable: false)
        drag.hover(.device("iPod"))
        #expect(drag.target == .none && drag.finish() == .none)
    }

    @Test func escapeCancels() {
        var drag = SidebarDragSession(count: 3, start: 0, playlistID: "p", movable: true)
        drag.hover(.group(slot: 2))
        #expect(drag.finish(cancelled: true) == .none)
    }

    @Test func playlistActions() {
        #expect(SidebarRules.actions(subscribed: false, syncing: false, sourceName: nil) == [.rename, .delete])
        #expect(SidebarRules.actions(subscribed: true, syncing: false, sourceName: "Spotify")
            == [.refresh, .openSource(name: "Spotify"), .rename, nil, .unsubscribe])
        #expect(SidebarRules.actions(subscribed: true, syncing: true, sourceName: nil) == [.stop, .rename, nil, .unsubscribe])
        #expect(SidebarRules.PlaylistAction.openSource(name: "YouTube").title == "Open in YouTube")
    }

    @Test func trackDropTargets() {
        #expect(SidebarRules.trackDropTarget(for: .device("ipod"), isFolder: false) == .device("ipod"))
        #expect(SidebarRules.trackDropTarget(for: .favorites, isFolder: false) == .favorites)
        #expect(SidebarRules.trackDropTarget(for: .playlist("p1"), isFolder: false) == .playlist("p1"))
        #expect(SidebarRules.trackDropTarget(for: .playlist("f1"), isFolder: true) == nil)
        #expect(SidebarRules.trackDropTarget(for: .music, isFolder: false) == nil)
    }

    @Test func keyboardActions() {
        #expect(SidebarRules.keyAction(keyCode: 36, isPlaylist: true, isSubscribed: false) == .rename)
        #expect(SidebarRules.keyAction(keyCode: 76, isPlaylist: true, isSubscribed: true) == .rename)
        #expect(SidebarRules.keyAction(keyCode: 36, isPlaylist: false, isSubscribed: false) == nil)
        #expect(SidebarRules.keyAction(keyCode: 51, isPlaylist: true, isSubscribed: true) == .unsubscribe)
        #expect(SidebarRules.keyAction(keyCode: 117, isPlaylist: true, isSubscribed: false) == nil)
    }

    @MainActor @Test func musicSidebarMenuEntries() {
        #expect(SidebarRules.musicSidebarMenuEntries(isMusicSection: false, nodeTitle: "Music", itemPersistentName: nil, hidden: nil) == nil)
        #expect(SidebarRules.musicSidebarMenuEntries(isMusicSection: true, nodeTitle: "Playlists", itemPersistentName: nil, hidden: nil) == nil)
        let entries = SidebarRules.musicSidebarMenuEntries(isMusicSection: true, nodeTitle: "Music", itemPersistentName: nil, hidden: nil)!
        #expect(entries.count == SidebarEntries.music.count)
        #expect(entries.first { $0.persistentName == "albums" }?.checked == true)
        #expect(entries.first { $0.persistentName == "soundtracks" }?.checked == false)

        // When only one entry remains visible, it cannot be unchecked.
        let almostAllHidden = SidebarEntries.music.filter { $0 != "music" }
        let singleVisible = SidebarRules.musicSidebarMenuEntries(
            isMusicSection: true, nodeTitle: "Songs", itemPersistentName: "music", hidden: almostAllHidden
        )!
        let musicEntry = singleVisible.first { $0.persistentName == "music" }!
        #expect(musicEntry.checked && !musicEntry.enabled)
    }

    @Test func aSubscriptionOffersToKeepUnofficialSongsOut() {
        let offered = SidebarRules.actions(subscribed: true, syncing: false, sourceName: "Example", keepsUnofficialOut: true)
        #expect(offered.contains(.keepUnofficialOut(on: true)))
        let other = SidebarRules.actions(subscribed: true, syncing: false, sourceName: "Example")
        #expect(!other.contains(.keepUnofficialOut(on: false)))
    }
}
