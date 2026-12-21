import Foundation

public enum PluginContract {
    public static let supportedAPIVersion = 1
    /// Where a plug-in finds, among its settings, the session of the account it borrows.
    public static let borrowedAccountKey = "account"
}

public enum PluginConsentType: String, Codable, Sendable, Equatable, Hashable {
    case p2p
    case scraping

    public func alertTitle(pluginName: String) -> String {
        switch self {
        case .p2p: "Enable peer-to-peer sharing?"
        case .scraping: "Enable \(pluginName)?"
        }
    }

    public func alertMessage(pluginName: String, serviceName: String?) -> String {
        switch self {
        case .p2p:
            return "\(pluginName) downloads from and shares with other users on a public network. You are responsible for what you download and share, and for following the laws where you live."
        case .scraping:
            let service = (serviceName?.isEmpty == false ? serviceName! : pluginName)
            return "\(pluginName) reads data from \(service) without an official API. It may stop working at any time, and may go against the service's terms of use."
        }
    }
}

public enum AppSection: String, Codable, Sendable, CaseIterable, Hashable {
    case music
    case podcasts
    case audiobooks
    case videos
    case photos
    case contacts
    case calendar

    public var displayName: String {
        switch self {
        case .music: "Music"
        case .podcasts: "Podcasts"
        case .audiobooks: "Audiobooks"
        case .videos: "Videos"
        case .photos: "Photos"
        case .contacts: "Contacts"
        case .calendar: "Calendar"
        }
    }

    public static func from(capability: String) -> AppSection? {
        let lower = capability.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "music" || lower.hasPrefix("music.") { return .music }
        if lower == "podcasts" || lower.hasPrefix("podcasts.") { return .podcasts }
        if lower == "audiobooks" || lower.hasPrefix("audiobooks.") { return .audiobooks }
        if lower == "videos" || lower.hasPrefix("videos.") { return .videos }
        if lower == "photos" || lower.hasPrefix("photos.") { return .photos }
        if lower == "contacts" || lower.hasPrefix("contacts.") { return .contacts }
        if lower == "calendar" || lower.hasPrefix("calendar.") { return .calendar }
        return nil
    }
}

public enum PluginAccountMethod: String, Codable, Sendable, Equatable, Hashable {
    case browser
    case cookie
    case apiKey
    case credentials
    case none
}

/// The account of another plug-in that this one may use, such as Google's to download from YouTube.
/// It never signs in itself, and is given the session only while the user has `setting` turned on.
public struct PluginBorrowedAccount: Codable, Sendable, Equatable {
    public var id: String
    /// A `bool` setting of this plug-in, off by default.
    public var setting: String
}

public struct PluginAccountManifest: Codable, Sendable, Equatable {
    public var id: String
    public var name: String?
    public var method: PluginAccountMethod?
    public var label: String?
    public var help: String?
    public var oauth: Bool?
    public var autoIdentity: Bool?
    public var fields: [PluginAccountField]?

    public init(
        id: String,
        name: String? = nil,
        method: PluginAccountMethod? = nil,
        label: String? = nil,
        help: String? = nil,
        oauth: Bool? = nil,
        autoIdentity: Bool? = nil,
        fields: [PluginAccountField]? = nil
    ) {
        self.id = id
        self.name = name
        self.method = method
        self.label = label
        self.help = help
        self.oauth = oauth
        self.autoIdentity = autoIdentity
        self.fields = fields
    }

    enum CodingKeys: String, CodingKey {
        case id, name, method, label, help, oauth, autoIdentity, fields
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawID = try? single.decode(String.self) {
            self.id = rawID
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name)
        self.method = try c.decodeIfPresent(PluginAccountMethod.self, forKey: .method)
        self.label = try c.decodeIfPresent(String.self, forKey: .label)
        self.help = try c.decodeIfPresent(String.self, forKey: .help)
        self.oauth = try c.decodeIfPresent(Bool.self, forKey: .oauth)
        self.autoIdentity = try c.decodeIfPresent(Bool.self, forKey: .autoIdentity)
        self.fields = try c.decodeIfPresent([PluginAccountField].self, forKey: .fields)
    }

    public func encode(to encoder: Encoder) throws {
        if name == nil && method == nil && label == nil && help == nil && oauth == nil && autoIdentity == nil && fields == nil {
            var single = encoder.singleValueContainer()
            try single.encode(id)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(method, forKey: .method)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(help, forKey: .help)
        try c.encodeIfPresent(oauth, forKey: .oauth)
        try c.encodeIfPresent(autoIdentity, forKey: .autoIdentity)
        try c.encodeIfPresent(fields, forKey: .fields)
    }

    public func toSettingDefinition() -> PluginSettingDefinition {
        PluginSettingDefinition(
            key: "account",
            type: .account,
            label: label ?? name,
            help: help,
            fields: fields,
            oauth: oauth ?? (method == .browser ? true : nil),
            autoIdentity: autoIdentity
        )
    }
}

/// A service-specific recovery instruction supplied by its plug-in, with unchanged display text.
public struct PluginServiceNotice: Codable, Sendable, Equatable {
    public var matchingErrorKeywords: [String]
    public var message: String
    public var alertMessage: String
    public var actionLabel: String
    public var url: String

