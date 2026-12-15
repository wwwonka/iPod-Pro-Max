import Foundation

/// Encodes host requests, matches responses and routes request-scoped notifications.
struct PluginRPCConversation {
    struct Request {
        let id: JsonRpcID
        let line: Data
    }

    private struct PendingRequest {
        var continuation: CheckedContinuation<JSONValue, Error>
        var onProgress: (@Sendable (PluginProgress) async -> Void)?
        var onPartialCandidates: (@Sendable ([Candidate]) async -> Void)?
    }

    private var pending: [String: PendingRequest] = [:]
    private var nextRequestID = 1
    private var lastProgressPublish: [String: UInt64] = [:]
    private let onLogLine: (@Sendable (PluginLogEntry) -> Void)?
    var loggingEnabled = false

    init(onLogLine: (@Sendable (PluginLogEntry) -> Void)?) {
        self.onLogLine = onLogLine
    }

    mutating func prepareRequest(method: String, params: JSONValue) throws -> Request {
        let id = JsonRpcID.int(nextRequestID)
        nextRequestID += 1
        let line = try encode(JsonRpcEnvelope(id: id, method: method, params: params), method: method)
        return Request(id: id, line: line)
    }

    func encodeNotification(method: String, params: JSONValue) throws -> Data {
        try encode(JsonRpcEnvelope(method: method, params: params), method: method)
    }

    mutating func start(
        _ request: Request,
        continuation: CheckedContinuation<JSONValue, Error>,
        onProgress: (@Sendable (PluginProgress) async -> Void)?,
        onPartialCandidates: (@Sendable ([Candidate]) async -> Void)?,
        write: (Data) throws -> Void
    ) {
        pending[request.id.stringKey] = PendingRequest(
            continuation: continuation,
            onProgress: onProgress,
            onPartialCandidates: onPartialCandidates
        )
        do {
            try write(request.line)
        } catch {
            fail(request.id, with: PluginError(code: .network, message: error.localizedDescription))
        }
    }

    func isPending(_ id: JsonRpcID) -> Bool {
        pending[id.stringKey] != nil
    }

    mutating func fail(_ id: JsonRpcID, with error: PluginError) {
        pending.removeValue(forKey: id.stringKey)?.continuation.resume(throwing: error)
    }

    mutating func failAll(with error: PluginError) {
        let requests = pending.values
        pending.removeAll()
        lastProgressPublish.removeAll()
        for request in requests {
            request.continuation.resume(throwing: error)
        }
    }

    mutating func receive(_ lineData: Data) -> (method: String, params: JSONValue?)? {
        let rawLine = String(decoding: lineData, as: UTF8.self)
        guard let envelope = try? JsonRpcCodec.decoder.decode(JsonRpcEnvelope.self, from: lineData) else {
            log(.log, "[warning] non-JSON line on stdout: \(rawLine)")
            return nil
        }
        if loggingEnabled {
            log(.rpc, "← \(rawLine)")
        }

        if let id = envelope.id {
            resolve(id: id, envelope: envelope)
            return nil
        }
        return envelope.method.map { ($0, envelope.params) }
    }

    mutating func progressObserver(for progress: PluginProgress) -> (@Sendable (PluginProgress) async -> Void)? {
        guard let observer = pending[progress.requestID]?.onProgress else { return nil }
        let now = DispatchTime.now().uptimeNanoseconds
        let last = lastProgressPublish[progress.requestID] ?? 0
        let isDone = progress.total.map { progress.done >= $0 } ?? false
        guard isDone || last == 0 || (now &- last) >= 500_000_000 else { return nil }
        lastProgressPublish[progress.requestID] = now
        return observer
    }

    func candidatesObserver(for requestID: String) -> (@Sendable ([Candidate]) async -> Void)? {
        pending[requestID]?.onPartialCandidates
    }

    private mutating func resolve(id: JsonRpcID, envelope: JsonRpcEnvelope) {
        let key = id.stringKey
        guard let request = pending.removeValue(forKey: key) else { return }
        lastProgressPublish.removeValue(forKey: key)
        if let error = envelope.error {
            let code = error.data.flatMap { PluginErrorCode(rawValue: $0.code) } ?? .internal
            request.continuation.resume(
                throwing: PluginError(
                    code: code,
                    message: error.message,
                    retryAfterSeconds: error.data?.retryAfterSeconds
                )
            )
        } else {
            request.continuation.resume(returning: envelope.result ?? .object([:]))
        }
    }

    private func encode(_ envelope: JsonRpcEnvelope, method: String) throws -> Data {
        let line = try JsonRpcCodec.encodeLine(envelope)
        if loggingEnabled {
            let text: String
            switch method {
            case "initialize", "settings/changed", "account/login":
                text = "\(method) (contents hidden)"
            default:
                text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .newlines)
            }
            log(.rpc, "→ \(text)")
        }
        return line
    }

    private func log(_ kind: PluginLogEntry.Kind, _ message: String) {
        onLogLine?(PluginLogEntry(kind: kind, text: message))
    }
}
