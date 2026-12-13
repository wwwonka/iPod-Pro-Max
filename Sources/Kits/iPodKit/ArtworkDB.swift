//
//  ArtworkDB.swift
//  iPod Pro Max
//
//  Writes album art for the iPod: raw RGB565 thumbnails into iPod_Control/Artwork/F<format>_<n>.ithmb
//  files plus the ArtworkDB index that links them to tracks (by dbid). Layout follows libgpod / iTunes.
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

/// Renders artwork into .ithmb files. Identical images (same key) are stored once and shared.
public final class IThumbWriter {
    public static let maxFileSize = 256 * 1024 * 1024

    private struct FormatState {
        var fileIndex = 1
        var handle: FileHandle?
        var offset: UInt32 = 0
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
        let ref = ThumbnailRef(format: format, filename: ":F\(format.id)_\(s.fileIndex).ithmb", offset: s.offset, size: UInt32(pixels.count),
                               verticalPadding: vpad, horizontalPadding: hpad,
                               width: UInt16(Int(hpad) + scaledWidth), height: UInt16(Int(vpad) + scaledHeight))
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

public enum ArtworkDBWriter: Sendable {
    public static let firstImageID: UInt32 = 0x64

    public static func write(entries: [ArtworkEntry], formats: [ArtworkFormat], tzOffset: Int32) -> Data {
        var w = ByteWriter(capacity: 4096 + entries.count * 512)
        let maxID = entries.map(\.imageID).max() ?? 0

        // mhfd
        w.header("mhfd")
        w.u32(0x84)
        w.u32(0)
        w.u32(0) // unknown1
        w.u32(2) // unknown2 (must be 2, iTunes 7 drops the db otherwise)
        w.u32(3) // children
        w.u32(0) // unknown3
        w.u32(maxID) // next id
        w.u64(0)
        w.u64(0)
        w.u8(2) // unknown_flag1
        w.u8(0); w.u8(0); w.u8(0)
        w.u32(0); w.u32(0); w.u32(0); w.u32(0)
        w.padTo(length: 0x84, from: 0)

        // mhsd 1: image list
        var mhsd = writeMHSD(&w, type: 1)
        let mhli = w.count
        w.header("mhli")
        w.u32(0x5C)
        w.u32(UInt32(entries.count))
        w.padTo(length: 0x5C, from: mhli)
        for e in entries {
            writeMHII(&w, entry: e, tzOffset: tzOffset)
        }
        w.fixTotalLength(headerStart: mhsd)

        // mhsd 2: album list (empty for the music ArtworkDB)
        mhsd = writeMHSD(&w, type: 2)
        let mhla = w.count
        w.header("mhla")
        w.u32(0x5C)
        w.u32(0)
        w.padTo(length: 0x5C, from: mhla)
        w.fixTotalLength(headerStart: mhsd)

        // mhsd 3: file list
        mhsd = writeMHSD(&w, type: 3)
        let mhlf = w.count
        w.header("mhlf")
        w.u32(0x5C)
        w.u32(UInt32(formats.count))
        w.padTo(length: 0x5C, from: mhlf)
        for f in formats {
            let s = w.count
            w.header("mhif")
            w.u32(0x7C)
            w.u32(0x7C)
            w.u32(0)
            w.u32(UInt32(f.id))
            w.u32(UInt32(f.bytesPerImage))
            w.padTo(length: 0x7C, from: s)
        }
        w.fixTotalLength(headerStart: mhsd)

        w.fixTotalLength(headerStart: 0)
        return w.data
    }

    private static func writeMHSD(_ w: inout ByteWriter, type: UInt16) -> Int {
        let s = w.count
        w.header("mhsd")
        w.u32(0x60)
        w.u32(0)
        w.u16(type)
        w.u16(0)
        w.padTo(length: 0x60, from: s)
        return s
    }

