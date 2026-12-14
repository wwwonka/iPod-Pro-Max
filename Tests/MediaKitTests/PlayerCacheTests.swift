import XCTest
@testable import MediaKit
import LibraryKit

final class PlayerCacheTests: XCTestCase {
    func testPlayerAndPluginSettingsRoundTripTogether() throws {
        var value = PortableSettings()
        value.playerLCDMode = "spectrum"; value.temporaryCacheLimitMB = 500; value.clearWaveformsOnExit = true
        value.preferredFormats = ["flac", "mp3"]; value.minimumBitrateKbps = 256; value.acceptYouTubeFallback = false
        let decoded = try JSONDecoder().decode(PortableSettings.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded.playerLCDMode, "spectrum"); XCTAssertEqual(decoded.temporaryCacheLimitMB, 500)
        XCTAssertTrue(decoded.clearWaveformsOnExit)
        XCTAssertEqual(decoded.preferredFormats, ["flac", "mp3"]); XCTAssertEqual(decoded.minimumBitrateKbps, 256)
        XCTAssertEqual(decoded.acceptYouTubeFallback, false)
    }
    func testOtherCacheSessionCannotUnlinkLiveWork() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = TemporaryMediaCache(root: root), second = TemporaryMediaCache(root: root)
        let file = first.scratchURL(extension: "spectrum")
        try Data([1, 2]).write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        second.configure(MediaCachePolicy(), launchCleanup: true)
        second.clear(.scratch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try writer.seekToEnd(); try writer.write(contentsOf: Data([3])); try writer.close()
        first.commitScratch(file, category: .spectrum, key: "live")
        XCTAssertEqual(first.read(.spectrum, key: "live"), Data([1, 2, 3]))
        XCTAssertNotEqual(first.scratchURL().deletingLastPathComponent(), second.scratchURL().deletingLastPathComponent())
    }
    func testLaunchReapsDeadSessionsButPreservesUnownedLegacyFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = TemporaryMediaCache(root: root)
        let folder = cache.directory(.scratch)
        let abandoned = folder.appendingPathComponent("2147483647-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: true)
        try Data([0]).write(to: abandoned.appendingPathComponent("old.tmp"))
        let legacy = folder.appendingPathComponent("old-build.tmp")
        try Data([0]).write(to: legacy)
        cache.configure(MediaCachePolicy(), launchCleanup: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
    }
    func testCacheRevisionKeysAndUnlinkDoesNotInvalidateRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = TemporaryMediaCache(root: root)
        let key = TemporaryMediaCache.key(path: "/private/song", size: 10, modified: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(key.count, 40); XCTAssertFalse(key.contains("song"))
        XCTAssertNotEqual(key, TemporaryMediaCache.key(path: "/private/song", size: 11, modified: Date(timeIntervalSince1970: 1)))
        XCTAssertNotEqual(key, TemporaryMediaCache.key(path: "/private/song", size: 10, modified: Date(timeIntervalSince1970: 2)))
        cache.write(Data([1,2,3]), category: .waveforms, key: key)
        let retained = cache.read(.waveforms, key: key)
        XCTAssertNil(cache.read(.waveforms, key: key, version: 2))
        cache.clear(); XCTAssertNil(cache.read(.waveforms, key: key)); XCTAssertEqual(retained, Data([1,2,3]))
        try? FileManager.default.removeItem(at: root)
        cache.write(Data([4]), category: .waveforms, key: key)
        XCTAssertEqual(cache.read(.waveforms, key: key), Data([4]))
    }
    func testCacheLRULimitCleanupAndExitPolicy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = TemporaryMediaCache(root: root)
        cache.write(Data([1,1,1]), category: .spectrum, key: "a")
        cache.write(Data([2,2,2]), category: .waveforms, key: "b")
        let a = cache.directory(.spectrum).appendingPathComponent("v1-a.bin")
        let b = cache.directory(.waveforms).appendingPathComponent("v1-b.bin")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: a.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: b.path)
        cache.touch(.waveforms, key: "b")
        cache.write(Data([3,3,3]), category: .spectrum, key: "c")
        var policy = MediaCachePolicy(); policy.limitBytes = 6; policy.clearSpectrumOnExit = true
        cache.configure(policy)
        XCTAssertNil(cache.read(.spectrum, key: "a"))
        XCTAssertEqual(cache.read(.waveforms, key: "b"), Data([2,2,2]))
        XCTAssertEqual(cache.sizes().values.reduce(0, +), 6)
        let scratch = cache.scratchURL(); try Data([0]).write(to: scratch)
        let other = TemporaryMediaCache(root: root); other.configure(policy, launchCleanup: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.path))
        let obsolete = cache.directory(.spectrum).appendingPathComponent("v0-obsolete.bin"); try Data([0]).write(to: obsolete)
        let freshLaunch = TemporaryMediaCache(root: root); freshLaunch.configure(policy, launchCleanup: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: obsolete.path))
        cache.cleanupOnExit(); XCTAssertEqual(cache.sizes()["Spectrum"], 0)
        XCTAssertEqual(cache.sizes()["Waveforms"], 3)
    }
    func testCacheFailureFallsBackWithoutThrowing() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file); defer { try? FileManager.default.removeItem(at: file) }
        let cache = TemporaryMediaCache(root: file)
        cache.write(Data([1]), category: .spectrum, key: "a")
        XCTAssertNil(cache.read(.spectrum, key: "a")); cache.clear()
    }
    func testPortableCacheSettingsDefaults() throws {
        let defaults = try JSONDecoder().decode(PortableSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(defaults.temporaryCacheLimitMB, 200); XCTAssertFalse(defaults.clearSpectrumOnExit)
        var value = defaults; value.clearWaveformsOnExit = true; value.temporaryCacheLimitMB = 500
        let restored = try JSONDecoder().decode(PortableSettings.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(restored.temporaryCacheLimitMB, 500); XCTAssertTrue(restored.clearWaveformsOnExit)
    }
}
