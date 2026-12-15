#if os(macOS)
import AppLogic
import Foundation
import SQLite3

enum FirefoxCookieStore {
    private struct FirefoxSpec {
        let name: String
        let relativeProfilesDir: String
    }

    private static let firefoxSpecs: [FirefoxSpec] = [
        FirefoxSpec(name: "Firefox", relativeProfilesDir: "Firefox/Profiles"),
        FirefoxSpec(name: "Zen", relativeProfilesDir: "zen/Profiles"),
        FirefoxSpec(name: "LibreWolf", relativeProfilesDir: "LibreWolf/Profiles"),
        FirefoxSpec(name: "Waterfox", relativeProfilesDir: "Waterfox/Profiles"),
    ]

    static func discover(in appSupport: URL, for service: BrowserCookieService) -> [BrowserCookieCandidate] {
        let fm = FileManager.default
        var results: [BrowserCookieCandidate] = []
        let ffHostClause = CookieSQLiteSnapshot.hostCondition(column: "host", domains: service.primaryDomains)
        let nameList = CookieSQLiteSnapshot.nameList(service.probeCookieNames)
        for spec in firefoxSpecs {
            let profilesRoot = appSupport.appendingPathComponent(spec.relativeProfilesDir, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(at: profilesRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
                continue
            }
            for profileDir in children {
                let dbURL = profileDir.appendingPathComponent("cookies.sqlite")
                guard fm.fileExists(atPath: dbURL.path) else { continue }
                if let info = CookieSQLiteSnapshot.probe(
                    dbURL: dbURL,
                    sql: "SELECT expiry FROM moz_cookies WHERE (\(ffHostClause)) AND name IN (\(nameList)) AND length(value) > 0 ORDER BY expiry DESC LIMIT 1"
                ) {
                    let cleanProfile = profileDir.lastPathComponent.split(separator: ".").dropFirst().joined(separator: ".")
                    results.append(BrowserCookieCandidate(
                        id: "ff:\(dbURL.path)",
                        browserName: spec.name,
                        profileLabel: cleanProfile.isEmpty ? nil : cleanProfile,
                        lastExpiry: info,
                        kind: .firefox(dbPath: dbURL.path)
                    ))
                }
            }
        }
        return results
    }

    static func read(at dbURL: URL, for service: BrowserCookieService) throws -> [String: String] {
        let hostCondition = CookieSQLiteSnapshot.hostCondition(column: "host", domains: service.primaryDomains)
        let map = try CookieSQLiteSnapshot.withCopy(at: dbURL, query: { (db) -> [String: String] in
            let filter = service == .spotify ? "AND name = 'sp_dc'" : ""
            let sql = "SELECT host, name, value FROM moz_cookies WHERE (\(hostCondition)) \(filter) AND length(value) > 0 ORDER BY expiry ASC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(stmt) }
            var collected: [String: String] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let host = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                guard let nPtr = sqlite3_column_text(stmt, 1),
                      let vPtr = sqlite3_column_text(stmt, 2) else { continue }
                let name = String(cString: nPtr).trimmingCharacters(in: .whitespacesAndNewlines)
                let value = String(cString: vPtr).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !value.isEmpty else { continue }
                // Prefer `.youtube.com` over `.google.com` if both define a key.
                if collected[name] == nil || host.contains("youtube.com") {
                    collected[name] = value
                }
            }
            return collected
        }) ?? [:]
        guard !map.isEmpty else {
            throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
        }
        return map
    }
}
#endif
