import XCTest
import AppLogic

final class CollectionEmptyStateTests: XCTestCase {
    func testKindOfPlaylist() {
        XCTAssertEqual(PlaylistKind(isFolder: false, isSubscribed: false), .standard)
        XCTAssertEqual(PlaylistKind(isFolder: false, isSubscribed: true), .subscribed)
        XCTAssertEqual(PlaylistKind(isFolder: true, isSubscribed: false), .folder)
    }

    func testFolderWinsOverSubscription() {
        XCTAssertEqual(PlaylistKind(isFolder: true, isSubscribed: true), .folder)
    }

    func testEachKindSaysWhatIsEmpty() {
        XCTAssertEqual(PlaylistKind.standard.emptyState, EmptyStateContent(
            icon: "music.note.list", title: "Empty Playlist",
            message: "Drag songs onto this playlist or use Add to Playlist to add music."))
        XCTAssertEqual(PlaylistKind.subscribed.emptyState, EmptyStateContent(
            icon: "music.note.list", title: "Empty Subscribed Playlist",
            message: "This subscribed playlist currently has no tracks."))
        XCTAssertEqual(PlaylistKind.folder.emptyState, EmptyStateContent(
            icon: "folder", title: "Empty Playlist Folder",
            message: "Drag playlists onto this folder in the sidebar to organize them."))
    }
}
