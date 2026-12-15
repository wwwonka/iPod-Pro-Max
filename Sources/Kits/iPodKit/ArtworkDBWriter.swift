//
//  ArtworkDBWriter.swift
//  iPod Pro Max
//
//  Serializes ArtworkDB and merges preserved foreign artwork records byte-for-byte.
//

import Foundation

public enum ArtworkDBWriter: Sendable {
    public static let firstImageID: UInt32 = 0x64

    public static func write(entries: [ArtworkEntry], formats: [ArtworkFormat], tzOffset: Int32) -> Data {
        var w = ByteWriter(capacity: 4096 + entries.count * 512)
        let maxID = entries.map(\.imageID).max() ?? 0

        writeMHFD(&w, maxID: maxID)

        // mhsd 1: image list
        var mhsd = w.beginMHSD(type: 1)
        w.writeListHeader("mhli", count: UInt32(entries.count))
        for e in entries {
            writeMHII(&w, entry: e)
        }
        w.fixTotalLength(headerStart: mhsd)

        // mhsd 2: album list (empty for the music ArtworkDB)
        mhsd = w.beginMHSD(type: 2)
        w.writeListHeader("mhla", count: 0)
        w.fixTotalLength(headerStart: mhsd)

        // mhsd 3: file list
        mhsd = w.beginMHSD(type: 3)
        w.writeListHeader("mhlf", count: UInt32(formats.count))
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

    private static func writeMHFD(_ w: inout ByteWriter, maxID: UInt32) {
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
        w.padTo(length: 0x84, from: 0)
    }

    private static func writeMHII(_ w: inout ByteWriter, entry e: ArtworkEntry) {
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
            let m = w.beginMHOD(type: 2)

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

            let units = Array(t.filename.utf16)
            let strBytes = units.count * 2
            var padding = 4 - ((36 + strBytes) % 4)
            if padding == 4 { padding = 0 }
            let f = w.beginMHOD(type: 3, totalLength: UInt32(36 + strBytes + padding), padding: UInt8(padding))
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
        let items = try ArtworkDBReader.scanImageEntries(data, requireExactTotalLength: true, missingSectionThrows: true)
        return items.map { ($0.imageID, $0.trackDBID, data.subdata(in: $0.range)) }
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
