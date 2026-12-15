#if os(macOS)
import AppLogic
import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3

enum ChromiumCookieStore {
    private struct ChromiumSpec {
        let name: String
        let relativeDataDir: String
        let keychainService: String
        let keychainAccount: String
    }

    private static let chromiumSpecs: [ChromiumSpec] = [
        ChromiumSpec(name: "Google Chrome", relativeDataDir: "Google/Chrome", keychainService: "Chrome Safe Storage", keychainAccount: "Chrome"),
        ChromiumSpec(name: "Brave", relativeDataDir: "BraveSoftware/Brave-Browser", keychainService: "Brave Safe Storage", keychainAccount: "Brave"),
        ChromiumSpec(name: "Arc", relativeDataDir: "Arc/User Data", keychainService: "Arc Safe Storage", keychainAccount: "Arc"),
        ChromiumSpec(name: "Microsoft Edge", relativeDataDir: "Microsoft Edge", keychainService: "Microsoft Edge Safe Storage", keychainAccount: "Microsoft Edge"),
        ChromiumSpec(name: "Vivaldi", relativeDataDir: "Vivaldi", keychainService: "Vivaldi Safe Storage", keychainAccount: "Vivaldi"),
        ChromiumSpec(name: "Dia", relativeDataDir: "Dia/User Data", keychainService: "Dia Safe Storage", keychainAccount: "Dia"),
        ChromiumSpec(name: "Opera", relativeDataDir: "com.operasoftware.Opera", keychainService: "Opera Safe Storage", keychainAccount: "Opera"),
        ChromiumSpec(name: "Chromium", relativeDataDir: "Chromium", keychainService: "Chromium Safe Storage", keychainAccount: "Chromium"),
    ]

    static func discover(in appSupport: URL, for service: BrowserCookieService) -> [BrowserCookieCandidate] {
        let fm = FileManager.default
        var results: [BrowserCookieCandidate] = []
        let chrHostClause = CookieSQLiteSnapshot.hostCondition(column: "host_key", domains: service.primaryDomains)
        let nameList = CookieSQLiteSnapshot.nameList(service.probeCookieNames)
        for spec in chromiumSpecs {
            let baseDir = appSupport.appendingPathComponent(spec.relativeDataDir, isDirectory: true)
            guard fm.fileExists(atPath: baseDir.path) else { continue }

            var profileDirs: [URL] = []
            if let children = try? fm.contentsOfDirectory(at: baseDir, includingPropertiesForKeys: [.isDirectoryKey]) {
                for child in children {
                    let name = child.lastPathComponent
                    if name == "Default" || name.hasPrefix("Profile ") {
                        profileDirs.append(child)
                    }
                }
            }
            // Opera sometimes puts Cookies right in the base data dir
            if fm.fileExists(atPath: baseDir.appendingPathComponent("Cookies").path) {
                profileDirs.append(baseDir)
            }

            for dir in profileDirs {
                let dbURL = dir.appendingPathComponent("Cookies")
                guard fm.fileExists(atPath: dbURL.path) else { continue }
                if let expiry = CookieSQLiteSnapshot.probe(
                    dbURL: dbURL,
                    sql: "SELECT expires_utc FROM cookies WHERE (\(chrHostClause)) AND name IN (\(nameList)) AND (length(value) > 0 OR length(encrypted_value) > 0) ORDER BY expires_utc DESC LIMIT 1"
                ) {
                    let label = (dir == baseDir) ? nil : dir.lastPathComponent
                    results.append(BrowserCookieCandidate(
                        id: "chr:\(dbURL.path)",
                        browserName: spec.name,
                        profileLabel: label,
                        lastExpiry: expiry,
                        kind: .chromium(
                            dbPath: dbURL.path,
                            keychainService: spec.keychainService,
                            keychainAccount: spec.keychainAccount
                        )
                    ))
                }
            }
        }
        return results
    }

