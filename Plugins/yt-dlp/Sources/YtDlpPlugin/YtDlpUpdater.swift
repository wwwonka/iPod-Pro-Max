import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Keeps yt-dlp current by itself: YouTube changes often, and an old yt-dlp stops working.
///
/// A copy is updated and tried first, then takes the place of yt-dlp in one step. Downloads under way
/// are not disturbed, and an update that fails leaves yt-dlp as it was.
actor YtDlpUpdater {
    enum Outcome: Equatable, Sendable { case updated(String), current(String) }

    private let binary: URL
    private let workFolder: URL
    private let checkedFile: URL
    private let latestVersion: @Sendable () async throws -> String
    private var lastAttempt = Date.distantPast
    private var running: Task<Outcome, Error>?

    init(binary: URL, paths: PluginPaths, latestVersion: @escaping @Sendable () async throws -> String = { try await YtDlpUpdater.latestRelease() }) {
        self.binary = binary
        workFolder = URL(fileURLWithPath: paths.temp, isDirectory: true)
        checkedFile = URL(fileURLWithPath: paths.data, isDirectory: true).appendingPathComponent("ytdlp_checked")
        self.latestVersion = latestVersion
    }

    /// Updates yt-dlp, unless that was done less than `age` seconds ago: nil then. Callers at the same time
    /// share one update, which goes on if they are cancelled.
    @discardableResult
    func update(ifOlderThan age: TimeInterval) async throws -> Outcome? {
        if let running { return try await running.value }
        let saved = (try? FileManager.default.attributesOfItem(atPath: checkedFile.path))?[.modificationDate] as? Date
        guard Date().timeIntervalSince(max(lastAttempt, saved ?? .distantPast)) >= age else { return nil }
        lastAttempt = Date()
        let task = Task { try await run() }
        running = task
        defer { running = nil }
        let outcome = try await task.value
        try? Data().write(to: checkedFile)
        return outcome
    }

    private func run() async throws -> Outcome {
        let installed = try await version(of: binary)
        // Versions are dates.
        guard try await latestVersion() > installed else { return .current(installed) }

        let files = FileManager.default, folder = binary.deletingLastPathComponent()
        guard files.isWritableFile(atPath: folder.path) else {
            throw PluginError(code: .unsupported, message: "Update failed: the iPod is read-only")
        }
        try files.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let copy = workFolder.appendingPathComponent("update-" + binary.lastPathComponent)
        let arrival = folder.appendingPathComponent(".update-" + binary.lastPathComponent)
        defer { for file in [copy, arrival] { try? files.removeItem(at: file) } }
        for file in [copy, arrival] { try? files.removeItem(at: file) }

        try files.copyItem(at: binary, to: copy)
        // yt-dlp checks what it downloads against the checksums of its release.
        let update = try await ProcessRunner.run(executable: copy, arguments: ["-U"])
        guard update.exitCode == 0 else {
            throw PluginError(code: .network, message: "Update failed: " + YtDlpHandler.extractConciseError(from: update.stderr, fallback: update.stdout))
        }
        Self.sign(copy)
        let updated = try await version(of: copy)
        guard updated > installed else { return .current(installed) }
        try files.copyItem(at: copy, to: arrival)
        _ = try files.replaceItemAt(binary, withItemAt: arrival)
        return .updated(updated)
    }

    private func version(of binary: URL) async throws -> String {
        let result = try await ProcessRunner.run(executable: binary, arguments: ["--version"])
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.exitCode == 0, !version.isEmpty else { throw PluginError(code: .unsupported, message: "yt-dlp doesn't start.") }
        return version
    }

    /// The address of the latest release ends with its version.
    private static func latestRelease() async throws -> String {
        var request = URLRequest(url: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest")!, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let version = response.url?.lastPathComponent, version.first?.isNumber == true else {
            throw PluginError(code: .network, message: "Update failed: GitHub didn't say which version is the latest.")
        }
        return version
    }

    private static func sign(_ binary: URL) {
        #if os(macOS)
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", binary.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        guard (try? codesign.run()) != nil else { return }
        codesign.waitUntilExit()
        #endif
    }
}