    public func matches(errorMessage: String) -> Bool {
        matchingErrorKeywords.contains { errorMessage.localizedCaseInsensitiveContains($0) }
    }
}

/// Playlist operations cannot be inferred from the read-only `playlistSource` role.
/// Missing flags mean unsupported, so older manifests still decode without claiming new abilities.
public struct PluginPlaylistFeatures: Codable, Sendable, Equatable {
    public var canCreate: Bool?
    public var canEditDescription: Bool?
    public var artworkVerificationNotice: PluginServiceNotice?
    /// Its tracks say whether they are official (`TrackRef.authenticity`), so a subscription can
    /// keep the unofficial ones out of the library.
    public var identifiesUnofficialTracks: Bool?

    public init(canCreate: Bool? = nil, canEditDescription: Bool? = nil, artworkVerificationNotice: PluginServiceNotice? = nil,
                identifiesUnofficialTracks: Bool? = nil) {
        self.identifiesUnofficialTracks = identifiesUnofficialTracks
        self.canCreate = canCreate
        self.canEditDescription = canEditDescription
        self.artworkVerificationNotice = artworkVerificationNotice
    }
}

public struct PluginManifest: Codable, Sendable, Equatable {
    public static let builtInIDs: Set<String> = ["spotify", "youtube-music", "soulseek", "yt-dlp"]

    public static func isBuiltIn(_ id: String) -> Bool {
        builtInIDs.contains(id)
    }

    public var id: String
    public var name: String
    public var version: String
    public var apiVersion: Int
    public var description: String
    public var author: String?
    public var license: String?
    public var serviceName: String?
    public var roles: [String]
    public var executable: [String: String]
    public var urlPatterns: [String]?
    public var badge: String?
    public var requiresConsent: PluginConsentType?
    public var account: PluginAccountManifest?
    public var borrowsAccount: PluginBorrowedAccount?
    public var provides: [String]?
    public var hosts: [String]?
    public var settings: [PluginSettingDefinition]?
    public var config: [String: JSONValue]?
    public var playlistFeatures: PluginPlaylistFeatures?

    public init(
        id: String,
        name: String,
        version: String,
        apiVersion: Int = PluginContract.supportedAPIVersion,
        description: String,
        author: String? = nil,
        license: String? = nil,
        serviceName: String? = nil,
        roles: [String],
        executable: [String: String],
        urlPatterns: [String]? = nil,
        badge: String? = nil,
        requiresConsent: PluginConsentType? = nil,
        account: PluginAccountManifest? = nil,
        borrowsAccount: PluginBorrowedAccount? = nil,
        provides: [String]? = nil,
        hosts: [String]? = nil,
        settings: [PluginSettingDefinition]? = nil,
        config: [String: JSONValue]? = nil,
        playlistFeatures: PluginPlaylistFeatures? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.apiVersion = apiVersion
        self.description = description
        self.author = author
        self.license = license
        self.serviceName = serviceName
        self.roles = roles
        self.executable = executable
        self.urlPatterns = urlPatterns
        self.badge = badge
        self.requiresConsent = requiresConsent
        self.account = account
        self.borrowsAccount = borrowsAccount
        self.provides = provides
        self.hosts = hosts
        self.settings = settings
        self.config = config
        self.playlistFeatures = playlistFeatures
    }

    public var serviceDisplayName: String { serviceName ?? name }

    public var canCreatePlaylists: Bool {
        knownRoles.contains(.playlistSource) && (playlistFeatures ?? olderBuiltInFeatures)?.canCreate == true
    }

    public var canEditPlaylistDescriptions: Bool {
        knownRoles.contains(.playlistSource) && (playlistFeatures ?? olderBuiltInFeatures)?.canEditDescription == true
    }

    public var identifiesUnofficialTracks: Bool {
        knownRoles.contains(.playlistSource) && playlistFeatures?.identifiesUnofficialTracks == true
    }

    /// The abilities of built-in plug-ins installed before manifests declared `playlistFeatures`,
    /// so a newer app keeps offering them. To remove once V1 plug-ins are the oldest in use.
    private var olderBuiltInFeatures: PluginPlaylistFeatures? {
        ["spotify", "youtube-music"].contains(id) ? PluginPlaylistFeatures(canCreate: true, canEditDescription: true) : nil
    }

    public var accountSettingDefinition: PluginSettingDefinition? {
        if let account, account.method != PluginAccountMethod.none {
            return account.toSettingDefinition()
        }
        return settings?.first(where: { $0.type == .account })
    }

    public var providesSections: [AppSection] {
        let matched = Set((provides ?? []).compactMap { AppSection.from(capability: $0) })
        return AppSection.allCases.filter { matched.contains($0) }
    }

    public var enrichmentCapabilities: [String] {
        let enrichmentSet: Set<String> = ["lyrics", "artwork", "metadata"]
        return (provides ?? []).filter { enrichmentSet.contains($0.lowercased()) }
    }

    /// Supported roles parsed from `roles` (unknown roles are ignored with warnings).
    public var knownRoles: [PluginRole] {
        var seen = Set<PluginRole>()
        var out: [PluginRole] = []
        for raw in roles {
            if let role = PluginRole(rawValue: raw), seen.insert(role).inserted {
                out.append(role)
            }
        }
        return out
    }

    public var unknownRoles: [String] {
        roles.filter { PluginRole(rawValue: $0) == nil }
    }

    /// Compiles `urlPatterns` into regular expressions.
    public func compiledURLPatterns() -> [NSRegularExpression] {
        (urlPatterns ?? []).compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }

    public func matchesURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return compiledURLPatterns().contains { $0.firstMatch(in: trimmed, range: range) != nil }
    }
}
