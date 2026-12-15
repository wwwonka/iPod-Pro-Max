//
//  IThumbWriter.swift
//  iPod Pro Max
//
//  Renders RGB565 cover thumbnails into iPod_Control/Artwork/F<format>_<n>.ithmb files.
//  Identical images (same key) are stored once and shared across tracks.
//

import Foundation

/// One rendered thumbnail stored inside an .ithmb file.
public struct ThumbnailRef: Hashable, Sendable {
    public let format: ArtworkFormat
    /// iPod-style path, e.g. ":F1028_1.ithmb"
    public let filename: String
    public let offset: UInt32
    public let size: UInt32
    public let verticalPadding: Int16
    public let horizontalPadding: Int16
    /// Width/height including the leading padding (as iTunes records them).
    public let width: UInt16
    public let height: UInt16

    public init(format: ArtworkFormat, filename: String, offset: UInt32, size: UInt32, verticalPadding: Int16, horizontalPadding: Int16, width: UInt16, height: UInt16) {
        self.format = format
        self.filename = filename
        self.offset = offset
        self.size = size
        self.verticalPadding = verticalPadding
        self.horizontalPadding = horizontalPadding
        self.width = width
        self.height = height
    }
}

/// An ArtworkDB image entry (mhii) for one track.
public struct ArtworkEntry: Sendable {
    public let imageID: UInt32
    public let trackDBID: UInt64
    public let originalImageSize: UInt32
    public let thumbnails: [ThumbnailRef]

    public init(imageID: UInt32, trackDBID: UInt64, originalImageSize: UInt32, thumbnails: [ThumbnailRef]) {
        self.imageID = imageID
        self.trackDBID = trackDBID
        self.originalImageSize = originalImageSize
        self.thumbnails = thumbnails
    }
}

/// Streams RGB565 cover art into `.ithmb` files, deduplicating identical keys.
public final class IThumbWriter {
    public static let maxFileSize = 256 * 1024 * 1024

    private struct FormatState {
        var fileIndex = 1
        var handle: FileHandle?
        var offset: UInt32 = 0
    }

    /// One cover scaled and packed for one format, ready to append.
    public struct Rendered: Sendable {
        public let pixels: [UInt8]
        public let width: Int
        public let height: Int

        public init(pixels: [UInt8], width: Int, height: Int) {
            self.pixels = pixels
            self.width = width
            self.height = height
        }
    }

    public let artworkDir: URL
    public let formats: [ArtworkFormat]
    private var states: [Int: FormatState] = [:]
    private var cache: [String: [ThumbnailRef]] = [:]
    private(set) var uniqueImageCount = 0

    public init(artworkDir: URL, formats: [ArtworkFormat]) {
        self.artworkDir = artworkDir
        self.formats = formats
        for f in formats { states[f.id] = FormatState() }
    }

    /// Removes any existing thumbnail files so the ArtworkDB and ithmb files stay consistent.
    public func removeExistingFiles() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        if let items = try? fm.contentsOfDirectory(at: artworkDir, includingPropertiesForKeys: nil) {
            for url in items where url.pathExtension.lowercased() == "ithmb" && url.lastPathComponent.hasPrefix("F") {
                try? fm.removeItem(at: url)
            }
        }
        let dbURL = artworkDir.appendingPathComponent("ArtworkDB")
        if fm.fileExists(atPath: dbURL.path) { try? fm.removeItem(at: dbURL) }
    }

    /// Returns thumbnail references for the given image, rendering and appending it when not seen before.
    public func thumbnails(forKey key: String, image: PixelBuffer) throws -> [ThumbnailRef] {
        if let cached = cache[key] { return cached }
        return try append(rendered: formats.map { Self.render(image: image, format: $0) }, forKey: key)
    }

    /// Appends covers rendered beforehand (one per format, in `formats` order), possibly on other threads.
    public func append(rendered: [Rendered], forKey key: String) throws -> [ThumbnailRef] {
        if let cached = cache[key] { return cached }
        var refs: [ThumbnailRef] = []
        for (f, r) in zip(formats, rendered) {
            refs.append(try append(pixels: r.pixels, format: f, scaledWidth: r.width, scaledHeight: r.height))
        }
        cache[key] = refs
        uniqueImageCount += 1
        return refs
    }

    public func finish() {
        for (id, var s) in states {
            try? s.handle?.close()
            s.handle = nil
            states[id] = s
        }
    }

    private func append(pixels: [UInt8], format: ArtworkFormat, scaledWidth: Int, scaledHeight: Int) throws -> ThumbnailRef {
        guard var s = states[format.id] else { throw IPodDBError.io("unknown artwork format \(format.id)") }
        while s.handle == nil || Int(s.offset) + pixels.count > Self.maxFileSize {
            if s.handle != nil {
                try? s.handle?.close()
                s.fileIndex += 1
            }
            let url = artworkDir.appendingPathComponent("F\(format.id)_\(s.fileIndex).ithmb")
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            s.handle = try FileHandle(forWritingTo: url)
            let end = try s.handle?.seekToEnd() ?? 0
            guard end <= UInt32.max else { throw IPodDBError.io("Artwork thumbnail file is too large") }
            s.offset = UInt32(end)
        }
        try s.handle?.write(contentsOf: pixels)
        let hpad = Int16((format.width - scaledWidth) / 2)
        let vpad = Int16((format.height - scaledHeight) / 2)
        let ref = ThumbnailRef(
            format: format,
            filename: ":F\(format.id)_\(s.fileIndex).ithmb",
            offset: s.offset,
            size: UInt32(pixels.count),
            verticalPadding: vpad,
            horizontalPadding: hpad,
            width: UInt16(Int(hpad) + scaledWidth),
            height: UInt16(Int(vpad) + scaledHeight)
        )
        s.offset += UInt32(pixels.count)
        states[format.id] = s
        return ref
    }

    /// Scales the image to fit the format (preserving aspect ratio, centered on black) and packs it as RGB565 little-endian.
    public static func render(image: PixelBuffer, format: ArtworkFormat) -> Rendered {
        let fitted = image.fitted(width: format.width, height: format.height)
        return Rendered(pixels: RGB565.pack(fitted.bytes), width: fitted.width, height: fitted.height)
    }
}
