import Foundation

/// Portable typing rules; platform code determines the mounted filesystem once per snapshot.
public enum DeviceNameInputRules: Sendable, Equatable {
    case general, fat
    public var byteLimit: Int { self == .fat ? 11 : 255 }
    public func acceptsPartial(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count <= byteLimit else { return false }
        if self == .fat {
            let forbidden = Set("*?.,;:/\\|+=<>[]\"".utf8)
            return bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7f && !forbidden.contains($0) }
        }
        return !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
