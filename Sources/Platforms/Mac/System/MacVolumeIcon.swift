#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import CoreGraphics
    import Foundation
    import ImageIO
    import SwiftCrossUI
    import iPodKit

    /// The custom icon Finder reads from the root of a volume. Reads and ImageIO decoding happen
    /// once, off the main actor; the cached failure is just as important as a cached image because
    /// most real iPods do not have this file.
    @MainActor
    final class MacVolumeIconLoader {
        static let shared = MacVolumeIconLoader()
        static let changed = Notification.Name("ippm.volumeIconChanged")
        private var versions: [String: UUID] = [:]

        private struct Fingerprint: Equatable {
            var path: String
            var size: Int64
            var modified: Date
        }

        private struct Entry {
            var fingerprint: Fingerprint?
            var image: CGImage?
        }

        private var entries: [String: Entry] = [:]
        private var loads: [String: Task<Entry, Never>] = [:]
        private var official: [String: Task<Entry, Never>] = [:]
        private(set) var readCount = 0

        /// The icon already read, at once: `.some(nil)` when the volume has none, nil when not read yet.
        func cached(for volumeRoot: URL) -> CGImage?? {
            entries[volumeRoot.standardizedFileURL.path].map { $0.image }
        }

        /// Reads an iPod's icon as soon as it is connected, so its page never shows a placeholder.
        func prewarm(_ volumeRoot: URL) {
            let path = volumeRoot.standardizedFileURL.path
            guard entries[path] == nil, loads[path] == nil else { return }
            Task { _ = await image(for: volumeRoot) }
        }

        func image(for device: IPodDevice) async -> CGImage? {
            if let custom = await image(for: device.mountPoint) { return custom }
            let name = DeviceIconCatalog.name(for: device.generation, color: device.modelInfo?.color)
            if let task = official[name] { return await task.value.image }
            let task = Task.detached(priority: .utility) {
                guard let url = DeviceIconCatalog.url(named: name) else { return Entry(fingerprint: nil, image: nil) }
                return Self.read(url)
            }
            official[name] = task
            return await task.value.image
        }

        func image(for volumeRoot: URL) async -> CGImage? {
            let path = volumeRoot.standardizedFileURL.path
            if let entry = entries[path] { return entry.image }
            if let load = loads[path] { return await load.value.image }

            let iconURL = volumeRoot.appendingPathComponent(".VolumeIcon.icns", isDirectory: false)
            let token = UUID()
            versions[path] = token
            readCount += 1
            let load = Task.detached(priority: .utility) { Self.read(iconURL) }
            loads[path] = load
            let entry = await load.value
            guard versions[path] == token else { return await image(for: volumeRoot) }
            loads[path] = nil
            entries[path] = entry
            return entry.image
        }

        /// A reconnect, explicit cache invalidation or changed device snapshot is the boundary at
        /// which the icon's size/date are inspected again. Ordinary renders and resizes never stat it.
        func remove(_ volumeRoot: URL) {
            let path = volumeRoot.standardizedFileURL.path
            loads[path]?.cancel()
            loads[path] = nil
            entries[path] = nil
            versions[path] = UUID()
        }
        func invalidate(_ volumeRoot: URL) {
            remove(volumeRoot)
            NotificationCenter.default.post(name: Self.changed, object: volumeRoot)
        }

        nonisolated private static func read(_ iconURL: URL) -> Entry {
            guard !Task.isCancelled,
                  let values = try? iconURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize,
                  let modified = values.contentModificationDate,
                  let source = CGImageSourceCreateWithURL(iconURL as CFURL, nil)
            else { return Entry(fingerprint: nil, image: nil) }

            let fingerprint = Fingerprint(path: iconURL.standardizedFileURL.path,
                                          size: Int64(size), modified: modified)
            let count = CGImageSourceGetCount(source)
            guard count > 0 else { return Entry(fingerprint: fingerprint, image: nil) }

            // Prefer the smallest representation that covers a 2x 128-point view (the launch panel's
            // icon, which then travels down to the 80-point header). If none does, take the largest
            // one. This avoids decoding an unnecessarily large ICNS member.
            let targetPixels = 256
            var bestIndex = 0
            var bestPixels = 0
            var bestCoverPixels = Int.max
            for index in 0..<count {
                guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int
                else { continue }
                let pixels = min(width, height)
                if pixels >= targetPixels, pixels < bestCoverPixels {
                    bestIndex = index
                    bestCoverPixels = pixels
                } else if bestCoverPixels == Int.max, pixels > bestPixels {
                    bestIndex = index
                    bestPixels = pixels
                }
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: targetPixels,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            let image = CGImageSourceCreateThumbnailAtIndex(source, bestIndex, options as CFDictionary)
            return Entry(fingerprint: fingerprint, image: image)
        }
    }

    /// The iPod's own volume icon, natively drawn (device page header, launch transition).
    @MainActor
    final class MacVolumeIconImageView: NSImageView {
        private var representedRoot: String?
        private let side: CGFloat
        private var representedDevice: IPodDevice?
        private var iconObserver: NSObjectProtocol?

        convenience init(side: CGFloat) {
            self.init(frame: .zero, side: side)
        }
        override convenience init(frame frameRect: NSRect) {
            self.init(frame: frameRect, side: 80)
        }
        init(frame frameRect: NSRect, side: CGFloat) {
            self.side = side
            super.init(frame: frameRect)
            imageScaling = .scaleProportionallyUpOrDown
            imageAlignment = .alignCenter
            translatesAutoresizingMaskIntoConstraints = false
            widthAnchor.constraint(equalToConstant: side).isActive = true
            heightAnchor.constraint(equalToConstant: side).isActive = true
            showFallback()
            toolTip = "Click to choose a custom iPod icon"
            setAccessibilityLabel("Change iPod icon")
            setAccessibilityRole(.button)
            let actions = NSMenu()
            for (title, action) in [("Choose Custom Icon…", #selector(chooseIcon)), ("Use Model Icon", #selector(resetIcon))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self; actions.addItem(item)
            }
            menu = actions
            iconObserver = NotificationCenter.default.addObserver(forName: MacVolumeIconLoader.changed, object: nil, queue: .main) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let root = event.object as? URL, let device = self.representedDevice,
                          root.standardizedFileURL == device.mountPoint.standardizedFileURL else { return }
                    self.representedRoot = nil
                    self.configure(volumeRoot: root, device: device, preservingCurrentImage: true)
                }
            }
        }
        deinit { if let iconObserver { NotificationCenter.default.removeObserver(iconObserver) } }
        override func mouseDown(with event: NSEvent) { chooseIcon() }
        override func accessibilityPerformPress() -> Bool { chooseIcon(); return true }
        @objc private func chooseIcon() {
            guard let device = representedDevice, let window else { return }
            DeviceIconCustomization.choose(for: device, window: window)
        }
        @objc private func resetIcon() {
            guard let device = representedDevice else { return }
            DeviceIconCustomization.apply(nil, to: device)
        }

        required init?(coder: NSCoder) { fatalError() }

        func configure(volumeRoot: URL, device: IPodDevice? = nil, preservingCurrentImage: Bool = false) {
            representedDevice = device
            let root = volumeRoot.standardizedFileURL.path + "|" + (device.map { DeviceIconCatalog.name(for: $0.generation, color: $0.modelInfo?.color) } ?? "")
            guard representedRoot != root else { return }
            representedRoot = root
            if !preservingCurrentImage {
                // A custom icon already read shows at once; otherwise the fallback until the read.
                if case .some(.some(let known)) = MacVolumeIconLoader.shared.cached(for: volumeRoot) { show(known) } else { showFallback() }
            }
            Task { [weak self] in
                let cgImage: CGImage?
                if let device { cgImage = await MacVolumeIconLoader.shared.image(for: device) }
                else { cgImage = await MacVolumeIconLoader.shared.image(for: volumeRoot) }
                guard let self, self.representedRoot == root, let cgImage else { return }
                self.show(cgImage)
            }
        }

        private func show(_ cgImage: CGImage) {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: side, height: side))
            image.isTemplate = false
            if #available(macOS 11, *) { symbolConfiguration = nil }
            contentTintColor = nil
            self.image = image
        }

        private func showFallback() {
            guard #available(macOS 11, *) else { image = nil; return }
            image = NSImage(systemSymbolName: "ipod", accessibilityDescription: "iPod")
            symbolConfiguration = .init(pointSize: 48, weight: .regular)
            contentTintColor = .controlAccentColor
        }
    }

    struct MacVolumeIcon: NSViewRepresentable {
        /// The iPod's picture in the page header.
        static let side = 84
        var device: IPodDevice

        func makeNSView(context: Context) -> MacVolumeIconImageView {
            let view = MacVolumeIconImageView(frame: .zero)
            view.configure(volumeRoot: device.mountPoint, device: device)
            return view
        }

        func updateNSView(_ view: MacVolumeIconImageView, context: Context) {
            view.configure(volumeRoot: device.mountPoint, device: device)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacVolumeIconImageView, context: Context) -> ViewSize {
            ViewSize(Double(Self.side), Double(Self.side))
        }
    }
#endif
