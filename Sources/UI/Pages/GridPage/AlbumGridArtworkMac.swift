#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Pins visible covers across reloads and warms nearby thumbnails once per URL.
@MainActor final class AlbumGridArtwork {
    private var visibleArtwork: [URL: NSImage] = [:]
    private var prefetched: Set<URL> = []

    func retained(_ url: URL) -> NSImage? { visibleArtwork[url] }

    func retain(in collection: NSCollectionView) {
        let visible = collection.visibleItems().compactMap { ($0 as? AlbumTile)?.displayedArtwork }
        guard !visible.isEmpty else { return }
        if visibleArtwork.count > 160 { visibleArtwork.removeAll(keepingCapacity: true) }
        for (url, image) in visible { visibleArtwork[url] = image }
    }
    func prefetch(_ albums: [AlbumInfo], folder: URL?, around collection: NSCollectionView) {
        guard let folder, let layout = collection.collectionViewLayout else { return }
        let visible = collection.visibleRect
        let area = visible.insetBy(dx: 0, dy: -visible.height * 1.5)
        for attributes in layout.layoutAttributesForElements(in: area) {
            guard let index = attributes.indexPath?.item, albums.indices.contains(index),
                  let key = albums[index].artworkKey else { continue }
            let url = folder.appendingPathComponent(key + ".jpg")
            guard !prefetched.contains(url), ThumbnailStore.shared.cached(url, pixels: AlbumGridStyle.thumbnailPixels) == nil else { continue }
            prefetched.insert(url)
            Task { _ = await ThumbnailStore.shared.image(url, pixels: AlbumGridStyle.thumbnailPixels) }
        }
        if prefetched.count > 2000 { prefetched.removeAll() }
    }
}
#endif
