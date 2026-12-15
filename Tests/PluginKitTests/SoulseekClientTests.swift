import Foundation
import PluginKit
import XCTest
@testable import SoulseekPlugin

final class SoulseekClientTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("slsk-test-\(UUID().uuidString)", isDirectory: true)
        let dataDir = dir.appendingPathComponent("Data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    // MARK: - IdentityManager

    func testIdentityManagerPersistsAutoAndPersonalCredentials() async throws {
        let dir = try makeTempDir()
        let dataPath = dir.appendingPathComponent("Data").path

        let id1 = IdentityManager(dataDirectory: dataPath)
        let auto1 = await id1.currentOrGenerate()
        XCTAssertEqual(auto1.mode, "auto")
        XCTAssertTrue(auto1.username.hasPrefix("ipod-"))
        XCTAssertEqual(auto1.password.count, 24)

        let id2 = IdentityManager(dataDirectory: dataPath)
        let reloaded = await id2.currentOrGenerate()
        XCTAssertEqual(reloaded, auto1)

        let personal = await id2.setPersonalAccount(username: "alice_slsk", password: "secret")
        XCTAssertEqual(personal.mode, "account")
        let status = await id2.currentStatus()
        XCTAssertEqual(status.status, "signedIn")
        XCTAssertEqual(status.displayName, "alice_slsk")

        await id2.clearCacheForReset()
        let regen = await id2.regenerateAutoIdentity()
        XCTAssertEqual(regen.mode, "auto")
        XCTAssertNotEqual(regen.username, "alice_slsk")
    }

    // MARK: - Login, Retry, Relogged, Listener Fallback

    func testLoginRetriesRejectedAutoUsernameAndRejectsRelogged() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)

        let loginAttempt = LockedBox(0)
        let busyPorts = LockedSet<UInt16>([2234, 2235])
        let serverWrites = LockedArray<UInt32>()
        let latestServerPeer = LockedBox<PipeFrameReader?>(nil)

        let transport = FakeSocketTransport(
            onListen: { port in
                if busyPorts.contains(port) {
                    throw SocketError.addressInUse
                }
                return FakeSocketListener(port: port)
            },
            onConnect: { host, port in
                XCTAssertEqual(host, "server.slsknet.org")
                XCTAssertEqual(port, 2242)
                let (clientSide, serverSide) = PipeStream.makePair()
                let reader = PipeFrameReader(stream: serverSide)
                latestServerPeer.set(reader)
                Task {
                    let frame = try await reader.nextServerFrame()
                    XCTAssertEqual(frame.code, ServerMessageCode.login.rawValue)
                    let attempt = loginAttempt.transform { $0 += 1; return $0 }
                    if attempt == 1 {
                        try await serverSide.write(Self.loginFailureWire(reason: "Already logged in"), timeoutMs: 2000)
                        await serverSide.close()
                        return
                    }
                    try await serverSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                    // Drain follow-up SetListenPort / SetOnlineStatus / SharedFoldersFiles
                    while let next = try? await reader.nextServerFrame() {
                        serverWrites.append(next.code)
                        if next.code == ServerMessageCode.sharedFoldersFiles.rawValue {
                            break
                        }
                    }
                }
                return clientSide
            }
        )

        let runtime = FakeRuntimeContext()
        let client = SoulseekClient(transport: transport, identity: identity)
        var cfg = SoulseekClient.Config()
        cfg.listenPort = 2234
        await client.configure(context: runtime, config: cfg, shareEnabled: true)

        try await client.ensureConnected()
        XCTAssertEqual(loginAttempt.get(), 2)
        // Port 2234 & 2235 were busy, so listener fell back to 2236 and set status warning.
        let statuses = await runtime.statuses
        XCTAssertTrue(statuses.contains { $0.state == .ready && ($0.message?.contains("2236") ?? false) })

        // Verify exact sequence sent on wire after login: SetListenPort(2), SetOnlineStatus(28), SharedFoldersFiles(35)
        try await Self.waitUntil { serverWrites.values.count >= 3 }
        XCTAssertEqual(Array(serverWrites.values.prefix(3)), [
            ServerMessageCode.setListenPort.rawValue,
            ServerMessageCode.setOnlineStatus.rawValue,
            ServerMessageCode.sharedFoldersFiles.rawValue,
        ])

        // Simulate server sending `.relogged` (code 41)
        if let serverSide = latestServerPeer.get() {
            try await serverSide.stream.write(Self.serverMessageWire(code: .relogged, payload: Data()), timeoutMs: 2000)
        }
        try await Self.waitUntil {
            await runtime.statuses.contains { $0.state == .error && $0.message == "Signed in from another computer" }
        }
        do {
            try await client.ensureConnected()
            XCTFail("Expected .unauthorized after relogged disconnect")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .unauthorized)
        }

        await client.stopAll()
    }

    func testManualInvalidPasswordThrowsUnauthorizedImmediately() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)
        let creds = await identity.setPersonalAccount(username: "manualuser", password: "bad")

        let transport = FakeSocketTransport(
            onListen: { port in FakeSocketListener(port: port) },
            onConnect: { _, _ in
                let (clientSide, serverSide) = PipeStream.makePair()
                Task {
                    let reader = PipeFrameReader(stream: serverSide)
                    _ = try await reader.nextServerFrame()
                    try await serverSide.write(Self.loginFailureWire(reason: "INVALIDPASS"), timeoutMs: 2000)
                    await serverSide.close()
                }
                return clientSide
            }
        )

        let client = SoulseekClient(transport: transport, identity: identity)
        await client.configure(context: FakeRuntimeContext(), config: SoulseekClient.Config(), shareEnabled: false)
        do {
            _ = try await client.reconnectWithCredentials(creds)
            XCTFail("Expected wrong username or password error")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .unauthorized)
            XCTAssertEqual(err.message, "Wrong username or password.")
        }
        await client.stopAll()
    }

    // MARK: - Search Widening & Quiet Collection

    func testSearchWidensOnUnmatchedTierAndStopsWhenTitleMatched() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)
        let sentQueries = LockedArray<String>()
        let listenerBox = LockedBox<FakeSocketListener?>(nil)

        let transport = FakeSocketTransport(
            onListen: { port in
                let l = FakeSocketListener(port: port)
                listenerBox.set(l)
                return l
            },
            onConnect: { _, _ in
                let (clientSide, serverSide) = PipeStream.makePair()
                Task {
                    let reader = PipeFrameReader(stream: serverSide)
                    _ = try await reader.nextServerFrame()
                    try await serverSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                    while let frame = try? await reader.nextServerFrame() {
                        if frame.code == ServerMessageCode.fileSearch.rawValue,
                           let token = frame.payload.readUInt32(at: 0),
                           let query = frame.payload.readString(at: 4)?.string {
                            let tier = sentQueries.transform { $0.append(query); return $0.count }
                            guard let listener = listenerBox.get() else { continue }
                            let (peerClient, peerRemote) = PipeStream.makePair()
                            listener.injectInbound(peerClient)
                            try await peerRemote.write(
                                MessageBuilder.peerInitMessage(username: "seeder\(tier)", connectionType: "P", token: 90 + UInt32(tier)),
                                timeoutMs: 2000
                            )
                            if tier == 1 {
                                // Tier 1 returns a non-matching title so tier 2 will also run.
                                let reply = MessageBuilder.searchReplyMessage(
                                    username: "seeder1",
                                    token: token,
                                    results: [("Music\\Other Song.flac", 2_000_000, "flac", [])],
                                    hasFreeSlots: true,
                                    uploadSpeed: 500_000,
                                    queueLength: 0
                                )
                                try await peerRemote.write(reply, timeoutMs: 2000)
                            } else {
                                // Tier 2 returns a matching FLAC + a locked file (filtered out) -> stops before tier 3.
                                let reply = MessageBuilder.searchReplyMessage(
                                    username: "seeder2",
                                    token: token,
                                    results: [
                                        ("Music\\Deep River Love.flac", 30_000_000, "flac", [(0, 1000), (1, 210)]),
                                    ],
                                    hasFreeSlots: true,
                                    uploadSpeed: 900_000,
                                    queueLength: 0
                                )
                                try await peerRemote.write(reply, timeoutMs: 2000)
                            }
                        }
                    }
                }
                return clientSide
            }
        )

        let client = SoulseekClient(transport: transport, identity: identity)
        var cfg = SoulseekClient.Config()
        cfg.listenPort = 2240
        await client.configure(context: FakeRuntimeContext(), config: cfg, shareEnabled: false)

        let partialBatches = LockedArray<Int>()
        let track = TrackRef(
            source: "spotify",
            sourceID: "tr1",
            title: "Deep River Love",
            artists: ["ArtistX"],
            album: "Night Album"
        )
        let candidates = try await client.searchTrack(
            track: track,
            policy: QualityPolicy(),
            searchWindowSeconds: 3,
            onPartialCandidates: { batch in
                partialBatches.append(batch.count)
            }
        )

        XCTAssertEqual(sentQueries.values.count, 2)
        XCTAssertEqual(sentQueries.values[0], "ArtistX Deep River Love")
        XCTAssertEqual(sentQueries.values[1], "Deep River Love Night Album")
        XCTAssertEqual(candidates.count, 2)
        XCTAssertFalse(partialBatches.values.isEmpty)
        await client.stopAll()
    }

    // MARK: - Download, Resume, Eviction, Errors

    func testDirectPeerConnectionCompletesWhenReverseDialDoesNotAnswer() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)
        let directHandshake = LockedBox(false)
        let transport = FakeSocketTransport(
            onListen: { FakeSocketListener(port: $0) },
            onConnect: { host, _ in
                let (clientSide, remoteSide) = PipeStream.makePair()
                Task {
                    let reader = PipeFrameReader(stream: remoteSide)
                    if host == "server.slsknet.org" {
                        _ = try await reader.nextServerFrame()
                        try await remoteSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                        while let frame = try? await reader.nextServerFrame() {
                            if frame.code == ServerMessageCode.getPeerAddress.rawValue {
                                try await remoteSide.write(
                                    Self.getPeerAddressWire(username: "direct-peer", ip: (127, 0, 0, 1), port: 4401),
                                    timeoutMs: 2000
                                )
                            }
                        }
                    } else {
                        _ = try await reader.nextPeerFrame(handshakeComplete: false)
                        directHandshake.set(true)
                        _ = try? await reader.nextPeerFrame(handshakeComplete: true)
                    }
                }
                return clientSide
            }
        )
        let client = SoulseekClient(transport: transport, identity: identity)
        try await client.ensureConnected()

        let completed = LockedBox(false)
        let connect = Task {
            _ = try await client.obtainPeerMessageSession(for: "direct-peer")
            completed.set(true)
        }
        do {
            try await Self.waitUntil(timeoutSeconds: 1.5) { completed.get() }
        } catch {
            XCTFail("The unanswered reverse dial blocked a successful direct handshake")
        }
        XCTAssertTrue(directHandshake.get())
        connect.cancel()
        await client.stopAll()
        _ = await connect.result
    }

    func testDownloadReportsQueuePositionAndResumesPart() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)
        let dlDir = dir.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)

        let fullPayload = Data("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)
        let existingPrefix = Data(fullPayload.prefix(10))
        let existingPart = dlDir.appendingPathComponent("Track.flac.part")
        try existingPrefix.write(to: existingPart)

        let listenerBox = LockedBox<FakeSocketListener?>(nil)
        let peerPConnectCount = LockedBox(0)
        let observedResumeOffset = LockedBox<UInt64?>(nil)

        let transport = FakeSocketTransport(
            onListen: { port in
                let l = FakeSocketListener(port: port)
                listenerBox.set(l)
                return l
            },
            onConnect: { host, port in
                let (clientSide, serverSide) = PipeStream.makePair()
                if host == "server.slsknet.org" {
                    Task {
                        let reader = PipeFrameReader(stream: serverSide)
                        _ = try await reader.nextServerFrame()
                        try await serverSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                        while let frame = try? await reader.nextServerFrame() {
                            if frame.code == ServerMessageCode.getPeerAddress.rawValue,
                               let peerName = frame.payload.readString(at: 0)?.string {
                                try await serverSide.write(
                                    Self.getPeerAddressWire(username: peerName, ip: (127, 0, 0, 1), port: 4401),
                                    timeoutMs: 2000
                                )
                            }
                        }
                    }
                    return clientSide
                }

                // Peer "P" outbound dial on 127.0.0.1:4401
                XCTAssertEqual(port, 4401)
                let attempt = peerPConnectCount.transform { $0 += 1; return $0 }
                Task {
                    let reader = PipeFrameReader(stream: serverSide)
                    let initFrame = try await reader.nextPeerFrame(handshakeComplete: false)
                    XCTAssertTrue(initFrame.isInit)
                    let qFrame = try await reader.nextPeerFrame(handshakeComplete: true)
                    XCTAssertEqual(qFrame.peerCode, UInt32(PeerMessageCode.queueDownload.rawValue))

                    if attempt == 1 {
                        // First peer connection responds with Queue position, then TransferRequest(.upload), then peer opens F stream.
                        try await serverSide.write(
                            MessageBuilder.placeInQueueResponseMessage(filename: "Music\\Track.flac", place: 2),
                            timeoutMs: 2000
                        )
                        try await serverSide.write(
                            MessageBuilder.transferRequestMessage(
                                direction: .upload,
                                token: 777,
                                filename: "Music\\Track.flac",
                                fileSize: UInt64(fullPayload.count)
                            ),
                            timeoutMs: 2000
                        )
                        let replyFrame = try await reader.nextPeerFrame(handshakeComplete: true)
                        XCTAssertEqual(replyFrame.peerCode, UInt32(PeerMessageCode.transferReply.rawValue))
                        let replyInfo = try XCTUnwrap(MessageParser.parseTransferReply(replyFrame.payload))
                        XCTAssertTrue(replyInfo.allowed)

                        // Peer opens inbound "F" connection to our listener.
                        guard let listener = listenerBox.get() else { return }
                        let (fileClient, fileRemote) = PipeStream.makePair()
                        listener.injectInbound(fileClient)
                        try await fileRemote.write(
                            MessageBuilder.peerInitMessage(username: "uploader1", connectionType: "F", token: 11),
                            timeoutMs: 2000
                        )
                        var initTokenData = Data()
                        initTokenData.appendUInt32(777)
                        try await fileRemote.write(initTokenData, timeoutMs: 2000)

                        let offsetData = try await fileRemote.readExact(count: 8, timeoutMs: 2000)
                        let offset = offsetData.readUInt64(at: 0) ?? 0
                        observedResumeOffset.set(offset)
                        try await fileRemote.write(Data(fullPayload.dropFirst(Int(offset))), timeoutMs: 2000)
                        await fileRemote.close()
                    }
                }
                return clientSide
            }
        )

        let client = SoulseekClient(transport: transport, identity: identity)
        await client.configure(context: FakeRuntimeContext(), config: SoulseekClient.Config(), shareEnabled: false)

        let tokenObj = SlskCandidateToken(user: "uploader1", file: "Music\\Track.flac", size: Int64(fullPayload.count))
        let tokenStr = String(data: try JSONEncoder().encode(tokenObj), encoding: .utf8)!
        let cand = Candidate(
            resolver: "soulseek",
            token: tokenStr,
            displayName: "uploader1: Music\\Track.flac",
            container: "flac"
        )
        let progressMessages = LockedArray<String>()
        let outputURL = try await client.downloadCandidate(candidate: cand, destinationDir: dlDir) { prog in
            if let msg = prog.message { progressMessages.append(msg) }
        }

        XCTAssertEqual(outputURL.path, existingPart.path)
        XCTAssertEqual(observedResumeOffset.get(), 10)
        XCTAssertEqual(try Data(contentsOf: outputURL), fullPayload)
        XCTAssertTrue(progressMessages.values.contains("Queued (position 2)"))
        XCTAssertTrue(progressMessages.values.contains("Downloading…"))
        await client.stopAll()
    }

    func testDownloadHandlesUploadDeniedAndUploadFailed() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)
        let dlDir = dir.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)

        enum PeerMode: Sendable { case denied, failed }
        let modeBox = LockedBox<PeerMode>(.denied)

        let transport = FakeSocketTransport(
            onListen: { port in FakeSocketListener(port: port) },
            onConnect: { host, _ in
                let (clientSide, serverSide) = PipeStream.makePair()
                if host == "server.slsknet.org" {
                    Task {
                        let reader = PipeFrameReader(stream: serverSide)
                        _ = try await reader.nextServerFrame()
                        try await serverSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                        while let frame = try? await reader.nextServerFrame() {
                            if frame.code == ServerMessageCode.getPeerAddress.rawValue,
                               let peerName = frame.payload.readString(at: 0)?.string {
                                try await serverSide.write(
                                    Self.getPeerAddressWire(username: peerName, ip: (127, 0, 0, 1), port: 4402),
                                    timeoutMs: 2000
                                )
                            }
                        }
                    }
                    return clientSide
                }
                Task {
                    let reader = PipeFrameReader(stream: serverSide)
                    _ = try await reader.nextPeerFrame(handshakeComplete: false)
                    while let frame = try? await reader.nextPeerFrame(handshakeComplete: true) {
                        if frame.peerCode == UInt32(PeerMessageCode.queueDownload.rawValue),
                           let file = MessageParser.parseQueueDownload(frame.payload) {
                            switch modeBox.get() {
                            case .denied:
                                try await serverSide.write(
                                    MessageBuilder.uploadDeniedMessage(filename: file, reason: "Queue full"),
                                    timeoutMs: 2000
                                )
                            case .failed:
                                try await serverSide.write(
                                    MessageBuilder.uploadFailedMessage(filename: file),
                                    timeoutMs: 2000
                                )
                            }
                        }
                    }
                }
                return clientSide
            }
        )

        let client = SoulseekClient(transport: transport, identity: identity)
        await client.configure(context: FakeRuntimeContext(), config: SoulseekClient.Config(), shareEnabled: false)

        let tokenObj = SlskCandidateToken(user: "peerA", file: "Music\\Denied.flac", size: 1000)
        let cand = Candidate(
            resolver: "soulseek",
            token: String(data: try JSONEncoder().encode(tokenObj), encoding: .utf8)!,
            displayName: "peerA",
            container: "flac"
        )

        do {
            _ = try await client.downloadCandidate(candidate: cand, destinationDir: dlDir) { _ in }
            XCTFail("Expected .notFound on UploadDenied")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .notFound)
            XCTAssertEqual(err.message, "Queue full")
        }

        modeBox.set(.failed)
        do {
            _ = try await client.downloadCandidate(candidate: cand, destinationDir: dlDir) { _ in }
            XCTFail("Expected .network on UploadFailed")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .network)
            XCTAssertEqual(err.message, "Upload failed on peer.")
        }

        await client.stopAll()
    }

    // MARK: - Shares & Upload Slots (`onIPod` sequential reads + queue draining)

    func testShareIndexPreservesDirectoryAndFileOrderOnTheWire() async {
        let transfers = TransferCoordinator()
        await transfers.setShareIndex(entries: [
            ShareIndexEntry(virtualPath: "Z/third.flac", realPath: "/unused", size: 30, bitrateKbps: nil, durationMs: nil),
            ShareIndexEntry(virtualPath: "single.flac", realPath: "/unused", size: 10, bitrateKbps: 320, durationMs: 1_999),
            ShareIndexEntry(virtualPath: "A/nested/first.flac", realPath: "/unused", size: -1, bitrateKbps: -1, durationMs: -1),
            ShareIndexEntry(virtualPath: "A/nested/second.flac", realPath: "/unused", size: 20, bitrateKbps: nil, durationMs: nil),
        ], uploadSlots: 1)

        let shares = await transfers.buildSharesReply(enabled: true)
        XCTAssertEqual(shares, MessageBuilder.sharesReplyMessage(files: [
            (directory: "A\\nested", files: [("first.flac", 0, 0, 0), ("second.flac", 20, nil, nil)]),
            (directory: "Music", files: [("single.flac", 10, 320, 1)]),
            (directory: "Z", files: [("third.flac", 30, nil, nil)]),
        ]))
        let counts = await transfers.shareCounts()
        XCTAssertEqual(counts.dirs, 3)
        XCTAssertEqual(counts.files, 4)

        let emptyReply = MessageBuilder.sharesReplyMessage(files: [])
        let disabled = await transfers.buildSharesReply(enabled: false)
        XCTAssertEqual(disabled, emptyReply)
        await transfers.stopSharing()
        let stopped = await transfers.buildSharesReply(enabled: true)
        XCTAssertEqual(stopped, emptyReply)
    }

    func testShareIndexAndUploadSlotQueueAndIPodStreaming() async throws {
        let dir = try makeTempDir()
        let identity = IdentityManager(dataDirectory: dir.appendingPathComponent("Data").path)

        let fileA = dir.appendingPathComponent("songA.flac")
        let fileB = dir.appendingPathComponent("songB.flac")
        let payloadA = Data(repeating: 0x41, count: 600_000) // > 2 * 256 KiB chunks to exercise serialized loop
        let payloadB = Data("short-song-B".utf8)
        try payloadA.write(to: fileA)
        try payloadB.write(to: fileB)

        let listenerBox = LockedBox<FakeSocketListener?>(nil)
        let gateOpen = AsyncGate()

        let peerFReceives = LockedArray<(token: UInt32, bytes: Data)>()
        let transport = FakeSocketTransport(
            onListen: { port in
                let l = FakeSocketListener(port: port)
                listenerBox.set(l)
                return l
            },
            onConnect: { host, port in
                let (clientSide, serverSide) = PipeStream.makePair()
                if host == "server.slsknet.org" {
                    Task {
                        let reader = PipeFrameReader(stream: serverSide)
                        _ = try await reader.nextServerFrame()
                        try await serverSide.write(Self.loginSuccessWire(), timeoutMs: 2000)
                        while let frame = try? await reader.nextServerFrame() {
                            if frame.code == ServerMessageCode.getPeerAddress.rawValue,
                               let peerName = frame.payload.readString(at: 0)?.string {
                                try await serverSide.write(
                                    Self.getPeerAddressWire(username: peerName, ip: (127, 0, 0, 1), port: 4403),
                                    timeoutMs: 2000
                                )
                            }
                        }
                    }
                    return clientSide
                }

                XCTAssertEqual(port, 4403)
                Task {
                    let initReader = PipeFrameReader(stream: serverSide)
                    let initFrame = try await initReader.nextPeerFrame(handshakeComplete: false)
                    let initInfo = try XCTUnwrap(MessageParser.parsePeerInit(initFrame.payload))
                    XCTAssertEqual(initInfo.connectionType, "F")
                    let tokenBytes = try await initReader.readExact(count: 4)
                    let token = tokenBytes.readUInt32(at: 0) ?? 0
                    var offsetData = Data()
                    offsetData.appendUInt64(0)
                    // Hold songA transfer open until songB's PlaceInQueue(1) has been verified!
                    await gateOpen.wait()
                    try await serverSide.write(offsetData, timeoutMs: 2000)
                    let acc = try await initReader.readToEnd()
                    peerFReceives.append((token, acc))
                }
                return clientSide
            }
        )

        let runtime = FakeRuntimeContext()
        let client = SoulseekClient(transport: transport, identity: identity)
        var cfg = SoulseekClient.Config()
        cfg.onIPod = true
        await client.configure(context: runtime, config: cfg, shareEnabled: true)

        try await client.setShareIndex(
            entries: [
                ShareIndexEntry(virtualPath: "Albums/songA.flac", realPath: fileA.path, size: Int64(payloadA.count), bitrateKbps: 1000, durationMs: 120_000),
                ShareIndexEntry(virtualPath: "Albums/songB.flac", realPath: fileB.path, size: Int64(payloadB.count), bitrateKbps: 320, durationMs: 90_000),
            ],
            uploadSlots: 1
        )
        let readyStatuses = await runtime.statuses
        XCTAssertTrue(readyStatuses.contains { $0.message == "Sharing your iPod: 2 files" })

        guard let listener = listenerBox.get() else {
            return XCTFail("Expected active listener")
        }

        // Leecher 1 asks for songA (occupies the single upload slot), then shares request
        let (leecher1Client, leecher1Remote) = PipeStream.makePair()
        let leecher1Reader = PipeFrameReader(stream: leecher1Remote)
        listener.injectInbound(leecher1Client)
        try await leecher1Remote.write(MessageBuilder.peerInitMessage(username: "leecher1", connectionType: "P", token: 101), timeoutMs: 2000)
        try await leecher1Remote.write(MessageBuilder.sharesRequestMessage(), timeoutMs: 2000)
        let sharesReplyFrame = try await leecher1Reader.nextPeerFrame(handshakeComplete: true)
        XCTAssertEqual(sharesReplyFrame.peerCode, UInt32(PeerMessageCode.sharesReply.rawValue))
        let parsedShares = try XCTUnwrap(MessageParser.parseSharesReply(try ZlibCodec.decompress(sharesReplyFrame.payload)))
        XCTAssertEqual(parsedShares.count, 2)

        try await leecher1Remote.write(MessageBuilder.queueDownloadMessage(filename: "Albums\\songA.flac"), timeoutMs: 2000)
        let reqAFrame = try await leecher1Reader.nextPeerFrame(handshakeComplete: true)
        XCTAssertEqual(reqAFrame.peerCode, UInt32(PeerMessageCode.transferRequest.rawValue))
        let reqA = try XCTUnwrap(MessageParser.parseTransferRequest(reqAFrame.payload))
        try await leecher1Remote.write(MessageBuilder.transferReplyMessage(token: reqA.token, allowed: true), timeoutMs: 2000)

        // Leecher 2 asks for songB while slot is busy -> queued at position 1!
        let (leecher2Client, leecher2Remote) = PipeStream.makePair()
        let leecher2Reader = PipeFrameReader(stream: leecher2Remote)
        listener.injectInbound(leecher2Client)
        try await leecher2Remote.write(MessageBuilder.peerInitMessage(username: "leecher2", connectionType: "P", token: 102), timeoutMs: 2000)
        try await leecher2Remote.write(MessageBuilder.queueDownloadMessage(filename: "Albums\\songB.flac"), timeoutMs: 2000)
        let queuedFrame = try await leecher2Reader.nextPeerFrame(handshakeComplete: true)
        XCTAssertEqual(queuedFrame.peerCode, UInt32(PeerMessageCode.placeInQueueReply.rawValue))
        let queuedInfo = try XCTUnwrap(MessageParser.parsePlaceInQueueResponse(queuedFrame.payload))
        XCTAssertEqual(queuedInfo.place, 1)

        // Release slot 1 transfer -> triggers upload of songA then drains songB from uploadQueue!
        await gateOpen.open()

        let reqBFrame = try await leecher2Reader.nextPeerFrame(handshakeComplete: true)
        XCTAssertEqual(reqBFrame.peerCode, UInt32(PeerMessageCode.transferRequest.rawValue))
        let reqB = try XCTUnwrap(MessageParser.parseTransferRequest(reqBFrame.payload))
        try await leecher2Remote.write(MessageBuilder.transferReplyMessage(token: reqB.token, allowed: true), timeoutMs: 2000)

        try await Self.waitUntil { peerFReceives.values.count == 2 }
        let recvA = try XCTUnwrap(peerFReceives.values.first(where: { $0.token == reqA.token }))
        let recvB = try XCTUnwrap(peerFReceives.values.first(where: { $0.token == reqB.token }))
        XCTAssertEqual(recvA.bytes, payloadA)
        XCTAssertEqual(recvB.bytes, payloadB)

        await client.stopAll()
    }

    // MARK: - Wire & Waiting Helpers

    private static func serverMessageWire(code: ServerMessageCode, payload: Data) -> Data {
        var body = Data()
        body.appendUInt32(code.rawValue)
        body.append(payload)
        return MessageBuilder.wrapMessage(body)
    }

    private static func loginSuccessWire() -> Data {
        var payload = Data()
        payload.appendBool(true)
        payload.appendString("Welcome")
        payload.appendUInt32(0x0100007F) // 127.0.0.1
        return serverMessageWire(code: .login, payload: payload)
    }

    private static func loginFailureWire(reason: String) -> Data {
        var payload = Data()
        payload.appendBool(false)
        payload.appendString(reason)
        return serverMessageWire(code: .login, payload: payload)
    }

    private static func getPeerAddressWire(username: String, ip: (UInt8, UInt8, UInt8, UInt8), port: UInt32) -> Data {
        var payload = Data()
        payload.appendString(username)
        // `formatLittleEndianIPv4` shifts byte 0 from bits 24..31 -> pass little-endian reversed bytes so (127,0,0,1) encodes cleanly:
        let rawIP = (UInt32(ip.0) << 24) | (UInt32(ip.1) << 16) | (UInt32(ip.2) << 8) | UInt32(ip.3)
        payload.appendUInt32(rawIP)
        payload.appendUInt32(port)
        return serverMessageWire(code: .getPeerAddress, payload: payload)
    }

    private static func waitUntil(timeoutSeconds: Double = 3.0, condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for async condition")
    }
}

