import Foundation
import LibraryKit
import PluginKit
import SubscriptionKit

/// Which files to accept from download sources, and the folder they go to (`PLG-9`).
@MainActor
public final class DownloadPreferences {
    public private(set) var quality = QualityPolicy()
    /// How many songs download at once, over all playlists.
    public private(set) var simultaneousCount = SubscriptionDownloads.defaultSimultaneousCount
    public static let simultaneousCounts = SubscriptionDownloads.simultaneousCounts
    var onSimultaneousCountChanged: () -> Void = {}
    /// The folder the user chose. Nil for the usual one.
    public private(set) var folder: String?
    public private(set) var folderIsMissing = false

    private let plugins: InstalledPlugins

    init(plugins: InstalledPlugins) { self.plugins = plugins }

    func show(_ settings: PortableSettings?) {
        quality = QualityPolicy(preferredFormats: Self.completed(settings?.preferredFormats),
                                minimumBitrateKbps: max(0, settings?.minimumBitrateKbps ?? 192),
                                acceptYouTubeFallback: settings?.acceptYouTubeFallback ?? true)
        simultaneousCount = Self.allowed(settings?.simultaneousDownloads ?? SubscriptionDownloads.defaultSimultaneousCount)
    }

    private static func allowed(_ count: Int) -> Int { min(max(count, simultaneousCounts.lowerBound), simultaneousCounts.upperBound) }

    func showFolder(of host: KnownHost?) {
        folder = host?.downloadFolder.flatMap { $0.isEmpty ? nil : $0 }
        folderIsMissing = folder.map(isMissingFolder) ?? false
    }

    /// A saved order with the formats added to the app since.
    private static func completed(_ saved: [String]?) -> [String] {
        let known = QualityPolicy.defaultPreferredFormats
        let kept = (saved ?? []).filter(known.contains)
        guard saved?.isEmpty == false else { return known }
        let result = kept + known.filter { !kept.contains($0) && $0 != "other" }
        return result.isEmpty ? known : result
    }

    // MARK: Pace

    public func setSimultaneousCount(_ count: Int) {
        let count = Self.allowed(count)
        guard count != simultaneousCount else { return }
        simultaneousCount = count
        if let store = plugins.store { PortablePreferences.shared.change(in: store) { $0.simultaneousDownloads = count } }
        plugins.didChange.send()
        onSimultaneousCountChanged()
    }

    // MARK: Quality

    public func moveFormat(from index: Int, to destination: Int) {
        guard let moved = PluginSetup.movedResolverOrder(quality.preferredFormats, from: index, to: destination) else { return }
        change { $0.preferredFormats = moved }
    }

    public func setMinimumBitrate(_ kbps: Int) { change { $0.minimumBitrateKbps = min(max(kbps, 64), 320) } }

    public func setAcceptsYouTube(_ accepts: Bool) { change { $0.acceptYouTubeFallback = accepts } }

    private func change(_ edit: (inout QualityPolicy) -> Void) {
        let before = quality
        edit(&quality)
        guard quality != before else { return }
        if let store = plugins.store {
            PortablePreferences.shared.change(in: store) { [quality] in
                $0.preferredFormats = quality.preferredFormats
                $0.minimumBitrateKbps = quality.minimumBitrateKbps
                $0.acceptYouTubeFallback = quality.acceptYouTubeFallback
            }
        }
        plugins.didChange.send()
    }

    public static func name(ofFormat key: String) -> String {
        switch key {
        case "flac": "FLAC"
        case "alac": "ALAC"
        case "mp3-320": "MP3 320"
        case "aac-256": "AAC 256+"
        case "mp3-v0": "MP3 V0"
        case "other": "Any other format"
        default: key
        }
    }

    // MARK: Folder

    /// The folder as Settings shows it.
    public var shownFolder: PluginSettingValue.Folder {
        .init(path: folder ?? "Downloads › iPod Pro Max (default)", isMissing: folderIsMissing, canReset: folder != nil)
    }

    /// Nil for the usual folder.
    public func setFolder(_ url: URL?) {
        guard plugins.store != nil else { return }
        let path = url?.path
        folder = path
        folderIsMissing = path.map(isMissingFolder) ?? false
        plugins.didChange.send()
        plugins.updateHost { $0.downloadFolder = path }
    }
}
