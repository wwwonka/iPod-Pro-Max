//
//  ArtworkDBReader.swift
//  iPod Pro Max
//
//  Reads cover entries from iPod_Control/Artwork/ArtworkDB and unpacks .ithmb RGB565 slices.
//

import Foundation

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

    struct RawImageEntry {
        let imageID: UInt32
        let trackDBID: UInt64
        let thumbCount: Int
        let headerLength: Int
        let range: Range<Int>
    }

    public static func parse(_ data: Data) throws -> [ImageRecord] {
        let r = ByteReader(data)
        let entries = try scanImageEntries(data, requireExactTotalLength: false, missingSectionThrows: false)
        return entries.map { entry in
            var child = entry.range.lowerBound + entry.headerLength
            var refs: [ThumbnailRef] = []
            for _ in 0..<entry.thumbCount {
                guard child + 16 <= entry.range.upperBound else { break }
                if r.hasHeader("mhod", at: child) {
                    let mhodHeader = Int(r.u32(child + 4))
                    let mhodTotal = Int(r.u32(child + 8))
                    let mhodType = r.u16(child + 12)
                    guard mhodHeader >= 16, mhodTotal >= mhodHeader, child + mhodTotal <= entry.range.upperBound else { break }
                    if mhodType == 2, let thumb = parseMHNI(r, data: data, at: child + mhodHeader, limit: child + mhodTotal) {
                        refs.append(thumb)
                    }
                    child += mhodTotal
                } else if r.hasHeader("mhni", at: child) {
                    let mhniTotal = Int(r.u32(child + 8))
                    guard mhniTotal >= 0x24, child + mhniTotal <= entry.range.upperBound else { break }
                    if let thumb = parseMHNI(r, data: data, at: child, limit: child + mhniTotal) {
                        refs.append(thumb)
                    }
                    child += mhniTotal
                } else {
                    break
                }
            }
            return ImageRecord(imageID: entry.imageID, trackDBID: entry.trackDBID, thumbnails: refs)
        }
    }

    /// Walks `mhfd -> mhsd(type == 1) -> mhli -> mhii` once for both `ArtworkDBReader` and `ExistingArtwork`.
    static func scanImageEntries(
        _ data: Data,
        requireExactTotalLength: Bool,
        missingSectionThrows: Bool
    ) throws -> [RawImageEntry] {
        let r = ByteReader(data)
        let validTotal = requireExactTotalLength ? (Int(r.u32(8)) == data.count) : (Int(r.u32(8)) <= data.count)
        guard data.count >= 32, r.hasHeader("mhfd", at: 0), validTotal else {
            throw IPodDBError.corrupt("ArtworkDB header")
        }
        let headerLen = Int(r.u32(4))
        guard headerLen >= 16, headerLen <= data.count else { throw IPodDBError.corrupt("ArtworkDB header length") }
        var section = headerLen
        while section + 16 <= data.count {
            guard r.hasHeader("mhsd", at: section) else { throw IPodDBError.corrupt("ArtworkDB section") }
            let sectionHeaderLen = Int(r.u32(section + 4))
            let sectionTotalLen = Int(r.u32(section + 8))
            let validBounds = requireExactTotalLength ? (sectionHeaderLen >= 16 && sectionTotalLen >= 16) : (sectionHeaderLen >= 16 && sectionTotalLen >= sectionHeaderLen)
            guard validBounds, section + sectionTotalLen <= data.count else {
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
                var out: [RawImageEntry] = []
                out.reserveCapacity(count)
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
                    out.append(RawImageEntry(
                        imageID: imageID,
                        trackDBID: trackDBID,
                        thumbCount: thumbCount,
                        headerLength: entryHeaderLen,
                        range: offset..<(offset + entryTotalLen)
                    ))
                    offset += entryTotalLen
                }
                return out
            }
            section += sectionTotalLen
        }
        if missingSectionThrows {
            throw IPodDBError.corrupt("ArtworkDB image section missing")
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
