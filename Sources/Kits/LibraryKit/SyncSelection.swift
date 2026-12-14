import Foundation

/// Selection state for an album, artist, or other group of songs on the connected iPod.
public enum SyncSelectionState: Equatable, Sendable {
    case all
    case none
    case partial
}

/// Host-independent representation of one song for Sync selection matching and persistence.
public struct SyncSelectionTarget: Equatable, Hashable, Sendable {
    public var trackID: UUID
    public var audioFingerprint: String?
    public var fileFingerprint: String?
    public var title: String
    public var artist: String?
    public var relativePath: String?

    public init(
        trackID: UUID,
        audioFingerprint: String?,
        fileFingerprint: String? = nil,
        title: String,
        artist: String? = nil,
        relativePath: String? = nil
    ) {
        self.trackID = trackID
        self.audioFingerprint = audioFingerprint
        self.fileFingerprint = fileFingerprint
        self.title = title
        self.artist = artist
        self.relativePath = relativePath
    }

    /// Stable key written into `sync-selection.json`: prefers audio-only fingerprint, falling back
    /// to whole-file fingerprint or a deterministic metadata/path key if fingerprinting is pending.
    public var persistentIdentity: String {
        if let audioFingerprint, !audioFingerprint.isEmpty { return audioFingerprint }
        if let fileFingerprint, !fileFingerprint.isEmpty { return fileFingerprint }
        if let relativePath, !relativePath.isEmpty { return "rel:" + relativePath }
        return "meta:\(Self.normalized(title))|\(Self.normalized(artist ?? ""))"
    }

    static func normalized(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Stored on each iPod in `Persistent Data/sync-selection.json` (ADR 0010).
public struct SyncSelectionDocument: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Hashable, Sendable {
        public var audioFingerprint: String
        public var title: String
        public var artist: String?
        public var relativePath: String?
        public var included: Bool
        public var updatedAt: Date

        public init(
            audioFingerprint: String,
            title: String,
            artist: String? = nil,
            relativePath: String? = nil,
            included: Bool,
            updatedAt: Date = Date()
        ) {
            self.audioFingerprint = audioFingerprint
            self.title = title
            self.artist = artist
            self.relativePath = relativePath
            self.included = included
            self.updatedAt = updatedAt
        }
    }

    public var version: Int = 1
    public var entries: [Entry] = []

    public init(version: Int = 1, entries: [Entry] = []) {
        self.version = version
        self.entries = entries
    }
}

/// Pure, O(1)-lookup Sync selection rules shared across all platforms and unit tests.
public enum SyncSelectionRules: Sendable {
    public struct Index: Sendable {
        public let manual: Bool
        private let byIdentity: [String: Bool]
        private let byRelativePath: [String: Bool]
        private let byTitleArtist: [String: Bool]

        public init(document: SyncSelectionDocument, manual: Bool) {
            self.manual = manual
            var identityMap: [String: Bool] = [:]
            identityMap.reserveCapacity(document.entries.count)
            var relMap: [String: Bool] = [:]
            var titleArtistCounts: [String: Int] = [:]
            var titleArtistValues: [String: Bool] = [:]

            for entry in document.entries {
                identityMap[entry.audioFingerprint] = entry.included
                if let rel = entry.relativePath, !rel.isEmpty {
                    relMap[rel] = entry.included
                }
                let ta = Self.titleArtistKey(title: entry.title, artist: entry.artist)
                if !ta.isEmpty {
                    titleArtistCounts[ta, default: 0] += 1
                    titleArtistValues[ta] = entry.included
                }
            }
            self.byIdentity = identityMap
            self.byRelativePath = relMap
            var uniqueTA: [String: Bool] = [:]
            for (k, count) in titleArtistCounts where count == 1 {
                uniqueTA[k] = titleArtistValues[k]
            }
            self.byTitleArtist = uniqueTA
        }

        public func isIncluded(_ target: SyncSelectionTarget) -> Bool {
            if let fp = target.audioFingerprint, !fp.isEmpty, let v = byIdentity[fp] {
                return v
            }
            if let ffp = target.fileFingerprint, !ffp.isEmpty, let v = byIdentity[ffp] {
                return v
            }
            let key = target.persistentIdentity
            if let v = byIdentity[key] {
                return v
            }
            if let rel = target.relativePath, !rel.isEmpty, let v = byRelativePath[rel] {
                return v
            }
            let ta = Self.titleArtistKey(title: target.title, artist: target.artist)
            if let v = byTitleArtist[ta] {
                return v
            }
            return !manual
        }

