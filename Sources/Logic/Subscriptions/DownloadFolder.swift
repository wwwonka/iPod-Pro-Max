import Foundation
import LibraryKit
import MediaKit

/// Where subscribed songs are downloaded: the folder the user chose, else `Downloads/iPod Pro Max`,
/// else a folder on the iPod when neither can be written.
struct DownloadFolder: Sendable {
    let url: URL
    /// The chosen or usual folder can't be written, so songs go on the iPod.
    let isFallback: Bool

    init(for store: PortableLibraryStore) {
        let fm = FileManager.default
        let onDevice = store.data.url.appendingPathComponent("Downloads", isDirectory: true)
        if let chosen = store.currentHost()?.downloadFolder?.trimmingCharacters(in: .whitespacesAndNewlines), !chosen.isEmpty {
            let folder = URL(fileURLWithPath: chosen, isDirectory: true)
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue, fm.isWritableFile(atPath: folder.path) {
                (url, isFallback) = (folder, false)
                return
            }
        } else {
            let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
            let usual = downloads.appendingPathComponent("iPod Pro Max", isDirectory: true)
            if (try? fm.createDirectory(at: usual, withIntermediateDirectories: true)) != nil {
                (url, isFallback) = (usual, false)
                return
            }
        }
        try? fm.createDirectory(at: onDevice, withIntermediateDirectories: true)
        (url, isFallback) = (onDevice, true)
    }

    private static func path(_ file: String) -> String { URL(fileURLWithPath: file).standardizedFileURL.path }

    func contains(_ file: URL) -> Bool {
        let root = url.standardizedFileURL.path
        return file.standardizedFileURL.path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// Songs already here that the library doesn't know, such as those of an interrupted session.
    func songs(missingFrom library: [LibraryTrack], artworkFolder: URL) async -> [LibraryTrack] {
        let known = Set(library.map { Self.path($0.path) })
        return await Task.detached(priority: .utility) {
            let files = FolderImporter.mediaFiles(in: url)
                .filter { MetadataExtractor.isAudioFile($0) && !["m4b", "aa"].contains($0.pathExtension.lowercased()) }
            guard files.contains(where: { !known.contains($0.standardizedFileURL.path) }) else { return [] }
            let scan = await FolderImporter.scan(folder: url, artworkDir: artworkFolder, cached: library, musicOnly: true)
            return scan.tracks.filter { !known.contains(Self.path($0.path)) }
        }.value
    }

    static func add(_ songs: [LibraryTrack], to cache: inout PortableLibraryCache) {
        let paths = Set(cache.tracks.map { path($0.path) }), ids = Set(cache.tracks.map(\.id))
        cache.tracks += songs.filter { !ids.contains($0.id) && !paths.contains(path($0.path)) }
    }

    /// Makes this folder one of the library's music folders, once: never again if the user took it out.
    /// True when it was added.
    func becomeMusicSource(of store: PortableLibraryStore) -> Bool {
        guard !isFallback else { return false }
        let path = url.standardizedFileURL.path
        var added = false
        try? store.updateCurrentHost { host in
            let isSource = host.sources.contains { $0.kind == .music && Self.path($0.path) == path }
            guard !isSource, host.autoAddedDownloadFolders?.contains(path) != true else { return }
            host.sources.append(KnownSource(id: UUID(), kind: .music, path: path))
            host.autoAddedDownloadFolders = (host.autoAddedDownloadFolders ?? []) + [path]
            added = true
        }
        return added
    }

    /// Puts files in the Trash, then removes the artist and album folders this leaves empty.
    func trash(_ files: [URL]) {
        let fm = FileManager.default
        var folders = Set<URL>()
        for file in files where fm.fileExists(atPath: file.path) {
            folders.insert(file.deletingLastPathComponent())
            do {
                #if os(macOS)
                try fm.trashItem(at: file, resultingItemURL: nil)
                #else
                try fm.removeItem(at: file)
                #endif
            } catch {
                try? fm.removeItem(at: file)
            }
        }
        for folder in folders.sorted(by: { $0.path.count > $1.path.count }) {
            var current = folder.standardizedFileURL
            while contains(current) {
                let contents = (try? fm.contentsOfDirectory(atPath: current.path)) ?? ["keep"]
                guard contents.allSatisfy({ $0.hasPrefix(".") }) else { break }
                try? fm.removeItem(at: current)
                current = current.deletingLastPathComponent().standardizedFileURL
            }
        }
    }
}