// MARK: - In-Memory Socket Test Doubles

private actor PipeFrameReader {
    let stream: PipeStream
    private var buf = Data()

    init(stream: PipeStream) {
        self.stream = stream
    }

    func nextServerFrame() async throws -> MessageParser.ParsedFrame {
        while true {
            if let parsed = MessageParser.parseFrame(from: buf) {
                buf.removeFirst(parsed.consumed)
                return parsed.frame
            }
            buf.append(try await stream.read(maxBytes: 65536, timeoutMs: 3000))
        }
    }

    func nextPeerFrame(handshakeComplete: Bool) async throws -> (isInit: Bool, initCode: UInt8, peerCode: UInt32, payload: Data) {
        while true {
            if let frame = MessageParser.parseInitOrPeerFrame(from: buf, handshakeComplete: handshakeComplete) {
                buf.removeFirst(frame.consumed)
                return (frame.isInit, frame.initCode, frame.peerCode, frame.payload)
            }
            buf.append(try await stream.read(maxBytes: 65536, timeoutMs: 3000))
        }
    }

    func readExact(count: Int) async throws -> Data {
        while buf.count < count {
            buf.append(try await stream.read(maxBytes: 65536, timeoutMs: 3000))
        }
        let out = Data(buf.prefix(count))
        buf.removeFirst(count)
        return out
    }

    func readToEnd() async throws -> Data {
        var acc = buf
        buf.removeAll()
        while let chunk = try? await stream.read(maxBytes: 256 * 1024, timeoutMs: 2000), !chunk.isEmpty {
            acc.append(chunk)
        }
        return acc
    }
}

