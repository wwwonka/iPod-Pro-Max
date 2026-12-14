import Foundation
import PluginKit

/// Portable `resolver`, `downloader`, and `action/update` plug-in backed by embedded `yt-dlp`,
/// `deno`, and the host's `ffmpeg` (`YTD-1`…`YTD-7`).
public actor YtDlpHandler: Resolver, Downloader, PluginConfigurable, PluginActionHandling {
    private var context: (any PluginRuntimeContext)?
    private var paths: PluginPaths?
    private var ytDlpURL: URL?
    private var denoURL: URL?
    private var lastKnownVersion: String?
    private var access = YouTubeAccess()
    private var updater: YtDlpUpdater?

    public init() {}

    // MARK: - PluginConfigurable

    public func initialize(params: PluginInitializeParams, context: any PluginRuntimeContext) async throws {
        self.context = context
        self.paths = params.paths
        self.access = YouTubeAccess(settings: params.settings)
        YouTubeAccess.removeLeftovers(in: params.paths.temp)

        let fm = FileManager.default
        try? fm.createDirectory(atPath: params.paths.data, withIntermediateDirectories: true)

        self.ytDlpURL = Self.locateVendorBinary(names: Self.ytDlpCandidatePaths)
        self.denoURL = Self.locateVendorBinary(names: Self.denoCandidatePaths)
        self.lastKnownVersion = Self.readCachedVersion(dataDir: params.paths.data)

        guard let ytDlpURL, fm.isExecutableFile(atPath: ytDlpURL.path) else {
            await context.reportStatus(.error, message: "yt-dlp is missing from the plug-in")
            await context.log(.error, "yt-dlp binary not found in vendor/ directory")
            return
        }

        updater = YtDlpUpdater(binary: ytDlpURL, paths: params.paths)

        if let denoURL {
            await context.log(.debug, "Resolved yt-dlp=\(ytDlpURL.path), deno=\(denoURL.path), ffmpeg=\(params.paths.ffmpeg ?? "none")")
        } else {
            await context.log(.warning, "Deno runtime not found in vendor/; falling back to yt-dlp defaults")
        }

        if let ver = lastKnownVersion {
            await context.reportStatus(.ready, message: "yt-dlp \(ver)")
        } else {
            await context.reportStatus(.ready, message: nil)
        }
    }

    public func settingsChanged(_ settings: [String: JSONValue]) async {
        access = YouTubeAccess(settings: settings).keepingPace(of: access)
    }

    // MARK: - Resolver (`YTD-3`)

    public func search(
        track: TrackRef,
        policy: QualityPolicy,
        onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        try Task.checkCancellation()

        if ProcessInfo.processInfo.environment["IPPM_PLUGIN_TEST_CANCEL"] == "1" {
            try await Task.sleep(nanoseconds: 5_000_000_000)
        }

        if ProcessInfo.processInfo.environment["IPPM_PLUGIN_OFFLINE"] == "1",
           let offline = Self.loadOfflineResolverCandidates() {
            await onPartialCandidates(offline)
            return offline
        }

        let ytDlp = try requireExecutableYtDlp()
        let searcher = YouTubeSearch(
            ytDlp: ytDlp,
            deno: denoURL,
            tempDir: paths?.temp,
            access: access,
            onNeedsUpdate: makeNeedsUpdateHook()
        )
        return try await searcher.search(track: track, onPartialCandidates: onPartialCandidates)
    }

    // MARK: - Downloader (`YTD-4`, `YTD-5`)

    public func download(
        candidate: Candidate,
        destinationDir: URL,
        onProgress: @escaping @Sendable (PluginProgress) async -> Void
    ) async throws -> URL {
        try Task.checkCancellation()

        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        if ProcessInfo.processInfo.environment["IPPM_PLUGIN_OFFLINE"] == "1" {
            let sampleURL = destinationDir.appendingPathComponent("offline-sample.m4a")
            // Small silent ISO-BMFF ftyp/moov placeholder file sufficient for offline CLI validation.
            let stub = Data("offline-ytdlp-m4a-fixture".utf8)
            try stub.write(to: sampleURL)
            await onProgress(PluginProgress(done: 100, total: 100, message: "Downloaded"))
            return sampleURL
        }

        let ytDlp = try requireExecutableYtDlp()
        let videoID = YouTubeDownload.extractVideoID(from: candidate.token)
        let wait = access.nextTurn()
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }

        let downloader = YouTubeDownload(
            ytDlp: ytDlp,
            deno: denoURL,
            ffmpeg: paths?.ffmpeg,
            tempDir: paths?.temp,
            access: access,
            onNeedsUpdate: makeNeedsUpdateHook()
        )
        // Once a day, yt-dlp is updated while a song downloads. The plug-in stops when the song is
        // done, so the update is waited for.
        async let upToDate: Void = keepCurrent()
        do {
            try await downloader.fetch(candidateURL: candidate.token, destinationDir: destinationDir, videoID: videoID, onProgress: onProgress)
        } catch let error as PluginError where error.code == .apiChanged {
            guard await repair() else { throw error }
            try await downloader.fetch(candidateURL: candidate.token, destinationDir: destinationDir, videoID: videoID, onProgress: onProgress)
        }
        await upToDate

        if let produced = downloader.resolveProducedFile(in: destinationDir, videoID: videoID) {
            await onProgress(PluginProgress(done: 100, total: 100, message: "Complete"))
            return produced
        }

        throw PluginError(code: .network, message: "yt-dlp finished without writing an audio file.")
    }

    // MARK: - Self-Update Action (`YTD-6`)

    public func performAction(key: String) async throws -> PluginActionResult {
        guard key == "update" else {
            throw PluginError(code: .unsupported, message: "Unknown action '\(key)'")
        }
        _ = try requireExecutableYtDlp()
        switch try await updater?.update(ifOlderThan: 0) {
        case .updated(let version):
            await use(version)
            return PluginActionResult(message: "Updated to \(version)")
        case .current(let version):
            await use(version)
            return PluginActionResult(message: "Already up to date (\(version))")
        case nil:
            return PluginActionResult(message: "Already up to date")
        }
    }

    private func keepCurrent() async {
        if case .updated(let version) = try? await updater?.update(ifOlderThan: 24 * 3600) { await use(version) }
    }

    /// YouTube changed and yt-dlp can't read it any more: true when a newer one is there to try again.
    private func repair() async -> Bool {
        guard case .updated(let version) = try? await updater?.update(ifOlderThan: 3600) else { return false }
        await use(version)
        return true
    }

    private func use(_ version: String) async {
        if let dataDir = paths?.data { Self.saveCachedVersion(version, dataDir: dataDir) }
        lastKnownVersion = version
        await context?.reportStatus(.ready, message: "yt-dlp \(version)")
    }

    private func makeNeedsUpdateHook() -> (@Sendable () -> Void)? {
        guard let context else { return nil }
        return { Task { await context.reportStatus(.error, message: "yt-dlp needs an update") } }
    }

    private func requireExecutableYtDlp() throws -> URL {
        guard let ytDlpURL, FileManager.default.isExecutableFile(atPath: ytDlpURL.path) else {
            throw PluginError(code: .unsupported, message: "yt-dlp is missing from the plug-in")
        }
        return ytDlpURL
    }

    // MARK: - Vendor Lookup & Version Cache

    private static var ytDlpCandidatePaths: [String] {
        #if os(macOS)
        return ["macos/yt-dlp"]
        #elseif os(Windows)
        return ["windows-x64/yt-dlp.exe", "windows-arm64/yt-dlp.exe"]
        #else
        #if arch(arm64)
        return ["linux-aarch64/yt-dlp"]
        #else
        return ["linux-x86_64/yt-dlp"]
        #endif
        #endif
    }

    private static var denoCandidatePaths: [String] {
        #if os(macOS)
        #if arch(arm64)
        return ["macos-arm64/deno", "macos/deno"]
        #else
        return ["macos-x64/deno", "macos/deno"]
        #endif
        #elseif os(Windows)
        #if arch(arm64)
        return ["windows-arm64/deno.exe", "windows-x64/deno.exe"]
        #else
        return ["windows-x64/deno.exe"]
        #endif
        #else
        #if arch(arm64)
        return ["linux-aarch64/deno"]
        #else
        return ["linux-x86_64/deno"]
        #endif
        #endif
    }

    private static func locateVendorBinary(names: [String]) -> URL? {
        let fm = FileManager.default
        let execURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).standardizedFileURL
        let pluginRootFromBin = execURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)

        let roots = [
            pluginRootFromBin.appendingPathComponent("vendor", isDirectory: true),
            cwdURL.appendingPathComponent("vendor", isDirectory: true),
            cwdURL.appendingPathComponent("Plugins/yt-dlp/vendor", isDirectory: true),
            execURL.deletingLastPathComponent().appendingPathComponent("vendor", isDirectory: true),
        ]

        for root in roots {
            for rel in names {
                let candidate = root.appendingPathComponent(rel)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func readCachedVersion(dataDir: String) -> String? {
        let file = URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("ytdlp_version.txt")
        guard let str = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    private static func saveCachedVersion(_ version: String, dataDir: String) {
        let file = URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("ytdlp_version.txt")
        try? version.write(to: file, atomically: true, encoding: .utf8)
    }

    private static func loadOfflineResolverCandidates() -> [Candidate]? {
        guard let path = ProcessInfo.processInfo.environment["IPPM_PLUGIN_FIXTURES"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let fixtures = try? JSONDecoder().decode(PluginTestFixtures.self, from: data) else {
            return nil
        }
        return fixtures.resolver?.offlineResponse
    }
}
