#if canImport(AppKitBackend)
import AppKit
import CoreImage

/// Foreground canvases that should be reflected, unlike structural panel backgrounds.
@MainActor protocol ContentReflectionDrawable: AnyObject {
    var contentReflectionRevision: Int { get }
}
extension ContentReflectionDrawable {
    var contentReflectionRevision: Int { 0 }
}

/// Reflects foreground UI only. Neither a pane's paint nor the window's desktop material
/// enters the filter: table cells and collection items are rendered onto transparent tiles.
@MainActor
final class ContentReflectionView: NSView {
    private final class Source {
        weak var scroll: NSScrollView?
        let clip = CAShapeLayer()
        var bitmap: NSBitmapImageRep?
        var image: CGImage?
        var frame = NSRect.zero
        var includesToolbar = false
        var progress: Float = 1
        init(_ scroll: NSScrollView) { self.scroll = scroll }
    }
    private final class Tile {
        var bitmap: NSBitmapImageRep?
        var signature: Int?
    }

    private static let sources = NSMapTable<NSScrollView, Source>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private static let tiles = NSMapTable<NSView, Tile>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private static weak var toolbar: ContentReflectionView?
    private static let lenses = NSHashTable<ContentReflectionView>.weakObjects()
    private let isLens: Bool
    private let band = CAGradientLayer()
    private let reflections = NSMapTable<NSScrollView, CALayer>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var observer: NSObjectProtocol?
    private var rendering = false
    private var refreshQueued = false
    private let pendingScrolls = NSHashTable<NSScrollView>.weakObjects()

    static func register(_ scroll: NSScrollView, includesToolbar: Bool = false) {
        if sources.object(forKey: scroll) == nil { sources.setObject(Source(scroll), forKey: scroll) }
        if includesToolbar { sources.object(forKey: scroll)?.includesToolbar = true }
        scroll.contentView.postsBoundsChangedNotifications = true
    }

