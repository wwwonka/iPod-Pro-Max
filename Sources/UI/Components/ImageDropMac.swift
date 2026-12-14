#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// A picture that accepts an image file dragged from the Finder: an artist photo or an album cover.
/// While a usable image is over it, an accent-coloured ring outlines it to say it will be replaced.
class ImageDropView: NSView {
    /// Called with the dropped image file. Nil turns dropping off.
    var onImageDrop: ((URL) -> Void)? {
        didSet {
            guard (onImageDrop == nil) != (oldValue == nil) else { return }
            if onImageDrop == nil { unregisterDraggedTypes(); showRing(false) } else { registerForDraggedTypes([.fileURL]) }
        }
    }
    /// True for an overlay laid over a picture: clicks go to the views below, only drags stop here.
    var passesClicksThrough = false

    private let ring = CALayer()

    override func hitTest(_ point: NSPoint) -> NSView? {
        passesClicksThrough ? nil : super.hitTest(point)
    }

    static func imageFile(in info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: ["public.image"],
        ]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        return urls?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard onImageDrop != nil, Self.imageFile(in: sender) != nil else { return [] }
        showRing(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard onImageDrop != nil, Self.imageFile(in: sender) != nil else { return [] }
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { showRing(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { showRing(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        showRing(false)
        guard let onImageDrop, let file = Self.imageFile(in: sender) else { return false }
        onImageDrop(file)
        return true
    }

    func showRing(_ on: Bool) {
        wantsLayer = true
        guard let layer else { return }
        if ring.superlayer == nil {
            ring.borderWidth = 3
            ring.zPosition = 100
            layer.addSublayer(ring)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = layer.bounds
        ring.cornerRadius = layer.cornerRadius
        if #available(macOS 10.15, *) { ring.cornerCurve = layer.cornerCurve }
        ring.borderColor = NSColor.controlAccentColor.cgColor
        CATransaction.commit()
        ring.opacity = on ? 1 : 0
    }
}

/// For a list or grid holding ImageDropViews: AppKit hands a drag to the list itself, so it passes an
/// image file on to the picture under the pointer and keeps every other drag (songs) for itself.
@MainActor final class ImageDropRouter {
    private weak var current: ImageDropView?

    /// The drag operation when an image file is over a picture, nil to let the list handle the drag.
    func update(_ info: NSDraggingInfo, in container: NSView) -> NSDragOperation? {
        let target = ImageDropView.imageFile(in: info) == nil ? nil : find(in: container, at: info.draggingLocation)
        if target !== current {
            current?.showRing(false)
            target?.showRing(true)
            current = target
        }
        return target == nil ? nil : .copy
    }
    func clear() { current?.showRing(false); current = nil }
    /// True when the drop was a picture's.
    func perform(_ info: NSDraggingInfo) -> Bool {
        defer { clear() }
        guard let target = current, let file = ImageDropView.imageFile(in: info), let drop = target.onImageDrop else { return false }
        drop(file)
        return true
    }

    private func find(in view: NSView, at windowPoint: NSPoint) -> ImageDropView? {
        for sub in view.subviews.reversed() where !sub.isHidden && sub.alphaValue > 0 {
            if let drop = sub as? ImageDropView, drop.onImageDrop != nil,
               drop.bounds.contains(drop.convert(windowPoint, from: nil)) { return drop }
            if let found = find(in: sub, at: windowPoint) { return found }
        }
        return nil
    }
}

@MainActor enum ImageDrop {
    /// The file's bytes and a display-sized image, read off the main thread.
    private static func load(_ file: URL) async -> (Data, NSImage)? {
        let loaded = await Task.detached(priority: .userInitiated) { () -> (Data, CGImage)? in
            guard let data = try? Data(contentsOf: file),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 600,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary) else { return nil }
            return (data, image)
        }.value
        guard let (data, cg) = loaded else { return nil }
        return (data, NSImage(cgImage: cg, size: .zero))
    }

    /// A new picture for the same artist or album dissolves over the old one instead of cutting to it.
    static func crossfade(_ layer: CALayer?) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.4
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(fade, forKey: "imageChange")
    }

    /// Puts the picture on every song of an album: written to the files' tags and to the library,
    /// like a cover chosen in Track Info.
    /// `preview` shows the picture right away, before the tags are written.
    static func setAlbumCover(_ file: URL, rows: [TrackRow], preview: @escaping (NSImage) -> Void) {
        Task {
            guard let (data, image) = await load(file) else { return }
            preview(image)
            MetadataEditorController.shared.setArtwork(data, for: rows)
        }
    }

    static func setArtistPhoto(_ file: URL, artist: String, preview: @escaping (NSImage) -> Void) {
        Task {
            guard let (_, image) = await load(file) else { return }
            preview(image)
            if !(await AppModel.shared.artistPhotos.setCustomPhoto(file, for: artist)) {
                NSLog("[imagedrop] couldn't use %@ as the photo of %@", file.path, artist)
            }
        }
    }
}
#endif
