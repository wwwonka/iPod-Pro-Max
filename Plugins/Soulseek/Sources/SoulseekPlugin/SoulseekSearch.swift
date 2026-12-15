import Foundation
import PluginKit

/// Tracks replies by request token while searches widen through the query tiers.
actor SoulseekSearch {
    private var collectors: [UInt32: SearchCollector] = [:]

    func search(
        track: TrackRef,
        searchWindowSeconds: Int,
        serverStream: @Sendable () async -> (any SocketStream)?,
        onPartialCandidates: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        let queries = SearchQueryBuilder.queries(for: track)
        var allCandidates: [Candidate] = []
        var seenTokens = Set<String>()

        for (tierIdx, query) in queries.enumerated() {
            try Task.checkCancellation()
            let batch = try await runSingleSearch(
                query: query,
                windowSeconds: searchWindowSeconds,
                serverStream: serverStream,
                onPartial: onPartialCandidates
            )
            for c in batch where seenTokens.insert(c.token).inserted {
                allCandidates.append(c)
            }
            // Stop widening as soon as this tier returned usable audio matches with title coverage
            if !batch.isEmpty && (tierIdx == queries.count - 1 || hasLikelyTitleMatch(in: batch, title: track.title)) {
                break
            }
        }

        return allCandidates
    }

    private func runSingleSearch(
        query: String,
        windowSeconds: Int,
        serverStream: @Sendable () async -> (any SocketStream)?,
        onPartial: @escaping @Sendable ([Candidate]) async -> Void
    ) async throws -> [Candidate] {
        let token = UInt32.random(in: 1...UInt32.max - 1)
        let collector = SearchCollector(maxAudioCount: 500, maxRawResponses: 2000)
        collectors[token] = collector
        defer { collectors.removeValue(forKey: token) }

        guard let stream = await serverStream() else {
            throw PluginError(code: .network, message: "Not connected to Soulseek")
        }
        try await stream.write(MessageBuilder.fileSearchMessage(token: token, query: query), timeoutMs: 8_000)

        let hardCeilingMs = max(3, min(20, windowSeconds)) * 1000
        let minWaitMs = min(2800, hardCeilingMs)
        let quietWaitMs = 2000

        let start = Date()
        var lastCount = 0
        var lastNewAt = start
        var emittedCount = 0

        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
            try Task.checkCancellation()

            let snapshot = await collector.snapshot()
            let now = Date()
            if snapshot.count > lastCount {
                lastCount = snapshot.count
                lastNewAt = now
                if snapshot.count > emittedCount {
                    let delta = Array(snapshot[emittedCount...])
                    emittedCount = snapshot.count
                    await onPartial(delta)
                }
            }

            let elapsedMs = Int(now.timeIntervalSince(start) * 1000)
            let quietMs = Int(now.timeIntervalSince(lastNewAt) * 1000)
            if elapsedMs >= hardCeilingMs { break }
            if elapsedMs >= minWaitMs && lastCount > 0 && quietMs >= quietWaitMs { break }
            if await collector.reachedCap() { break }
        }

        try Task.checkCancellation()
        return await collector.snapshot()
    }

    func receive(_ reply: MessageParser.SearchReplyInfo) async {
        guard let collector = collectors[reply.token] else { return }
        await collector.append(reply)
    }

    private func hasLikelyTitleMatch(in candidates: [Candidate], title: String) -> Bool {
        let words = SearchQueryBuilder.cleanTerm(title).lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { $0.count >= 3 && $0 != "the" && $0 != "and" }
        guard !words.isEmpty else { return !candidates.isEmpty }
        return candidates.contains { c in
            let corpus = (c.displayName + " " + (c.title ?? "")).lowercased()
            return words.allSatisfy { corpus.contains($0) }
        }
    }
}

private actor SearchCollector {
    private let maxAudioCount: Int
    private let maxRawResponses: Int
    private var rawResponseCount = 0
    private var candidates: [Candidate] = []

    init(maxAudioCount: Int, maxRawResponses: Int) {
        self.maxAudioCount = maxAudioCount
        self.maxRawResponses = maxRawResponses
    }

    func reachedCap() -> Bool {
        rawResponseCount >= maxRawResponses || candidates.count >= maxAudioCount
    }

    func append(_ reply: MessageParser.SearchReplyInfo) {
        guard !reachedCap() else { return }
        rawResponseCount += 1
        for file in reply.files {
            if candidates.count >= maxAudioCount { break }
            if let cand = SearchQueryBuilder.makeCandidate(
                username: reply.username,
                file: file,
                freeSlots: reply.freeSlots,
                uploadSpeed: reply.uploadSpeed,
                queueLength: reply.queueLength
            ) {
                candidates.append(cand)
            }
        }
    }

    func snapshot() -> [Candidate] { candidates }
}
