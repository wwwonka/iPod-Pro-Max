#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import CoreImage
import Foundation
import iPodKit
import SwiftCrossUI

@MainActor
final class BlurredArtworkCache {
    static let shared = BlurredArtworkCache()
    private var cache: [URL: NSImage] = [:]
    private var inFlight: [URL: Task<Void, Never>] = [:]
    private nonisolated static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func cached(_ url: URL) -> NSImage? { cache[url] }

    func image(for url: URL) async -> NSImage? {
        if let existing = cache[url] { return existing }
        if let existingTask = inFlight[url] {
            await existingTask.value
            return cache[url]
        }
        let task = Task<Void, Never> {
            guard let source = await ThumbnailStore.shared.image(url, pixels: 344),
                  let tiff = source.tiffRepresentation else {
                inFlight[url] = nil
                return
            }
            let result = await Task.detached(priority: .utility) { () -> (CGImage, NSSize)? in
                guard let ciImage = CIImage(data: tiff) else { return nil }
                let extent = ciImage.extent
                let clamped = ciImage.clampedToExtent()
                guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
                blurFilter.setValue(clamped, forKey: kCIInputImageKey)
                blurFilter.setValue(10.0, forKey: kCIInputRadiusKey)
                guard let output = blurFilter.outputImage?.cropped(to: extent),
                      let cgImage = BlurredArtworkCache.ciContext.createCGImage(output, from: extent) else {
                    return nil
                }
                return (cgImage, extent.size)
            }.value
            if let result {
                if cache.count >= 48 { cache.removeAll(keepingCapacity: true) }
                cache[url] = NSImage(cgImage: result.0, size: result.1)
            }
            inFlight[url] = nil
        }
        inFlight[url] = task
        await task.value
        return cache[url]
    }
}
#endif
