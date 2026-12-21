import XCTest
@testable import AppLogic

final class ArtistScrollPolicyTests: XCTestCase {
    func testAFavouriteKeepsThePlace() {
        // Marking a song as a favourite rebuilds the same albums in new storage.
        XCTAssertTrue(ArtistScrollPolicy.keepsPlace(sameArtist: true, oldAlbums: ["a", "b"], newAlbums: ["a", "b"]))
    }
    func testAnotherArtistOrOtherAlbumsStartFromTheTop() {
        XCTAssertFalse(ArtistScrollPolicy.keepsPlace(sameArtist: false, oldAlbums: ["a"], newAlbums: ["a"]))
        XCTAssertFalse(ArtistScrollPolicy.keepsPlace(sameArtist: true, oldAlbums: ["a", "b"], newAlbums: ["a"]))
    }
}