private final class FakeSocketTransport: SocketTransport, @unchecked Sendable {
    private let onListen: @Sendable (UInt16) throws -> any SocketListener
    private let onConnect: @Sendable (String, UInt16) async throws -> any SocketStream

    init(
        onListen: @escaping @Sendable (UInt16) throws -> any SocketListener,
        onConnect: @escaping @Sendable (String, UInt16) async throws -> any SocketStream
    ) {
        self.onListen = onListen
        self.onConnect = onConnect
    }

    func connect(host: String, port: UInt16, timeoutMs: Int32) async throws -> any SocketStream {
        try await onConnect(host, port)
    }

    func listen(port: UInt16) throws -> any SocketListener {
        try onListen(port)
    }
}

private final class FakeSocketListener: SocketListener, @unchecked Sendable {
    let port: UInt16
    private let lock = NSLock()
    private var queued: [any SocketStream] = []
    private var waiters: [CheckedContinuation<any SocketStream, Error>] = []
    private var closed = false

    init(port: UInt16) {
        self.port = port
    }

    func injectInbound(_ stream: any SocketStream) {
        let waiter: CheckedContinuation<any SocketStream, Error>? = lock.withLock {
            if closed { return nil }
            if !waiters.isEmpty {
                return waiters.removeFirst()
            }
            queued.append(stream)
            return nil
        }
        if let waiter {
            waiter.resume(returning: stream)
        }
    }

