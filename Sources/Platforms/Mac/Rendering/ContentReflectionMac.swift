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
        var context: CGContext?
        var contextSize = NSSize.zero
        var image: CGImage?
        var frame = NSRect.zero
        var includesToolbar = false
        /// Points below the toolbar that still belong to the bar for this scroll view (the iPod
        /// page's tab strip): its content is clipped and reflected there as under the toolbar.
        var extraBand: CGFloat = 0
        var progress: Float = 1
        /// The scroll view's opacity last reflected: a grid faded behind an album page fades here too.
        var alpha: Float = 1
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
    /// The band's mask: the gradient, and the toolbar's height over the scroller column, where the
    /// band below the toolbar leaves the page's scroller in view.
    private let bandMask = CALayer()
    private let toolbarOverScroller = CALayer()
    /// Where the scroller of a page with an extra band starts, in this view (nil: no cut).
    private var scrollerCut: CGFloat?
    private let reflections = NSMapTable<NSScrollView, CALayer>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var observer: NSObjectProtocol?
    private var rendering = false
    /// The bar's height: the toolbar, plus the deepest extra band of a scroll view on screen.
    private var bandHeight = CGFloat(titleBarHeight)
    private var refreshQueued = false
    private let pendingScrolls = NSHashTable<NSScrollView>.weakObjects()

    static func register(_ scroll: NSScrollView, includesToolbar: Bool = false, extraBand: CGFloat = 0) {
        if sources.object(forKey: scroll) == nil { sources.setObject(Source(scroll), forKey: scroll) }
        if includesToolbar { sources.object(forKey: scroll)?.includesToolbar = true }
        sources.object(forKey: scroll)?.extraBand = extraBand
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
            toolbarOverScroller.backgroundColor = NSColor.black.cgColor
            bandMask.addSublayer(band)
            bandMask.addSublayer(toolbarOverScroller)
            layer?.mask = bandMask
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
            placeBand()
        }
        CATransaction.commit()
        if !isLens { refresh() }
    }

    private func placeBand() {
        bandMask.frame = bounds
        let width = scrollerCut.map { min(bounds.width, max(0, $0)) } ?? bounds.width
        band.frame = CGRect(x: 0, y: bounds.maxY - bandHeight, width: width, height: bandHeight)
        toolbarOverScroller.isHidden = scrollerCut == nil
        toolbarOverScroller.frame = CGRect(x: width, y: bounds.maxY - CGFloat(titleBarHeight),
                                           width: bounds.width - width, height: CGFloat(titleBarHeight))
        band.locations = [0, NSNumber(value: Double(6 / bandHeight)), 1]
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
        var deepest: CGFloat = 0
        var cut: CGFloat?
        for source in active {
            guard let scroll = source.scroll, scroll.window === window else { continue }
            if !scroll.isHiddenOrHasHiddenAncestor {
                deepest = max(deepest, source.extraBand)
                if source.extraBand > 0, let scroller = scroll.verticalScroller, scroll.hasVerticalScroller {
                    cut = convert(scroller.bounds, from: scroller).minX
                }
            }
            if changed == nil || changed!.contains(where: { $0 === scroll }) { capture(source, bottom: bottom - source.extraBand, windowRect: windowRect) }
        }
        if bandHeight != CGFloat(titleBarHeight) + deepest || scrollerCut != cut {
            bandHeight = CGFloat(titleBarHeight) + deepest
            scrollerCut = cut
            placeBand()
        }
        apply(active)
        for lens in Self.lenses.allObjects where lens.window === window { lens.apply(active) }
        CATransaction.commit()
    }

    private func capture(_ source: Source, bottom: CGFloat, windowRect: NSRect) {
        guard let scroll = source.scroll else { return }
        // Not laid out yet: a clip measured now would hide the whole view until the next scroll.
        guard !scroll.bounds.isEmpty, scroll.window != nil else {
            if scroll.layer?.mask === source.clip { scroll.layer?.mask = nil }
            source.image = nil
            return
        }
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
        let clipPath = CGMutablePath()
        clipPath.addRect(scroll.convert(belowBar, from: nil).intersection(scroll.bounds))
        if source.extraBand > 0, let scroller = scroll.verticalScroller, scroll.hasVerticalScroller {
            // The scroller column stays visible beside the tabs, up to the toolbar.
            let belowToolbar = NSRect(x: windowRect.minX, y: windowRect.minY, width: windowRect.width,
                                      height: max(0, bottom + source.extraBand - windowRect.minY))
            let column = NSRect(x: scroller.frame.minX, y: scroll.bounds.minY, width: scroll.bounds.maxX - scroller.frame.minX, height: scroll.bounds.height)
            clipPath.addRect(scroll.convert(belowToolbar, from: nil).intersection(column))
        }
        source.clip.path = clipPath
        if scroll.layer?.mask !== source.clip { scroll.layer?.mask = source.clip }
        guard !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView,
              document.convert(document.bounds, to: nil).maxY > bottom + 0.5 else {
            source.image = nil
            return
        }
        let rect = scroll.convert(scroll.bounds, to: nil)
        let padding: CGFloat = 32
        let sample = NSRect(x: rect.minX - padding, y: bottom - padding,
                            width: rect.width + padding * 2, height: windowRect.maxY - bottom + padding * 2)
        let views = Self.foreground(in: document, intersecting: sample)
        guard !views.isEmpty else { source.image = nil; return }
        if source.includesToolbar {
            let top = views.map { $0.convert($0.bounds, to: nil).maxY }.max() ?? bottom
            let fraction = min(1, max(0, (top - bottom) / 32))
            source.progress = Float(fraction * fraction * (3 - 2 * fraction))
            guard source.progress > 0 else { source.image = nil; return }
        } else { source.progress = 1 }
        let scale: CGFloat = 0.5
        let pixelWidth = max(1, Int(ceil(sample.size.width * scale)))
        let pixelHeight = max(1, Int(ceil(sample.size.height * scale)))
        let context: CGContext
        if let existing = source.context, source.contextSize == NSSize(width: pixelWidth, height: pixelHeight) {
            context = existing
        } else {
            guard let created = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { source.image = nil; return }
            created.scaleBy(x: scale, y: scale)
            source.context = created
            source.contextSize = NSSize(width: pixelWidth, height: pixelHeight)
            context = created
        }
        context.clear(CGRect(origin: .zero, size: sample.size))
        for view in views {
            let cached = Self.tiles.object(forKey: view) ?? Tile()
            let signature = Self.signature(of: view)
            guard let tile = Self.bitmap(size: view.bounds.size, scale: scale, reusing: cached.bitmap) else { continue }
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
        // CoreGraphics copies-on-write if the pooled context is drawn into on a later frame.
        source.image = context.makeImage()
        source.frame = sample
    }

    /// Visual content, not position in the scroll view, invalidates a cached tile.
    private static func signature(of root: NSView) -> Int {
        var hash = Hasher()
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
                hash.combine(text.textColor)
            }
            if let image = view as? NSImageView {
                hash.combine(image.image?.hash); hash.combine(image.imageScaling.rawValue)
                hash.combine(image.contentTintColor)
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
        hash.combine(NSColor.controlAccentColor)
        visit(root, isRoot: true)
        return hash.finalize()
    }

    private static func bitmap(size: NSSize, scale: CGFloat, reusing old: NSBitmapImageRep?) -> NSBitmapImageRep? {
        guard size.width > 0, size.height > 0 else { return nil }
        let width = max(1, Int(ceil(size.width * scale))), height = max(1, Int(ceil(size.height * scale)))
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
            let alpha = Float(scroll.alphaValue)
            let opacity = (isLens ? 0.10 : 0.20) * source.progress * alpha
            if abs(alpha - source.alpha) > 0.01 {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = reflection.presentation()?.opacity ?? reflection.opacity
                fade.toValue = opacity
                fade.duration = 0.25
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                reflection.add(fade, forKey: "alpha")
                source.alpha = alpha
            }
            reflection.opacity = opacity
            layers.append(reflection)
        }
        if layer?.sublayers?.elementsEqual(layers, by: { $0 === $1 }) != true { layer?.sublayers = layers }
    }
}
#endif
