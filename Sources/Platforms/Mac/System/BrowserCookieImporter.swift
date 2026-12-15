import AppLogic
import Foundation
import PluginKit

/// A local browser profile that appears to contain an active Web session cookie.
struct BrowserCookieCandidate: Identifiable, Hashable, Sendable {
    enum SourceKind: Hashable, Sendable {
        case firefox(dbPath: String)
        case chromium(dbPath: String, keychainService: String, keychainAccount: String)
        case safari(binaryCookiesPath: String)
    }

    var id: String
    var browserName: String
    var profileLabel: String?
    var lastExpiry: Int64
    var kind: SourceKind

    var displayTitle: String {
        if let profileLabel, !profileLabel.isEmpty, profileLabel != "Default" {
            return "\(browserName) (\(profileLabel))"
        }
        return browserName
    }
}

enum BrowserCookieImportError: LocalizedError {
    case noCookiesFound(service: String)
    case safariPermissionDenied
    case keychainDenied(browser: String)
    case decryptFailed(browser: String, service: String)

    var errorDescription: String? {
        switch self {
        case .noCookiesFound(let service):
            return "No active \(service) session found in local browsers. Sign in there in Chrome, Brave, Arc, or Firefox first."
        case .safariPermissionDenied:
            return "Safari requires Full Disk Access in System Settings › Privacy & Security › Full Disk Access. You can import from Chrome, Firefox, Brave, or Arc instead."
        case .keychainDenied(let browser):
            return "macOS Keychain access for '\(browser) Safe Storage' was denied."
        case .decryptFailed(let browser, let service):
            return "Could not decrypt the \(service) cookie from \(browser)."
        }
    }
}

#if os(macOS)

/// Reads Spotify (`sp_dc`) and YouTube Music cookies on demand from installed macOS browsers (zero background work).
enum BrowserCookieImporter {
    /// The browsers signed in to `service`, or why there is none.
    static func sessions(for service: BrowserCookieService) -> (@Sendable () throws -> [BrowserSession])? {
        {
            let found = discoverCookieBrowsers(for: service)
            guard !found.isEmpty else {
                throw SafariCookieStore.isBlockedByPermissions() ? BrowserCookieImportError.safariPermissionDenied
                    : .noCookiesFound(service: service.serviceDisplayName)
            }
            return found.map { candidate in
                BrowserSession(id: candidate.id, title: candidate.displayTitle) {
                    let cookies = try readCookies(from: candidate, service: service)
                    guard let payload = service.payload(from: cookies) else {
                        throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
                    }
                    return service.loginFields(payload: payload)
                }
            }
        }
    }

    private static func discoverCookieBrowsers(for service: BrowserCookieService) -> [BrowserCookieCandidate] {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return []
        }
        var results = FirefoxCookieStore.discover(in: appSupport, for: service)
        results += ChromiumCookieStore.discover(in: appSupport, for: service)
        if let safari = SafariCookieStore.discover(for: service) {
            results.append(safari)
        }
        return results.sorted { $0.lastExpiry > $1.lastExpiry }
    }

    private static func readCookies(from candidate: BrowserCookieCandidate, service: BrowserCookieService) throws -> [String: String] {
        switch candidate.kind {
        case .firefox(let dbPath):
            return try FirefoxCookieStore.read(at: URL(fileURLWithPath: dbPath), for: service)
        case .chromium(let dbPath, let keychainService, let keychainAccount):
            return try ChromiumCookieStore.read(
                at: URL(fileURLWithPath: dbPath), for: service, browserName: candidate.browserName,
                keychainService: keychainService, keychainAccount: keychainAccount
            )
        case .safari(let path):
            return try SafariCookieStore.read(at: URL(fileURLWithPath: path), for: service)
        }
    }
}

#else

enum BrowserCookieImporter {
    static func sessions(for _: BrowserCookieService) -> (@Sendable () throws -> [BrowserSession])? { nil }
}

#endif
