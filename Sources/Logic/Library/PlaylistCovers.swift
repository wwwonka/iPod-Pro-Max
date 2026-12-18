import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// Covers the user picks for local playlists and playlist folders (subscriptions keep theirs in
/// SubscriptionController). One JPEG per playlist in `<artwork>/Playlists`, named with a stamp so
/// a new cover is a new URL and no thumbnail cache serves the old one. The folder is listed once.
@MainActor
public final class PlaylistCovers {
    public static let shared = PlaylistCovers()
    private var known: [String: URL] = [:]
    private var scannedFolder: URL?
    /// Grows when a playlist gets another cover.
    public private(set) var revision = 0

    private func directory(_ artworkFolder: URL) -> URL { artworkFolder.appendingPathComponent("Playlists", isDirectory: true) }

    public func url(for playlistID: String, artworkFolder: URL?) -> URL? {
        guard let artworkFolder else { return nil }
        if scannedFolder != artworkFolder {
            scannedFolder = artworkFolder
            known = [:]
            let files = (try? FileManager.default.contentsOfDirectory(at: directory(artworkFolder), includingPropertiesForKeys: nil)) ?? []
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "jpg" {
                let name = file.deletingPathExtension().lastPathComponent
                if let dash = name.lastIndex(of: "-") { known[String(name[..<dash])] = file }
            }
        }
        return known[playlistID]
    }

    /// Converts the image off the main actor (square crop, at most 640 px), then replaces the old file.
    public func set(_ playlistID: String, from source: URL, artworkFolder: URL) async -> URL? {
        let old = url(for: playlistID, artworkFolder: artworkFolder)
        let target = directory(artworkFolder).appendingPathComponent("\(playlistID)-\(Int(Date().timeIntervalSince1970 * 1000)).jpg")
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard Self.writeSquareJPEG(from: source, to: target) else { return false }
            if let old { try? FileManager.default.removeItem(at: old) }
            return true
        }.value
        guard written else { return nil }
        known[playlistID] = target
        revision &+= 1
        return target
    }

    nonisolated private static func writeSquareJPEG(from source: URL, to target: URL) -> Bool {
        #if canImport(ImageIO)
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1280,
              ] as CFDictionary) else { return false }
        let side = min(image.width, image.height)
        guard let square = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2,
                                                       width: side, height: side)) else { return false }
        let out = min(side, 640)
        guard let ctx = CGContext(data: nil, width: out, height: out, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: out, height: out))
        guard let final = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(target as CFURL, "public.jpeg" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, final, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest)
        #else
        return (try? FileManager.default.copyItem(at: source, to: target)) != nil
        #endif
    }
}