    private static func writeMHII(_ w: inout ByteWriter, entry e: ArtworkEntry, tzOffset: Int32) {
        let s = w.count
        w.header("mhii")
        w.u32(0x98)
        w.u32(0)
        w.u32(UInt32(e.thumbnails.count))
        w.u32(e.imageID)
        w.u64(e.trackDBID)
        w.u32(0) // unknown4
        w.u32(0) // rating
        w.u32(0) // unknown6
        w.u32(0) // orig date
        w.u32(0) // digitized date
        w.u32(e.originalImageSize)
        w.padTo(length: 0x98, from: s)
        for t in e.thumbnails {
            // mhod type 2 container
            let m = w.count
            w.header("mhod")
            w.u32(24)
            w.u32(0)
            w.u16(2)
            w.u16(0)
            w.u32(0)
            w.u32(0)
            // mhni
            let n = w.count
            w.header("mhni")
            w.u32(0x4C)
            w.u32(0)
            w.u32(1)
            w.u32(UInt32(t.format.id))
            w.u32(t.offset)
            w.u32(t.size)
            w.u16(UInt16(bitPattern: t.verticalPadding))
            w.u16(UInt16(bitPattern: t.horizontalPadding))
            w.u16(t.height)
            w.u16(t.width)
            w.padTo(length: 0x4C, from: n)
            // mhod type 3: filename (UTF-16LE)
            let f = w.count
            let units = Array(t.filename.utf16)
            let strBytes = units.count * 2
            var padding = 4 - ((36 + strBytes) % 4)
            if padding == 4 { padding = 0 }
            w.header("mhod")
            w.u32(24)
            w.u32(UInt32(36 + strBytes + padding))
            w.u16(3)
            w.u8(0)
            w.u8(UInt8(padding))
            w.u32(0)
            w.u32(0)
            w.u32(UInt32(strBytes))
            w.u8(2) // UTF-16LE
            w.u8(0)
            w.u16(0)
            w.u32(0)
            for u in units { w.u16(u) }
            w.zeros(padding)
            assert(w.count - f == 36 + strBytes + padding)
            w.fixTotalLength(headerStart: n)
            w.fixTotalLength(headerStart: m)
        }
        w.fixTotalLength(headerStart: s)
    }
}

/// Keeps foreign artwork records byte-for-byte when adding music. No thumbnail decoding needed.
enum ExistingArtwork {
    static func records(_ data: Data) throws -> [(id: UInt32, dbid: UInt64, bytes: Data)] {
        let r = ByteReader(data)
        guard r.hasHeader("mhfd", at: 0), r.u32(8) == data.count else { throw IPodDBError.corrupt("ArtworkDB header") }
        var section = Int(r.u32(4))
        while section + 16 <= data.count {
            let length = Int(r.u32(section + 8))
            guard r.hasHeader("mhsd", at: section), length >= 16, section + length <= data.count else { throw IPodDBError.corrupt("ArtworkDB section") }
            if r.u16(section + 12) == 1 {
                let list = section + Int(r.u32(section + 4))
                guard r.hasHeader("mhli", at: list) else { throw IPodDBError.corrupt("ArtworkDB image list") }
                var offset = list + Int(r.u32(list + 4))
                var result: [(UInt32, UInt64, Data)] = []
                for _ in 0..<Int(r.u32(list + 8)) {
                    let size = Int(r.u32(offset + 8))
                    guard r.hasHeader("mhii", at: offset), size >= 52, offset + size <= section + length else { throw IPodDBError.corrupt("ArtworkDB image") }
                    result.append((r.u32(offset + 16), r.u64(offset + 20), data.subdata(in: offset..<(offset + size))))
                    offset += size
                }
                return result
            }
            section += length
        }
        throw IPodDBError.corrupt("ArtworkDB image section missing")
    }

    static func merge(_ old: Data, into fresh: Data) throws -> Data {
        let records = try records(old)
        guard !records.isEmpty else { return fresh }
        let r = ByteReader(fresh)
        let section = Int(r.u32(4))
        let list = section + Int(r.u32(section + 4))
        let insert = list + Int(r.u32(list + 4))
        let raw = records.reduce(into: Data()) { $0.append($1.bytes) }
        var merged = fresh
        merged.insert(contentsOf: raw, at: insert)
        var writer = ByteWriter(); writer.append(merged)
        writer.patchU32(UInt32(merged.count), at: 8)
        writer.patchU32(max(r.u32(28), records.map(\.id).max() ?? 0), at: 28)
        writer.patchU32(r.u32(section + 8) + UInt32(raw.count), at: section + 8)
        writer.patchU32(r.u32(list + 8) + UInt32(records.count), at: list + 8)
        return writer.data
    }
}

/// Reads cover entries from `iPod_Control/Artwork/ArtworkDB` and unpacks `.ithmb` RGB565 slices on demand.
public enum ArtworkDBReader: Sendable {
    public struct ThumbnailRef: Sendable, Hashable {
        public let formatID: Int
        public let filename: String
        public let offset: UInt32
        public let size: UInt32
        public let verticalPadding: Int16
        public let horizontalPadding: Int16
        public let width: Int
        public let height: Int
    }

    public struct ImageRecord: Sendable, Hashable {
        public let imageID: UInt32
        public let trackDBID: UInt64
        public let thumbnails: [ThumbnailRef]
    }

