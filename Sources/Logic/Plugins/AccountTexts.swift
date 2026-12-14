import Foundation
import PluginKit

/// What the screens say of an account and what can be done with it.
extension PluginAccountState {
    public var title: String {
        switch phase {
        case .signedIn(let name): "Signed in as \(name)"
        case .signingIn: "Signing in…"
        case .waitingForBrowser: "Waiting for the browser…"
        case .signedOut: "Not signed in"
        }
    }

    /// The page to open by hand, when the browser did not open.
    public var linkToOpen: String? {
        if case .waitingForBrowser(let url, openFailed: true) = phase { url.absoluteString } else { nil }
    }

    public func isFilled(_ field: PluginAccountField) -> Bool {
        !(fields[field.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Everything the service requires is typed.
    public func isComplete(_ fields: [PluginAccountField]) -> Bool { fields.allSatisfy { !$0.isRequired || isFilled($0) } }
}

extension DiscoveredAccount {
    /// The services this account opens, when they have another name.
    private var services: String {
        serviceNames.filter { $0.caseInsensitiveCompare(name) != .orderedSame }.joined(separator: ", ")
    }

    /// What connecting this account brings.
    public var summary: String {
        [services, sections.map(\.displayName).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    public func title(_ state: PluginAccountState) -> String {
        if case .signedIn = state.phase, !services.isEmpty { "\(state.title) · \(services)" } else { state.title }
    }

    /// Its plug-ins did not come with the app: the user can remove them.
    public var wasAdded: Bool { hasCommunityPlugin || isUnpacked }
}

extension ServiceAccounts {
    /// The accounts signed in, or on the way.
    public var connected: [DiscoveredAccount] { all.filter { self[$0.primaryPluginID].phase != .signedOut } }

    public var available: [DiscoveredAccount] { all.filter { self[$0.primaryPluginID].phase == .signedOut } }

    public func canImportFromBrowser(_ account: DiscoveredAccount) -> Bool { account.pluginIDs.contains { canImportFromBrowser($0) } }
}
