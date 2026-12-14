import Foundation
import LibraryKit

/// How the sync names and orders music for one iPod. RepriseOS (the patched firmware) files genre
/// "Classical" under Composers, compilations under Soundtracks, and shows each track's Artist under
/// its album; Apple's firmware does none of that, so these tweaks only make sense on RepriseOS.
/// Stored on the iPod, in `device.json` under "tagRules", so each iPod keeps its own.
public struct DeviceTagRules: Codable, Equatable, Sendable {
    public enum Firmware: String, Codable, CaseIterable, Sendable {
        case repriseOS, apple

        public var title: String {
            switch self {
            case .repriseOS: "RepriseOS"
            case .apple: "Apple"
            }
        }
    }

    public var firmware: Firmware
    /// Classical tracks: the composer becomes the artist and album artist.
    public var classicalComposerAsArtist: Bool
    /// Classical tracks: the performer is added to the album title ("Album — Performer").
    public var classicalPerformerInAlbum: Bool
    /// The compilation flag is written, so RepriseOS lists compilations in Soundtracks.
    public var compilationsInSoundtracks: Bool
    /// Artists lists each artist's albums by year, newest first, rather than alphabetically.
    public var artistAlbumsByYear: Bool

    public static let repriseOS = DeviceTagRules(firmware: .repriseOS, classicalComposerAsArtist: true, classicalPerformerInAlbum: true,
                                                 compilationsInSoundtracks: true, artistAlbumsByYear: true)
    /// Apple's firmware: tags as they are in the library, albums alphabetical.
    public static let apple = DeviceTagRules(firmware: .apple, classicalComposerAsArtist: false, classicalPerformerInAlbum: false,
                                             compilationsInSoundtracks: true, artistAlbumsByYear: false)

    public static func preset(_ firmware: Firmware) -> DeviceTagRules {
        switch firmware {
        case .repriseOS: .repriseOS
        case .apple: .apple
        }
    }

    public init(firmware: Firmware, classicalComposerAsArtist: Bool, classicalPerformerInAlbum: Bool,
                compilationsInSoundtracks: Bool, artistAlbumsByYear: Bool) {
        self.firmware = firmware
        self.classicalComposerAsArtist = classicalComposerAsArtist
        self.classicalPerformerInAlbum = classicalPerformerInAlbum
        self.compilationsInSoundtracks = compilationsInSoundtracks
        self.artistAlbumsByYear = artistAlbumsByYear
    }

    /// Missing keys take the preset's value, so files written by older versions still read.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let firmware = (try? c.decodeIfPresent(Firmware.self, forKey: .firmware)) ?? .repriseOS
        let p = Self.preset(firmware)
        self.init(firmware: firmware,
                  classicalComposerAsArtist: (try? c.decodeIfPresent(Bool.self, forKey: .classicalComposerAsArtist)) ?? p.classicalComposerAsArtist,
                  classicalPerformerInAlbum: (try? c.decodeIfPresent(Bool.self, forKey: .classicalPerformerInAlbum)) ?? p.classicalPerformerInAlbum,
                  compilationsInSoundtracks: (try? c.decodeIfPresent(Bool.self, forKey: .compilationsInSoundtracks)) ?? p.compilationsInSoundtracks,
                  artistAlbumsByYear: (try? c.decodeIfPresent(Bool.self, forKey: .artistAlbumsByYear)) ?? p.artistAlbumsByYear)
    }

    /// The rules stored on this iPod; RepriseOS when none were saved (what earlier versions did).
    public static func stored(atMountPoint mountPoint: URL) -> DeviceTagRules {
        struct File: Decodable { var tagRules: DeviceTagRules? }
        return DeviceDataFolder(mountPoint: mountPoint).read(File.self, from: "device.json")?.tagRules ?? .repriseOS
    }
}

extension DeviceTagRules {
    /// One switch on the iPod page, with its text, shared by every platform's view.
    public enum Option: String, CaseIterable, Sendable {
        case classicalComposerAsArtist, classicalPerformerInAlbum, compilationsInSoundtracks, artistAlbumsByYear

        public var title: String {
            switch self {
            case .classicalComposerAsArtist: "Classical: show the composer as the artist"
            case .classicalPerformerInAlbum: "Classical: add the performer to the album title"
            case .compilationsInSoundtracks: "Show compilations in Soundtracks"
            case .artistAlbumsByYear: "Artists: sort albums by year, newest first"
            }
        }

        public var keyPath: WritableKeyPath<DeviceTagRules, Bool> {
            switch self {
            case .classicalComposerAsArtist: \.classicalComposerAsArtist
            case .classicalPerformerInAlbum: \.classicalPerformerInAlbum
            case .compilationsInSoundtracks: \.compilationsInSoundtracks
            case .artistAlbumsByYear: \.artistAlbumsByYear
            }
        }

        /// The performer only moves into the album when the composer took the artist's place.
        public func isEnabled(in rules: DeviceTagRules) -> Bool {
            self != .classicalPerformerInAlbum || rules.classicalComposerAsArtist
        }
    }

    public static let firmwareCaption = "RepriseOS lists genre \"Classical\" under Composers and compilations under Soundtracks. Choosing a firmware resets these options. Changes apply at the next sync; your library files are not modified."
}
