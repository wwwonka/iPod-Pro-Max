import Foundation

public enum PluginPlatform: String, Sendable {
    case macos
    case windowsX64 = "windows-x64"
    case windowsARM64 = "windows-arm64"
    case linuxX86_64 = "linux-x86_64"
    case linuxAarch64 = "linux-aarch64"

    public static var current: PluginPlatform {
        #if os(macOS)
        return .macos
        #elseif os(Windows)
        #if arch(arm64)
        return .windowsARM64
        #else
        return .windowsX64
        #endif
        #else
        #if arch(arm64)
        return .linuxAarch64
        #else
        return .linuxX86_64
        #endif
        #endif
    }

    public static var osDisplayName: String {
        #if os(macOS)
        return "macOS"
        #elseif os(Windows)
        return "Windows"
        #else
        return "Linux"
        #endif
    }

    /// Keys to look up in `manifest.executable` in preference order.
    public var executableKeys: [String] {
        switch self {
        case .macos: ["macos"]
        case .windowsX64: ["windows-x64"]
        case .windowsARM64: ["windows-arm64", "windows-x64"]
        case .linuxX86_64: ["linux-x86_64"]
        case .linuxAarch64: ["linux-aarch64"]
        }
    }
}

public enum ManifestValidationError: LocalizedError, Equatable {
    case unreadable(String)
    case missingField(String)
    case invalidField(String, String)
    case folderNameMismatch
    case unsupportedAPIVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let msg): "plugin.json: \(msg)"
        case .missingField(let field): "plugin.json: missing field '\(field)'"
        case .invalidField(let field, let reason): "plugin.json: invalid '\(field)' (\(reason))"
        case .folderNameMismatch: "Folder name doesn't match plug-in id"
        case .unsupportedAPIVersion(let v): "plugin.json: unsupported apiVersion \(v) (app supports \(PluginContract.supportedAPIVersion))"
        }
    }
}

public struct ValidatedManifest: Sendable, Equatable {
    public var manifest: PluginManifest
    public var warnings: [String]
    public var executableRelativePath: String?

    public init(manifest: PluginManifest, warnings: [String], executableRelativePath: String?) {
        self.manifest = manifest
        self.warnings = warnings
        self.executableRelativePath = executableRelativePath
    }
}

public enum ManifestValidator {
    private static let requiredFields = ["id", "name", "version", "apiVersion", "description", "roles", "executable"]

    public static func loadAndValidate(
        from manifestURL: URL,
        expectedFolderName: String? = nil,
        platform: PluginPlatform = .current
    ) throws -> ValidatedManifest {
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw ManifestValidationError.unreadable(error.localizedDescription)
        }
        return try validate(data: data, expectedFolderName: expectedFolderName, platform: platform)
    }

    public static func validate(
        data: Data,
        expectedFolderName: String? = nil,
        platform: PluginPlatform = .current
    ) throws -> ValidatedManifest {
        let rawObj: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ManifestValidationError.unreadable("root must be a JSON object")
            }
            rawObj = parsed
        } catch let e as ManifestValidationError {
            throw e
        } catch {
            throw ManifestValidationError.unreadable("invalid JSON (\(error.localizedDescription))")
        }

        for field in requiredFields where rawObj[field] == nil {
            throw ManifestValidationError.missingField(field)
        }

        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch let DecodingError.keyNotFound(key, _) {
            throw ManifestValidationError.missingField(key.stringValue)
        } catch let DecodingError.typeMismatch(_, ctx) {
            let field = ctx.codingPath.first?.stringValue ?? "manifest"
            throw ManifestValidationError.invalidField(field, ctx.debugDescription)
        } catch {
            throw ManifestValidationError.unreadable(error.localizedDescription)
        }

        guard isValidID(manifest.id) else {
            throw ManifestValidationError.invalidField("id", "must contain only lowercase letters, digits and hyphens")
        }
        if let expectedFolderName, manifest.id != expectedFolderName {
            throw ManifestValidationError.folderNameMismatch
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestValidationError.invalidField("name", "must not be empty")
        }
        guard !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestValidationError.invalidField("version", "must not be empty")
        }
        guard manifest.apiVersion >= 1, manifest.apiVersion <= PluginContract.supportedAPIVersion else {
            throw ManifestValidationError.unsupportedAPIVersion(manifest.apiVersion)
        }
        guard !manifest.roles.isEmpty else {
            throw ManifestValidationError.invalidField("roles", "must contain at least one role")
        }

        var warnings: [String] = []
        for unknown in manifest.unknownRoles {
            warnings.append("Unknown role '\(unknown)' ignored.")
        }

        // Validate urlPatterns compile cleanly if present
        for pattern in manifest.urlPatterns ?? [] {
            do {
                _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            } catch {
                throw ManifestValidationError.invalidField("urlPatterns", "invalid regex '\(pattern)'")
            }
        }

        // Validate ADR-008 fields if present
        if let account = manifest.account {
            guard isValidID(account.id) else {
                throw ManifestValidationError.invalidField("account", "account id must contain only lowercase letters, digits and hyphens")
            }
        }
        if let borrowed = manifest.borrowsAccount {
            let setting = manifest.settings?.first { $0.key == borrowed.setting }
            guard isValidID(borrowed.id), setting?.type == .bool, setting?.defaultValue?.boolValue != true else {
                throw ManifestValidationError.invalidField("borrowsAccount", "needs an account id and the key of a bool setting that is off by default")
            }
        }
        if let provides = manifest.provides {
            for cap in provides where cap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ManifestValidationError.invalidField("provides", "capabilities must not be empty")
            }
        }
        if let hosts = manifest.hosts {
            for host in hosts {
                let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.contains(where: \.isWhitespace) {
                    throw ManifestValidationError.invalidField("hosts", "invalid host '\(host)'")
                }
            }
        }

        // Validate settings keys are unique
        if let settings = manifest.settings {
            var seenKeys = Set<String>()
            for s in settings {
                guard !s.key.isEmpty else {
                    throw ManifestValidationError.invalidField("settings", "setting key must not be empty")
                }
                guard seenKeys.insert(s.key).inserted else {
                    throw ManifestValidationError.invalidField("settings", "duplicate setting key '\(s.key)'")
                }
            }
        }

        let executablePath = platform.executableKeys.compactMap { key -> String? in
            guard let path = manifest.executable[key], !path.isEmpty else { return nil }
            return path
        }.first

        return ValidatedManifest(
            manifest: manifest,
            warnings: warnings,
            executableRelativePath: executablePath
        )
    }

    public static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "-"
        }
    }

    /// Compares semantic versions (`1.2.3`). Returns `.orderedAscending` when `lhs < rhs`.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return lhs.compare(rhs, options: .numeric)
    }
}
