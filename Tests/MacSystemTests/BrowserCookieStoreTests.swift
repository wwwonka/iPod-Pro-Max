#if os(macOS)
import Foundation
import SQLite3
import XCTest
@testable import AppUI

final class BrowserCookieStoreTests: XCTestCase {
    func testFirefoxReadsTheFixtureWALAndPreservesHostPreference() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("Firefox/Profiles/sample.default-release")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let cookieDB = profile.appendingPathComponent("cookies.sqlite")
        try withDatabase(at: cookieDB, sql: """
            PRAGMA journal_mode=WAL;
            CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, expiry INTEGER);
            INSERT INTO moz_cookies VALUES ('.youtube.com', 'SAPISID', 'fixture-youtube', 10);
            INSERT INTO moz_cookies VALUES ('.google.com', 'SAPISID', 'fixture-google', 20);
            INSERT INTO moz_cookies VALUES ('.example.invalid', 'SAPISID', 'fixture-other', 30);
            """) {
            let profiles = FirefoxCookieStore.discover(in: root, for: .youtubeMusic)
            XCTAssertEqual(profiles.map(\.lastExpiry), [20])
            XCTAssertEqual(profiles.first?.profileLabel, "default-release")
            let cookies = try FirefoxCookieStore.read(at: cookieDB, for: .youtubeMusic)
            XCTAssertEqual(cookies, ["SAPISID": "fixture-youtube"])
        }
    }

    func testChromiumDiscoversItsFixtureWithoutOpeningKeychain() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("Google/Chrome/Profile 1")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let cookieDB = profile.appendingPathComponent("Cookies")
        try withDatabase(at: cookieDB, sql: """
            CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT, encrypted_value BLOB, expires_utc INTEGER);
            INSERT INTO cookies VALUES ('.spotify.com', 'sp_dc', '', X'01', 10);
            INSERT INTO cookies VALUES ('.example.invalid', 'sp_dc', 'fixture-other', X'', 20);
            """) {
            let profiles = ChromiumCookieStore.discover(in: root, for: .spotify)
            XCTAssertEqual(profiles.map(\.lastExpiry), [10])
            XCTAssertEqual(profiles.first?.displayTitle, "Google Chrome (Profile 1)")
        }
    }

    func testSafariReadsSyntheticBinaryCookieFile() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Cookies.binarycookies")
        let strings = Array(".spotify.com\0sp_dc\0fixture-safari\0".utf8)
        let cookieLength = 32 + strings.count
        var page = Data(count: 12 + cookieLength)
        func put(_ value: Int, at offset: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) {
                page.replaceSubrange(offset..<(offset + $0.count), with: $0)
            }
        }
        put(1, at: 4)
        put(12, at: 8)
        put(cookieLength, at: 12)
        put(32, at: 12 + 16)
        put(32 + ".spotify.com".utf8.count + 1, at: 12 + 20)
        put(32 + ".spotify.com".utf8.count + 1 + "sp_dc".utf8.count + 1, at: 12 + 28)
        page.replaceSubrange(44..<page.count, with: strings)

        var data = Data("cook".utf8)
        withUnsafeBytes(of: UInt32(1).bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(page.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(page)
        try data.write(to: file)
        let cookies = try SafariCookieStore.read(at: file, for: .spotify)
        XCTAssertEqual(cookies, ["sp_dc": "fixture-safari"])
    }

    private func fixtureDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-store-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func withDatabase(at url: URL, sql: String, check: () throws -> Void) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        _ = try XCTUnwrap(database, "Cannot create fixture")
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        try check()
    }
}
#endif