    public static func parse(_ data: Data) throws -> [ImageRecord] {
        let r = ByteReader(data)
        guard data.count >= 32, r.hasHeader("mhfd", at: 0), Int(r.u32(8)) <= data.count else {
            throw IPodDBError.corrupt("ArtworkDB header")
        }
        let headerLen = Int(r.u32(4))
        guard headerLen >= 16, headerLen <= data.count else { throw IPodDBError.corrupt("ArtworkDB header length") }
        var section = headerLen
        while section + 16 <= data.count {
            guard r.hasHeader("mhsd", at: section) else { throw IPodDBError.corrupt("ArtworkDB section") }
            let sectionHeaderLen = Int(r.u32(section + 4))
            let sectionTotalLen = Int(r.u32(section + 8))
            guard sectionHeaderLen >= 16, sectionTotalLen >= sectionHeaderLen, section + sectionTotalLen <= data.count else {
                throw IPodDBError.corrupt("ArtworkDB section bounds")
            }
            if r.u16(section + 12) == 1 {
                let list = section + sectionHeaderLen
                guard list + 12 <= section + sectionTotalLen, r.hasHeader("mhli", at: list) else {
                    throw IPodDBError.corrupt("ArtworkDB image list")
                }
                let listHeaderLen = Int(r.u32(list + 4))
                let count = Int(r.u32(list + 8))
                guard listHeaderLen >= 12, list + listHeaderLen <= section + sectionTotalLen else {
                    throw IPodDBError.corrupt("ArtworkDB list header")
                }
                var offset = list + listHeaderLen
                var records: [ImageRecord] = []
                records.reserveCapacity(count)
                for _ in 0..<count {
                    guard offset + 48 <= section + sectionTotalLen, r.hasHeader("mhii", at: offset) else {
                        throw IPodDBError.corrupt("ArtworkDB image entry")
                    }
                    let entryHeaderLen = Int(r.u32(offset + 4))
                    let entryTotalLen = Int(r.u32(offset + 8))
                    let thumbCount = Int(r.u32(offset + 12))
                    let imageID = r.u32(offset + 16)
                    let trackDBID = r.u64(offset + 20)
                    guard entryHeaderLen >= 28, entryTotalLen >= entryHeaderLen, offset + entryTotalLen <= section + sectionTotalLen else {
                        throw IPodDBError.corrupt("ArtworkDB mhii bounds")
                    }
                    var child = offset + entryHeaderLen
                    var refs: [ThumbnailRef] = []
                    for _ in 0..<thumbCount {
                        guard child + 16 <= offset + entryTotalLen else { break }
                        if r.hasHeader("mhod", at: child) {
                            let mhodHeader = Int(r.u32(child + 4))
                            let mhodTotal = Int(r.u32(child + 8))
                            let mhodType = r.u16(child + 12)
                            guard mhodHeader >= 16, mhodTotal >= mhodHeader, child + mhodTotal <= offset + entryTotalLen else { break }
                            if mhodType == 2, let thumb = parseMHNI(r, data: data, at: child + mhodHeader, limit: child + mhodTotal) {
                                refs.append(thumb)
                            }
                            child += mhodTotal
                        } else if r.hasHeader("mhni", at: child) {
                            let mhniTotal = Int(r.u32(child + 8))
                            guard mhniTotal >= 0x24, child + mhniTotal <= offset + entryTotalLen else { break }
                            if let thumb = parseMHNI(r, data: data, at: child, limit: child + mhniTotal) {
                                refs.append(thumb)
                            }
                            child += mhniTotal
                        } else {
                            break
                        }
                    }
                    records.append(ImageRecord(imageID: imageID, trackDBID: trackDBID, thumbnails: refs))
                    offset += entryTotalLen
                }
                return records
            }
            section += sectionTotalLen
        }
        return []
    }