        public func state(for targets: [SyncSelectionTarget]) -> SyncSelectionState {
            guard !targets.isEmpty else { return manual ? .none : .all }
            var anyIncluded = false
            var anyExcluded = false
            for target in targets {
                if isIncluded(target) { anyIncluded = true } else { anyExcluded = true }
                if anyIncluded && anyExcluded { return .partial }
            }
            return anyIncluded ? .all : .none
        }

        private static func titleArtistKey(title: String, artist: String?) -> String {
            let t = SyncSelectionTarget.normalized(title)
            let a = SyncSelectionTarget.normalized(artist ?? "")
            guard !t.isEmpty else { return "" }
            return t + "\u{1}" + a
        }
    }

    public static func makeIndex(document: SyncSelectionDocument, manual: Bool) -> Index {
        Index(document: document, manual: manual)
    }

    /// Applies a check/uncheck change. On the first uncheck while in automatic mode (`manual == false`),
    /// switches the iPod to manual mode and materializes existing library tracks as included so newly
    /// added future tracks arrive unchecked without unchecking the rest of the current library.
    public static func setIncluded(
        _ included: Bool,
        for targets: [SyncSelectionTarget],
        allLibraryTracks: [SyncSelectionTarget],
        document: inout SyncSelectionDocument,
        manual: inout Bool,
        now: Date = Date()
    ) {
        guard !targets.isEmpty else { return }
        let targetKeys = Set(targets.map(\.persistentIdentity))
        var indexByKey = Dictionary(document.entries.enumerated().map { ($0.element.audioFingerprint, $0.offset) }, uniquingKeysWith: { a, _ in a })

        if !included && !manual {
            manual = true
            for track in allLibraryTracks {
                let key = track.persistentIdentity
                guard !targetKeys.contains(key), indexByKey[key] == nil else { continue }
                indexByKey[key] = document.entries.count
                document.entries.append(SyncSelectionDocument.Entry(
                    audioFingerprint: key,
                    title: track.title,
                    artist: track.artist,
                    relativePath: track.relativePath,
                    included: true,
                    updatedAt: now
                ))
            }
        }

        for target in targets {
            let key = target.persistentIdentity
            if let existingIdx = indexByKey[key] {
                document.entries[existingIdx].title = target.title
                document.entries[existingIdx].artist = target.artist
                if let rel = target.relativePath { document.entries[existingIdx].relativePath = rel }
                document.entries[existingIdx].included = included
                document.entries[existingIdx].updatedAt = now
            } else if manual || !included {
                indexByKey[key] = document.entries.count
                document.entries.append(SyncSelectionDocument.Entry(
                    audioFingerprint: key,
                    title: target.title,
                    artist: target.artist,
                    relativePath: target.relativePath,
                    included: included,
                    updatedAt: now
                ))
            }
        }
    }

    /// Re-enables automatic mode ("Automatic"): clears per-track overrides so every current and
    /// future track in the library is selected for sync.
    public static func resetToAutomatic(document: inout SyncSelectionDocument, manual: inout Bool) {
        manual = false
        document.entries.removeAll()
    }
}

public enum SyncSelectionStore: Sendable {
    public static let fileName = "sync-selection.json"

    public static func read(from mountPoint: URL) throws -> SyncSelectionDocument {
        let folder = DeviceDataFolder(mountPoint: mountPoint)
        guard let doc = try folder.readChecked(SyncSelectionDocument.self, from: fileName) else {
            return SyncSelectionDocument()
        }
        guard doc.version == 1 else {
            throw LibraryStorageError.unsupported("Unsupported \(fileName) version")
        }
        return doc
    }

    public static func write(_ document: SyncSelectionDocument, to mountPoint: URL) throws {
        let folder = DeviceDataFolder(mountPoint: mountPoint)
        try folder.requireAvailableStorage()
        try folder.write(document, to: fileName)
    }
}
