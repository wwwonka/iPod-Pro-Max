import Foundation

/// Immutable inspection results; verification and process activity are supplied by the caller.
public struct PluginInstallReview {
    public let fileURL: URL
    public let verified: VerifiedPluginPackage?
    public let verificationError: String?
    public let existingInstalled: DiscoveredPlugin?
    public let isDowngrade: Bool
    public let isOverriddenByUnpacked: Bool
    public let isInUse: Bool
}

/// Decisions involved in setting up plug-ins, without storage, processes or application globals.
public enum PluginSetup {
    public static func reviewInstall(
        fileURL: URL,
        verification: Result<VerifiedPluginPackage, Error>,
        installedPlugins: [DiscoveredPlugin],
        isInUse: Bool
    ) -> PluginInstallReview {
        switch verification {
        case .success(let verified):
            let id = verified.manifest.id
            let existing = installedPlugins.first { $0.id == id && !$0.isUnpacked }
            let unpacked = installedPlugins.contains { $0.id == id && $0.isUnpacked }
            let isDowngrade = existing.map {
                ManifestValidator.compareVersions(verified.manifest.version, $0.version) == .orderedAscending
            } ?? false
            return PluginInstallReview(fileURL: fileURL, verified: verified, verificationError: nil,
                                       existingInstalled: existing, isDowngrade: isDowngrade,
                                       isOverriddenByUnpacked: unpacked, isInUse: isInUse)
        case .failure(let error):
            return PluginInstallReview(fileURL: fileURL, verified: nil, verificationError: error.localizedDescription,
                                       existingInstalled: nil, isDowngrade: false,
                                       isOverriddenByUnpacked: false, isInUse: false)
        }
    }

    public static func consentPrompt(
        account: DiscoveredAccount,
        pending: [(plugin: DiscoveredPlugin, consent: PluginConsentType)]
    ) -> (title: String, message: String)? {
        guard !pending.isEmpty else { return nil }

        let title = "Connect \(account.name)?"
        var lines: [String] = []
        let primaryPlugin = pending[0].plugin
        let primaryConsent = pending[0].consent
        lines.append(primaryConsent.alertMessage(
            pluginName: account.serviceNames.first ?? primaryPlugin.name,
            serviceName: primaryPlugin.manifest?.serviceName ?? account.name
        ))

        if !account.sections.isEmpty {
            lines.append("Sections: \(account.sections.map(\.displayName).joined(separator: ", "))")
        }
        let authors = Set(pending.compactMap { $0.plugin.manifest?.author?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let authorText = authors.isEmpty ? "Unknown" : authors.joined(separator: ", ")
        let trustText = account.hasCommunityPlugin ? "Unverified community plug-in" : "Built-in"
        lines.append("Author: \(authorText) (\(trustText))")
        if !account.hosts.isEmpty {
            lines.append("Domains: \(account.hosts.joined(separator: ", "))")
        }
        return (title, lines.joined(separator: "\n\n"))
    }

    /// UI destinations are existing row indexes, not insertion slots.
    public static func movedResolverOrder(_ current: [String], from index: Int, to destination: Int) -> [String]? {
        guard index >= 0, index < current.count, destination >= 0, destination < current.count, index != destination else { return nil }
        var result = current
        let item = result.remove(at: index)
        result.insert(item, at: destination)
        return result
    }
}
