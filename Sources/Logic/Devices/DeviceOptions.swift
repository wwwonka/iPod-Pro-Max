import Foundation
import iPodKit

/// An iPod's sync choices, in `iPod Pro Max/Persistent Data/device.json` on that iPod: they travel
/// with it, so every computer and every OS shows the same ones.
struct DeviceOptions: Codable, Equatable, Sendable {
    static let fileName = "device.json"

    var syncAllMusic = true
    var selectedPlaylistIDs: [String] = []
    var syncPodcasts = true
    var syncVideos = true
    var syncAudiobooks = true
    var syncPhotos = true
    var removeUnknownTracks = false
    var useAlbumArtistForGrouping = true
    /// Naming and ordering rules for this iPod's firmware; nil reads as RepriseOS.
    var tagRules: DeviceTagRules?
    /// False/nil: automatic (all songs included, new songs join automatically). True: manual (first uncheck flips this on; new songs arrive unchecked).
    var manualSyncSelection: Bool? = nil

    var isManualSyncSelection: Bool { manualSyncSelection ?? false }
}
