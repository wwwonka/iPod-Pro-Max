import Foundation

public enum PluginCLI {
    /// Generates a new plug-in skeleton at `folderURL` (`ipodpromax plugin new`).
    public static func createSkeleton(
        name rawName: String,
        id explicitID: String? = nil,
        roles: [PluginRole],
        at folderURL: URL
    ) throws {

        try PluginSkeletonGenerator.run(name: rawName, id: explicitID, roles: roles, at: folderURL)
    }

    /// Runs the 8 conformance checks of `ipodpromax plugin test <folder> [--offline]`.
    public static func runConformanceTests(
        folderURL: URL,
        offline: Bool = false,
        platform: PluginPlatform = .current,
        ffmpegPath: String? = nil
    ) async -> PluginTestReport {

        await PluginConformanceRunner.run(
            folderURL: folderURL, offline: offline, platform: platform, ffmpegPath: ffmpegPath
        )
    }
}
