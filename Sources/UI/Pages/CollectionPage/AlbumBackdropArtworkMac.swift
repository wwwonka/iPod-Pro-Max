#if canImport(AppKitBackend)
import AppKit

/// A compositor-backed image, cropped proportionally to fill the viewport at every size.
@MainActor final class AlbumBackdropArtwork: NSView {
    var image: NSImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = image
            CATransaction.commit()
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
}
#endif
