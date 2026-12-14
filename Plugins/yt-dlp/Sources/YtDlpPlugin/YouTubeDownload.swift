import Foundation
import PluginKit

/// Downloads audio tracks from YouTube via yt-dlp with format fallback, progress parsing, and cleanup (`YTD-4`, `YTD-5`).
struct YouTubeDownload: Sendable {
    private let ytDlp: URL
    private let deno: URL?
    private let ffmpeg: String?
    private let tempDir: String?
    private let access: YouTubeAccess
    private let onNeedsUpdate: (@Sendable () -> Void)?
    private let runProcess: ProcessRunner.Execute

    init(
        ytDlp: URL,
        deno: URL?,
        ffmpeg: String?,
        tempDir: String?,
        access: YouTubeAccess,
        onNeedsUpdate: (@Sendable () -> Void)? = nil,
        runProcess: @escaping ProcessRunner.Execute = { try await ProcessRunner.run(executable: $0, arguments: $1, onStdoutLine: $2) }
    ) {
        self.ytDlp = ytDlp
        self.deno = deno
        self.ffmpeg = ffmpeg
        self.tempDir = tempDir
        self.access = access
        self.onNeedsUpdate = onNeedsUpdate
        self.runProcess = runProcess
    }

    func fetch(
        candidateURL: String,
        destinationDir: URL,
        videoID: String,
        onProgress: @escaping @Sendable (PluginProgress) async -> Void
    ) async throws {
        let outputTemplate = destinationDir.appendingPathComponent("\(videoID).%(ext)s").path
        do {
            try await runAttempt(
                formatSelector: "bestaudio[ext=m4a]/bestaudio",
                candidateURL: candidateURL,
                outputTemplate: outputTemplate,
                destinationDir: destinationDir,
                videoID: videoID,
                onProgress: onProgress
            )
        } catch let pErr as PluginError where pErr.code == .network || pErr.code == .unsupported {
            // Retry with generic bestaudio (e.g. Opus/WebM -> AAC 256 kbps via ffmpeg) if m4a stream HTTP 403s.
            Self.cleanupPartialFiles(in: destinationDir, prefix: videoID)
            try await runAttempt(
                formatSelector: "bestaudio",
                candidateURL: candidateURL,
                outputTemplate: outputTemplate,
                destinationDir: destinationDir,
                videoID: videoID,
                onProgress: onProgress
            )
        }
    }

    func resolveProducedFile(in destinationDir: URL, videoID: String) -> URL? {
        let fm = FileManager.default
        let finalM4A = destinationDir.appendingPathComponent("\(videoID).m4a")
        if fm.fileExists(atPath: finalM4A.path) {
            return finalM4A
        }
        // Locate produced audio file even if yt-dlp kept a different m4a casing/suffix.
        return try? fm.contentsOfDirectory(at: destinationDir, includingPropertiesForKeys: nil)
            .first(where: { $0.deletingPathExtension().lastPathComponent == videoID && !$0.lastPathComponent.hasSuffix(".part") })
    }

    private func runAttempt(
        formatSelector: String,
        candidateURL: String,
        outputTemplate: String,
        destinationDir: URL,
        videoID: String,
        onProgress: @escaping @Sendable (PluginProgress) async -> Void
    ) async throws {
        var args = [
            "--no-playlist",
            "--no-part",
            "--no-mtime",
            "--no-embed-thumbnail",
            "--no-warnings",
            "-f", formatSelector,
            "-x",
            "--audio-format", "m4a",
            "--audio-quality", "256K",
            "--newline",
            "--progress-template", "%(progress._percent_str)s",
        ]
        if let ffmpeg, !ffmpeg.isEmpty {
            args += ["--ffmpeg-location", ffmpeg]
        }
        if let deno {
            args += ["--js-runtimes", "deno:\(deno.path)"]
        }
        args += ["-o", outputTemplate, candidateURL]

        do {
            let res = try await access.signedIn(in: tempDir) { account in
                try await runProcess(ytDlp, account + args) { line in
                    if let pct = Self.parseProgressPercent(line) {
                        Task { await onProgress(PluginProgress(done: pct, total: 100, message: "Downloading…")) }
                    }
                }
            }
            if res.exitCode != 0 {
                Self.cleanupPartialFiles(in: destinationDir, prefix: videoID)
                throw YtDlpFailure.classify(
                    stdout: res.stdout,
                    stderr: res.stderr,
                    usesAccount: access.usesAccount,
                    defaultMessage: "YouTube download failed.",
                    onNeedsUpdate: onNeedsUpdate
                )
            }
        } catch is CancellationError {
            Self.cleanupPartialFiles(in: destinationDir, prefix: videoID)
            throw CancellationError()
        } catch {
            Self.cleanupPartialFiles(in: destinationDir, prefix: videoID)
            throw error
        }
    }

    static func parseProgressPercent(_ line: String) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("%") else { return nil }
        let numeric = trimmed.dropLast().trimmingCharacters(in: .whitespaces)
        guard let val = Double(numeric), val.isFinite else { return nil }
        return min(max(val, 0), 100)
    }

    static func extractVideoID(from urlString: String) -> String {
        if let components = URLComponents(string: urlString),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return sanitizeFilenameComponent(v)
        }
        if let last = URL(string: urlString)?.lastPathComponent, !last.isEmpty, last != "watch" {
            return sanitizeFilenameComponent(last)
        }
        var hasher = SHA256()
        hasher.update(data: Data(urlString.utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private static func sanitizeFilenameComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }

    private static func cleanupPartialFiles(in dir: URL, prefix: String) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(prefix) {
            try? fm.removeItem(at: item)
        }
    }
}