    static func refreshToolbarMask() { toolbar?.refresh() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override convenience init(frame: NSRect) { self.init(frame: frame, isLens: false) }
    init(frame: NSRect, isLens: Bool) {
        self.isLens = isLens
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        if isLens { Self.lenses.add(self) }
        else {
            Self.toolbar = self
            band.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
            band.startPoint = CGPoint(x: 0.5, y: 0)
            band.endPoint = CGPoint(x: 0.5, y: 1)
            layer?.mask = band
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let clip = notification.object as? NSClipView,
                          clip.window === self.window, let scroll = clip.enclosingScrollView,
                          Self.sources.object(forKey: scroll) != nil else { return }
                    self.enqueue(scroll)
                }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if isLens {
            apply(Self.sources.objectEnumerator()?.allObjects.compactMap { $0 as? Source } ?? [])
        } else {
            band.frame = CGRect(x: 0, y: bounds.maxY - CGFloat(titleBarHeight),
                                width: bounds.width, height: CGFloat(titleBarHeight))
            band.locations = [0, NSNumber(value: 6 / titleBarHeight), 1]
        }
        CATransaction.commit()
        if !isLens { refresh() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { Self.toolbar?.refresh() }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        Self.tiles.removeAllObjects()
        DispatchQueue.main.async { Self.toolbar?.refresh() }
    }

    private func enqueue(_ scroll: NSScrollView) {
        pendingScrolls.add(scroll)
        guard !refreshQueued else { return }
        refreshQueued = true
        // One capture per event-loop turn, after AppKit has updated the visible rows.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshQueued = false
            let changed = self.pendingScrolls.allObjects
            self.pendingScrolls.removeAllObjects()
            if !changed.isEmpty { self.refresh(changed: changed) }
        }
    }

    private func refresh(changed: [NSScrollView]? = nil) {
        guard !isLens, !rendering, let window, let content = window.contentView else { return }
        rendering = true
        defer { rendering = false }
        if changed == nil { pendingScrolls.removeAllObjects() }
        let windowRect = content.convert(content.bounds, to: nil)
        let bottom = windowRect.maxY - CGFloat(titleBarHeight)
        let active = Self.sources.objectEnumerator()?.allObjects.compactMap { $0 as? Source } ?? []
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for source in active {
            guard let scroll = source.scroll, scroll.window === window else { continue }
            if changed == nil || changed!.contains(where: { $0 === scroll }) { capture(source, bottom: bottom, windowRect: windowRect) }
        }
        apply(active)
        for lens in Self.lenses.allObjects where lens.window === window { lens.apply(active) }
        CATransaction.commit()
    }

    private func capture(_ source: Source, bottom: CGFloat, windowRect: NSRect) {
        guard let scroll = source.scroll else { return }
        guard scroll.contentInsets.top > 0 || source.includesToolbar else {
            if scroll.layer?.mask === source.clip { scroll.layer?.mask = nil }
            source.image = nil
            return
        }
        // Keep original views allocated above the fold, but don't paint them into the frame.
        // Their foreground alone is reflected below; pane backgrounds stay below the toolbar.
        scroll.wantsLayer = true
        let belowBar = NSRect(x: windowRect.minX, y: windowRect.minY,
                              width: windowRect.width, height: max(0, bottom - windowRect.minY))
        source.clip.frame = scroll.bounds
        source.clip.path = CGPath(rect: scroll.convert(belowBar, from: nil).intersection(scroll.bounds), transform: nil)
        if scroll.layer?.mask !== source.clip { scroll.layer?.mask = source.clip }
        guard !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView,
              document.convert(document.bounds, to: nil).maxY > bottom + 0.5 else {
            source.image = nil
            return
        }
        let rect = scroll.convert(scroll.bounds, to: nil)
        let padding: CGFloat = 32
        let sample = NSRect(x: rect.minX - padding, y: bottom - padding,
                            width: rect.width + padding * 2, height: CGFloat(titleBarHeight) + padding * 2)
        let views = Self.foreground(in: document, intersecting: sample)
        guard !views.isEmpty else { source.image = nil; return }
        if source.includesToolbar {
            let top = views.map { $0.convert($0.bounds, to: nil).maxY }.max() ?? bottom
            let fraction = min(1, max(0, (top - bottom) / 32))
            source.progress = Float(fraction * fraction * (3 - 2 * fraction))
            guard source.progress > 0 else { source.image = nil; return }
        } else { source.progress = 1 }
        guard let bitmap = Self.bitmap(size: sample.size, reusing: source.bitmap),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { source.image = nil; return }
        source.bitmap = bitmap
        context.clear(CGRect(origin: .zero, size: bitmap.size))
        for view in views {
            let cached = Self.tiles.object(forKey: view) ?? Tile()
            let signature = Self.signature(of: view)
            guard let tile = Self.bitmap(size: view.bounds.size, reusing: cached.bitmap) else { continue }
            if cached.bitmap !== tile || cached.signature != signature {
                guard let tileContext = NSGraphicsContext(bitmapImageRep: tile)?.cgContext else { continue }
                tileContext.clear(CGRect(origin: .zero, size: tile.size))
                view.cacheDisplay(in: view.bounds, to: tile)
                cached.bitmap = tile
                cached.signature = signature
                Self.tiles.setObject(cached, forKey: view)
            }
            if let image = tile.cgImage {
                let target = view.convert(view.bounds, to: nil).offsetBy(dx: -sample.minX, dy: -sample.minY)
                context.draw(image, in: target)
            }
        }
        // The compositor consumes an immutable frame while the pooled bitmap is reused next scroll.
        source.image = nil
        if let bytes = bitmap.bitmapData,
           let provider = CGDataProvider(data: Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.pixelsHigh) as CFData) {
            source.image = CGImage(width: bitmap.pixelsWide, height: bitmap.pixelsHigh, bitsPerComponent: 8,
                                   bitsPerPixel: 32, bytesPerRow: bitmap.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        source.frame = sample
    }

    /// Visual content, not position in the scroll view, invalidates a cached tile.
    private static func signature(of root: NSView) -> Int {
        var hash = Hasher()
        func colour(_ value: NSColor?) {
            let rgb = value?.usingColorSpace(.deviceRGB)
            hash.combine(rgb?.redComponent); hash.combine(rgb?.greenComponent)
            hash.combine(rgb?.blueComponent); hash.combine(rgb?.alphaComponent)
        }
        @MainActor func visit(_ view: NSView, isRoot: Bool) {
            hash.combine(view.bounds.width); hash.combine(view.bounds.height)
            hash.combine(view.bounds.origin.x); hash.combine(view.bounds.origin.y)
            if !isRoot {
                hash.combine(view.frame.origin.x); hash.combine(view.frame.origin.y)
            }
            hash.combine(view.isHidden); hash.combine(view.alphaValue)
            hash.combine(view.layer?.backgroundColor?.components)
            hash.combine(view.layer?.borderColor?.components)
            hash.combine(view.layer?.borderWidth); hash.combine(view.layer?.cornerRadius)
            if let control = view as? NSControl {
                hash.combine(control.isEnabled); hash.combine(control.cell?.backgroundStyle.rawValue)
            }
            if let text = view as? NSTextField {
                hash.combine(text.attributedStringValue.hash); hash.combine(text.font?.hash)
                colour(text.textColor)
            }
            if let image = view as? NSImageView {
                hash.combine(image.image?.hash); hash.combine(image.imageScaling.rawValue)
                colour(image.contentTintColor)
            }
            if let button = view as? NSButton {
                hash.combine(button.title); hash.combine(button.state.rawValue)
                hash.combine(button.isHighlighted); hash.combine(button.image?.hash)
            }
            if let canvas = view as? ContentReflectionDrawable { hash.combine(canvas.contentReflectionRevision) }
            for child in view.subviews { visit(child, isRoot: false) }
        }
        hash.combine(root.effectiveAppearance.name.rawValue)
        hash.combine(root.window?.isKeyWindow)
        colour(.controlAccentColor)
        visit(root, isRoot: true)
        return hash.finalize()
    }

    private static func bitmap(size: NSSize, reusing old: NSBitmapImageRep?) -> NSBitmapImageRep? {
        guard size.width > 0, size.height > 0 else { return nil }
        // One pixel per point is sufficient before a strong blur, including on Retina displays.
        let width = Int(ceil(size.width)), height = Int(ceil(size.height))
        if let old, old.pixelsWide == width, old.pixelsHigh == height, old.size == size { return old }
        let result = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)
        result?.size = size
        return result
    }

    /// Do not render a table/row/collection background into the reflection.
    private static func foreground(in view: NSView, intersecting sample: NSRect) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0,
              view.convert(view.bounds, to: nil).intersects(sample) else { return [] }
        if let table = view as? NSTableView {
            let rows = table.rows(in: table.convert(sample, from: nil))
            guard rows.location != NSNotFound else { return [] }
            return (rows.location..<min(NSMaxRange(rows), table.numberOfRows)).flatMap { row in
                (0..<table.numberOfColumns).compactMap { table.view(atColumn: $0, row: row, makeIfNecessary: false) }
            }.filter { !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds, to: nil).intersects(sample) }
        }
        if let collection = view as? NSCollectionView {
            return collection.visibleItems().map(\.view).filter { $0.convert($0.bounds, to: nil).intersects(sample) }
        }
        if view is NSControl || view is NSImageView || view is NSTextView || view is ContentReflectionDrawable { return [view] }
        if view is NSScrollView { return [] }
        return view.subviews.flatMap { foreground(in: $0, intersecting: sample) }
    }

    private func apply(_ sources: [Source]) {
        guard let window else { return }
        var layers: [CALayer] = []
        for source in sources {
            guard let scroll = source.scroll, scroll.window === window, let image = source.image else { continue }
            let reflection: CALayer
            if let cached = reflections.object(forKey: scroll) { reflection = cached }
            else {
                reflection = CALayer()
                reflection.contentsGravity = .resize
                let blur = CIFilter(name: "CIGaussianBlur")!
                blur.setValue(isLens ? 24.0 : 18.0, forKey: kCIInputRadiusKey)
                let colour = CIFilter(name: "CIColorControls")!
                colour.setValue(isLens ? 0.025 : 0.08, forKey: kCIInputSaturationKey)
                colour.setValue(isLens ? 0.85 : 0.90, forKey: kCIInputContrastKey)
                reflection.filters = [blur, colour]
                // A small optical offset separates the reflected sheet without another filter pass.
                reflection.setAffineTransform(CGAffineTransform(a: 1.006, b: 0, c: 0, d: isLens ? 1.04 : 1.02,
                                                               tx: 0, ty: isLens ? 1.0 : 0.5))
                reflections.setObject(reflection, forKey: scroll)
            }
            reflection.contents = image
            let frame = convert(source.frame, from: nil)
            reflection.bounds = CGRect(origin: .zero, size: frame.size)
            reflection.position = CGPoint(x: frame.midX, y: frame.midY)
            reflection.opacity = (isLens ? 0.10 : 0.20) * source.progress
            layers.append(reflection)
        }
        if layer?.sublayers?.elementsEqual(layers, by: { $0 === $1 }) != true { layer?.sublayers = layers }
    }
}
#endif
