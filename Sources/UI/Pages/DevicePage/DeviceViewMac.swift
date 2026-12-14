#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import iPodKit
import SwiftCrossUI

/// Stable native storage drawing: resizing redraws one view instead of rebuilding a GeometryReader tree.
final class StorageBarView: NSView, ContentReflectionDrawable {
    private var total: Int64
    private var values: [Int64]
    var contentReflectionRevision: Int {
        var hash = Hasher(); hash.combine(total); hash.combine(values); return hash.finalize()
    }
    private var colors: [NSColor] = [.systemBlue, .systemPurple, .systemOrange, .systemPink,
                                     .systemGreen, .systemGray]

    init(total: Int64, values: [Int64]) {
        self.total = total
        self.values = values
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(total: Int64, values: [Int64], colors: [NSColor]) {
        guard self.total != total || self.values != values || self.colors != colors else { return }
        self.total = total; self.values = values; self.colors = colors; needsDisplay = true
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.withAlphaComponent(0.12).setFill()
        bounds.fill()
        guard total > 0 else { return }
        var x: CGFloat = 0
        for (index, value) in values.enumerated() where value > 0 {
            // A real but proportionally tiny category must still be identifiable. Three points
            // is enough to expose its color without materially falsifying the capacity scale.
            let proportional = bounds.width * CGFloat(Double(value) / Double(total))
            let width = min(bounds.width - x, max(3, proportional))
            guard width > 0 else { continue }
            colors[min(index, colors.count - 1)].setFill()
            NSRect(x: x, y: 0, width: width, height: bounds.height).fill()
            x += width
        }
    }
}

/// The iPod page's tabs, in the strip under the toolbar: centred on the window itself (not on the
/// page beside the rail), and each as wide as its bold title so selecting one moves nothing.
struct DeviceTabStrip: NSViewRepresentable {
    var titles: [String]
    var selected: Int
    var onSelect: (Int) -> Void

    func makeNSView(context: Context) -> Strip { Strip() }
    func updateNSView(_ strip: Strip, context: Context) {
        strip.onSelect = onSelect
        strip.show(titles, selected: selected)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Strip, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 400, Double(DeviceView.tabStrip))
    }

    final class Strip: NSView {
        var onSelect: (Int) -> Void = { _ in }
        private var buttons: [NSButton] = []
        private var widths: [CGFloat] = []
        private var selected = -1
        private static let gap: CGFloat = 8
        private static let inset: CGFloat = 10

        override var isFlipped: Bool { true }
        /// Only the titles take clicks; the page scrolling under the strip keeps the rest.
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }

        func show(_ titles: [String], selected: Int) {
            if buttons.map(\.title) != titles {
                buttons.forEach { $0.removeFromSuperview() }
                buttons = titles.enumerated().map { index, title in
                    let button = NSButton(title: title, target: self, action: #selector(pick(_:)))
                    button.isBordered = false
                    button.tag = index
                    button.setButtonType(.momentaryChange)
                    addSubview(button)
                    return button
                }
                let bold = NSFont.systemFont(ofSize: 13, weight: .bold)
                widths = titles.map { ceil(($0 as NSString).size(withAttributes: [.font: bold]).width) + Self.inset * 2 }
                self.selected = -1
            }
            guard selected != self.selected else { return }
            self.selected = selected
            for (index, button) in buttons.enumerated() {
                let on = index == selected
                let style = NSMutableParagraphStyle(); style.alignment = .center
                button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: on ? .bold : .regular),
                    .foregroundColor: on ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
                    .paragraphStyle: style,
                ])
                button.setAccessibilityValue(on ? "selected" : nil)
            }
            needsLayout = true
        }

        @objc private func pick(_ sender: NSButton) { onSelect(sender.tag) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            needsLayout = true
        }

        override func layout() {
            super.layout()
            guard !buttons.isEmpty else { return }
            // The window's middle, in this strip's coordinates.
            let windowMid = window?.contentView.map { convert(NSPoint(x: $0.bounds.midX, y: 0), from: $0).x } ?? bounds.midX
            let total = widths.reduce(0, +) + Self.gap * CGFloat(widths.count - 1)
            var x = (windowMid - total / 2).rounded()
            for (button, width) in zip(buttons, widths) {
                let height = button.intrinsicContentSize.height
                button.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
                x += width + Self.gap
            }
        }
    }
}