    func accept(timeoutMs: Int32) async throws -> any SocketStream {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                enum Decision { case stream(any SocketStream), error(Error), waited }
                let decision: Decision = lock.withLock {
                    if closed { return .error(SocketError.closed) }
                    if Task.isCancelled { return .error(SocketError.cancelled) }
                    if !queued.isEmpty { return .stream(queued.removeFirst()) }
                    waiters.append(cont)
                    return .waited
                }
                switch decision {
                case .stream(let s): cont.resume(returning: s)
                case .error(let e): cont.resume(throwing: e)
                case .waited: break
                }
            }
        } onCancel: {
            let pending = lock.withLock { () -> [CheckedContinuation<any SocketStream, Error>] in
                let all = waiters
                waiters.removeAll()
                return all
            }
            for w in pending { w.resume(throwing: SocketError.cancelled) }
        }
    }

    func close() async {
        let pending: [CheckedContinuation<any SocketStream, Error>] = lock.withLock {
            closed = true
            let all = waiters
            waiters.removeAll()
            queued.removeAll()
            return all
        }
        for w in pending { w.resume(throwing: SocketError.closed) }
    }
}

private final class PipeStream: SocketStream, @unchecked Sendable {
    private let lock = NSLock()
    private var readBuf = Data()
    private var closed = false
    private var readWaiters: [CheckedContinuation<Void, Error>] = []
    private weak var peer: PipeStream?

