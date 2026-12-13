import Foundation

/// Reads back the photos on an iPod as small pictures, for showing what is on it.
/// The thumbnails of one format sit one after another in Photos/Thumbs/F<id>_<n>.ithmb, in the
/// order the photos were written; an all-black slot (a gap) is skipped.
public enum IPodPhotoThumbnails {
    /// RGBA pixels of one thumbnail.
    public struct Thumbnail: Sendable {
        public let width: Int
        public let height: Int
        public let rgba: [UInt8]
    }

    /// The smallest RGB565 format at least `minWidth` wide (or the widest one) for this iPod.
    public static func format(for generation: IPodGeneration, minWidth: Int = 100) -> PhotoFormat? {
        let rgb = generation.photoFormats.filter { $0.pixelFormat == .rgb565LE || $0.pixelFormat == .rgb565BE }
        return rgb.filter { $0.width >= minWidth }.min { $0.width < $1.width } ?? rgb.max { $0.width < $1.width }
    }

    public static func read(mountPoint: URL, generation: IPodGeneration) -> [Thumbnail] {
        guard let format = format(for: generation) else { return [] }
        let thumbs = mountPoint.appendingPathComponent("Photos/Thumbs")
        let size = format.bytesPerImage
        var result: [Thumbnail] = []
        var part = 1
        while let data = try? Data(contentsOf: thumbs.appendingPathComponent("F\(format.id)_\(part).ithmb"), options: .mappedIfSafe) {
            var offset = 0
            while offset + size <= data.count {
                if let thumb = decode(data, at: offset, format: format) { result.append(thumb) }
                offset += size
            }
            part += 1
        }
        return result
    }

    private static func decode(_ data: Data, at offset: Int, format: PhotoFormat) -> Thumbnail? {
        let count = format.width * format.height
        var rgba = [UInt8](repeating: 255, count: count * 4)
        let bigEndian = format.pixelFormat == .rgb565BE
        var any = false
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in 0..<count {
                let a = bytes[offset + i * 2], b = bytes[offset + i * 2 + 1]
                let v = bigEndian ? (UInt16(a) << 8 | UInt16(b)) : (UInt16(b) << 8 | UInt16(a))
                if v != 0 { any = true }
                let r = UInt8((v >> 11) & 0x1F), g = UInt8((v >> 5) & 0x3F), bl = UInt8(v & 0x1F)
                rgba[i * 4] = r << 3 | r >> 2
                rgba[i * 4 + 1] = g << 2 | g >> 4
                rgba[i * 4 + 2] = bl << 3 | bl >> 2
            }
        }
        return any ? Thumbnail(width: format.width, height: format.height, rgba: rgba) : nil
    }
}
