import Foundation
import MediaKit
import LibraryKit

/// Navigation reuses one inventory per portable store. Refresh and source changes explicitly
/// invalidate it; no scans or timers run while Photos is out of view or idle.
@MainActor public final class PhotoInventory {
    public static let shared = PhotoInventory()
    public struct Snapshot {
        public var folders: [KnownSource] = []
        public var counts: [UUID: Int] = [:]
        #if canImport(Photos) && canImport(AppKit)
        public var access: PhotosApp.Access = .notDetermined
        public var albums: [PhotosAlbumInfo] = []
        public var allCount: Int = 0
        #endif

        public init(folders: [KnownSource] = [], counts: [UUID: Int] = [:]) {
            self.folders = folders
            self.counts = counts
        }
    }
    private var snapshots: [URL: Snapshot] = [:]
    private var pending: [URL: (id: UUID, task: Task<Snapshot, Never>)] = [:]
    public private(set) var scanCount = 0

    public func load(_ store: PortableLibraryStore, refresh: Bool = false) async -> Snapshot {
        let key = store.hostFolder.url
        if refresh {
            snapshots[key] = nil
            pending[key] = nil
        }
        if let cached = snapshots[key] { return cached }
        if let pending = pending[key] { return await pending.task.value }
        scanCount += 1
        let task = Task.detached(priority: .utility) { () -> Snapshot in
            let folders = store.sources(of: .photos)
            let counts = await withTaskGroup(of: (UUID, Int).self) { group in
                var iterator = folders.makeIterator()
                var result: [UUID: Int] = [:]
                func next() {
                    guard let folder = iterator.next() else { return }
                    group.addTask {
                        (folder.id, FolderPhotoLibrary.images(in: URL(fileURLWithPath: folder.path)).count)
                    }
                }
                let width = max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
                for _ in 0..<min(width, folders.count) { next() }
                for await (id, count) in group { result[id] = count; next() }
                return result
            }
            #if canImport(Photos) && canImport(AppKit)
            let access = PhotosApp.access
            var snapshot = Snapshot(folders: folders, counts: counts)
            snapshot.access = access
            if access == .authorized {
                snapshot.albums = PhotosApp.albums()
                snapshot.allCount = PhotosApp.allPhotosCount()
            }
            return snapshot
            #else
            return Snapshot(folders: folders, counts: counts)
            #endif
        }
        let id = UUID()
        pending[key] = (id, task)
        let result = await task.value
        // A source change/refresh may have started a newer generation while this scan ran.
        if pending[key]?.id == id {
            snapshots[key] = result
            pending[key] = nil
        } else if let newer = pending[key] {
            return await newer.task.value
        } else if let latest = snapshots[key] {
            return latest
        }
        return result
    }
}
