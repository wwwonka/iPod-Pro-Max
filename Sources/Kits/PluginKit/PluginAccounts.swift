import Foundation

// MARK: - Shared Accounts (ADR-008)

public struct StoredAccountRecord: Codable, Sendable, Equatable {
    public var accountID: String
    public var displayName: String?
    public var credentials: [String: String]
    public var updatedAt: Date

    public init(
        accountID: String,
        displayName: String? = nil,
        credentials: [String: String] = [:],
        updatedAt: Date = Date()
    ) {
        self.accountID = accountID
        self.displayName = displayName
        self.credentials = credentials
        self.updatedAt = updatedAt
    }

    public var hasCredentials: Bool {
        credentials.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

public struct AccountStore: Sendable {
    public let accountsDirURL: URL

    public init(persistentDataDir: URL) {
        self.accountsDirURL = persistentDataDir.appendingPathComponent("Accounts", isDirectory: true)
    }

    public func url(for accountID: String) -> URL {
        accountsDirURL.appendingPathComponent("\(accountID).json")
    }

    public func load(accountID: String) -> StoredAccountRecord? {
        SafeStorage.readWithBackup(StoredAccountRecord.self, from: url(for: accountID))
    }

    public func save(_ record: StoredAccountRecord) throws {
        try SafeStorage.writeWithBackup(record, to: url(for: record.accountID))
    }

    public func clear(accountID: String) throws {
        let fm = FileManager.default
        let primary = url(for: accountID)
        let backup = primary.deletingLastPathComponent().appendingPathComponent(primary.lastPathComponent + ".bak")
        if fm.fileExists(atPath: primary.path) {
            try fm.removeItem(at: primary)
        }
        if fm.fileExists(atPath: backup.path) {
            try fm.removeItem(at: backup)
        }
    }
}

public struct DiscoveredAccount: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var method: PluginAccountMethod
    public var label: String?
    public var help: String?
    public var oauth: Bool
    public var fields: [PluginAccountField]
    public var sections: [AppSection]
    public var serviceNames: [String]
    public var hosts: [String]
    public var pluginIDs: [String]
    public var primaryPluginID: String
    public var badgeSVG: ParsedSVGBadge?
    public var hasCommunityPlugin: Bool
    public var isUnpacked: Bool
    public var isAvailable: Bool

    public init(
        id: String,
        name: String,
        method: PluginAccountMethod,
        label: String? = nil,
        help: String? = nil,
        oauth: Bool = false,
        fields: [PluginAccountField] = [],
        sections: [AppSection] = [],
        serviceNames: [String] = [],
        hosts: [String] = [],
        pluginIDs: [String] = [],
        primaryPluginID: String,
        badgeSVG: ParsedSVGBadge? = nil,
        hasCommunityPlugin: Bool = false,
        isUnpacked: Bool = false,
        isAvailable: Bool = true
    ) {
        self.id = id
        self.name = name
        self.method = method
        self.label = label
        self.help = help
        self.oauth = oauth
        self.fields = fields
        self.sections = sections
        self.serviceNames = serviceNames
        self.hosts = hosts
        self.pluginIDs = pluginIDs
        self.primaryPluginID = primaryPluginID
        self.badgeSVG = badgeSVG
        self.hasCommunityPlugin = hasCommunityPlugin
        self.isUnpacked = isUnpacked
        self.isAvailable = isAvailable
    }

    public var accountSettingDefinition: PluginSettingDefinition {
        PluginSettingDefinition(
            key: "account",
            type: .account,
            label: label ?? name,
            help: help,
            fields: fields.isEmpty ? nil : fields,
            oauth: oauth ? true : nil
        )
    }

    public static func defaultDisplayName(for accountID: String, fallback: String) -> String {
        switch accountID {
        case "google": "Google"
        case "spotify": "Spotify"
        case "apple": "Apple"
        case "pinterest": "Pinterest"
        default: fallback
        }
    }

    public static func group(from plugins: [DiscoveredPlugin]) -> [DiscoveredAccount] {
        var buckets: [String: [DiscoveredPlugin]] = [:]
        for plugin in plugins where !plugin.overriddenByUnpacked {
            guard let manifest = plugin.manifest,
                  let acc = manifest.account,
                  acc.method != PluginAccountMethod.none else { continue }
            buckets[acc.id, default: []].append(plugin)
        }

        var result: [DiscoveredAccount] = []
        for (accountID, groupPlugins) in buckets {
            let orderedPlugins = groupPlugins.sorted { $0.id < $1.id }
            let primary = orderedPlugins.first(where: \.isEnabledEligible) ?? orderedPlugins[0]

            var resolvedName: String?
            var resolvedMethod: PluginAccountMethod?
            var resolvedLabel: String?
            var resolvedHelp: String?
            var oauth = false
            var fields: [PluginAccountField] = []
            var seenFieldKeys = Set<String>()
            var sectionSet = Set<AppSection>()
            var serviceNames: [String] = []
            var seenServices = Set<String>()
            var hosts: [String] = []
            var seenHosts = Set<String>()

            for plugin in orderedPlugins {
                guard let manifest = plugin.manifest, let acc = manifest.account else { continue }
                if resolvedName == nil, let n = acc.name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
                    resolvedName = n
                }
                if resolvedMethod == nil, let m = acc.method {
                    resolvedMethod = m
                }
                if resolvedLabel == nil, let l = acc.label?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty {
                    resolvedLabel = l
                }
                if resolvedHelp == nil, let h = acc.help?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
                    resolvedHelp = h
                }
                if acc.oauth == true || acc.method == .browser {
                    oauth = true
                }
                for field in acc.fields ?? [] where seenFieldKeys.insert(field.key).inserted {
                    fields.append(field)
                }
                for section in manifest.providesSections {
                    sectionSet.insert(section)
                }
                let svc = (manifest.serviceName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? manifest.name
                if seenServices.insert(svc).inserted {
                    serviceNames.append(svc)
                }
                for host in manifest.hosts ?? [] where seenHosts.insert(host).inserted {
                    hosts.append(host)
                }
            }

            let fallbackName = primary.manifest?.serviceName ?? primary.name
            let finalName = resolvedName ?? defaultDisplayName(for: accountID, fallback: fallbackName)
            let finalMethod = resolvedMethod ?? (oauth ? .browser : .credentials)
            let sections = AppSection.allCases.filter { sectionSet.contains($0) }

            result.append(DiscoveredAccount(
                id: accountID,
                name: finalName,
                method: finalMethod,
                label: resolvedLabel,
                help: resolvedHelp,
                oauth: oauth,
                fields: fields,
                sections: sections,
                serviceNames: serviceNames,
                hosts: hosts,
                pluginIDs: orderedPlugins.map(\.id),
                primaryPluginID: primary.id,
                badgeSVG: primary.badgeSVG,
                hasCommunityPlugin: orderedPlugins.contains { !PluginManifest.isBuiltIn($0.id) },
                isUnpacked: orderedPlugins.contains { $0.isUnpacked },
                isAvailable: orderedPlugins.contains { $0.isEnabledEligible }
            ))
        }

        return result.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
