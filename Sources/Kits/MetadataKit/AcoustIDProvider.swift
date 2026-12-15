import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

struct AcoustIDProvider: MetadataLookupProvider {
    let name = "AcoustID"
    private let apiKey: String?
    private let session: URLSession

    init(apiKey: String? = ProcessInfo.processInfo.environment["IPODPROMAX_ACOUSTID_KEY"], session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    func search(query: MetadataQuery) async throws -> [MetadataMatch] {
        guard let apiKey, !apiKey.isEmpty,
              let filePath = query.filePath,
              FileManager.default.fileExists(atPath: filePath),
              let fpcalc = Self.fpcalcBinaryPath(),
              let fp = await Self.computeFingerprint(fpcalc: fpcalc, filePath: filePath) else {
            return []
        }

        var components = URLComponents(string: "https://api.acoustid.org/v2/lookup")!
        components.queryItems = [
            URLQueryItem(name: "client", value: apiKey),
            URLQueryItem(name: "meta", value: "recordings+releasegroups+compress"),
            URLQueryItem(name: "duration", value: "\(fp.duration)"),
            URLQueryItem(name: "fingerprint", value: fp.fingerprint),
        ]
        guard let url = components.url else { return [] }
        let (data, response) = try await session.portableData(for: URLRequest(url: url, timeoutInterval: 10))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }
        let decoded = try JSONDecoder().decode(AcoustIDResponse.self, from: data)
        let recordingIDs = decoded.results.flatMap { $0.recordings ?? [] }.map(\.id)
        guard let firstID = recordingIDs.first else { return [] }
        return try await MusicBrainzProvider(session: session).lookupRecording(id: firstID)
    }

    static func fpcalcBinaryPath() -> String? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["IPODPROMAX_FPCALC"], fm.isExecutableFile(atPath: env) {
            return env
        }
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        #if os(Windows)
        let bin = "fpcalc.exe"
        #else
        let bin = "fpcalc"
        #endif
        for dir in pathDirs {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(bin).path
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private static func computeFingerprint(fpcalc: String, filePath: String) async -> (duration: Int, fingerprint: String)? {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: fpcalc)
            process.arguments = ["-json", filePath]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return nil }
                let parsed = try JSONDecoder().decode(FpcalcOutput.self, from: data)
                return (Int(parsed.duration.rounded()), parsed.fingerprint)
            } catch {
                return nil
            }
        }.value
    }
}

private struct FpcalcOutput: Decodable {
    let duration: Double
    let fingerprint: String
}

private struct AcoustIDResponse: Decodable {
    let results: [AcoustIDResult]
}

private struct AcoustIDResult: Decodable {
    let recordings: [AcoustIDRecording]?
}

private struct AcoustIDRecording: Decodable {
    let id: String
}
