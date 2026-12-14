import Foundation
import LibraryKit

/// ADR 0013 — Optional, host-local folder organization (`Music/<Album Artist>/<Album>/`,
/// `Soundtracks/<Album>/`, `Classical/<Composer>/<Album>/`). Disabled by default.
public enum LibraryOrganizer: Sendable {
    public static let managedSectionFolders: Set<String> = ["Music", "Soundtracks", "Classical"]

    public struct PlannedMove: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let trackID: UUID
        public let trackTitle: String
        public let rootURL: URL
        public let fromURL: URL
        public let toURL: URL

        public init(
            id: UUID = UUID(),
            trackID: UUID,
            trackTitle: String,
            rootURL: URL,
            fromURL: URL,
            toURL: URL
        ) {
            self.id = id
            self.trackID = trackID
            self.trackTitle = trackTitle
            self.rootURL = rootURL
            self.fromURL = fromURL
            self.toURL = toURL
        }
    }

    public struct MoveLogEntry: Codable, Equatable, Sendable {
        public var id: UUID
        public var batchID: UUID
        public var timestamp: Date
        public var fromPath: String
        public var toPath: String

        public init(id: UUID = UUID(), batchID: UUID, timestamp: Date = Date(), fromPath: String, toPath: String) {
            self.id = id
            self.batchID = batchID
            self.timestamp = timestamp
            self.fromPath = fromPath
            self.toPath = toPath
        }
    }

    public struct MoveLogDocument: Codable, Equatable, Sendable {
        public var version: Int = 1
        public var entries: [MoveLogEntry] = []

        public init(version: Int = 1, entries: [MoveLogEntry] = []) {
            self.version = version
            self.entries = entries
        }
    }

    public struct ExecutionResult: Equatable, Sendable {
        public var movedTrackPaths: [UUID: String] = [:]
        public var movedCount: Int = 0
        public var failed: [String] = []
    }

    /// Computes the relative path under a Music root (`Music/...`, `Soundtracks/...`, or `Classical/...`).
    public static func targetRelativePath(for track: LibraryTrack) -> String {
        let ext = track.fileExtension.isEmpty
            ? URL(fileURLWithPath: track.path).pathExtension.lowercased()
            : track.fileExtension.lowercased()
        let titlePart = sanitizeComponent(track.title, fallback: "Untitled Track")
        let numberPrefix: String
        if track.trackNumber > 0 {
            let trackNum = String(format: "%02d", track.trackNumber)
            if track.discCount > 1 && track.discNumber > 0 {
                numberPrefix = "\(track.discNumber)-\(trackNum) - "
            } else {
                numberPrefix = "\(trackNum) - "
            }
        } else {
            numberPrefix = ""
        }
        let fileName = ext.isEmpty ? "\(numberPrefix)\(titlePart)" : "\(numberPrefix)\(titlePart).\(ext)"
        let albumPart = sanitizeComponent(track.album, fallback: "Unknown Album")

        switch track.resolvedSection {
        case .pop:
            let artistName = nonEmpty(track.albumArtist)
                ?? (track.compilation ? "Compilations" : nil)
                ?? nonEmpty(track.artist)
                ?? "Unknown Artist"
            let artistPart = sanitizeComponent(artistName, fallback: "Unknown Artist")
            return "Music/\(artistPart)/\(albumPart)/\(fileName)"
        case .soundtrack:
            return "Soundtracks/\(albumPart)/\(fileName)"
        case .classical:
            let composerName = nonEmpty(track.composer)
                ?? nonEmpty(track.albumArtist)
                ?? nonEmpty(track.artist)
                ?? "Unknown Composer"
            let composerPart = sanitizeComponent(composerName, fallback: "Unknown Composer")
            return "Classical/\(composerPart)/\(albumPart)/\(fileName)"
        }
    }

    /// Computes planned moves for any tracks living under `musicRoots` that are not yet at their target path.
    public static func planMoves(for tracks: [LibraryTrack], musicRoots: [URL]) -> [PlannedMove] {
        let sortedRoots = musicRoots
            .map { $0.standardizedFileURL }
            .sorted { $0.path.count > $1.path.count }
        guard !sortedRoots.isEmpty else { return [] }

        let fm = FileManager.default
        var reservedPaths = Set<String>()
        var moves: [PlannedMove] = []

        for track in tracks where track.kind == nil || track.kind == .song {
            let fromURL = URL(fileURLWithPath: track.path).standardizedFileURL
            guard fm.fileExists(atPath: fromURL.path) else { continue }
            guard let root = sortedRoots.first(where: { isDescendant(fromURL, of: $0) }) else { continue }

            let desiredRel = targetRelativePath(for: track)
            var candidateURL = root.appendingPathComponent(desiredRel, isDirectory: false).standardizedFileURL

            // Already at target (ignoring case differences if same location on case-insensitive FS).
            if candidateURL.path == fromURL.path {
                reservedPaths.insert(candidateURL.path)
                continue
            }

            if reservedPaths.contains(candidateURL.path) || (fm.fileExists(atPath: candidateURL.path) && !isSameFile(candidateURL, fromURL)) {
                candidateURL = uniquedDestination(candidateURL, reserved: reservedPaths, fm: fm)
            }
            if candidateURL.path == fromURL.path {
                reservedPaths.insert(candidateURL.path)
                continue
            }
            reservedPaths.insert(candidateURL.path)
            moves.append(PlannedMove(
                trackID: track.id,
                trackTitle: track.title,
                rootURL: root,
                fromURL: fromURL,
                toURL: candidateURL
            ))
        }
        return moves
    }

    /// Copies external tracks into the first organized `musicRoot` (or returns planned destinations).
    public static func destinationForExternalImport(
        track: LibraryTrack,
        into root: URL,
        reservedPaths: inout Set<String>
    ) -> URL {
        let fm = FileManager.default
        var dest = root.standardizedFileURL.appendingPathComponent(targetRelativePath(for: track), isDirectory: false).standardizedFileURL
        if reservedPaths.contains(dest.path) || fm.fileExists(atPath: dest.path) {
            dest = uniquedDestination(dest, reserved: reservedPaths, fm: fm)
        }
        reservedPaths.insert(dest.path)
        return dest
    }

    /// Executes planned moves, logs them to `Hosts/<hostID>/Logs/organization-moves.json`, and
    /// cleans up now-empty folders strictly inside `Music/`, `Soundtracks/`, `Classical/`.
    public static func applyMoves(_ moves: [PlannedMove], hostFolder: URL?) -> ExecutionResult {
        guard !moves.isEmpty else { return ExecutionResult() }
        let fm = FileManager.default
        var result = ExecutionResult()
        let batchID = UUID()
        var logged: [MoveLogEntry] = []
        var parentDirsToClean: [(dir: URL, root: URL)] = []

        for move in moves {
            do {
                guard fm.fileExists(atPath: move.fromURL.path) else { continue }
                try fm.createDirectory(at: move.toURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                var actualDest = move.toURL
                if fm.fileExists(atPath: actualDest.path) && !isSameFile(actualDest, move.fromURL) {
                    actualDest = uniquedDestination(actualDest, reserved: [], fm: fm)
                }
                if actualDest.path == move.fromURL.path { continue }
                try fm.moveItem(at: move.fromURL, to: actualDest)
                result.movedTrackPaths[move.trackID] = actualDest.path
                result.movedCount += 1
                parentDirsToClean.append((move.fromURL.deletingLastPathComponent(), move.rootURL))
                logged.append(MoveLogEntry(batchID: batchID, fromPath: move.fromURL.path, toPath: actualDest.path))
            } catch {
                result.failed.append("\(move.trackTitle): \(error.localizedDescription)")
            }
        }

        for (dir, root) in parentDirsToClean {
            pruneEmptyManagedDirectories(from: dir, root: root, fm: fm)
        }

        if let hostFolder, !logged.isEmpty {
            appendToLog(logged, hostFolder: hostFolder)
        }
        return result
    }

    public static func loadMoveLog(hostFolder: URL) -> MoveLogDocument {
        let dir = hostFolder.appendingPathComponent("Logs", isDirectory: true)
        return DeviceDataFolder(url: dir).read(MoveLogDocument.self, from: "organization-moves.json") ?? MoveLogDocument()
    }

    /// Reverses the most recent batch of logged moves (best-effort rollback).
    public static func undoLastBatch(hostFolder: URL, musicRoots: [URL]) -> (restored: [String: String], failed: [String]) {
        let fm = FileManager.default
        var doc = loadMoveLog(hostFolder: hostFolder)
        guard let lastBatchID = doc.entries.last?.batchID else { return ([:], []) }
        let batchEntries = doc.entries.filter { $0.batchID == lastBatchID }.reversed()
        var restored: [String: String] = [:]
        var failed: [String] = []
        let sortedRoots = musicRoots.map(\.standardizedFileURL)

        for entry in batchEntries {
            let current = URL(fileURLWithPath: entry.toPath).standardizedFileURL
            let original = URL(fileURLWithPath: entry.fromPath).standardizedFileURL
            guard fm.fileExists(atPath: current.path) else {
                failed.append("Missing moved file: \(current.lastPathComponent)")
                continue
            }
            guard !fm.fileExists(atPath: original.path) else {
                failed.append("Destination occupied: \(original.lastPathComponent)")
                continue
            }
            do {
                try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: current, to: original)
                restored[entry.toPath] = entry.fromPath
                if let root = sortedRoots.first(where: { isDescendant(current, of: $0) }) {
                    pruneEmptyManagedDirectories(from: current.deletingLastPathComponent(), root: root, fm: fm)
                }
            } catch {
                failed.append("\(current.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if failed.isEmpty {
            doc.entries.removeAll { $0.batchID == lastBatchID }
            saveMoveLog(doc, hostFolder: hostFolder)
        }
        return (restored, failed)
    }

    /// Folder-name hint for completely untagged files imported from `Soundtracks/...` or `Classical/...`.
    public static func hintedSection(for fileURL: URL, under musicRoots: [URL]) -> MusicSection? {
        let stdFile = fileURL.standardizedFileURL
        let sortedRoots = musicRoots.map(\.standardizedFileURL).sorted { $0.path.count > $1.path.count }
        for root in sortedRoots where isDescendant(stdFile, of: root) {
            let rel = String(stdFile.path.dropFirst(root.path.count + 1))
            guard let top = rel.split(separator: "/").first?.lowercased() else { return nil }
            switch top {
            case "soundtracks", "soundtrack": return .soundtrack
            case "classical": return .classical
            case "music": return .pop
            default: return nil
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func pruneEmptyManagedDirectories(from startDir: URL, root: URL, fm: FileManager) {
        let stdRoot = root.standardizedFileURL
        var current = startDir.standardizedFileURL
        while current.path.count > stdRoot.path.count && isDescendant(current, of: stdRoot) {
            let rel = String(current.path.dropFirst(stdRoot.path.count + 1))
            let topFolder = rel.split(separator: "/").first.map(String.init) ?? ""
            guard managedSectionFolders.contains(topFolder) else { break }
            guard let contents = try? fm.contentsOfDirectory(atPath: current.path) else { break }
            let significant = contents.filter { $0 != ".DS_Store" }
            guard significant.isEmpty else { break }
            if contents.contains(".DS_Store") {
                try? fm.removeItem(at: current.appendingPathComponent(".DS_Store"))
            }
            do {
                try fm.removeItem(at: current)
            } catch {
                break
            }
            current = current.deletingLastPathComponent().standardizedFileURL
        }
    }

    private static func appendToLog(_ entries: [MoveLogEntry], hostFolder: URL) {
        var doc = loadMoveLog(hostFolder: hostFolder)
        doc.entries.append(contentsOf: entries)
        if doc.entries.count > 5_000 {
            doc.entries = Array(doc.entries.suffix(5_000))
        }
        saveMoveLog(doc, hostFolder: hostFolder)
    }

    private static func saveMoveLog(_ doc: MoveLogDocument, hostFolder: URL) {
        let dir = hostFolder.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? DeviceDataFolder(url: dir).write(doc, to: "organization-moves.json")
    }

    private static func uniquedDestination(_ desired: URL, reserved: Set<String>, fm: FileManager) -> URL {
        let dir = desired.deletingLastPathComponent()
        let stem = desired.deletingPathExtension().lastPathComponent
        let ext = desired.pathExtension
        var index = 2
        while index < 10_000 {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidate = dir.appendingPathComponent(candidateName, isDirectory: false).standardizedFileURL
            if !reserved.contains(candidate.path) && !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
        return desired
    }

    private static func sanitizeComponent(_ value: String?, fallback: String) -> String {
        guard var cleaned = nonEmpty(value) else { return fallback }
        let forbidden: [Character] = ["/", ":", "\\", "\0", "*", "?", "\"", "<", ">", "|"]
        cleaned = String(cleaned.map { forbidden.contains($0) ? "_" : $0 })
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return fallback }
        if cleaned.count > 160 { cleaned = String(cleaned.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines) }
        return cleaned.isEmpty ? fallback : cleaned
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func isDescendant(_ url: URL, of root: URL) -> Bool {
        url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.path.lowercased() == b.path.lowercased() {
            let ra = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? Data
            let rb = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? Data
            if let ra, let rb { return ra == rb }
        }
        return false
    }
}
