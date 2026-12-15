import Foundation

public enum PluginErrorCode: String, Codable, Sendable, Equatable {
    case cancelled
    case notFound
    case unauthorized
    case rateLimited
    case network
    case apiChanged
    case unsupported
    case wrongResolver
    case `internal`
    case startTimeout
    case pluginCrashed
    case launchFailed
    case messageTooLarge
}

public struct PluginError: LocalizedError, Codable, Sendable, Equatable {
    public var code: PluginErrorCode
    public var message: String
    public var retryAfterSeconds: Int?

    public init(code: PluginErrorCode, message: String, retryAfterSeconds: Int? = nil) {
        self.code = code
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
    }

    public var errorDescription: String? { message }
}
