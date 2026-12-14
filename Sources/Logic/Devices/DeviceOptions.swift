import Foundation
import iPodKit

/// An iPod's sync choices, in `iPod Pro Max/Persistent Data/device.json` on that iPod: they travel
/// with it, so every computer and every OS shows the same ones.
public struct DeviceOptions: Codable, Equatable, Sendable {
    public static let fileName = "device.json"

    public var syncAllMusic = true
    public var selectedPlaylistIDs: [String] = []
    public var syncPodcasts = true
    public var syncVideos = true
    public var syncAudiobooks = true
    public var syncPhotos = true
    public var removeUnknownTracks = false
    public var useAlbumArtistForGrouping = true
    /// Naming and ordering rules for this iPod's firmware; nil reads as RepriseOS.
    public var tagRules: DeviceTagRules?
    /// False/nil: automatic (all songs included, new songs join automatically). True: manual (first uncheck flips this on; new songs arrive unchecked).
    public var manualSyncSelection: Bool? = nil

    public init() {}

    public var isManualSyncSelection: Bool { manualSyncSelection ?? false }
}
