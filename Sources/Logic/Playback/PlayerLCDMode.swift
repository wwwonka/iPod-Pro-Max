import Foundation

public enum PlayerLCDMode: String, Codable, CaseIterable, Sendable {
    case title, spectrum, waveform, lyrics
    public func next(hasLyrics: Bool) -> Self {
        let modes = Self.allCases.filter { $0 != .lyrics || hasLyrics }
        return modes[((modes.firstIndex(of: self) ?? -1) + 1) % modes.count]
    }
    public func resolved(hasLyrics: Bool) -> Self { self == .lyrics && !hasLyrics ? .title : self }
}

