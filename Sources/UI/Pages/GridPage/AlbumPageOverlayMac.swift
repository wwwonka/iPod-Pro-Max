#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Keeps the page opened from a tile over its grid, including the hidden source tile and interrupted
/// returns. What the page shows is the caller's: an album or a playlist.
@MainActor final class AlbumPageOverlay {
    typealias Source = (tile: AlbumTile, rect: NSRect)
    private(set) var page: AlbumPageView?
    /// The id of the tile the page was opened from.
    private(set) var selectedID: String?
    private(set) var transitioning = false
    private(set) var closingPage = false
    private weak var hiddenTile: AlbumTile?

    /// `fill` puts the content in the new page, given the tile's cover to show at once.
    func open(_ id: String, in host: UnderToolbarHost, grid: NSScrollView, source: Source?, animated: Bool,
              onClose: @escaping () -> Void, fill: (AlbumPageView, NSImage?) -> Void) {
        guard !transitioning else { return }
        page?.albumDetail.close()
        page?.removeFromSuperview()
        selectedID = id
        let image = source?.tile.transitionArtwork
        let page = AlbumPageView(frame: grid.frame)
        page.topInset = grid.contentInsets.top
        fill(page, image)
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
                                      let hadFocus = Self.holdsFocus(page)
                                      page.removeFromSuperview()
                                      host.overlay = nil
                                      grid.alphaValue = 1
                                      self?.page = nil
                                      self?.selectedID = nil
                                      self?.transitioning = false
                                      self?.closingPage = false
                                      if hadFocus, let collection { collection.window?.makeFirstResponder(collection) }
                                      onComplete()
                                  })
        ContentReflectionView.refreshToolbarMask()
        hiddenTile?.setCoverHidden(false)
        hiddenTile = nil
        target?.tile.setCoverHidden(false)
        target?.tile.animateScrollReveal()
    }

    /// The grid takes the focus back from its page, never from the sidebar the user went to.
    private static func holdsFocus(_ page: AlbumPageView) -> Bool {
        guard let window = page.window, let view = window.firstResponder as? NSView else { return true }
        return view.isDescendant(of: page)
    }

    func cancel(in host: UnderToolbarHost?, grid: NSScrollView, collection: NSCollectionView) {
        guard let page else { return }
        page.albumDetail.close()
        AlbumPageTransition.cancel(page, grid: grid)
        hiddenTile?.setCoverHidden(false)
        hiddenTile = nil
        let hadFocus = Self.holdsFocus(page)
        page.removeFromSuperview()
        host?.overlay = nil
        self.page = nil
        selectedID = nil
        transitioning = false
        closingPage = false
        for item in collection.visibleItems() { (item as? AlbumTile)?.setCoverHidden(false) }
        if hadFocus { collection.window?.makeFirstResponder(collection) }
        ContentReflectionView.refreshToolbarMask()
    }
}
#endif
