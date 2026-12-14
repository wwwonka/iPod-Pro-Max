import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Persisted GraphQL SHA-256 hash cache and live Spotify Web Player JS bundle scraper.
/// Concurrent callers share a single in-flight bundle scan so scripts are never downloaded redundantly.
actor PathfinderHashes {
    private let transport: any HTTPTransport
    private var userAgent: String
    private var discoveredHashes: [String: String] = [:]
    private var scannedBundleURLs: Set<String> = []
    private var lastBundleDiscoveryAt: Date?
    private var inFlightDiscovery: Task<Void, Never>?
    private var hashesFileURL: URL?

    init(transport: any HTTPTransport, userAgent: String = TokenManager.defaultUserAgent) {
        self.transport = transport
        self.userAgent = userAgent
    }

    func configure(dataDirectory: String, userAgent: String) {
        self.userAgent = userAgent
        let trimmed = dataDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dataDir = URL(fileURLWithPath: trimmed, isDirectory: true)
        hashesFileURL = dataDir.appendingPathComponent(".spotify-hashes.json")
        loadPersistedHashes()
    }

    func merge(jsonString: String?) {
        guard let rawHashes = jsonString?.data(using: .utf8),
              let decodedHashes = try? JSONDecoder().decode([String: String].self, from: rawHashes) else {
            return
        }
        var updated = false
        for (op, hash) in decodedHashes where !op.isEmpty && !hash.isEmpty {
            if discoveredHashes[op] != hash {
                discoveredHashes[op] = hash
                updated = true
            }
        }
        if updated {
            persistDiscoveredHashes()
        }
    }

    func resolve(
        operationName: String,
        defaultHash: String,
        allowBundleDiscovery: Bool,
        forceRefresh: Bool = false
    ) async -> String? {
        if !forceRefresh, let cached = discoveredHashes[operationName], !cached.isEmpty {
            return cached
        }
        if !forceRefresh, !defaultHash.isEmpty {
            return defaultHash
        }
        guard allowBundleDiscovery else {
            return defaultHash.isEmpty ? nil : defaultHash
        }

        if let existing = inFlightDiscovery {
            await existing.value
            if let hit = discoveredHashes[operationName], !hit.isEmpty {
                return hit
            }
            if !forceRefresh {
                return defaultHash.isEmpty ? nil : defaultHash
            }
        }

        let targetOp = operationName
        let discovery = Task<Void, Never> {
            await self.fetchBundleHashes(stoppingOnceFound: targetOp, rescanAll: forceRefresh)
        }
        inFlightDiscovery = discovery
        await discovery.value
        inFlightDiscovery = nil

        if let hit = discoveredHashes[operationName], !hit.isEmpty {
            return hit
        }
        return defaultHash.isEmpty ? nil : defaultHash
    }

    func invalidate(_ operationName: String) {
        if discoveredHashes.removeValue(forKey: operationName) != nil {
            persistDiscoveredHashes()
        }
    }

    static func extractQueryHashes(fromJS source: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: #""([^"]+)"\s*,\s*"(?:query|mutation)"\s*,\s*"([0-9a-f]{64})""#) else {
            return [:]
        }
        let nsRange = NSRange(source.startIndex..<source.endIndex, in: source)
        var out: [String: String] = [:]
        for match in regex.matches(in: source, range: nsRange) {
            guard match.numberOfRanges == 3,
                  let nameRange = Range(match.range(at: 1), in: source),
                  let hashRange = Range(match.range(at: 2), in: source) else { continue }
            out[String(source[nameRange])] = String(source[hashRange])
        }
        return out
    }

    /// Extracts `<script src="…">` JS bundle URLs from Spotify Web Player HTML (`https://…` or root-relative `/…`).
    static func extractJSBundleURLs(fromHTML html: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:https?:)?//[^"'\s<>]*spotify[^"'\s<>]*\.js(?:\?[^"'\s<>]*)?|["'](/assets/[^"'\s<>]+\.js(?:\?[^"'\s<>]*)?)["']"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        var seen = Set<String>()
        var urls: [String] = []
        for match in regex.matches(in: html, range: nsRange) {
            let raw: String
            if match.numberOfRanges > 1,
               match.range(at: 1).location != NSNotFound,
               let relRange = Range(match.range(at: 1), in: html) {
                raw = "https://open.spotify.com" + String(html[relRange])
            } else if let range = Range(match.range, in: html) {
                let matched = String(html[range])
                raw = matched.hasPrefix("//") ? "https:" + matched : matched
            } else {
                continue
            }
            if seen.insert(raw).inserted {
                urls.append(raw)
            }
        }
        return urls
    }

    private func loadPersistedHashes() {
        guard let url = hashesFileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        for (op, hash) in decoded where !op.isEmpty && !hash.isEmpty {
            discoveredHashes[op] = hash
        }
    }

    private func persistDiscoveredHashes() {
        guard let url = hashesFileURL else { return }
        if discoveredHashes.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(discoveredHashes) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func bundlePriority(_ urlString: String) -> Int {
        if urlString.contains("your-library") || urlString.contains("library") { return 0 }
        if urlString.contains("web-player") { return 1 }
        if urlString.contains("xpui") { return 2 }
        return 3
    }

    private func fetchBundleHashes(stoppingOnceFound targetOp: String, rescanAll: Bool) async {
        if !rescanAll,
           let lastScan = lastBundleDiscoveryAt,
           Date().timeIntervalSince(lastScan) < 600 {
            return
        }
        guard let homeURL = URL(string: "https://open.spotify.com/") else { return }
        var homeReq = URLRequest(url: homeURL, timeoutInterval: 15)
        homeReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let homeResp = try? await transport.send(homeReq),
              homeResp.statusCode == 200,
              let html = String(data: homeResp.body, encoding: .utf8) else { return }

        lastBundleDiscoveryAt = Date()
        let jsURLs = Array(
            Self.extractJSBundleURLs(fromHTML: html)
                .filter { rescanAll || !scannedBundleURLs.contains($0) }
                .sorted { Self.bundlePriority($0) < Self.bundlePriority($1) }
                .prefix(24)
        )
        guard !jsURLs.isEmpty else { return }

        let maxWorkers = min(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount)), jsURLs.count)
        let ua = userAgent
        var addedAnyHash = false

        await withTaskGroup(of: (String, [String: String]).self) { group in
            var cursor = 0
            func submit(_ jsURLString: String) {
                scannedBundleURLs.insert(jsURLString)
                group.addTask { [transport] in
                    guard let jsURL = URL(string: jsURLString) else { return (jsURLString, [:]) }
                    var jsReq = URLRequest(url: jsURL, timeoutInterval: 12)
                    jsReq.setValue(ua, forHTTPHeaderField: "User-Agent")
                    guard let jsResp = try? await transport.send(jsReq),
                          jsResp.statusCode == 200,
                          let jsSource = String(data: jsResp.body, encoding: .utf8) else {
                        return (jsURLString, [:])
                    }
                    return (jsURLString, Self.extractQueryHashes(fromJS: jsSource))
                }
            }
            for _ in 0..<maxWorkers {
                submit(jsURLs[cursor])
                cursor += 1
            }
            for await (_, hashes) in group {
                for (k, v) in hashes where !k.isEmpty && !v.isEmpty {
                    if discoveredHashes[k] != v {
                        discoveredHashes[k] = v
                        addedAnyHash = true
                    }
                }
                if let hit = discoveredHashes[targetOp], !hit.isEmpty {
                    group.cancelAll()
                    break
                }
                if cursor < jsURLs.count {
                    submit(jsURLs[cursor])
                    cursor += 1
                }
            }
        }
        if addedAnyHash {
            persistDiscoveredHashes()
        }
    }
}
