import XCTest
import iPodKit
@testable import MediaKit

final class ArtistPhotosTests: XCTestCase {
    func testDeezerURLRequiresAnArtistImageHash() {
        let base = "https://cdn-images.dzcdn.net/images/artist/"
        XCTAssertFalse(ArtistPhotoStore.isArtistPicture(base + "/1000x1000.jpg"))
        XCTAssertFalse(ArtistPhotoStore.isArtistPicture(base + "00000000000000000000000000000000/1000x1000.jpg"))
        XCTAssertTrue(ArtistPhotoStore.isArtistPicture(base + "0123456789abcdef0123456789abcdef/1000x1000.jpg"))
    }

    func testMigratedSilhouetteAllowsImmediateCollaborationRetryAndKeepsCustomPhotos() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var pixels = PixelBuffer(width: 200, height: 200, bytes: Array(repeating: 225, count: 200 * 200 * 4))
        XCTAssertFalse(ArtistPhotoStore.isSilhouette(try XCTUnwrap(ImageLoading.jpegData(from: pixels))))
        for y in 0..<200 {
            for x in 0..<200 {
                let head = (x - 100) * (x - 100) + (y - 80) * (y - 80) < 324
                let shoulders = (66...134).contains(x) && (110...136).contains(y)
                if head || shoulders {
                    for channel in 0..<3 { pixels.bytes[(y * 200 + x) * 4 + channel] = 190 }
                }
            }
        }
        let jpeg = try XCTUnwrap(ImageLoading.jpegData(from: pixels))
        try jpeg.write(to: folder.appendingPathComponent("person.jpg"))
        let collaboration = ArtistPhotoStore.normalize("A & B")
        let index = """
        {"\(collaboration)":{"file":"person.jpg","checked":0,"custom":false},
         "custom":{"file":"person.jpg","checked":0,"custom":true}}
        """
        try Data(index.utf8).write(to: folder.appendingPathComponent("index.json"))
        let photos = await ArtistPhotoStore(folder: folder).photos()
        XCTAssertNil(photos[collaboration])
        // An absent entry is eligible on the very next fetch, even after reopening.
        let data = try Data(contentsOf: folder.appendingPathComponent("index.json"))
        let migrated = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(migrated[collaboration])
        XCTAssertNotNil(migrated["custom"])
        XCTAssertEqual(photos["custom"]?.lastPathComponent, "person.jpg")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("person.jpg")), jpeg)
    }
}
