import Foundation
import LibraryKit
import PluginKit

/// Persisted state of a subscribed track inside `subscriptions.json`.
public enum PersistedSubscribedTrackStatus: String, Codable, Hashable, Sendable {
    case pending
    case available
    case notFound
    case failed
}

/// Persisted record for a track inside a subscribed playlist (`SUB-7`).
public struct SubscribedTrackEntry: Codable, Hashable, Sendable {
    public private(set) var key: String
    public var trackRef: TrackRef
    public var position: Int
    public var libraryTrackID: UUID?
    public var status: PersistedSubscribedTrackStatus
    public internal(set) var isYouTubeFallback: Bool
    public internal(set) var lastFailureReason: String?
    var lastFailureAt: Date?
    var failedAttempts: Int
    /// The user stopped its download: it only starts again when asked for.
    public internal(set) var isStopped: Bool?

    public init(
        key: String,
        trackRef: TrackRef,
        position: Int,
        libraryTrackID: UUID? = nil,
        status: PersistedSubscribedTrackStatus = .pending,
        isYouTubeFallback: Bool = false
    ) {
        self.key = key
        self.trackRef = trackRef
        self.position = position
        self.libraryTrackID = libraryTrackID
        self.status = status
        self.isYouTubeFallback = isYouTubeFallback
        self.lastFailureReason = nil
        self.lastFailureAt = nil
        self.failedAttempts = 0
    }

    init(
        key: String,
        trackRef: TrackRef,
        position: Int,
        libraryTrackID: UUID? = nil,
        status: PersistedSubscribedTrackStatus = .pending,
        isYouTubeFallback: Bool = false,
        lastFailureReason: String? = nil,
        lastFailureAt: Date?,
        failedAttempts: Int = 0
    ) {
        self.key = key
        self.trackRef = trackRef
        self.position = position
        self.libraryTrackID = libraryTrackID
        self.status = status
        self.isYouTubeFallback = isYouTubeFallback
        self.lastFailureReason = lastFailureReason
        self.lastFailureAt = lastFailureAt
        self.failedAttempts = failedAttempts
    }

    public static func makeKey(for ref: TrackRef, position: Int) -> String {
        if !ref.sourceID.isEmpty {
            return "\(ref.source):\(ref.sourceID)"
        }
        let artist = ref.artists.first ?? ""
        return "\(ref.source):\(position):\(artist):\(ref.title)"
    }

    public static func liveStates(
        for items: [SubscribedTrackEntry],
        noDownloadSource: Bool = false
    ) -> [String: SubscribedTrackState] {
        var states: [String: SubscribedTrackState] = [:]
        states.reserveCapacity(items.count)
        for item in items {
            switch item.status {
            case .available:
                states[item.key] = .available(isYouTubeFallback: item.isYouTubeFallback)
            case .notFound:
                states[item.key] = noDownloadSource ? .noDownloadSource : .notFound
            case .failed:
                states[item.key] = noDownloadSource ? .noDownloadSource : .failed(reason: item.lastFailureReason ?? "Download failed")
            case .pending:
                states[item.key] = noDownloadSource ? .noDownloadSource : .notDownloaded
            }
        }
        return states
    }
}

/// Live UI status of a subscribed track (`SUB-6`).
public enum SubscribedTrackState: Equatable, Sendable {
    case available(isYouTubeFallback: Bool)
    case notDownloaded
    case waiting
    case searching(resolver: String)
    case downloading(resolver: String, progress: Double)
    case notFound
    case failed(reason: String)
    case noDownloadSource

    var isUnderWay: Bool {
        switch self {
        case .waiting, .searching, .downloading: true
        default: false
        }
    }
}

/// Persisted subscription metadata for a playlist (`SUB-7`).
public struct SubscriptionEntry: Identifiable, Codable, Hashable, Sendable {
    public private(set) var id: UUID
    public private(set) var playlistID: UUID
    public private(set) var sourcePluginID: String
    public private(set) var sourceName: String
    public private(set) var sourceURL: String
    public internal(set) var sourcePlaylistID: String
    public var title: String
    public var owner: String?
    /// The playlist's description on its service.
    public var description: String?
    /// The owner's profile page on the service.
    public var ownerURL: URL?
    /// Services whose playlists have a description that can be edited.
    public func hasDescription(manifest: PluginManifest?) -> Bool {
        manifest?.id == sourcePluginID && manifest?.canEditPlaylistDescriptions == true
    }
    public var artworkURL: URL?
    public var artworkKey: String?
    public var revision: String?
    public var lastSyncedAt: Date?
    public var lastError: String?
    public private(set) var dateAdded: Date
    public private(set) var syncFavorites: Bool?
    /// The user keeps this playlist's unofficial songs out of the library. Nil for subscriptions
    /// made before the option, which show everything.
    public var excludesUnofficialTracks: Bool?
    public var tracks: [SubscribedTrackEntry]