    static func makePair() -> (PipeStream, PipeStream) {
        let a = PipeStream()
        let b = PipeStream()
        a.peer = b
        b.peer = a
        return (a, b)
    }

    func read(maxBytes: Int, timeoutMs: Int32) async throws -> Data {
        while true {
            try Task.checkCancellation()
            if let immediate = lock.withLock({ () -> Result<Data, Error>? in
                if !readBuf.isEmpty {
                    let chunk = Data(readBuf.prefix(maxBytes))
                    readBuf.removeFirst(chunk.count)
                    return .success(chunk)
                }
                if closed { return .failure(SocketError.closed) }
                return nil
            }) {
                return try immediate.get()
            }

            try await waitReadable(timeoutMs: timeoutMs)
        }
    }

    func readExact(count: Int, timeoutMs: Int32) async throws -> Data {
        var acc = Data()
        while acc.count < count {
            let chunk = try await read(maxBytes: count - acc.count, timeoutMs: timeoutMs)
            acc.append(chunk)
        }
        return acc
    }

    func pushBack(_ data: Data) async {
        guard !data.isEmpty else { return }
        lock.withLock {
            readBuf.insert(contentsOf: data, at: 0)
        }
        wakeReaders()
    }

    func write(_ data: Data, timeoutMs: Int32) async throws {
        try Task.checkCancellation()
        guard let peer else { throw SocketError.closed }
        let ok = lock.withLock { !closed }
        guard ok else { throw SocketError.closed }
        peer.deliver(data)
    }

