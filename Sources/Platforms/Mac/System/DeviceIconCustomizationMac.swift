import AppLogic
#if canImport(AppKitBackend)
import AppKit
import ImageIO
import UniformTypeIdentifiers
import iPodKit
import LibraryKit

/// NSWorkspace.setIcon is thread-safe but must be serialized. All image coding and disk work stay here.
actor DeviceIconWriter {
    static let shared = DeviceIconWriter()
    func set(from file: URL?, on device: IPodDevice) throws {
        try DeviceDataFolder(mountPoint: device.mountPoint).requireAvailableStorage()
        let destination = device.mountPoint.appendingPathComponent(DeviceCustomIcon.fileName)
        let previous = FileManager.default.fileExists(atPath: destination.path) ? try Data(contentsOf: destination) : nil
        if file == nil {
            guard NSWorkspace.shared.setIcon(nil, forFile: device.mountPoint.path, options: []) else {
                throw IPodDBError.io("The custom icon could not be removed. Check that the iPod is writable.")
            }
            do {
                if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            } catch {
                if let previous {
                    _ = NSWorkspace.shared.setIcon(NSImage(data: previous), forFile: device.mountPoint.path, options: [])
                    try? FileOps.writeReplacing(previous, to: destination)
                }
                throw error
            }
            return
        }
        guard let file, let source = CGImageSourceCreateWithURL(file as CFURL, nil) else {
            throw IPodDBError.io("This file is not a supported image.")
        }
        var selected = 0
        if CGImageSourceGetType(source) as String? == "com.apple.icns" {
            var best = Int.max, largest = 0
            for index in 0..<CGImageSourceGetCount(source) {
                let values = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let pixels = min(values?[kCGImagePropertyPixelWidth] as? Int ?? 0, values?[kCGImagePropertyPixelHeight] as? Int ?? 0)
                if pixels >= 512, pixels < best { selected = index; best = pixels }
                else if best == Int.max, pixels > largest { selected = index; largest = pixels }
            }
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, selected, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let context = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw IPodDBError.io("This file is not a supported image.")
        }
        let scale = min(512 / CGFloat(image.width), 512 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (512-size.width)/2, y: (512-size.height)/2, width: size.width, height: size.height))
        guard let square = context.makeImage() else { throw IPodDBError.io("The icon could not be rendered.") }
        let png = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { throw IPodDBError.io("The icon encoder is unavailable.") }
        CGImageDestinationAddImage(encoder, square, nil)
        guard CGImageDestinationFinalize(encoder) else { throw IPodDBError.io("The icon could not be encoded.") }
        let icns = try DeviceCustomIcon.encode(png512: png as Data)
        try DeviceDataFolder(mountPoint: device.mountPoint).requireAvailableStorage()
        do {
            try FileOps.writeReplacing(icns, to: destination)
            let native = NSImage(cgImage: square, size: NSSize(width: 512, height: 512))
            guard NSWorkspace.shared.setIcon(native, forFile: device.mountPoint.path, options: []) else {
                throw IPodDBError.io("Finder could not apply the icon. Check that the iPod is writable.")
            }
            // For a simulated folder Finder writes Icon\r; keep the same portable ICNS file as a volume.
            try FileOps.writeReplacing(icns, to: destination)
        } catch {
            if let previous {
                _ = NSWorkspace.shared.setIcon(NSImage(data: previous), forFile: device.mountPoint.path, options: [])
                try? FileOps.writeReplacing(previous, to: destination)
            } else {
                _ = NSWorkspace.shared.setIcon(nil, forFile: device.mountPoint.path, options: [])
                try? FileManager.default.removeItem(at: destination)
            }
            throw error
        }
    }
}

@MainActor enum DeviceIconCustomization {
    static func choose(for device: IPodDevice, window: NSWindow) {
        let panel = NSOpenPanel()
        panel.title = "Choose iPod Icon"
        panel.prompt = "Use Icon"
        if #available(macOS 11, *) { panel.allowedContentTypes = [.image] }
        else { panel.allowedFileTypes = ["icns", "png", "jpg", "jpeg", "heic", "tiff", "gif", "bmp"] }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            apply(url, to: device)
        }
    }
    static func apply(_ file: URL?, to device: IPodDevice) {
        guard MusicTransfer.shared.beginEject(device) else {
            PlayerActivityController.shared.notice("Wait for the current iPod operation before changing its icon.")
            return
        }
        let activity = "device-icon-" + device.id
        PlayerActivityController.shared.begin(activity, kind: .sync, title: file == nil ? "Restoring iPod icon" : "Changing iPod icon")
        let scoped = file?.startAccessingSecurityScopedResource() ?? false
        Task {
            defer { MusicTransfer.shared.endEject(device); if scoped { file?.stopAccessingSecurityScopedResource() } }
            do {
                try await Task.detached(priority: .utility) { try await DeviceIconWriter.shared.set(from: file, on: device) }.value
                MacVolumeIconLoader.shared.invalidate(device.mountPoint)
                PlayerActivityController.shared.finish(activity)
            } catch { PlayerActivityController.shared.finish(activity, error: error.localizedDescription) }
        }
    }
}
#endif