    public init(
        id: UUID = UUID(),
        playlistID: UUID = UUID(),
        sourcePluginID: String,
        sourceName: String,
        sourceURL: String,
        sourcePlaylistID: String = "",
        title: String,
        owner: String? = nil,
        description: String? = nil,
        artworkURL: URL? = nil,
        artworkKey: String? = nil,
        revision: String? = nil,
        lastSyncedAt: Date? = nil,
        lastError: String? = nil,
        dateAdded: Date = Date(),
        syncFavorites: Bool? = nil,
        tracks: [SubscribedTrackEntry] = []
    ) {
        self.id = id
        self.playlistID = playlistID
        self.sourcePluginID = sourcePluginID
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.sourcePlaylistID = sourcePlaylistID
        self.title = title
        self.owner = owner
        self.description = description
        self.artworkURL = artworkURL
        self.artworkKey = artworkKey
        self.revision = revision
        self.lastSyncedAt = lastSyncedAt
        self.lastError = lastError
        self.dateAdded = dateAdded
        self.syncFavorites = syncFavorites
        self.tracks = tracks
    }
}

extension SubscriptionEntry {
    /// Takes what the service now says of each song's authenticity, and nothing else.
    public mutating func learnAuthenticity(from refs: [TrackRef]) {
        let known = Dictionary(refs.compactMap { ref in ref.authenticity.map { (ref.sourceID, $0) } },
                               uniquingKeysWith: { first, _ in first })
        for index in tracks.indices {
            let id = tracks[index].trackRef.sourceID
            if !id.isEmpty, let authenticity = known[id] { tracks[index].trackRef.authenticity = authenticity }
        }
    }

    /// The songs its playlist keeps out of the library: those only known here as unofficial.
    public var unlistedTrackIDs: [UUID]? {
        guard excludesUnofficialTracks == true else { return nil }
        let official = Set(tracks.filter { $0.trackRef.authenticity != .unofficial }.compactMap(\.libraryTrackID))
        let unlisted = tracks.filter { $0.trackRef.authenticity == .unofficial }.compactMap(\.libraryTrackID)
            .filter { !official.contains($0) }
        return unlisted.isEmpty ? nil : unlisted
    }
}

/// Root document stored in `Persistent Data/subscriptions.json` (`SUB-7`).
public struct SubscriptionsDocument: Codable, Equatable, Sendable {
    public private(set) var version: Int = 1
    public private(set) var subscriptions: [SubscriptionEntry] = []

    public init(version: Int = 1, subscriptions: [SubscriptionEntry] = []) {
        self.version = version
        self.subscriptions = subscriptions
    }
}

/// Outcome of loading `Persistent Data/subscriptions.json` with `.bak` recovery.
public struct SubscriptionsLoadResult: Sendable {
    public private(set) var document: SubscriptionsDocument
    var recoveredFromBackup: Bool
    public private(set) var bothCorrupted: Bool

    init(
        document: SubscriptionsDocument,
        recoveredFromBackup: Bool = false,
        bothCorrupted: Bool = false
    ) {
        self.document = document
        self.recoveredFromBackup = recoveredFromBackup
        self.bothCorrupted = bothCorrupted
    }
}

/// Reads and writes `Persistent Data/subscriptions.json` safely with `.bak` fallback (`SUB-7`).
public enum SubscriptionsStore {
    static let fileName = "subscriptions.json"

    public static func load(from folder: DeviceDataFolder) -> SubscriptionsLoadResult {
        do {
            if let doc = try folder.readChecked(SubscriptionsDocument.self, from: fileName) {
                return SubscriptionsLoadResult(document: doc)
            }
            return SubscriptionsLoadResult(document: SubscriptionsDocument())
        } catch {
            // DeviceDataFolder.readChecked already falls back to .bak if the primary is corrupt;
            // arriving here means both primary and .bak failed (or didn't exist cleanly).
            let primaryExists = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(fileName).path)
            let backupExists = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(fileName + ".bak").path)
            return SubscriptionsLoadResult(
                document: SubscriptionsDocument(),
                recoveredFromBackup: false,
                bothCorrupted: primaryExists || backupExists
            )
        }
    }

    public static func save(_ document: SubscriptionsDocument, to folder: DeviceDataFolder) throws {
        try folder.write(document, to: fileName)
    }

    /// Removes orphaned `.part` files inside `downloadFolder` left behind by interrupted downloads (`SUB-7`).
    public static func cleanupOrphanedPartFiles(in downloadFolder: URL) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: downloadFolder.path, isDirectory: &isDir), isDir.boolValue else { return }
        var stack: [URL] = [downloadFolder]
        while let dir = stack.popLast() {
            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in contents {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    stack.append(url)
                } else if url.pathExtension.lowercased() == "part" {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }
}
