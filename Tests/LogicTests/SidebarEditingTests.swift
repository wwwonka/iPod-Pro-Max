import AppLogic
import Testing

struct SidebarEditingTests {
    @Test func addMenusRetainOrderAndSeparateTheMusicFolderAction() {
        #expect(SidebarEditing.playlistActions(includeMusicFolder: false).map(\.title) == [
            "New Playlist", "New Playlist Folder", "New Subscription…", "Import Playlists from Account…"
        ])
        let musicActions = SidebarEditing.playlistActions(includeMusicFolder: true)
        #expect(musicActions.first?.title == "Add New Music local folder")
        #expect(musicActions[1] == .separator)
        #expect(SidebarEditing.canAdd(to: .audiobooks))
        #expect(!SidebarEditing.canAdd(to: .photos))
    }

    @Test func renameAndInsertionKeepExistingBoundaries() {
        #expect(SidebarEditing.renamedTitle("  New name \n", committing: true) == "New name")
        #expect(SidebarEditing.renamedTitle("   \n", committing: true) == nil)
        #expect(SidebarEditing.renamedTitle("New name", committing: false) == nil)
        #expect(SidebarEditing.insertionIndex(nil, count: 4) == 4)
        #expect(SidebarEditing.insertionIndex(-1, count: 4) == 0)
        #expect(SidebarEditing.insertionIndex(2, count: 4) == 2)
        #expect(SidebarEditing.insertionIndex(8, count: 4) == 4)
    }
}
