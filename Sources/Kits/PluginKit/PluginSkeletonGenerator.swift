import Foundation

enum PluginSkeletonGenerator {
    static func run(
        name rawName: String,
        id explicitID: String?,
        roles: [PluginRole],
        at folderURL: URL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: folderURL.path) {
            throw PluginInstallError.io("Directory already exists: \(folderURL.path)")
        }
        guard !roles.isEmpty else {
            throw PluginInstallError.io("At least one --role is required.")
        }

        let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw PluginInstallError.io("Plug-in name must not be empty.")
        }

        let id = explicitID ?? defaultID(from: cleanName)
        guard ManifestValidator.isValidID(id) else {
            throw PluginInstallError.io("Invalid plug-in id '\(id)': use lowercase letters, digits, and hyphens.")
        }

        let typePrefix = swiftIdentifier(from: cleanName)
        let targetName = "\(typePrefix)Plugin"

        let sourcesDir = folderURL.appendingPathComponent("Sources/\(targetName)", isDirectory: true)
        let testsDir = folderURL.appendingPathComponent("Tests", isDirectory: true)
        try fm.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: testsDir, withIntermediateDirectories: true)

        let manifest = PluginManifest(
            id: id,
            name: cleanName,
            version: "1.0.0",
            apiVersion: 1,
            description: "\(cleanName) plug-in for iPod Pro Max.",
            author: "iPod Pro Max",
            license: "MIT",
            roles: roles.map(\.rawValue),
            executable: [
                "macos": "bin/macos/\(id)-plugin",
                "windows-x64": "bin/windows-x64/\(id)-plugin.exe",
                "windows-arm64": "bin/windows-arm64/\(id)-plugin.exe",
                "linux-x86_64": "bin/linux-x86_64/\(id)-plugin",
                "linux-aarch64": "bin/linux-aarch64/\(id)-plugin",
            ],
            urlPatterns: roles.contains(.playlistSource) ? ["^https?://example\\.com/(playlist|album)/[A-Za-z0-9]+"] : [],
            badge: "badge.svg",
            requiresConsent: roles.contains(.share) ? .p2p : nil,
            settings: [],
            config: [:]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: folderURL.appendingPathComponent("plugin.json"))

        try defaultBadgeSVG.write(to: folderURL.appendingPathComponent("badge.svg"), atomically: true, encoding: .utf8)
        try readmeText(name: cleanName, id: id, targetName: targetName, typePrefix: typePrefix, roles: roles)
            .write(to: folderURL.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let fixturesData = try buildFixturesJSON(pluginID: id, roles: roles)
        try fixturesData.write(to: testsDir.appendingPathComponent("fixtures.json"))

        let roleSource = buildRoleSwiftSource(typePrefix: typePrefix, pluginID: id, roles: roles)
        try roleSource.write(to: sourcesDir.appendingPathComponent("\(typePrefix)Handler.swift"), atomically: true, encoding: .utf8)

        let mainSource = """
        import Foundation
        import PluginKit

        await PluginMain.run(roles: [\(typePrefix)Handler()], pluginID: "\(id)", version: "1.0.0")
        """
        try mainSource.write(to: sourcesDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
    }

    private static func defaultID(from name: String) -> String {
        let lower = name.lowercased()
        var out = ""
        var lastHyphen = false
        for scalar in lower.unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                out.append(Character(scalar))
                lastHyphen = false
            } else if !lastHyphen && !out.isEmpty {
                out.append("-")
                lastHyphen = true
            }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static func swiftIdentifier(from name: String) -> String {
        let parts = name.split { !$0.isLetter && !$0.isNumber }
        let joined = parts.map { part in
            guard let first = part.first else { return "" }
            return first.uppercased() + part.dropFirst()
        }.joined()
        return joined.isEmpty ? "Custom" : joined
    }

    private static let defaultBadgeSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
      <path d="M 12 3 L 21 12 L 12 21 L 3 12 Z"/>
    </svg>
    """

    private static func readmeText(name: String, id: String, targetName: String, typePrefix: String, roles: [PluginRole]) -> String {
        """
        # \(name) Plug-in

        ID: `\(id)`
        Roles: \(roles.map(\.rawValue).joined(separator: ", "))

        ## Development

        1. Implement the role method(s) in `Sources/\(targetName)/\(typePrefix)Handler.swift`.
        2. Update `urlPatterns`, `badge.svg`, and `Tests/fixtures.json`.
        3. Add the executable target `\(targetName)` to the root `Package.swift`.
        4. Build and verify:

        ```sh
        swift build --product \(targetName)
        mkdir -p Plugins/\(name)/bin/macos
        cp .build/debug/\(targetName) Plugins/\(name)/bin/macos/\(id)-plugin
        swift run ipodpromax plugin test Plugins/\(name) --offline
        swift run ipodpromax plugin pack Plugins/\(name)
        ```
        """
    }

    private static func buildFixturesJSON(pluginID: String, roles: [PluginRole]) throws -> Data {
        var fixtures = PluginTestFixtures()
        if roles.contains(.playlistSource) {
            fixtures.playlistSource = PlaylistSourceFixture(
                url: "https://example.com/playlist/123",
                offlineResponse: PlaylistFetchResult(
                    playlist: Playlist(source: pluginID, sourceID: "123", title: "Sample Playlist", owner: "Tester", revision: "rev-1"),
                    tracks: [
                        TrackRef(source: pluginID, sourceID: "t1", title: "Sample Track", artists: ["Sample Artist"], album: "Sample Album", durationMs: 180_000)
                    ]
                )
            )
        }
        if roles.contains(.resolver) {
            fixtures.resolver = ResolverFixture(
                track: TrackRef(source: "spotify", sourceID: "t1", title: "Sample Track", artists: ["Sample Artist"], album: "Sample Album", durationMs: 180_000),
                policy: QualityPolicy(),
                offlineResponse: [
                    Candidate(resolver: pluginID, token: "tok-1", displayName: "Sample Artist - Sample Track.flac", title: "Sample Track", artist: "Sample Artist", album: "Sample Album", durationMs: 180_000, container: "flac", bitrateKbps: 1000, hint: 0.9)
                ]
            )
        }
        if roles.contains(.downloader) {
            fixtures.downloader = DownloaderFixture(
                candidate: Candidate(resolver: pluginID, token: "tok-1", displayName: "Sample Artist - Sample Track.flac", container: "flac")
            )
        }
        if roles.contains(.share) {
            fixtures.share = ShareFixture(entries: [], uploadSlots: 2)
        }
        if roles.contains(.metadataProvider) {
            fixtures.metadataProvider = MetadataFixture(query: MetadataQuery(title: "Sample Track", artist: "Sample Artist"))
        }
        if roles.contains(.lyricsProvider) {
            fixtures.lyricsProvider = LyricsFixture(query: LyricsQuery(title: "Sample Track", artist: "Sample Artist", durationSeconds: 180))
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(fixtures)
    }

    private static func buildRoleSwiftSource(typePrefix: String, pluginID: String, roles: [PluginRole]) -> String {
        var conformances = ["PluginConfigurable"]
        if roles.contains(.playlistSource) { conformances.append("PlaylistSource") }
        if roles.contains(.resolver) { conformances.append("Resolver") }
        if roles.contains(.downloader) { conformances.append("Downloader") }
        if roles.contains(.share) { conformances.append("ShareProvider") }
        if roles.contains(.metadataProvider) { conformances.append("MetadataLookupProvider") }
        if roles.contains(.lyricsProvider) { conformances.append("LyricsLookupProvider") }

        var methods = """
            func initialize(params: PluginInitializeParams, context: PluginRuntimeContext) async throws {
                // Store paths/config/settings if needed.
            }

            func settingsChanged(_ settings: [String: JSONValue]) async {
                // React to live settings updates from Preferences.
            }

            private func waitIfCancelTest() async throws {
                if ProcessInfo.processInfo.environment["IPPM_PLUGIN_TEST_CANCEL"] != nil {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }

            private func loadFixtures() -> PluginTestFixtures? {
                guard ProcessInfo.processInfo.environment["IPPM_PLUGIN_OFFLINE"] != nil,
                      let path = ProcessInfo.processInfo.environment["IPPM_PLUGIN_FIXTURES"],
                      let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                    return nil
                }
                return try? JSONDecoder().decode(PluginTestFixtures.self, from: data)
            }
        """

        if roles.contains(.playlistSource) {
            methods += """

                func fetch(url: URL) async throws -> PlaylistFetchResult {
                    try await waitIfCancelTest()
                    if let offline = loadFixtures()?.playlistSource?.offlineResponse {
                        return offline
                    }
                    throw PluginError(code: .unsupported, message: "Implement fetch(url:) for \(pluginID)")
                }
            """
        }
        if roles.contains(.resolver) {
            methods += """

                func search(
                    track: TrackRef,
                    policy: QualityPolicy,
                    onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
                ) async throws -> [Candidate] {
                    try await waitIfCancelTest()
                    if let offline = loadFixtures()?.resolver?.offlineResponse {
                        await onPartialCandidates(offline)
                        return offline
                    }
                    throw PluginError(code: .unsupported, message: "Implement search(track:policy:) for \(pluginID)")
                }
            """
        }
        if roles.contains(.downloader) {
            methods += """

                func download(
                    candidate: Candidate,
                    destinationDir: URL,
                    onProgress: @escaping @Sendable (PluginProgress) async -> Void
                ) async throws -> URL {
                    try await waitIfCancelTest()
                    if ProcessInfo.processInfo.environment["IPPM_PLUGIN_OFFLINE"] != nil {
                        let out = destinationDir.appendingPathComponent("offline-sample.\\(candidate.container)")
                        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                        try Data("offline".utf8).write(to: out)
                        await onProgress(PluginProgress(done: 1, total: 1, message: "Done"))
                        return out
                    }
                    throw PluginError(code: .unsupported, message: "Implement download(candidate:destinationDir:) for \(pluginID)")
                }
            """
        }
        if roles.contains(.share) {
            methods += """

                func setIndex(entries: [ShareIndexEntry], uploadSlots: Int) async throws {
                    try await waitIfCancelTest()
                }

                func stop() async throws {}
            """
        }
        if roles.contains(.metadataProvider) {
            methods += """

                let name = "\(pluginID)"
                func search(query: MetadataQuery) async throws -> [MetadataMatch] {
                    try await waitIfCancelTest()
                    return []
                }
            """
        }
        if roles.contains(.lyricsProvider) {
            methods += """

                func fetchLyrics(query: LyricsQuery) async throws -> LyricsMatch? {
                    try await waitIfCancelTest()
                    return nil
                }
            """
        }

        return """
        import Foundation
        import PluginKit

        actor \(typePrefix)Handler: \(conformances.joined(separator: ", ")) {
        \(methods)
        }
        """
    }
}
