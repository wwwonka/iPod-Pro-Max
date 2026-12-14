import Foundation
import PluginKit

/// Temporary account presentation state. No saved credentials, web views or storage access live here.
public struct PluginAccountState: Equatable {
    public enum Phase: Equatable {
        case signedOut
        case signingIn
        case waitingForBrowser(URL, openFailed: Bool)
        case signedIn(String)
    }

    public private(set) var phase: Phase = .signedOut
    public private(set) var mode: String = "auto"
    public private(set) var fields: [String: String] = [:]
    public private(set) var errorMessage: String?
    public private(set) var sessionExpired = false

    public init() {}

    public mutating func beginSignIn() {
        phase = .signingIn
        errorMessage = nil
    }

    public mutating func setMode(_ mode: String) {
        self.mode = mode
        errorMessage = nil
    }

    public enum Persistence: Equatable {
        case unchanged
        case cacheDisplayName(String?)
    }

    @discardableResult
    public mutating func apply(_ status: PluginAccountStatus, setting: PluginSettingDefinition) -> Persistence {
        switch status.status {
        case "signedIn":
            let name = status.displayName ?? "Account"
            phase = .signedIn(name)
            errorMessage = nil
            sessionExpired = false
            clearSecretInput(setting: setting)
            return .cacheDisplayName(name)
        case "error":
            fail(message: status.message ?? "Sign in failed.", setting: setting)
            return .unchanged
        default:
            phase = .signedOut
            errorMessage = status.message
            sessionExpired = false
            return .cacheDisplayName(nil)
        }
    }

    public mutating func setField(_ key: String, value: String) {
        fields[key] = value
    }

    public mutating func restoreCachedName(_ name: String) {
        if case .signedOut = phase { phase = .signedIn(name) }
    }

    public mutating func waitForBrowser(_ url: URL, openFailed: Bool) {
        phase = .waitingForBrowser(url, openFailed: openFailed)
    }

    public mutating func cancelSignIn() {
        phase = .signedOut
    }

    public mutating func signOut(clearExpiry: Bool = false) {
        phase = .signedOut
        errorMessage = nil
        if clearExpiry { sessionExpired = false }
    }

    public mutating func markSessionExpired() {
        sessionExpired = true
        errorMessage = "Session expired — sign in again."
    }

    public mutating func fail(message: String, setting: PluginSettingDefinition) {
        phase = .signedOut
        errorMessage = message
        clearSecretInput(setting: setting)
    }

    private mutating func clearSecretInput(setting: PluginSettingDefinition) {
        for field in setting.fields ?? [] where field.isSecret {
            fields.removeValue(forKey: field.key)
        }
    }
}
