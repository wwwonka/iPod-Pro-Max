import Foundation
import LibraryKit
import PluginKit

/// Runtime adapter passed into `SubscriptionEngine` so tests and app controllers share one sync pipeline (`SUB-9`, `SUB-12`, `SUB-18`).
public protocol SubscriptionPluginHost: Sendable {
    func playlistManifest(pluginID: String) async -> PluginManifest?
    func fetchPlaylist(pluginID: String, url: String) async throws -> PlaylistFetchResult
    func orderedResolvers(includeYouTubeFallback: Bool) async -> [String]
    func searchCandidates(
        resolverID: String,
        track: TrackRef,
        policy: QualityPolicy,
        onPartial: @escaping @Sendable ([Candidate]) -> Void
    ) async throws -> [Candidate]
    func downloadCandidate(
        resolverID: String,
        candidate: Candidate,
        destinationDir: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL
}

public extension SubscriptionPluginHost {
    func playlistManifest(pluginID: String) async -> PluginManifest? { nil }
}

/// Default `SubscriptionPluginHost` backed by a `PluginRegistry`.
public final class RegistryPluginHost: SubscriptionPluginHost, @unchecked Sendable {
    private let registry: PluginRegistry
    private let onUnauthorized: (@Sendable (String) async -> Bool)?

    public init(registry: PluginRegistry, onUnauthorized: (@Sendable (String) async -> Bool)? = nil) {
        self.registry = registry
        self.onUnauthorized = onUnauthorized
    }

    public func playlistManifest(pluginID: String) async -> PluginManifest? {
        registry.allPlugins().first { $0.id == pluginID && !$0.overriddenByUnpacked }?.manifest
    }

    public func fetchPlaylist(pluginID: String, url: String) async throws -> PlaylistFetchResult {
        guard let runtime = registry.runtime(for: pluginID),
              let parsedURL = URL(string: url) else {
            throw PluginError(code: .unsupported, message: "Plug-in '\(pluginID)' is not enabled or URL is invalid.")
        }
        do {
            return try await runtime.fetch(url: parsedURL)
        } catch let err as PluginError where err.code == .unauthorized {
            if let onUnauthorized, await onUnauthorized(pluginID) {
                return try await runtime.fetch(url: parsedURL)
            }
            throw err
        }
    }

    public func orderedResolvers(includeYouTubeFallback: Bool) async -> [String] {
        let resolvers = registry.orderedEnabledResolvers().map(\.id)
        if includeYouTubeFallback {
            let nonYT = resolvers.filter { $0 != "yt-dlp" }
            let hasYT = resolvers.contains("yt-dlp")
            return hasYT ? (nonYT + ["yt-dlp"]) : nonYT
        }
        return resolvers.filter { $0 != "yt-dlp" }
    }

    public func searchCandidates(
        resolverID: String,
        track: TrackRef,
        policy: QualityPolicy,
        onPartial: @escaping @Sendable ([Candidate]) -> Void
    ) async throws -> [Candidate] {
        guard let runtime = registry.runtime(for: resolverID) else {
            throw PluginError(code: .unsupported, message: "Plug-in '\(resolverID)' is not available.")
        }
        return try await runtime.search(track: track, policy: policy) { partial in
            onPartial(partial)
        }
    }

    public func downloadCandidate(
        resolverID: String,
        candidate: Candidate,
        destinationDir: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let runtime = registry.runtime(for: resolverID) else {
            throw PluginError(code: .unsupported, message: "Plug-in '\(resolverID)' is not available.")
        }
        return try await runtime.download(candidate: candidate, destinationDir: destinationDir) { progress in
            let fraction: Double
            if let total = progress.total, total > 0 {
                fraction = min(1.0, max(0.0, progress.done / total))
            } else {
                fraction = min(1.0, max(0.0, progress.done))
            }
            onProgress(fraction)
        }
    }
}
