#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Pins visible covers across reloads and decodes nearby ones ahead of scrolling.
@MainActor final class AlbumGridArtwork {
    private var visibleArtwork: [URL: NSImage] = [:]
    private var nearby: Range<Int> = 0..<0
    private var loads: [Int: Task<Void, Never>] = [:]

    func retained(_ url: URL) -> NSImage? { visibleArtwork[url] }

    func retain(in collection: NSCollectionView) {
        let visible = collection.visibleItems().compactMap { ($0 as? AlbumTile)?.displayedArtwork }
        guard !visible.isEmpty else { return }
        if visibleArtwork.count > 160 { visibleArtwork.removeAll(keepingCapacity: true) }
        for (url, image) in visible { visibleArtwork[url] = image }
    }

    /// `appendingPathComponent(_:)` alone asks the disk whether the path is a folder, for every cover.
    static func url(_ key: String, in folder: URL) -> URL { folder.appendingPathComponent(key + ".jpg", isDirectory: false) }

    /// Called on every scroll event: does nothing until another row is in reach, then only handles the
    /// covers that came or went. Those left behind by a fast scroll no longer wait to be decoded.
    func prefetch(_ albums: [AlbumInfo], folder: URL?, items: Range<Int>) {
        guard let folder, items != nearby else { return }
        for (index, load) in loads where !items.contains(index) {
            load.cancel()
            loads[index] = nil
        }
        let known = nearby
        nearby = items
        for index in items where !known.contains(index) && albums.indices.contains(index) {
            guard let key = albums[index].artworkKey else { continue }
            let url = Self.url(key, in: folder)
            guard ThumbnailStore.shared.cached(url, pixels: AlbumGridStyle.thumbnailPixels) == nil else { continue }
            loads[index] = Task { _ = await ThumbnailStore.shared.image(url, pixels: AlbumGridStyle.thumbnailPixels) }
        }
    }

    /// The albums changed: their places no longer tell which covers were asked for.
    func forgetNearby() {
        loads.values.forEach { $0.cancel() }
        loads.removeAll()
        nearby = 0..<0
    }

    deinit { loads.values.forEach { $0.cancel() } }
}
#endif
