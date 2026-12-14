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

    // MARK: Updating by itself

    #if !os(Windows)
    func testAnUpdateReplacesYtDlpOnlyWhenItWorks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["vendor", "data"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        let binary = root.appendingPathComponent("vendor/yt-dlp")
        let paths = PluginPaths(data: root.appendingPathComponent("data").path, cache: root.path, temp: root.appendingPathComponent("temp").path, ffmpeg: nil)
        /// A yt-dlp that becomes `next` when it updates.
        func install(_ version: String, next: String) throws {
            try Data("#!/bin/sh\nif [ \"$1\" = -U ]; then \(next); else echo \(version); fi\n".utf8).write(to: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }
        func installed() throws -> String { try String(contentsOf: binary, encoding: .utf8) }

        try install("2026.10.26", next: "exit 1")
        let before = try installed()
        let failing = YtDlpUpdater(binary: binary, paths: paths) { "2026.12.12" }
        do { try await failing.update(ifOlderThan: 3600); XCTFail("The update should fail") } catch {}
        XCTAssertEqual(try installed(), before)
        let again = try await failing.update(ifOlderThan: 3600)
        XCTAssertNil(again, "A failure isn't tried again at once")

        try install("2026.10.26", next: "printf '#!/bin/sh\\necho 2026.12.12\\n' > \"$0.new\"; chmod +x \"$0.new\"; mv \"$0.new\" \"$0\"")
        let updater = YtDlpUpdater(binary: binary, paths: paths) { "2026.12.12" }
        async let first = updater.update(ifOlderThan: 3600)
        async let second = updater.update(ifOlderThan: 3600)
        let outcomes = try await [first, second]
        XCTAssertTrue(outcomes.contains(.updated("2026.12.12")))
        XCTAssertEqual(try installed(), "#!/bin/sh\necho 2026.12.12\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("vendor").path), ["yt-dlp"])

        // The next launch remembers it, and a check asked for is always done.
        let next = YtDlpUpdater(binary: binary, paths: paths) { "2026.12.12" }
        let notDue = try await next.update(ifOlderThan: 24 * 3600), asked = try await next.update(ifOlderThan: 0)
        XCTAssertNil(notDue)
        XCTAssertEqual(asked, .current("2026.12.12"))
    }

    func testProcessRunnerStreamsLinesCapturesOutputAndTerminatesOnCancel() async throws {
        let lines = LineRecorder()
        let out = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'first\\nsecond\\n'; printf 'warn\\n' >&2"]
        ) { line in
            lines.append(line)
        }
        XCTAssertEqual(out.exitCode, 0)
        XCTAssertEqual(out.stdout, "first\nsecond\n")
        XCTAssertEqual(out.stderr, "warn\n")
        XCTAssertEqual(lines.snapshot(), ["first", "second"])

        let started = Date()
        let task = Task {
            try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "sleep 10"]
            )
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        _ = try? await task.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.0)
    }

    func testConciseErrorExtraction() {
        XCTAssertEqual(
            YtDlpHandler.extractConciseError(from: "WARNING: minor\nERROR: Video unavailable\n", fallback: ""),
            "Video unavailable"
        )
        XCTAssertEqual(
            YtDlpHandler.extractConciseError(from: "", fallback: "first line\nlast line"),
            "last line"
        )
    }
    #endif
}

private final class LineRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func append(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return items }
}
