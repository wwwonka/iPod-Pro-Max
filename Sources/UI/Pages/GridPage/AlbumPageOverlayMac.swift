#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Keeps an album page over its grid, including the hidden source tile and interrupted returns.
@MainActor final class AlbumPageOverlay {
    typealias Source = (tile: AlbumTile, rect: NSRect)
    var makeAlbumDetail: @MainActor () -> AlbumDetail = { AlbumDetail() }
    private(set) var page: AlbumPageView?
    private(set) var selectedID: String?
    private(set) var transitioning = false
    private(set) var closingPage = false
    private weak var hiddenTile: AlbumTile?

    func open(_ album: AlbumInfo, in host: UnderToolbarHost, grid: NSScrollView, source: Source?,
              folder: URL?, onPlay: @escaping (TrackRow, [TrackRow]) -> Void,
              onToggleFavorite: (([String], Bool) -> Void)?, animated: Bool, onClose: @escaping () -> Void) {
        guard !transitioning else { return }
        page?.albumDetail.close()
        page?.removeFromSuperview()
        selectedID = album.id
        let image = source?.tile.transitionArtwork
        let page = AlbumPageView(frame: grid.frame)
        page.albumDetail = makeAlbumDetail()
        page.topInset = grid.contentInsets.top
        page.show(album, image: image, folder: folder, onPlay: onPlay, onToggleFavorite: onToggleFavorite)
        page.onBack = onClose
        page.onCancel = { [weak page] in
            if page?.dismissFilterIfNeeded() != true { onClose() }
        }
        host.addSubview(page)
        host.overlay = page
        self.page = page
        page.window?.makeFirstResponder(page.songList)
        hiddenTile = source?.tile
        guard animated else {
            source?.tile.setCoverHidden(true)
            grid.alphaValue = CGFloat(ViewTransitionTiming.backgroundOpacity)
            ContentReflectionView.refreshToolbarMask()
            _ = page.visibleSongRows()
            page.animatesNewRows = true
            return
        }
        transitioning = true
        AlbumPageTransition.open(page, in: host, grid: grid, from: source?.rect ?? .zero, image: image,
                                 tileLabels: source?.tile.transitionLabels ?? [],
                                 hideTileCover: { source?.tile.setCoverHidden($0) },
                                 done: { [weak self] in self?.transitioning = false })
        // Reflections must fade with the grid too.
        ContentReflectionView.refreshToolbarMask()
    }

    func close(in host: UnderToolbarHost, grid: NSScrollView, target: Source?, collection: NSCollectionView,
               onComplete: @escaping () -> Void = {}) {
        guard !closingPage, let page else { return }
        transitioning = true
        closingPage = true
        AlbumPageTransition.close(page, in: host, grid: grid, to: target?.rect,
                                  tileLabels: target?.tile.transitionLabels ?? [],
                                  hideTileCover: { target?.tile.setCoverHidden($0) },
                                  done: { [weak self, weak collection] in
                                      self?.hiddenTile?.setCoverHidden(false)
                                      self?.hiddenTile = nil
                                      page.albumDetail.close()
                                      page.removeFromSuperview()
                                      host.overlay = nil
                                      grid.alphaValue = 1
                                      self?.page = nil
                                      self?.selectedID = nil
                                      self?.transitioning = false
                                      self?.closingPage = false
                                      if let collection { collection.window?.makeFirstResponder(collection) }
                                      onComplete()
                                  })
        ContentReflectionView.refreshToolbarMask()
        hiddenTile?.setCoverHidden(false)
        hiddenTile = nil
        target?.tile.setCoverHidden(false)
        target?.tile.animateScrollReveal()
    }

    func cancel(in host: UnderToolbarHost?, grid: NSScrollView, collection: NSCollectionView) {
        guard let page else { return }
        page.albumDetail.close()
        AlbumPageTransition.cancel(page, grid: grid)
        hiddenTile?.setCoverHidden(false)
        hiddenTile = nil
        page.removeFromSuperview()
        host?.overlay = nil
        self.page = nil
        selectedID = nil
        transitioning = false
        closingPage = false
        for item in collection.visibleItems() { (item as? AlbumTile)?.setCoverHidden(false) }
        collection.window?.makeFirstResponder(collection)
        ContentReflectionView.refreshToolbarMask()
    }
}
#endif