    static func read(
        at dbURL: URL, for service: BrowserCookieService,
        browserName: String, keychainService: String, keychainAccount: String
    ) throws -> [String: String] {
        let hostCondition = CookieSQLiteSnapshot.hostCondition(column: "host_key", domains: service.primaryDomains)
        struct Row {
            var hostKey: String
            var name: String
            var plain: String
            var encrypted: Data
        }
        let payload: (metaVersion: Int, rows: [Row])? = try CookieSQLiteSnapshot.withCopy(at: dbURL, query: { db in
            var metaVersion = 0
            var mStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = 'version' LIMIT 1", -1, &mStmt, nil) == SQLITE_OK {
                if sqlite3_step(mStmt) == SQLITE_ROW, let cStr = sqlite3_column_text(mStmt, 0) {
                    metaVersion = Int(String(cString: cStr)) ?? 0
                }
                sqlite3_finalize(mStmt)
            }

            let filter = service == .spotify ? "AND name = 'sp_dc'" : ""
            let sql = "SELECT host_key, name, value, encrypted_value FROM cookies WHERE (\(hostCondition)) \(filter) ORDER BY expires_utc ASC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (metaVersion, []) }
            defer { sqlite3_finalize(stmt) }
            var rows: [Row] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let hostKey = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let name = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let plain = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let bytes = sqlite3_column_bytes(stmt, 3)
                let blob: Data
                if bytes > 0, let rawPtr = sqlite3_column_blob(stmt, 3) {
                    blob = Data(bytes: rawPtr, count: Int(bytes))
                } else {
                    blob = Data()
                }
                guard !name.isEmpty else { continue }
                rows.append(Row(hostKey: hostKey, name: name, plain: plain, encrypted: blob))
            }
            return (metaVersion, rows)
        })

        guard let payload, !payload.rows.isEmpty else {
            throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
        }

        var password: String?
        var collected: [String: String] = [:]
        var failedDecrypts = 0
        for row in payload.rows {
            let value: String?
            let trimmedPlain = row.plain.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPlain.isEmpty {
                value = trimmedPlain
            } else if !row.encrypted.isEmpty {
                if password == nil {
                    password = try readKeychainPassword(service: keychainService, account: keychainAccount, browserName: browserName)
                }
                value = decryptChromiumMacCookie(
                    encryptedValue: row.encrypted,
                    hostKey: row.hostKey,
                    metaVersion: payload.metaVersion,
                    password: password!
                )
                if value == nil || value?.isEmpty == true {
                    failedDecrypts += 1
                }
            } else {
                value = nil
            }

            if let value, !value.isEmpty {
                if collected[row.name] == nil || row.hostKey.contains("youtube.com") {
                    collected[row.name] = value
                }
            }
        }

        if collected.isEmpty {
            if failedDecrypts > 0 {
                throw BrowserCookieImportError.decryptFailed(browser: browserName, service: service.serviceDisplayName)
            }
            throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
        }
        return collected
    }

    // MARK: - Chromium Keychain & AES-128-CBC Decryption

    private static func readKeychainPassword(service: String, account: String, browserName: String) throws -> String {
        let queries: [[CFString: Any]] = [
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne,
            ],
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne,
            ],
        ]

        for q in queries {
            var item: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data,
               let pwd = String(data: data, encoding: .utf8), !pwd.isEmpty {
                return pwd
            }
            if status == errSecAuthFailed || status == errSecUserCanceled {
                throw BrowserCookieImportError.keychainDenied(browser: browserName)
            }
        }
        throw BrowserCookieImportError.keychainDenied(browser: browserName)
    }

    private static func decryptChromiumMacCookie(
        encryptedValue: Data,
        hostKey: String,
        metaVersion: Int,
        password: String
    ) -> String? {
        guard encryptedValue.count > 3 else { return nil }
        let prefix = String(data: encryptedValue.prefix(3), encoding: .ascii)
        guard prefix == "v10" || prefix == "v11" else {
            return String(data: encryptedValue, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let cipherData = Data(encryptedValue.dropFirst(3))

        var derivedKey = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let saltBytes = Array("saltysalt".utf8)
        let pbkdfStatus = password.withCString { pwdPtr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pwdPtr,
                password.utf8.count,
                saltBytes,
                saltBytes.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                1003,
                &derivedKey,
                derivedKey.count
            )
        }
        guard pbkdfStatus == kCCSuccess else { return nil }

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var outBytes = [UInt8](repeating: 0, count: cipherData.count + kCCBlockSizeAES128)
        var outLen: size_t = 0

        let cryptStatus = cipherData.withUnsafeBytes { cipherPtr in
            CCCrypt(
                CCOperation(kCCDecrypt),
                CCAlgorithm(kCCAlgorithmAES128),
                CCOptions(kCCOptionPKCS7Padding),
                derivedKey,
                derivedKey.count,
                iv,
                cipherPtr.baseAddress,
                cipherData.count,
                &outBytes,
                outBytes.count,
                &outLen
            )
        }
        guard cryptStatus == kCCSuccess, outLen > 0 else { return nil }

        var plainData = Data(outBytes.prefix(outLen))
        // Chrome DB v24+ prepends SHA-256(host_key) (32 bytes) to every encrypted cookie value.
        if plainData.count > 32 {
            let expectedHostHash = Data(SHA256.hash(data: Data(hostKey.utf8)))
            if plainData.prefix(32) == expectedHostHash || metaVersion >= 24 {
                plainData = Data(plainData.dropFirst(32))
            }
        }
        return String(data: plainData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
