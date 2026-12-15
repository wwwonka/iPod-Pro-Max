import Foundation

public struct PluginTestCheckResult: Sendable {
    public var name: String
    public var passed: Bool
    public var detail: String

    public init(name: String, passed: Bool, detail: String) {
        self.name = name
        self.passed = passed
        self.detail = detail
    }
}

public struct PluginTestReport: Sendable {
    public var results: [PluginTestCheckResult]

    public var passedCount: Int { results.filter(\.passed).count }
    public var totalCount: Int { results.count }
    public var allPassed: Bool { passedCount == totalCount && totalCount > 0 }

    public init(results: [PluginTestCheckResult]) {
        self.results = results
    }
}

enum PluginConformanceRunner {
    static func run(
        folderURL: URL,
        offline: Bool,
        platform: PluginPlatform,
        ffmpegPath: String?
    ) async -> PluginTestReport {
        var results: [PluginTestCheckResult] = []
        let fm = FileManager.default

        // 1. Valid manifest
        let manifestURL = folderURL.appendingPathComponent("plugin.json")
        let validated: ValidatedManifest
        do {
            validated = try ManifestValidator.loadAndValidate(from: manifestURL, platform: platform)
            results.append(.init(name: "Manifest valid", passed: true, detail: "\(validated.manifest.id) v\(validated.manifest.version)"))
        } catch {
            results.append(.init(name: "Manifest valid", passed: false, detail: error.localizedDescription))
            return PluginTestReport(results: appendSkipped(to: results, from: 2))
        }
        let manifest = validated.manifest

        // 2. Executable present for current OS
        guard let execRel = validated.executableRelativePath else {
            results.append(.init(
                name: "Executable for \(PluginPlatform.osDisplayName)",
                passed: false,
                detail: "No executable declared for \(PluginPlatform.osDisplayName)"
            ))
            return PluginTestReport(results: appendSkipped(to: results, from: 3))
        }
        let execURL = folderURL.appendingPathComponent(execRel)
        guard fm.fileExists(atPath: execURL.path), fm.isExecutableFile(atPath: execURL.path) else {
            results.append(.init(
                name: "Executable for \(PluginPlatform.osDisplayName)",
                passed: false,
                detail: "Missing or not executable at \(execRel)"
            ))
            return PluginTestReport(results: appendSkipped(to: results, from: 3))
        }
        results.append(.init(name: "Executable for \(PluginPlatform.osDisplayName)", passed: true, detail: execRel))

        let fixturesURL = folderURL.appendingPathComponent("Tests/fixtures.json")
        let fixtures = (try? Data(contentsOf: fixturesURL)).flatMap { try? JSONDecoder().decode(PluginTestFixtures.self, from: $0) }

        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ippm-plugin-test-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 3. initialize < 10 s
        let paths = PluginPaths(
            data: tempRoot.appendingPathComponent("data").path,
            cache: tempRoot.appendingPathComponent("cache").path,
            temp: tempRoot.appendingPathComponent("temp").path,
            ffmpeg: ffmpegPath
        )
        let session = PluginTestRPCClient(
            executableURL: execURL,
            workingDir: folderURL,
            extraEnvironment: offline ? [
                "IPPM_PLUGIN_OFFLINE": "1",
                "IPPM_PLUGIN_FIXTURES": fixturesURL.path,
            ] : [:]
        )

        do {
            try session.launch()
            let initParams = try JsonRpcCodec.encodeValue(PluginInitializeParams(
                apiVersion: PluginContract.supportedAPIVersion,
                host: .current(appVersion: "0.1", onIPod: false),
                paths: paths,
                settings: [:],
                config: manifest.config ?? [:]
            ))
            var initObj = initParams.objectValue ?? [:]
            initObj["pluginID"] = .string(manifest.id)
            let start = Date()
            let rawInit = try await session.call(method: "initialize", params: .object(initObj), timeoutSeconds: 10.0)
            let initResult = try JsonRpcCodec.decodeValue(PluginInitializeResult.self, from: rawInit)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            results.append(.init(name: "initialize (< 10 s)", passed: true, detail: "\(ms) ms, roles: \(initResult.roles.joined(separator: ", "))"))
        } catch {
            session.terminate()
            results.append(.init(name: "initialize (< 10 s)", passed: false, detail: error.localizedDescription))
            return PluginTestReport(results: appendSkipped(to: results, from: 4))
        }

        // 4. Role calls with Tests/fixtures.json
        do {
            let summary = try await verifyDeclaredRoles(
                manifest: manifest,
                fixtures: fixtures,
                session: session,
                tempDir: tempRoot.appendingPathComponent("downloads", isDirectory: true)
            )
            results.append(.init(name: "Role checks (fixtures.json)", passed: true, detail: summary))
        } catch {
            results.append(.init(name: "Role checks (fixtures.json)", passed: false, detail: error.localizedDescription))
        }

        // 5. Cancel request returns `cancelled` in < 2 s
        do {
            let cancelResult = try await verifyCancellation(
                manifest: manifest,
                fixtures: fixtures,
                execURL: execURL,
                folderURL: folderURL,
                fixturesURL: fixturesURL,
                paths: paths,
                offline: offline
            )
            results.append(.init(name: "Cancel returns 'cancelled' (< 2 s)", passed: true, detail: cancelResult))
        } catch {
            results.append(.init(name: "Cancel returns 'cancelled' (< 2 s)", passed: false, detail: error.localizedDescription))
        }

        // 6. Badge SVG readable by CustomSymbol / SVGBadgeParser
        if let badgeRel = manifest.badge, !badgeRel.isEmpty {
            let badgeURL = folderURL.appendingPathComponent(badgeRel)
            do {
                let data = try Data(contentsOf: badgeURL)
                let parsed = try SVGBadgeParser.parse(data: data)
                results.append(.init(name: "Badge SVG valid", passed: true, detail: "\(parsed.steps.count) path steps"))
            } catch {
                results.append(.init(name: "Badge SVG valid", passed: false, detail: error.localizedDescription))
            }
        } else {
            results.append(.init(name: "Badge SVG valid", passed: true, detail: "no badge declared"))
        }

        // 7. Clean shutdown
        do {
            _ = try await session.call(method: "shutdown", params: .object([:]), timeoutSeconds: 5.0)
            let code = await session.waitForExit(timeoutSeconds: 2.0)
            if code == 0 {
                results.append(.init(name: "Clean shutdown", passed: true, detail: "exit code 0"))
            } else {
                results.append(.init(name: "Clean shutdown", passed: false, detail: "exit code \(code ?? -1)"))
            }
        } catch {
            session.terminate()
            results.append(.init(name: "Clean shutdown", passed: false, detail: error.localizedDescription))
        }

        // 8. Exits when stdin closes (EOF)
        do {
            let eofSession = PluginTestRPCClient(executableURL: execURL, workingDir: folderURL)
            try eofSession.launch()
            let initParams = try JsonRpcCodec.encodeValue(PluginInitializeParams(
                apiVersion: PluginContract.supportedAPIVersion,
                host: .current(appVersion: "0.1", onIPod: false),
                paths: paths,
                settings: [:],
                config: manifest.config ?? [:]
            ))
            _ = try await eofSession.call(method: "initialize", params: initParams, timeoutSeconds: 5.0)
            eofSession.closeStdin()
            let exited = await eofSession.waitForExit(timeoutSeconds: 3.0)
            if exited != nil {
                results.append(.init(name: "Exits on stdin EOF", passed: true, detail: "exited cleanly"))
            } else {
                eofSession.terminate()
                results.append(.init(name: "Exits on stdin EOF", passed: false, detail: "process stayed alive after stdin closed"))
            }
        } catch {
            results.append(.init(name: "Exits on stdin EOF", passed: false, detail: error.localizedDescription))
        }

        return PluginTestReport(results: results)
    }