    func close() async {
        markClosed()
        peer?.markClosed()
    }

    private func deliver(_ data: Data) {
        guard !data.isEmpty else { return }
        let waiters: [CheckedContinuation<Void, Error>] = lock.withLock {
            guard !closed else { return [] }
            readBuf.append(data)
            let w = readWaiters
            readWaiters.removeAll()
            return w
        }
        for w in waiters { w.resume(returning: ()) }
    }

    private func markClosed() {
        let waiters: [CheckedContinuation<Void, Error>] = lock.withLock {
            closed = true
            let w = readWaiters
            readWaiters.removeAll()
            return w
        }
        for w in waiters { w.resume(throwing: SocketError.closed) }
    }

    private func wakeReaders() {
        let waiters: [CheckedContinuation<Void, Error>] = lock.withLock {
            let w = readWaiters
            readWaiters.removeAll()
            return w
        }
        for w in waiters { w.resume(returning: ()) }
    }

    private func waitReadable(timeoutMs: Int32) async throws {
        let token = UUID()
        let deadlineTask: Task<Void, Never>? = timeoutMs > 0 ? Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutMs) * 1_000_000)
            self?.failWaiters(error: SocketError.timeout)
        } : nil
        defer { deadlineTask?.cancel(); _ = token }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                enum Immediate { case ready, failed(Error), waited }
                let decision: Immediate = lock.withLock {
                    if !readBuf.isEmpty { return .ready }
                    if closed { return .failed(SocketError.closed) }
                    if Task.isCancelled { return .failed(SocketError.cancelled) }
                    readWaiters.append(cont)
                    return .waited
                }
                switch decision {
                case .ready: cont.resume(returning: ())
                case .failed(let e): cont.resume(throwing: e)
                case .waited: break
                }
            }
        } onCancel: {
            failWaiters(error: SocketError.cancelled)
        }
    }

    private func failWaiters(error: Error) {
        let waiters: [CheckedContinuation<Void, Error>] = lock.withLock {
            let w = readWaiters
            readWaiters.removeAll()
            return w
        }
        for w in waiters { w.resume(throwing: error) }
    }
}

private actor FakeRuntimeContext: PluginRuntimeContext {
    var statuses: [(state: PluginRuntimeState, message: String?)] = []
    var logs: [(PluginLogLevel, String)] = []

    func log(_ level: PluginLogLevel, _ message: String) async {
        logs.append((level, message))
    }

    func reportStatus(_ state: PluginRuntimeState, message: String?) async {
        statuses.append((state, message))
    }

    func reportAccountStatus(_ status: PluginAccountStatus) async {}
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for w in pending { w.resume(returning: ()) }
    }
}

private final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.withLock { value } }
    func set(_ newValue: T) { lock.withLock { value = newValue } }
    func transform<R>(_ body: (inout T) -> R) -> R { lock.withLock { body(&value) } }
}

private final class LockedArray<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []
    var values: [T] { lock.withLock { storage } }
    func append(_ element: T) { lock.withLock { storage.append(element) } }
    func transform<R>(_ body: (inout [T]) -> R) -> R { lock.withLock { body(&storage) } }
}

private final class LockedSet<T: Hashable & Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let storage: Set<T>
    init(_ storage: Set<T>) { self.storage = storage }
    func contains(_ member: T) -> Bool { lock.withLock { storage.contains(member) } }
}
