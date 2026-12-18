import XCTest
import SubscriptionKit
@testable import AppLogic

final class DownloadPhaseTests: XCTestCase {
    func testSubscriptionCompletionAndMissingSongs() {
        let local: [SubscribedTrackState] = [.available(isYouTubeFallback: false), .available(isYouTubeFallback: true)]
        XCTAssertNil(DownloadPhase(local[0]))
        XCTAssertEqual(DownloadPhase(songs: local, finished: 0, total: 0), .downloaded)
        XCTAssertEqual(DownloadPhase(songs: local + [.notDownloaded], finished: 0, total: 0), .offered)
        XCTAssertEqual(DownloadPhase(songs: local + [.notFound], finished: 0, total: 0), .offered)
        XCTAssertNil(DownloadPhase(songs: [], finished: 0, total: 0))
    }

    @MainActor func testLocalCollectionHasNoButton() {
        let playlists = SubscribedPlaylists(preferences: .standard)
        XCTAssertNil(playlists.download(of: [UUID().uuidString]))
        XCTAssertNil(playlists.download(of: []))
    }
}
