import Foundation

// MARK: - Per-Plugin Settings & Secrets Store

public struct PluginSettingsStore: Sendable {
    public let pluginID: String
    public let settingsURL: URL
    public let secretsURL: URL
    public let dataDirURL: URL

    public init(persistentDataDir: URL, pluginID: String) {
        self.pluginID = pluginID
        let pluginDataRoot = persistentDataDir
            .appendingPathComponent("Plug-ins", isDirectory: true)
            .appendingPathComponent(pluginID, isDirectory: true)
        self.settingsURL = pluginDataRoot.appendingPathComponent("settings.json")
        self.secretsURL = pluginDataRoot.appendingPathComponent("secrets.json")
        self.dataDirURL = pluginDataRoot.appendingPathComponent("Data", isDirectory: true)
    }

    public func loadSettingsDict() -> [String: JSONValue] {
        SafeStorage.readWithBackup([String: JSONValue].self, from: settingsURL) ?? [:]
    }

    public func saveSettingsDict(_ dict: [String: JSONValue]) throws {
        try SafeStorage.writeWithBackup(dict, to: settingsURL)
    }

    public func loadSecretsDict() -> [String: JSONValue] {
        SafeStorage.readWithBackup([String: JSONValue].self, from: secretsURL) ?? [:]
    }

    public func saveSecretsDict(_ dict: [String: JSONValue]) throws {
        try SafeStorage.writeWithBackup(dict, to: secretsURL)
    }

    public var hasAccountSecrets: Bool {
        let secrets = loadSecretsDict()
        return secrets.keys.contains {
            $0.hasPrefix("_account") || $0 == "token" || $0 == "password" || $0 == "username" || $0 == "sp_dc" || $0 == "cookie"
        }
    }

    public func cachedAccountDisplayName() -> String? {
        loadSettingsDict()["_accountDisplayName"]?.stringValue
    }

    public func setCachedAccountDisplayName(_ name: String?) throws {
        var dict = loadSettingsDict()
        if let name, !name.isEmpty {
            dict["_accountDisplayName"] = .string(name)
        } else {
            dict.removeValue(forKey: "_accountDisplayName")
        }
        try saveSettingsDict(dict)
    }

    public func clearAccountSecrets() throws {
        var secrets = loadSecretsDict()
        for key in secrets.keys where key.hasPrefix("_account") || key == "password" || key == "token" || key == "username" || key == "sp_dc" || key == "cookie" || key == "authUser" || key == "delegatedSessionID" || key == "displayName" || key == "clientToken" {
            secrets.removeValue(forKey: key)
        }
        try saveSecretsDict(secrets)
        try setCachedAccountDisplayName(nil)
    }

    /// Resolves effective settings to send to the plug-in (matching manifest types, falling back
    /// to defaults on type mismatch or missing folder, and omitting keys removed from the manifest).
    public func resolvedSettings(
        for manifest: PluginManifest,
        folderOverrides: [String: String],
        onWarning: ((String) -> Void)? = nil
    ) -> [String: JSONValue] {
        let storedSettings = loadSettingsDict()
        let storedSecrets = loadSecretsDict()
        var resolved: [String: JSONValue] = [:]

        for def in manifest.settings ?? [] {
            guard !def.isDisplayOnly else { continue }
            if def.isFolder {
                let path = resolveFolderValue(def: def, override: folderOverrides[def.key])
                if let path { resolved[def.key] = .string(path) }
                continue
            }
            let raw = def.isSecret ? storedSecrets[def.key] : storedSettings[def.key]
            if let raw {
                if let coerced = validateValue(raw, for: def) {
                    resolved[def.key] = coerced
                } else {
                    onWarning?("Setting '\(def.key)' in \(def.isSecret ? "secrets.json" : "settings.json") has unexpected type; using default.")
                    if let fallback = defaultValue(for: def) {
                        resolved[def.key] = fallback
                    }
                }
            } else if let fallback = defaultValue(for: def) {
                resolved[def.key] = fallback
            }
        }
        return resolved
    }

    public func resolveFolderValue(def: PluginSettingDefinition, override: String?) -> String? {
        if let override, !override.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: override, isDirectory: &isDir), isDir.boolValue {
                return override
            }
            // Missing folder on this host -> fall back to default
        }
        if let defStr = def.defaultValue?.stringValue {
            if defStr == "downloads" {
                return SafeStorage.defaultDownloadsFolder().path
            }
            return defStr
        }
        return nil
    }

    public func defaultValue(for def: PluginSettingDefinition) -> JSONValue? {
        if let defVal = def.defaultValue {
            return validateValue(defVal, for: def) ?? defVal
        }
        switch def.type {
        case .bool: return .bool(false)
        case .string, .secret: return .string("")
        case .int: return .int(def.min ?? 0)
        case .enum: return def.options?.first.map { .string($0.value) }
        case .orderedList: return .array((def.options ?? []).map { .string($0.value) })
        case .folder: return def.defaultValue
        case .account, .action, .note: return nil
        }
    }

    public func validateValue(_ value: JSONValue, for def: PluginSettingDefinition) -> JSONValue? {
        switch def.type {
        case .bool:
            return value.boolValue.map { .bool($0) }
        case .string, .secret:
            return value.stringValue.map { .string($0) }
        case .int:
            guard let i = value.intValue else { return nil }
            let lo = def.min ?? Int.min
            let hi = def.max ?? Int.max
            return .int(min(max(i, lo), hi))
        case .enum:
            guard let s = value.stringValue else { return nil }
            if let options = def.options, !options.isEmpty, !options.contains(where: { $0.value == s }) {
                return nil
            }
            return .string(s)
        case .orderedList:
            guard let arr = value.stringArrayValue else { return nil }
            if let options = def.options, !options.isEmpty {
                let allowed = Set(options.map(\.value))
                var merged = arr.filter { allowed.contains($0) }
                for opt in options where !merged.contains(opt.value) {
                    merged.append(opt.value)
                }
                return .array(merged.map { .string($0) })
            }
            return .array(arr.map { .string($0) })
        case .folder:
            return value.stringValue.map { .string($0) }
        case .account, .action, .note:
            return nil
        }
    }

    public func isVisible(_ def: PluginSettingDefinition, values: [String: JSONValue]) -> Bool {
        guard let cond = def.visibleIf else { return true }
        return values[cond.key] == cond.equals
    }

    func settingsForRuntime(
        manifest: PluginManifest,
        folderOverrides: [String: String],
        accountStore: AccountStore,
        onWarning: @escaping (String) -> Void
    ) -> [String: JSONValue] {
        var settings = resolvedSettings(for: manifest, folderOverrides: folderOverrides, onWarning: onWarning)
        if let borrowed = manifest.borrowsAccount, settings[borrowed.setting]?.boolValue == true,
           let credentials = accountStore.load(accountID: borrowed.id)?.credentials {
            settings[PluginContract.borrowedAccountKey] = .object(credentials.mapValues { .string($0) })
        }
        return settings
    }

}
