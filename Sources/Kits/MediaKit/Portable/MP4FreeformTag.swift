import Foundation

/// Reads/writes freeform (`----`) metadata atoms inside an MP4/M4A/M4B container's
/// `moov/udta/meta/ilst` box without disturbing standard iTunes atoms or re-encoding media.
enum MP4FreeformTag {
    private struct Box {
        var type: String
        var start: Int
        var headerSize: Int
        var end: Int
        var dataRange: Range<Int> { (start + headerSize)..<end }
    }

    static func upsert(at url: URL, mean: String, name: String, value: String?) throws {
        var data = try Data(contentsOf: url)
        guard let patched = upsert(in: data, mean: mean, name: name, value: value) else { return }
        data = patched
        try data.write(to: url, options: .atomic)
    }

    static func upsert(in data: Data, mean: String, name: String, value: String?) -> Data? {
        let top = parseBoxes(data, in: 0..<data.count)
        guard let moov = top.first(where: { $0.type == "moov" }), moov.headerSize == 8 else { return nil }
        let oldMoovBytes = data[moov.dataRange]
        guard let newMoovPayload = rewriteMoov(Data(oldMoovBytes), mean: mean, name: name, value: value) else {
            return nil
        }
        let delta = (8 + newMoovPayload.count) - (moov.end - moov.start)
        var newMoov = makeBox(type: "moov", payload: newMoovPayload)
        if delta != 0 {
            adjustChunkOffsets(inMoovBox: &newMoov, threshold: UInt64(moov.end), delta: delta)
        }
        var out = Data(capacity: data.count + delta)
        out.append(data[0..<moov.start])
        out.append(newMoov)
        out.append(data[moov.end..<data.count])
        return out
    }

    private static func rewriteMoov(_ moovPayload: Data, mean: String, name: String, value: String?) -> Data? {
        let children = parseBoxes(moovPayload, in: 0..<moovPayload.count)
        guard let udta = children.first(where: { $0.type == "udta" }), udta.headerSize == 8 else {
            guard let value, !value.isEmpty else { return nil }
            let ilst = makeBox(type: "ilst", payload: makeFreeformAtom(mean: mean, name: name, value: value))
            var metaPayload = Data([0, 0, 0, 0])
            metaPayload.append(hdlrMdirAppl())
            metaPayload.append(ilst)
            let meta = makeBox(type: "meta", payload: metaPayload)
            let newUdta = makeBox(type: "udta", payload: meta)
            return moovPayload + newUdta
        }
        let udtaPayload = Data(moovPayload[udta.dataRange])
        guard let newUdtaPayload = rewriteUdta(udtaPayload, mean: mean, name: name, value: value) else { return nil }
        var out = Data()
        out.append(moovPayload[0..<udta.start])
        out.append(makeBox(type: "udta", payload: newUdtaPayload))
        out.append(moovPayload[udta.end..<moovPayload.count])
        return out
    }

    private static func rewriteUdta(_ udtaPayload: Data, mean: String, name: String, value: String?) -> Data? {
        let children = parseBoxes(udtaPayload, in: 0..<udtaPayload.count)
        guard let meta = children.first(where: { $0.type == "meta" }), meta.headerSize == 8, meta.dataRange.count >= 4 else {
            guard let value, !value.isEmpty else { return nil }
            let ilst = makeBox(type: "ilst", payload: makeFreeformAtom(mean: mean, name: name, value: value))
            var metaPayload = Data([0, 0, 0, 0])
            metaPayload.append(hdlrMdirAppl())
            metaPayload.append(ilst)
            return udtaPayload + makeBox(type: "meta", payload: metaPayload)
        }
        let metaData = Data(udtaPayload[meta.dataRange])
        let flagsAndVersion = metaData[0..<4]
        let metaChildren = parseBoxes(metaData, in: 4..<metaData.count)
        var newMetaPayload = Data(flagsAndVersion)
        if let ilst = metaChildren.first(where: { $0.type == "ilst" }), ilst.headerSize == 8 {
            let ilstPayload = Data(metaData[ilst.dataRange])
            let newIlstPayload = rewriteIlst(ilstPayload, mean: mean, name: name, value: value)
            newMetaPayload.append(metaData[4..<ilst.start])
            newMetaPayload.append(makeBox(type: "ilst", payload: newIlstPayload))
            newMetaPayload.append(metaData[ilst.end..<metaData.count])
        } else if let value, !value.isEmpty {
            newMetaPayload.append(metaData[4..<metaData.count])
            newMetaPayload.append(makeBox(type: "ilst", payload: makeFreeformAtom(mean: mean, name: name, value: value)))
        } else {
            return nil
        }
        var out = Data()
        out.append(udtaPayload[0..<meta.start])
        out.append(makeBox(type: "meta", payload: newMetaPayload))
        out.append(udtaPayload[meta.end..<udtaPayload.count])
        return out
    }

    private static func rewriteIlst(_ ilstPayload: Data, mean: String, name: String, value: String?) -> Data {
        let items = parseBoxes(ilstPayload, in: 0..<ilstPayload.count)
        var out = Data()
        for item in items {
            if item.type == "----", matchesFreeform(ilstPayload, item: item, mean: mean, name: name) {
                continue
            }
            out.append(ilstPayload[item.start..<item.end])
        }
        if let value, !value.isEmpty {
            out.append(makeFreeformAtom(mean: mean, name: name, value: value))
        }
        return out
    }

