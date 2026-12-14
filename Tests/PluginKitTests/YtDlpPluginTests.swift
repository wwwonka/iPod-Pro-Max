import Foundation
import PluginKit
import XCTest
@testable import YtDlpPlugin

final class YtDlpPluginTests: XCTestCase {
    func testSearchEntryParsingHintsAndFiltering() {
        let track = TrackRef(
            source: "spotify",
            sourceID: "tr-1",
            title: "Man I Need",
            artists: ["Olivia Dean"],
            album: "The Art of Loving",
            durationMs: 184_000
        )

        // YouTube Music / Topic channel gets hint 0.9
        let topicJSON: [String: Any] = [
            "id": "fsGjRf-N71I",
            "title": "Man I Need",
            "channel": "Olivia Dean - Topic",
            "duration": 184,
            "ie_key": "Youtube",
            "abr": 130.0,
            "ext": "m4a",
        ]
        let topicCand = YtDlpHandler.parseSearchEntry(topicJSON, isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: track)
        XCTAssertEqual(topicCand?.hint, 0.9)
        XCTAssertEqual(topicCand?.bitrateKbps, 130)
        XCTAssertEqual(topicCand?.container, "m4a")
        XCTAssertEqual(topicCand?.displayName, "Man I Need — Olivia Dean - Topic")

        // Artist / VEVO channel gets hint 0.6
        let vevoJSON: [String: Any] = [
            "id": "oIv_Y2RPQ_A",
            "title": "Olivia Dean - Man I Need",
            "channel": "OliviaDeanVEVO",
            "duration": 202,
            "ie_key": "Youtube",
        ]
        let vevoCand = YtDlpHandler.parseSearchEntry(vevoJSON, isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: track)
        XCTAssertEqual(vevoCand?.hint, 0.6)

        // Third-party uploader gets hint 0.3
        let thirdJSON: [String: Any] = [
            "id": "x1o2NuPWRCg",
            "title": "Man I Need - Olivia Dean (Lyrics)",
            "channel": "Pizza Music",
            "ie_key": "Youtube",
        ]
        let thirdCand = YtDlpHandler.parseSearchEntry(thirdJSON, isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: track)
        XCTAssertEqual(thirdCand?.hint, 0.3)

        // Browse tabs & restricted entries excluded (`YTD-3`)
        XCTAssertNil(YtDlpHandler.parseSearchEntry(["id": "UC123", "title": "Artist", "ie_key": "YoutubeTab"], isYTMusic: true, primaryArtist: "Olivia Dean", fallbackTrack: track))
        XCTAssertNil(YtDlpHandler.parseSearchEntry(["id": "vid", "title": "Age", "age_limit": 18, "ie_key": "Youtube"], isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: track))
        XCTAssertNil(YtDlpHandler.parseSearchEntry(["id": "vid", "title": "Premiere", "live_status": "is_upcoming", "ie_key": "Youtube"], isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: track))
    }

    func testProgressPercentParser() {
        XCTAssertEqual(YtDlpHandler.parseProgressPercent("  42.5%"), 42.5)
        XCTAssertEqual(YtDlpHandler.parseProgressPercent("100.0%"), 100.0)
        XCTAssertEqual(YtDlpHandler.parseProgressPercent("125%"), 100.0)
        XCTAssertNil(YtDlpHandler.parseProgressPercent("[ExtractAudio] Destination: out.m4a"))
    }

    func testVideoVersionDetectionAndHintOrdering() {
        let videoRef = TrackRef(source: "spotify", sourceID: "v1", title: "Dive (Official Video)", artists: ["Olivia Dean"])
        let albumRef = TrackRef(source: "spotify", sourceID: "a1", title: "Dive", artists: ["Olivia Dean"])
        XCTAssertTrue(YtDlpHandler.isVideoVersionTrack(videoRef))
        XCTAssertFalse(YtDlpHandler.isVideoVersionTrack(albumRef))

        let topicJSON: [String: Any] = [
            "id": "t1",
            "title": "Dive",
            "channel": "Olivia Dean - Topic",
            "duration": 200,
        ]
        let videoJSON: [String: Any] = [
            "id": "v1",
            "title": "Olivia Dean - Dive (Official Video)",
            "channel": "OliviaDeanVEVO",
            "duration": 215,
        ]
        let topicCand = YtDlpHandler.parseSearchEntry(topicJSON, isYTMusic: true, primaryArtist: "Olivia Dean", fallbackTrack: videoRef, preferVideo: true)
        let videoCand = YtDlpHandler.parseSearchEntry(videoJSON, isYTMusic: false, primaryArtist: "Olivia Dean", fallbackTrack: videoRef, preferVideo: true)
        XCTAssertEqual(topicCand?.hint, 0.2)
        XCTAssertEqual(videoCand?.hint, 0.9)
    }

    // MARK: The user's account

    private let account: [String: JSONValue] = ["account": .object(["cookie": .string("SID=a=b; __Secure-3PAPISID=c/d")])]

    func testTheSessionIsOnlyInAPrivateFileWhileYtDlpRuns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await YouTubeAccess(settings: account).signedIn(in: folder.path) { arguments in
            XCTAssertEqual(arguments.first, "--cookies")
            let path = arguments[1]
            let text = try String(contentsOfFile: path, encoding: .utf8)
            XCTAssertTrue(text.hasPrefix("# Netscape HTTP Cookie File\n"))
            XCTAssertTrue(text.contains(".youtube.com\tTRUE\t/\tTRUE\t0\tSID\ta=b\n"))
            XCTAssertTrue(text.contains("\t__Secure-3PAPISID\tc/d\n"))
            #if !os(Windows)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
            #endif
            return path
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))

        struct Stopped: Error {}
        do { try await YouTubeAccess(settings: account).signedIn(in: folder.path) { _ in throw Stopped() } } catch is Stopped {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        let guest = try await YouTubeAccess().signedIn(in: folder.path) { $0 }
        XCTAssertEqual(guest, [])
    }

    func testSongsAreSpacedOutAfterAnAlbum() {
        let now = Date()
        var guest = YouTubeAccess()
        for _ in 0..<YouTubeAccess.burst { XCTAssertEqual(guest.nextTurn(now: now), 0) }
        XCTAssertEqual(guest.nextTurn(now: now), 12, accuracy: 0.01)
        var signedIn = YouTubeAccess(settings: account).keepingPace(of: guest)
        XCTAssertGreaterThan(signedIn.nextTurn(now: now), 12)
        XCTAssertEqual(signedIn.nextTurn(now: now.addingTimeInterval(3600)), 0)
    }

    func testTheSessionIsGivenOnlyWhenTheUserAllowsIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = PluginRegistry(iPodRoot: root)
        try registry.accountStore().save(StoredAccountRecord(accountID: "google", credentials: ["cookie": "SID=a"]))
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Plugins/yt-dlp/plugin.json")
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf: file))

        XCTAssertFalse(YouTubeAccess(settings: registry.settings(for: manifest)).usesAccount)
        try registry.settingsStore(for: "yt-dlp").saveSettingsDict(["useAccount": .bool(true)])
        XCTAssertTrue(YouTubeAccess(settings: registry.settings(for: manifest)).usesAccount)
        try registry.accountStore().clear(accountID: "google")
        XCTAssertFalse(YouTubeAccess(settings: registry.settings(for: manifest)).usesAccount)
    }
}
