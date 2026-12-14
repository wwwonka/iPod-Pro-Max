import Foundation

/// Menu content is available for disabled and unavailable plug-ins too, as before.
public struct PluginPlaylistCommand: Equatable, Sendable {
    public let pluginID: String
    public let serviceName: String
    public var title: String { "New \(serviceName) Playlist…" }

    public static func commands(manifests: [PluginManifest]) -> [Self] {
        manifests.filter(\.canCreatePlaylists).sorted { $0.id < $1.id }.map {
            Self(pluginID: $0.id, serviceName: $0.serviceDisplayName)
        }
    }
}
