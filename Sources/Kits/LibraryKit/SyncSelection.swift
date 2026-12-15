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

    fileprivate var sourceRootID: UUID?
    fileprivate var isSong = true
    fileprivate var legacyMetadataKey: String?
    fileprivate var uniquePath = true
    fileprivate var metadataKey: String { "meta:\(Self.normalized(title))|\(Self.normalized(artist ?? ""))" }

    /// Stable key written into `sync-selection.json`: prefers audio-only fingerprint, falling back
    /// to whole-file fingerprint or a relative path or the local track ID if fingerprinting is pending.
    public var persistentIdentity: String {
        if let audioFingerprint, !audioFingerprint.isEmpty { return audioFingerprint }
        if let fileFingerprint, !fileFingerprint.isEmpty { return fileFingerprint }
        if uniquePath, let relativePath, !relativePath.isEmpty { return "rel:" + relativePath }
        return "id:" + trackID.uuidString
    }

    static func normalized(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// One immutable host/library revision, shared by checkboxes, drops and both transfer modes.
public struct SyncSelectionCatalog: Sendable {
    private var targets: [UUID: SyncSelectionTarget] = [:]

    public static func prepare(tracks: [LibraryTrack], store: PortableLibraryStore) async -> Self {
        let sources = store.currentHost()?.sources.filter { $0.kind == .music }
            .sorted { $0.path.count > $1.path.count } ?? []
        let workers = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let size = max(512, (tracks.count + workers - 1) / workers)
        var catalog = Self()
        var metadataCounts: [String: Int] = [:], pathCounts: [String: Int] = [:]
        // At most one chunk per core. Resolve the longest matching music root once per file.
        await withTaskGroup(of: [SyncSelectionTarget].self) { group in
            for start in stride(from: 0, to: tracks.count, by: size) {
                let batch = tracks[start..<min(start + size, tracks.count)]
                group.addTask {
                    batch.map { track in
                        var target = SyncSelectionTarget(trackID: track.id, audioFingerprint: track.audioFingerprint,
                            fileFingerprint: track.fileFingerprint, title: track.title, artist: track.artist)
                        for source in sources {
                            let prefix = source.path.hasSuffix("/") ? source.path : source.path + "/"
                            guard track.path.hasPrefix(prefix) else { continue }
                            target.sourceRootID = source.id
                            target.relativePath = String(track.path.dropFirst(prefix.count))
                            break
                        }
                        target.isSong = track.mediaKind == .song
                        if target.isSong { target.legacyMetadataKey = target.metadataKey }
                        return target
                    }
                }
            }
            for await batch in group {
                for target in batch {
                    catalog.targets[target.trackID] = target
                    guard let key = target.legacyMetadataKey else { continue }
                    metadataCounts[key, default: 0] += 1
                    if let path = target.relativePath { pathCounts[path, default: 0] += 1 }
                }
            }
        }
        for id in catalog.targets.keys {
            guard let target = catalog.targets[id], let key = target.legacyMetadataKey else { continue }
            if metadataCounts[key] != 1 { catalog.targets[id]?.legacyMetadataKey = nil }
            if let path = target.relativePath, pathCounts[path] != 1 { catalog.targets[id]?.uniquePath = false }
        }
        return catalog
    }

    public func location(for id: UUID) -> (relativePath: String?, sourceRootID: UUID?) {
        (targets[id]?.relativePath, targets[id]?.sourceRootID)
    }

    public func isIncluded(_ id: UUID, in index: SyncSelectionRules.Index) -> Bool {
        targets[id].map(index.isIncluded) ?? !index.manual
    }

    public func setIncluded(_ included: Bool, ids: [UUID], document: inout SyncSelectionDocument, manual: inout Bool) {
        SyncSelectionRules.setIncluded(included, for: ids.compactMap { targets[$0] }.filter(\.isSong),
            allLibraryTracks: !included && !manual ? targets.values.filter(\.isSong) : [], document: &document, manual: &manual)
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
        public init(document: SyncSelectionDocument, manual: Bool) {
            self.manual = manual
            byIdentity = Dictionary(document.entries.map { ($0.audioFingerprint, $0.included) },
                                    uniquingKeysWith: { _, last in last })
        }

        public func isIncluded(_ target: SyncSelectionTarget) -> Bool {
            guard !byIdentity.isEmpty else { return !manual }
            if let fp = target.audioFingerprint, !fp.isEmpty, let v = byIdentity[fp] { return v }
            if let fp = target.fileFingerprint, !fp.isEmpty, let v = byIdentity[fp] { return v }
            // Only legacy keys may bridge a missing fingerprint. A new recording at the same
            // path must never inherit a different recording's fingerprinted selection.
            if let v = byIdentity["id:" + target.trackID.uuidString] { return v }
            if target.uniquePath, let rel = target.relativePath, let v = byIdentity["rel:" + rel] { return v }
            // Old drops without a root wrote meta: keys. One stored entry does not mean the
            // song is unique: check the entire current library before trusting that key.
            if let key = target.legacyMetadataKey, let v = byIdentity[key] { return v }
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
