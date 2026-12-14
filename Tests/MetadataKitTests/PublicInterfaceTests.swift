import Foundation
import XCTest
import iPodKit
import LibraryKit
import MediaKit
import MetadataKit
import PluginKit

final class PublicInterfaceTests: XCTestCase {
    private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeStubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testLRCLIBProviderAndLyricsResolverPublicSeam() async throws {
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let json = """
            {
                "plainLyrics": "First line\\nSecond line",
                "syncedLyrics": "[00:01.00]First line\\n[00:03.00]Second line",
                "instrumental": false
            }
            """
            return (response, Data(json.utf8))
        }
        defer { StubURLProtocol.handler = nil }

        let lrclib = LRCLIBProvider(session: makeStubSession())
        XCTAssertEqual(lrclib.name, "LRCLIB")

        let query = LyricsQuery(title: "Test Song", artist: "Test Artist", durationSeconds: 60)
        let match = try await lrclib.fetchLyrics(query: query)
        XCTAssertEqual(match?.source, "LRCLIB")
        XCTAssertEqual(match?.bestText, "First line\nSecond line")

        let chain = LyricsResolver.defaultChain(externalProviders: [lrclib])
        XCTAssertTrue(chain.contains { $0.name == "LRCLIB" })

        let resolver = LyricsResolver(providers: [lrclib])
        let resolution = await resolver.resolve(query: query)
        XCTAssertEqual(
            resolution,
            .matched(.lyrics(
                plainText: "First line\nSecond line",
                syncedLRC: "[00:01.00]First line\n[00:03.00]Second line",
                source: "LRCLIB"
            ))
        )
    }

    func testBatchMetadataCoordinatorPublicSeamAndLyricsStorageRead() async throws {
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let json = """
            {
                "plainLyrics": "Public line one\\nPublic line two",
                "syncedLyrics": "[00:01.00]Public line one\\n[00:04.00]Public line two",
                "instrumental": false
            }
            """
            return (response, Data(json.utf8))
        }
        defer { StubURLProtocol.handler = nil }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-public-seam-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ipod = dir.appendingPathComponent("ipod")
        try IPodDevice.createSimulatedIPod(at: ipod)
        let store = PortableLibraryStore(root: ipod, hostID: "mac")

        let mp3 = dir.appendingPathComponent("track.mp3")
        try AudioFixtures.threeSecondMP3.write(to: mp3)
        let fp = try AudioFingerprint.read(mp3)
        let track = LibraryTrack(
            path: mp3.path,
            title: "Track",
            artist: "Artist",
            album: "Album",
            fileExtension: "mp3",
            audioFingerprint: fp
        )

        let resolver = LyricsResolver(providers: [LRCLIBProvider(session: makeStubSession())])
        let proposals = await BatchMetadataCoordinator.fetchProposals(
            for: [track],
            includeMetadata: false,
            includeLyrics: true,
            lyricsResolver: resolver,
            hostFolder: store.hostFolder.url
        )

        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].lyricsMatchCount, 1)
        XCTAssertTrue(proposals[0].trackProposals[0].hasAnyPendingWork)

        let result = await BatchMetadataCoordinator.apply(proposals: proposals, store: store)
        XCTAssertEqual(result.updatedTracks.count, 1)
        XCTAssertEqual(result.lyricsUpdated, 1)
        XCTAssertTrue(result.failed.isEmpty)

        let lrc = LyricsStorage.readLRC(fingerprint: fp, hostFolder: store.hostFolder.url)
        XCTAssertEqual(lrc, "[00:01.00]Public line one\n[00:04.00]Public line two")
    }
}