    private static func appendSkipped(to current: [PluginTestCheckResult], from step: Int) -> [PluginTestCheckResult] {
        let names = [
            1: "Manifest valid",
            2: "Executable for \(PluginPlatform.osDisplayName)",
            3: "initialize (< 10 s)",
            4: "Role checks (fixtures.json)",
            5: "Cancel returns 'cancelled' (< 2 s)",
            6: "Badge SVG valid",
            7: "Clean shutdown",
            8: "Exits on stdin EOF",
        ]
        var out = current
        for idx in step...8 {
            out.append(.init(name: names[idx] ?? "Check \(idx)", passed: false, detail: "skipped due to earlier failure"))
        }
        return out
    }

    private static func verifyDeclaredRoles(
        manifest: PluginManifest,
        fixtures: PluginTestFixtures?,
        session: PluginTestRPCClient,
        tempDir: URL
    ) async throws -> String {
        guard let fixtures else {
            throw PluginInstallError.io("Missing or invalid Tests/fixtures.json")
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        var verified: [String] = []
        var producedCandidate: Candidate?

        for role in manifest.knownRoles {
            switch role {
            case .playlistSource:
                guard let urlStr = fixtures.playlistSource?.url else {
                    throw PluginInstallError.io("fixtures.json missing playlistSource.url")
                }
                let raw = try await session.call(method: "source/fetch", params: .object(["url": .string(urlStr)]), timeoutSeconds: 15.0)
                let decoded = try JsonRpcCodec.decodeValue(PlaylistFetchResult.self, from: raw)
                guard !decoded.playlist.title.isEmpty, !decoded.playlist.revision.isEmpty else {
                    throw PluginInstallError.io("source/fetch returned empty playlist title or revision")
                }
                verified.append("playlistSource(\(decoded.tracks.count) tracks)")

            case .resolver:
                guard let resFix = fixtures.resolver else {
                    throw PluginInstallError.io("fixtures.json missing resolver.track")
                }
                let params = try JsonRpcCodec.encodeValue(ResolverSearchParams(track: resFix.track, policy: resFix.policy ?? QualityPolicy()))
                let raw = try await session.call(method: "resolver/search", params: params, timeoutSeconds: 20.0)
                let decoded = try JsonRpcCodec.decodeValue(ResolverSearchResult.self, from: raw)
                if let first = decoded.candidates.first {
                    producedCandidate = first
                }
                verified.append("resolver(\(decoded.candidates.count) candidates)")

            case .downloader:
                guard let candidate = fixtures.downloader?.candidate ?? producedCandidate else {
                    throw PluginInstallError.io("fixtures.json missing downloader.candidate")
                }
                let params = try JsonRpcCodec.encodeValue(DownloaderDownloadParams(candidate: candidate, destinationDir: tempDir.path))
                let raw = try await session.call(method: "downloader/download", params: params, timeoutSeconds: 30.0)
                let decoded = try JsonRpcCodec.decodeValue(DownloaderDownloadResult.self, from: raw)
                guard FileManager.default.fileExists(atPath: decoded.path) else {
                    throw PluginInstallError.io("downloader/download returned non-existent file '\(decoded.path)'")
                }
                verified.append("downloader")

            case .share:
                let shareFix = fixtures.share ?? ShareFixture(entries: [], uploadSlots: 2)
                let params = try JsonRpcCodec.encodeValue(ShareSetIndexParams(
                    part: 0, lastPart: true, entries: shareFix.entries, uploadSlots: shareFix.uploadSlots ?? 2
                ))
                _ = try await session.call(method: "share/setIndex", params: params, timeoutSeconds: 10.0)
                _ = try await session.call(method: "share/stop", params: .object([:]), timeoutSeconds: 5.0)
                verified.append("share")

            case .metadataProvider:
                guard let query = fixtures.metadataProvider?.query else {
                    throw PluginInstallError.io("fixtures.json missing metadataProvider.query")
                }
                let params = try JsonRpcCodec.encodeValue(query)
                let raw = try await session.call(method: "metadata/search", params: params, timeoutSeconds: 15.0)
                let decoded = try JsonRpcCodec.decodeValue(MetadataSearchResult.self, from: raw)
                verified.append("metadataProvider(\(decoded.matches.count) matches)")

            case .lyricsProvider:
                guard let query = fixtures.lyricsProvider?.query else {
                    throw PluginInstallError.io("fixtures.json missing lyricsProvider.query")
                }
                let params = try JsonRpcCodec.encodeValue(query)
                let raw = try await session.call(method: "lyrics/fetch", params: params, timeoutSeconds: 15.0)
                _ = try JsonRpcCodec.decodeValue(LyricsFetchResult.self, from: raw)
                verified.append("lyricsProvider")
            }
        }
        return verified.joined(separator: ", ")
    }

    private static func verifyCancellation(
        manifest: PluginManifest,
        fixtures: PluginTestFixtures?,
        execURL: URL,
        folderURL: URL,
        fixturesURL: URL,
        paths: PluginPaths,
        offline: Bool
    ) async throws -> String {
        var env: [String: String] = ["IPPM_PLUGIN_TEST_CANCEL": "1"]
        if offline {
            env["IPPM_PLUGIN_OFFLINE"] = "1"
            env["IPPM_PLUGIN_FIXTURES"] = fixturesURL.path
        }
        let client = PluginTestRPCClient(executableURL: execURL, workingDir: folderURL, extraEnvironment: env)
        try client.launch()
        defer { client.terminate() }

        let initParams = try JsonRpcCodec.encodeValue(PluginInitializeParams(
            apiVersion: PluginContract.supportedAPIVersion,
            host: .current(appVersion: "0.1", onIPod: false),
            paths: paths,
            settings: [:],
            config: manifest.config ?? [:]
        ))
        _ = try await client.call(method: "initialize", params: initParams, timeoutSeconds: 5.0)

        let (method, params): (String, JSONValue) = {
            if manifest.knownRoles.contains(.playlistSource), let url = fixtures?.playlistSource?.url {
                return ("source/fetch", .object(["url": .string(url)]))
            }
            if manifest.knownRoles.contains(.resolver), let res = fixtures?.resolver {
                return ("resolver/search", (try? JsonRpcCodec.encodeValue(ResolverSearchParams(track: res.track, policy: res.policy))) ?? .object([:]))
            }
            if manifest.knownRoles.contains(.downloader), let cand = fixtures?.downloader?.candidate {
                return ("downloader/download", (try? JsonRpcCodec.encodeValue(DownloaderDownloadParams(candidate: cand, destinationDir: paths.temp))) ?? .object([:]))
            }
            if manifest.knownRoles.contains(.metadataProvider), let q = fixtures?.metadataProvider?.query {
                return ("metadata/search", (try? JsonRpcCodec.encodeValue(q)) ?? .object([:]))
            }
            if manifest.knownRoles.contains(.lyricsProvider), let q = fixtures?.lyricsProvider?.query {
                return ("lyrics/fetch", (try? JsonRpcCodec.encodeValue(q)) ?? .object([:]))
            }
            return ("share/setIndex", (try? JsonRpcCodec.encodeValue(ShareSetIndexParams(part: 0, lastPart: true, entries: [], uploadSlots: 1))) ?? .object([:]))
        }()

        let start = Date()
        let reqID = client.sendRequest(method: method, params: params)
        try? await Task.sleep(nanoseconds: 20_000_000)
        client.sendCancel(id: reqID)
        let response = try await client.awaitResponse(id: reqID, timeoutSeconds: 2.0)
        let ms = Int(Date().timeIntervalSince(start) * 1000)

        if let err = response.error, err.data?.code == PluginErrorCode.cancelled.rawValue {
            return "\(ms) ms"
        }
        if let err = response.error {
            throw PluginInstallError.io("Expected error code 'cancelled', got '\(err.data?.code ?? "none")' (\(err.message))")
        }
        throw PluginInstallError.io("Request completed normally instead of returning 'cancelled'")
    }
}