    private static func matchesFreeform(_ buf: Data, item: Box, mean: String, name: String) -> Bool {
        let parts = parseBoxes(buf, in: item.dataRange)
        func atomString(_ type: String) -> String? {
            guard let box = parts.first(where: { $0.type == type }), box.dataRange.count >= 4 else { return nil }
            let start = box.dataRange.lowerBound + 4
            return String(decoding: buf[start..<box.dataRange.upperBound], as: UTF8.self)
        }
        return atomString("mean")?.caseInsensitiveCompare(mean) == .orderedSame
            && atomString("name")?.caseInsensitiveCompare(name) == .orderedSame
    }

    private static func makeFreeformAtom(mean: String, name: String, value: String) -> Data {
        var meanPayload = Data([0, 0, 0, 0])
        meanPayload.append(Data(mean.utf8))
        var namePayload = Data([0, 0, 0, 0])
        namePayload.append(Data(name.utf8))
        // `data` box: version/type=1 (UTF-8) as big-endian UInt32 + 4-byte locale (0)
        var dataPayload = Data([0, 0, 0, 1, 0, 0, 0, 0])
        dataPayload.append(Data(value.utf8))

        var children = Data()
        children.append(makeBox(type: "mean", payload: meanPayload))
        children.append(makeBox(type: "name", payload: namePayload))
        children.append(makeBox(type: "data", payload: dataPayload))
        return makeBox(type: "----", payload: children)
    }

    private static func hdlrMdirAppl() -> Data {
        var payload = Data([0, 0, 0, 0]) // version/flags
        payload.append(Data(repeating: 0, count: 4)) // predefined
        payload.append(Data("mdir".utf8))
        payload.append(Data("appl".utf8))
        payload.append(Data(repeating: 0, count: 8))
        payload.append(0)
        return makeBox(type: "hdlr", payload: payload)
    }

    private static func adjustChunkOffsets(inMoovBox data: inout Data, threshold: UInt64, delta: Int) {
        let containerTypes: Set<String> = ["moov", "trak", "mdia", "minf", "stbl"]
        func walk(_ range: Range<Int>) {
            for box in parseBoxes(data, in: range) {
                if containerTypes.contains(box.type) {
                    walk(box.dataRange)
                } else if box.type == "stco", box.dataRange.count >= 8 {
                    let base = box.dataRange.lowerBound
                    let count = Int(readBE32(data, at: base + 4))
                    for i in 0..<count {
                        let off = base + 8 + i * 4
                        guard off + 4 <= box.end else { break }
                        let val = readBE32(data, at: off)
                        if UInt64(val) >= threshold {
                            writeBE32(&data, at: off, value: UInt32(Int64(val) + Int64(delta)))
                        }
                    }
                } else if box.type == "co64", box.dataRange.count >= 8 {
                    let base = box.dataRange.lowerBound
                    let count = Int(readBE32(data, at: base + 4))
                    for i in 0..<count {
                        let off = base + 8 + i * 8
                        guard off + 8 <= box.end else { break }
                        let val = readBE64(data, at: off)
                        if val >= threshold {
                            writeBE64(&data, at: off, value: UInt64(Int64(val) + Int64(delta)))
                        }
                    }
                }
            }
        }
        walk(8..<data.count)
    }

    private static func parseBoxes(_ data: Data, in range: Range<Int>) -> [Box] {
        var result: [Box] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            let size32 = Int(readBE32(data, at: offset))
            let type = String(data[(offset + 4)..<(offset + 8)].map { Character(UnicodeScalar($0)) })
            var headerSize = 8
            var end = offset + size32
            if size32 == 1 {
                guard offset + 16 <= range.upperBound else { break }
                headerSize = 16
                let size64 = readBE64(data, at: offset + 8)
                end = size64 > UInt64(Int.max) ? range.upperBound : offset + Int(size64)
            } else if size32 == 0 {
                end = range.upperBound
            }
            guard end >= offset + headerSize, end <= range.upperBound else { break }
            result.append(Box(type: type, start: offset, headerSize: headerSize, end: end))
            offset = end
        }
        return result
    }

    private static func makeBox(type: String, payload: Data) -> Data {
        var out = Data(capacity: 8 + payload.count)
        let size = UInt32(8 + payload.count)
        out.append(UInt8((size >> 24) & 0xFF))
        out.append(UInt8((size >> 16) & 0xFF))
        out.append(UInt8((size >> 8) & 0xFF))
        out.append(UInt8(size & 0xFF))
        out.append(contentsOf: type.utf8.prefix(4))
        out.append(payload)
        return out
    }

    private static func readBE32(_ data: Data, at o: Int) -> UInt32 {
        (UInt32(data[o]) << 24) | (UInt32(data[o + 1]) << 16) | (UInt32(data[o + 2]) << 8) | UInt32(data[o + 3])
    }

    private static func writeBE32(_ data: inout Data, at o: Int, value: UInt32) {
        data[o] = UInt8((value >> 24) & 0xFF)
        data[o + 1] = UInt8((value >> 16) & 0xFF)
        data[o + 2] = UInt8((value >> 8) & 0xFF)
        data[o + 3] = UInt8(value & 0xFF)
    }

    private static func readBE64(_ data: Data, at o: Int) -> UInt64 {
        (UInt64(readBE32(data, at: o)) << 32) | UInt64(readBE32(data, at: o + 4))
    }

    private static func writeBE64(_ data: inout Data, at o: Int, value: UInt64) {
        writeBE32(&data, at: o, value: UInt32(value >> 32))
        writeBE32(&data, at: o + 4, value: UInt32(value & 0xFFFF_FFFF))
    }
}
