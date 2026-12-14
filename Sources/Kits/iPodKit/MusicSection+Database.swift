import LibraryKit

/// How a song's section is written in the iTunesDB: a private `mhod` RepriseOS reads.
extension MusicSection {
    /// Versioned private iTunesDB `mhod` type shared between iPod Pro Max and the RVX firmware extension.
    static let privateMHODType: UInt32 = 400
    static let privateMHODVersion: UInt8 = 1

    init?(encodedCode: UInt8) {
        switch encodedCode {
        case 0: self = .pop
        case 1: self = .soundtrack
        case 2: self = .classical
        default: return nil
        }
    }

    var encodedCode: UInt8 {
        switch self {
        case .pop: 0
        case .soundtrack: 1
        case .classical: 2
        }
    }
}
