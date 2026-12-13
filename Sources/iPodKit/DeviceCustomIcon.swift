import Foundation

/// A standard ICNS containing a PNG representation, also readable by future non-Mac views.
public enum DeviceCustomIcon {
    public static let fileName = ".VolumeIcon.icns"
    public static func encode(png512: Data) throws -> Data {
        guard png512.count >= 24, png512.starts(with: [137,80,78,71,13,10,26,10]),
              png512[16..<24].elementsEqual([0,0,2,0,0,0,2,0]), png512.count < 16 * 1024 * 1024 else {
            throw IPodDBError.io("The icon must be a 512 × 512 PNG image.")
        }
        func length(_ value: Int) -> Data { var n = UInt32(value).bigEndian; return withUnsafeBytes(of: &n) { Data($0) } }
        return Data("icns".utf8) + length(png512.count + 16) + Data("ic09".utf8) + length(png512.count + 8) + png512
    }
    public static func pngRepresentation(in data: Data) -> Data? {
        guard data.count >= 16, data.starts(with: Data("icns".utf8)) else { return nil }
        func length(_ offset: Int) -> Int {
            (0..<4).reduce(0) { $0 << 8 | Int(data[offset + $1]) }
        }
        guard length(4) == data.count else { return nil }
        var offset = 8
        while offset + 8 <= data.count {
            let count = length(offset + 4)
            guard count >= 8, count <= data.count - offset else { return nil }
            let chunk = data.subdata(in: (offset + 8)..<(offset + count))
            if chunk.starts(with: [137,80,78,71,13,10,26,10]) { return chunk }
            offset += count
        }
        return nil
    }
}