/// The Photos tab: the iPod's own thumbnails, in a grid. Read and decoded off the main thread,
/// drawn as layers (no view per photo).
struct DevicePhotoGrid: NSViewRepresentable {
    var device: IPodDevice
    var revision: Int

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // Clear of the panel's rounded bottom corner.
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: CGFloat(floatingPanelRadius), right: 0)
        scroll.autohidesScrollers = true
        scroll.documentView = Grid()
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? Grid)?.load(device: device, key: device.id + "-\(revision)")
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> ViewSize {
        ViewSize(proposal.width ?? 600, proposal.height ?? 400)
    }

    final class Grid: NSView {
        private var key = ""
        private var images: [CGImage] = []
        private var tiles: [CALayer] = []
        private let caption = NSTextField(labelWithString: "Reading the iPod…")
        private static let gap: CGFloat = 10
        private static let inset: CGFloat = 24

        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            caption.font = .systemFont(ofSize: 11)
            caption.textColor = .secondaryLabelColor
            addSubview(caption)
        }
        required init?(coder: NSCoder) { fatalError() }

        func load(device: IPodDevice, key: String) {
            guard key != self.key else { return }
            self.key = key
            let mount = device.mountPoint, generation = device.generation
            Task { [weak self] in
                let images = await Task.detached(priority: .userInitiated) { () -> [CGImage] in
                    IPodPhotoThumbnails.read(mountPoint: mount, generation: generation).compactMap(Self.image)
                }.value
                guard let self, self.key == key else { return }
                self.show(images)
            }
        }

        private static func image(_ thumb: IPodPhotoThumbnails.Thumbnail) -> CGImage? {
            guard let provider = CGDataProvider(data: Data(thumb.rgba) as CFData) else { return nil }
            return CGImage(width: thumb.width, height: thumb.height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: thumb.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }

        private func show(_ images: [CGImage]) {
            self.images = images
            tiles.forEach { $0.removeFromSuperlayer() }
            tiles = images.map { image in
                let tile = CALayer()
                tile.contents = image
                tile.contentsGravity = .resizeAspectFill
                tile.masksToBounds = true
                tile.cornerRadius = 4
                if #available(macOS 10.15, *) { tile.cornerCurve = .continuous }
                layer?.addSublayer(tile)
                return tile
            }
            caption.stringValue = images.isEmpty ? "No photos on this iPod" : DevicePage.Tab.photos.count(images.count)
            needsLayout = true
            relayout()
            scroll(NSPoint(x: 0, y: 0))
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            superview?.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: superview)
        }
        deinit { NotificationCenter.default.removeObserver(self) }
        @objc private func clipResized() { relayout() }

        private func relayout() {
            guard let clip = superview else { return }
            let width = clip.bounds.width
            caption.sizeToFit()
            caption.frame.origin = NSPoint(x: Self.inset, y: 0)
            let aspect: CGFloat = images.first.map { CGFloat($0.height) / CGFloat($0.width) } ?? 0.68
            let available = max(1, width - Self.inset * 2)
            let columns = max(1, Int((available + Self.gap) / (150 + Self.gap)))
            let side = floor((available - Self.gap * CGFloat(columns - 1)) / CGFloat(columns))
            let tileHeight = (side * aspect).rounded()
            let top = caption.frame.maxY + 8
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for (index, tile) in tiles.enumerated() {
                let row = index / columns, column = index % columns
                tile.frame = CGRect(x: Self.inset + CGFloat(column) * (side + Self.gap),
                                    y: top + CGFloat(row) * (tileHeight + Self.gap), width: side, height: tileHeight)
            }
            CATransaction.commit()
            let rows = (tiles.count + columns - 1) / columns
            let height = max(clip.bounds.height, top + CGFloat(rows) * (tileHeight + Self.gap) + Self.inset)
            if frame.size != NSSize(width: width, height: height) { setFrameSize(NSSize(width: width, height: height)) }
        }
    }
}
#endif
