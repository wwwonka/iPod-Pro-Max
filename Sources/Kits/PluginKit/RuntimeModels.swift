import Foundation

/// Capabilities a plug-in can declare in `plugin.json` and implement in `PluginMain`.
public enum PluginRole: String, Codable, Sendable, CaseIterable, Hashable {
    case playlistSource
    case resolver
    case downloader
    case share
    case metadataProvider
    case lyricsProvider

    public var badgeLabel: String {
        switch self {
        case .playlistSource: "Playlists"
        case .resolver: "Search"
        case .downloader: "Download"
        case .share: "Sharing"
        case .metadataProvider: "Metadata"
        case .lyricsProvider: "Lyrics"
        }
    }
}

public struct PluginHostInfo: Codable, Sendable, Equatable {
    public var os: String
    public var arch: String
    public var appVersion: String
    public var onIPod: Bool

    public init(os: String, arch: String, appVersion: String, onIPod: Bool) {
        self.os = os
        self.arch = arch
        self.appVersion = appVersion
        self.onIPod = onIPod
    }

    public static func current(appVersion: String = "0.1", onIPod: Bool = false) -> PluginHostInfo {
        #if os(macOS)
        let os = "macos"
        #elseif os(Windows)
        let os = "windows"
        #else
        let os = "linux"
        #endif
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return PluginHostInfo(os: os, arch: arch, appVersion: appVersion, onIPod: onIPod)
    }
}

public struct PluginPaths: Codable, Sendable, Equatable {
    public var data: String
    public var cache: String
    public var temp: String
    public var ffmpeg: String?

    public init(data: String, cache: String, temp: String, ffmpeg: String? = nil) {
        self.data = data
        self.cache = cache
        self.temp = temp
        self.ffmpeg = ffmpeg
    }
}

public struct PluginInitializeParams: Codable, Sendable, Equatable {
    public var apiVersion: Int
    public var host: PluginHostInfo
    public var paths: PluginPaths
    public var settings: [String: JSONValue]
    public var config: [String: JSONValue]

    public init(
        apiVersion: Int = 1,
        host: PluginHostInfo,
        paths: PluginPaths,
        settings: [String: JSONValue] = [:],
        config: [String: JSONValue] = [:]
    ) {
        self.apiVersion = apiVersion
        self.host = host
        self.paths = paths
        self.settings = settings
        self.config = config
    }
}

public struct PluginInitializeResult: Codable, Sendable, Equatable {
    public var roles: [String]
    public var version: String

    public init(roles: [String], version: String) {
        self.roles = roles
        self.version = version
    }
}

public struct PluginProgress: Codable, Sendable, Equatable {
    public var requestID: String
    public var done: Double
    public var total: Double?
    public var message: String?

    public init(requestID: String = "", done: Double, total: Double? = nil, message: String? = nil) {
        self.requestID = requestID
        self.done = done
        self.total = total
        self.message = message
    }
}

public enum PluginLogLevel: String, Codable, Sendable {
    case debug, info, warning, error
}

public struct PluginLogMessage: Codable, Sendable, Equatable {
    public var level: PluginLogLevel
    public var message: String

    public init(level: PluginLogLevel, message: String) {
        self.level = level
        self.message = message
    }
}

public enum PluginRuntimeState: String, Codable, Sendable {
    case connecting, ready, error
}

public struct PluginStatusUpdate: Codable, Sendable, Equatable {
    public var state: PluginRuntimeState
    public var message: String?

    public init(state: PluginRuntimeState, message: String? = nil) {
        self.state = state
        self.message = message
    }
}

public struct PluginAccountStatus: Codable, Sendable, Equatable {
    public var status: String
    public var displayName: String?
    public var openURL: String?
    public var message: String?

    public init(status: String, displayName: String? = nil, openURL: String? = nil, message: String? = nil) {
        self.status = status
        self.displayName = displayName
        self.openURL = openURL
        self.message = message
    }
}

public struct PluginActionResult: Codable, Sendable, Equatable {
    public var message: String?

    public init(message: String? = nil) {
        self.message = message
    }
}