    private static func parseMHNI(_ r: ByteReader, data: Data, at mhni: Int, limit: Int) -> ThumbnailRef? {
        guard mhni + 0x24 <= limit, r.hasHeader("mhni", at: mhni) else { return nil }
        let headerLen = Int(r.u32(mhni + 4))
        let totalLen = Int(r.u32(mhni + 8))
        guard headerLen >= 0x24, totalLen >= headerLen, mhni + totalLen <= limit else { return nil }
        let childCount = Int(r.u32(mhni + 12))
        let formatID = Int(r.u32(mhni + 16))
        let offset = r.u32(mhni + 20)
        let size = r.u32(mhni + 24)
        let vpad = Int16(bitPattern: r.u16(mhni + 28))
        let hpad = Int16(bitPattern: r.u16(mhni + 30))
        let height = Int(r.u16(mhni + 32))
        let width = Int(r.u16(mhni + 34))

        var child = mhni + headerLen
        var filename: String?
        for _ in 0..<childCount {
            guard child + 16 <= mhni + totalLen, r.hasHeader("mhod", at: child) else { break }
            let mHeader = Int(r.u32(child + 4))
            let mTotal = Int(r.u32(child + 8))
            let mType = r.u16(child + 12)
            guard mHeader >= 16, mTotal >= mHeader, child + mTotal <= mhni + totalLen else { break }
            if mType == 3, child + mHeader + 12 <= child + mTotal {
                let strBytes = Int(r.u32(child + mHeader))
                let encoding = r.u8(child + mHeader + 4)
                let strStart = child + mHeader + 12
                if strBytes > 0, strStart + strBytes <= child + mTotal {
                    let raw = data.subdata(in: strStart..<(strStart + strBytes))
                    if encoding == 2 {
                        filename = String(data: raw, encoding: .utf16LittleEndian)
                    } else {
                        filename = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .ascii)
                    }
                    break
                }
            }
            child += mTotal
        }
        guard let filename, !filename.isEmpty else { return nil }
        return ThumbnailRef(
            formatID: formatID,
            filename: filename,
            offset: offset,
            size: size,
            verticalPadding: vpad,
            horizontalPadding: hpad,
            width: width,
            height: height
        )
    }

    public static func ithmbURL(for filename: String, artworkDir: URL) -> URL? {
        let components = filename
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        guard !components.isEmpty else { return nil }
        return components.reduce(artworkDir) { $0.appendingPathComponent($1, isDirectory: false) }
    }

    public static func strideDimensions(for ref: ThumbnailRef, knownFormats: [ArtworkFormat]) -> (width: Int, height: Int)? {
        let allFormats = knownFormats + IPodGeneration.allCases.flatMap(\.coverArtFormats)
        if let match = allFormats.first(where: { $0.id == ref.formatID && $0.bytesPerImage <= Int(ref.size) && $0.bytesPerImage > 0 }) {
            return (match.width, match.height)
        }
        if ref.width > 0 && ref.height > 0 && ref.width * ref.height * 2 == Int(ref.size) {
            return (ref.width, ref.height)
        }
        let pixelCount = Int(ref.size) / 2
        if pixelCount > 0, pixelCount * 2 == Int(ref.size) {
            let side = Int(Double(pixelCount).squareRoot())
            if side * side == pixelCount { return (side, side) }
        }
        return nil
    }

    /// Reads the highest-resolution thumbnail present on disk for `record` and unpacks it to RGBX.
    public static func readPixelBuffer(for record: ImageRecord, artworkDir: URL, formats: [ArtworkFormat]) -> PixelBuffer? {
        let sorted = record.thumbnails.sorted { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.width * lhs.height > rhs.width * rhs.height
        }
        for thumb in sorted {
            guard let buf = readPixelBuffer(thumbnail: thumb, artworkDir: artworkDir, formats: formats) else { continue }
            return buf
        }
        return nil
    }

    public static func readPixelBuffer(thumbnail ref: ThumbnailRef, artworkDir: URL, formats: [ArtworkFormat]) -> PixelBuffer? {
        guard let url = ithmbURL(for: ref.filename, artworkDir: artworkDir),
              let dims = strideDimensions(for: ref, knownFormats: formats) else { return nil }
        let expected = dims.width * dims.height * 2
        guard expected > 0 else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(ref.offset))
            guard let chunk = try handle.read(upToCount: expected), chunk.count == expected else { return nil }
            guard let buffer = RGB565.unpack([UInt8](chunk), width: dims.width, height: dims.height) else { return nil }
            return cropPadding(buffer, ref: ref)
        } catch {
            return nil
        }
    }

    private static func cropPadding(_ buffer: PixelBuffer, ref: ThumbnailRef) -> PixelBuffer {
        let left = max(0, Int(ref.horizontalPadding))
        let top = max(0, Int(ref.verticalPadding))
        let right = min(buffer.width, max(left, ref.width > 0 ? ref.width : buffer.width))
        let bottom = min(buffer.height, max(top, ref.height > 0 ? ref.height : buffer.height))
        let cw = right - left
        let ch = bottom - top
        guard cw > 0, ch > 0, (left > 0 || top > 0 || cw < buffer.width || ch < buffer.height) else {
            return buffer
        }
        var out = [UInt8](repeating: 255, count: cw * ch * 4)
        for y in 0..<ch {
            let srcStart = ((top + y) * buffer.width + left) * 4
            let dstStart = y * cw * 4
            out.replaceSubrange(dstStart..<(dstStart + cw * 4), with: buffer.bytes[srcStart..<(srcStart + cw * 4)])
        }
        return PixelBuffer(width: cw, height: ch, bytes: out)
    }
}
