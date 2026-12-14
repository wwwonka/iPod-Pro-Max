import Foundation
import PluginKit
@testable import TemplatePlugin
import XCTest

final class TemplatePluginTests: XCTestCase {
    private static func repoRoot(file: String = #filePath) -> URL {
        URL(fileURLWithPath: file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ippm-template-plugin-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testManifestURLPatternsAndBadge() throws {
        let pluginFolder = Self.repoRoot().appendingPathComponent("Plugins/Template", isDirectory: true)
        let validated = try ManifestValidator.loadAndValidate(from: pluginFolder.appendingPathComponent("plugin.json"))
        let manifest = validated.manifest

        XCTAssertEqual(manifest.id, "template")
        XCTAssertEqual(manifest.knownRoles, [.playlistSource, .resolver])
        XCTAssertNil(manifest.requiresConsent)
        XCTAssertFalse(PluginManifest.isBuiltIn(manifest.id))

        XCTAssertTrue(manifest.matchesURL("template://playlist/morning-focus"))
        XCTAssertTrue(manifest.matchesURL("https://example.com/playlists/morning-focus?ref=demo"))
        XCTAssertFalse(manifest.matchesURL("https://example.com/tracks/123"))
        XCTAssertFalse(manifest.matchesURL("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"))

        let badgeData = try Data(contentsOf: pluginFolder.appendingPathComponent("badge.svg"))
        let badge = try SVGBadgeParser.parse(data: badgeData)
        XCTAssertGreaterThan(badge.steps.count, 0)
    }

    func testPlaylistSourceSettingsAndErrors() async throws {
        let handler = TemplateHandler()
        let recorder = TemplateTestRuntimeRecorder()
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try await handler.initialize(
            params: PluginInitializeParams(
                host: .current(),
                paths: PluginPaths(data: dir.path, cache: dir.path, temp: dir.path),
                settings: ["includeBonusTracks": .bool(false)]
            ),
            context: recorder
        )

        let base = try await handler.fetch(url: URL(string: "https://example.com/playlists/morning-focus")!)
        XCTAssertEqual(base.playlist.source, "template")
        XCTAssertEqual(base.playlist.sourceID, "morning-focus")
        XCTAssertEqual(base.tracks.count, 2)
        XCTAssertEqual(
            base.playlist.revision,
            TemplateHandler.computeRevision(title: base.playlist.title, trackIDs: base.tracks.map(\.sourceID))
        )

        await handler.settingsChanged(["includeBonusTracks": .bool(true)])
        let withBonus = try await handler.fetch(url: URL(string: "template://playlist/morning-focus")!)
        XCTAssertEqual(withBonus.tracks.count, 3)
        XCTAssertNotEqual(withBonus.playlist.revision, base.playlist.revision)

        do {
            _ = try await handler.fetch(url: URL(string: "template://playlist/does-not-exist")!)
            XCTFail("Expected .notFound")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .notFound)
        }

        do {
            _ = try await handler.fetch(url: URL(string: "https://other.example.org/playlists/morning-focus")!)
            XCTFail("Expected .unsupported")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .unsupported)
        }
    }

    func testResolverSearchQualityFilteringAndPartialCallback() async throws {
        let handler = TemplateHandler()
        let recorder = TemplateTestRuntimeRecorder()
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try await handler.initialize(
            params: PluginInitializeParams(
                host: .current(),
                paths: PluginPaths(data: dir.path, cache: dir.path, temp: dir.path)
            ),
            context: recorder
        )

        let track = TrackRef(
            source: "template",
            sourceID: "trk-1",
            title: "Paper Lanterns",
            artists: ["Northbound Quartet"]
        )

        let partialBox = PartialCandidatesBox()
        let all = try await handler.search(track: track, policy: QualityPolicy(minimumBitrateKbps: 192)) { batch in
            await partialBox.append(batch)
        }
        let partialCount = await partialBox.count()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(partialCount, 2)

        let losslessOnly = try await handler.search(track: track, policy: QualityPolicy(minimumBitrateKbps: 500))
        XCTAssertEqual(losslessOnly.map(\.container), ["flac"])

        let missing = try await handler.search(
            track: TrackRef(source: "template", sourceID: "none", title: "Unknown Song", artists: ["Nobody"]),
            policy: QualityPolicy()
        )
        XCTAssertTrue(missing.isEmpty)

        do {
            _ = try await handler.search(
                track: TrackRef(source: "template", sourceID: "empty", title: "   ", artists: []),
                policy: QualityPolicy()
            )
            XCTFail("Expected .notFound for empty title")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .notFound)
        }
    }

    func testTemplatePluginOfflineConformance() async throws {
        let sourceFolder = Self.repoRoot().appendingPathComponent("Plugins/Template", isDirectory: true)
        let validated = try ManifestValidator.loadAndValidate(from: sourceFolder.appendingPathComponent("plugin.json"))
        let execRel = try XCTUnwrap(validated.executableRelativePath)

        // SwiftPM places built executable dependencies next to the .xctest bundle.
        let testBinDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let builtExecutable = testBinDir.appendingPathComponent("TemplatePlugin")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: builtExecutable.path),
            "Expected built TemplatePlugin executable at \(builtExecutable.path)"
        )

        // Stage a disposable copy of Plugins/Template with the built binary so this test
        // always exercises the full out-of-process RPC conformance checks without modifying the repo.
        let stagedFolder = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: stagedFolder) }

        let fm = FileManager.default
        try fm.copyItem(
            at: sourceFolder.appendingPathComponent("plugin.json"),
            to: stagedFolder.appendingPathComponent("plugin.json")
        )
        try fm.copyItem(
            at: sourceFolder.appendingPathComponent("badge.svg"),
            to: stagedFolder.appendingPathComponent("badge.svg")
        )
        let stagedTests = stagedFolder.appendingPathComponent("Tests", isDirectory: true)
        try fm.createDirectory(at: stagedTests, withIntermediateDirectories: true)
        try fm.copyItem(
            at: sourceFolder.appendingPathComponent("Tests/fixtures.json"),
            to: stagedTests.appendingPathComponent("fixtures.json")
        )
        let stagedExecutable = stagedFolder.appendingPathComponent(execRel)
        try fm.createDirectory(at: stagedExecutable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: builtExecutable, to: stagedExecutable)

        let report = await PluginCLI.runConformanceTests(folderURL: stagedFolder, offline: true)
        for check in report.results {
            XCTAssertTrue(check.passed, "Check '\(check.name)' failed: \(check.detail)")
        }
        XCTAssertEqual(report.totalCount, 8)
        XCTAssertTrue(report.allPassed)
    }
}

private actor PartialCandidatesBox {
    private var items: [Candidate] = []
    func append(_ batch: [Candidate]) { items.append(contentsOf: batch) }
    func count() -> Int { items.count }
}

private final class TemplateTestRuntimeRecorder: PluginRuntimeContext, @unchecked Sendable {
    func log(_ level: PluginLogLevel, _ message: String) async {}
    func reportStatus(_ state: PluginRuntimeState, message: String?) async {}
    func reportAccountStatus(_ status: PluginAccountStatus) async {}
}
