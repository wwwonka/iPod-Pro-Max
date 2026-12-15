import Foundation
import XCTest
@testable import PluginKit

final class PluginSecurityAndContractTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ippm-pluginkit-sec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Archive Path Safety, Symlinks, Bounds & Signatures

    func testSanitizeRelativePathAndWriteDataRejectUnsafePaths() throws {
        XCTAssertEqual(try ZipArchive.sanitizeRelativePath(#"bin\macos\run"#), "bin/macos/run")

        for unsafe in ["", "/abs", "../escape", "a/../b", "./dot", "a//b", "bin/", #"a\..\b"#, "bad\0path"] {
            XCTAssertThrowsError(try ZipArchive.sanitizeRelativePath(unsafe), "Expected unsafePath for '\(unsafe)'") { error in
                guard case ZipArchiveError.unsafePath = error else {
                    XCTFail("Expected ZipArchiveError.unsafePath, got \(error)")
                    return
                }
            }
            XCTAssertThrowsError(try ZipArchive.writeData(entries: [ZipEntry(path: unsafe, data: Data("x".utf8))]))
        }
    }

    func testZipArchiveRejectsUnixSymlinkEntries() throws {
        // Build a minimal stored ZIP whose central directory marks the entry as S_IFLNK (0o120777).
        var archive = try ZipArchive.writeData(entries: [
            ZipEntry(path: "plugin.json", data: Data(#"{"id":"link"}"#.utf8), unixPermissions: 0o644),
        ])
        // Patch central directory external file attributes (offset cdOffset + 38) from S_IFREG (0o100644) to S_IFLNK (0o120777).
        guard let eocdRange = archive.range(of: Data([0x50, 0x4B, 0x05, 0x06]), options: .backwards) else {
            XCTFail("Missing EOCD")
            return
        }
        let eocd = eocdRange.lowerBound
        let cdOffset = Int(archive[eocd + 16])
            | (Int(archive[eocd + 17]) << 8)
            | (Int(archive[eocd + 18]) << 16)
            | (Int(archive[eocd + 19]) << 24)
        let extAttrs = UInt32(0o120777) << 16
        archive[cdOffset + 38] = UInt8(extAttrs & 0xFF)
        archive[cdOffset + 39] = UInt8((extAttrs >> 8) & 0xFF)
        archive[cdOffset + 40] = UInt8((extAttrs >> 16) & 0xFF)
        archive[cdOffset + 41] = UInt8((extAttrs >> 24) & 0xFF)

        XCTAssertThrowsError(try ZipArchive.read(data: archive)) { error in
            XCTAssertEqual(error as? ZipArchiveError, .unsafePath("plugin.json"))
        }
    }

    func testZipArchiveRejectsCorruptionBoundsCRCAndUnsupportedCompression() throws {
        XCTAssertThrowsError(try ZipArchive.read(data: Data([1, 2, 3]))) { error in
            guard case ZipArchiveError.invalidArchive = error else {
                XCTFail("Expected invalidArchive, got \(error)"); return
            }
        }

        let valid = try ZipArchive.writeData(entries: [
            ZipEntry(path: "note.txt", data: Data(repeating: 0x41, count: 64)),
        ])

        // Flip a byte inside central directory expected CRC-32 (cdOffset + 16).
        let eocd = valid.range(of: Data([0x50, 0x4B, 0x05, 0x06]), options: .backwards)!.lowerBound
        let cdOffset = Int(valid[eocd + 16]) | (Int(valid[eocd + 17]) << 8) | (Int(valid[eocd + 18]) << 16) | (Int(valid[eocd + 19]) << 24)

        var badCRC = valid
        badCRC[cdOffset + 16] ^= 0xFF
        XCTAssertThrowsError(try ZipArchive.read(data: badCRC)) { error in
            guard case ZipArchiveError.corruptedData = error else {
                XCTFail("Expected corruptedData for CRC mismatch, got \(error)"); return
            }
        }

        var badMethod = valid
        badMethod[cdOffset + 10] = 99
        badMethod[cdOffset + 11] = 0
        XCTAssertThrowsError(try ZipArchive.read(data: badMethod)) { error in
            XCTAssertEqual(error as? ZipArchiveError, .unsupportedCompression(99))
        }
    }

    func testPluginPackageChecksSignaturesWhitelistsAndDuplicateOrExtraFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("src", isDirectory: true)
        let execKey = PluginPlatform.current.executableKeys[0]
        let execRel = "bin/\(execKey)/demo"
        let execURL = src.appendingPathComponent(execRel)
        try FileManager.default.createDirectory(at: execURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: execURL.path)

        let manifest = PluginManifest(
            id: "demo", name: "Demo", version: "1.0.0", description: "Demo",
            roles: ["resolver"], executable: [execKey: execRel]
        )
        try JSONEncoder().encode(manifest).write(to: src.appendingPathComponent("plugin.json"))
        // Unlisted files must never be swept into packed archives.
        try Data("TOP_SECRET=1\n".utf8).write(to: src.appendingPathComponent(".env"))
        try Data("secret".utf8).write(to: src.appendingPathComponent("secrets.json"))

        let pkgURL = dir.appendingPathComponent("Demo.ippmplugin")
        _ = try PluginPackage.pack(folderURL: src, outputURL: pkgURL)

        let entries = try ZipArchive.read(from: pkgURL)
        let paths = Set(entries.map(\.path))
        XCTAssertFalse(paths.contains(".env"))
        XCTAssertFalse(paths.contains("secrets.json"))
        let packedExec = try XCTUnwrap(entries.first { $0.path == execRel })
        XCTAssertNotEqual(packedExec.unixPermissions & 0o111, 0)

        // Extra entry not listed in SHA256SUMS -> rejected
        let extraURL = dir.appendingPathComponent("Extra.ippmplugin")
        try ZipArchive.write(entries: entries + [ZipEntry(path: "evil.txt", data: Data("x".utf8))], to: extraURL)
        XCTAssertThrowsError(try PluginPackage.verify(packageURL: extraURL))

        // Duplicate entry -> rejected
        let dupURL = dir.appendingPathComponent("Dup.ippmplugin")
        try ZipArchive.write(entries: entries + [packedExec], to: dupURL)
        XCTAssertThrowsError(try PluginPackage.verify(packageURL: dupURL))

        // Missing SHA256SUMS -> rejected
        let noSumsURL = dir.appendingPathComponent("NoSums.ippmplugin")
        try ZipArchive.write(entries: entries.filter { $0.path != "SHA256SUMS" }, to: noSumsURL)
        XCTAssertThrowsError(try PluginPackage.verify(packageURL: noSumsURL))

        // Missing executable for another OS -> missingExecutableForOS
        XCTAssertThrowsError(try PluginPackage.verify(packageURL: pkgURL, platform: .windowsARM64)) { error in
            guard case PluginPackageError.missingExecutableForOS = error else {
                XCTFail("Expected missingExecutableForOS, got \(error)"); return
            }
        }

        // Unsafe path inside SHA256SUMS -> rejected
        let fakeHash = String(repeating: "a", count: 64)
        XCTAssertThrowsError(try PluginPackage.parseSHA256Sums("\(fakeHash)  ../evil\n"))
        XCTAssertThrowsError(try PluginPackage.parseSHA256Sums("not-a-valid-hash  plugin.json\n"))
    }

    // MARK: - Manifest & Settings & Borrowed Account Permissions

    func testManifestValidationRejectsUnsafeBorrowsAccountAndBadSettings() throws {
        func manifestData(borrowsAccount: String, settingsJSON: String) -> Data {
            Data("""
            {
              "id": "demo", "name": "Demo", "version": "1.0.0", "apiVersion": 1,
              "description": "d", "roles": ["downloader"], "executable": {"macos": "bin/d"},
              "borrowsAccount": \(borrowsAccount),
              "settings": \(settingsJSON)
            }
            """.utf8)
        }

        // Bool setting defaulted to true must be rejected (consent must default off).
        let defaultTrue = manifestData(
            borrowsAccount: #"{"id":"google","setting":"useGoogle"}"#,
            settingsJSON: #"[{"key":"useGoogle","type":"bool","default":true}]"#
        )
        XCTAssertThrowsError(try ManifestValidator.validate(data: defaultTrue))

        // Non-bool setting must be rejected.
        let wrongType = manifestData(
            borrowsAccount: #"{"id":"google","setting":"useGoogle"}"#,
            settingsJSON: #"[{"key":"useGoogle","type":"string"}]"#
        )
        XCTAssertThrowsError(try ManifestValidator.validate(data: wrongType))

        // Invalid account id must be rejected.
        let badID = manifestData(
            borrowsAccount: #"{"id":"Google Account","setting":"useGoogle"}"#,
            settingsJSON: #"[{"key":"useGoogle","type":"bool","default":false}]"#
        )
        XCTAssertThrowsError(try ManifestValidator.validate(data: badID))

        // Valid borrowsAccount defaulted off succeeds.
        let valid = manifestData(
            borrowsAccount: #"{"id":"google","setting":"useGoogle"}"#,
            settingsJSON: #"[{"key":"useGoogle","type":"bool","default":false}]"#
        )
        XCTAssertNoThrow(try ManifestValidator.validate(data: valid))
    }

    func testSettingsResolutionBorrowedAccountGatingAndSecretClearing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let registry = PluginRegistry(iPodRoot: root)
        let manifest = PluginManifest(
            id: "yt-helper",
            name: "YT Helper",
            version: "1.0.0",
            description: "Helper",
            roles: ["downloader"],
            executable: ["macos": "bin/yt"],
            borrowsAccount: PluginBorrowedAccount(id: "google", setting: "useGoogle"),
            settings: [
                PluginSettingDefinition(key: "useGoogle", type: .bool, label: "Use Google", defaultValue: .bool(false)),
                PluginSettingDefinition(key: "concurrency", type: .int, label: "Jobs", defaultValue: .int(2), min: 1, max: 4),
                PluginSettingDefinition(key: "quality", type: .enum, label: "Quality", defaultValue: .string("best"), options: [
                    PluginEnumOption(value: "best", label: "Best"),
                    PluginEnumOption(value: "good", label: "Good"),
                ]),
                PluginSettingDefinition(key: "order", type: .orderedList, label: "Order", options: [
                    PluginEnumOption(value: "a", label: "A"),
                    PluginEnumOption(value: "b", label: "B"),
                ]),
                PluginSettingDefinition(key: "info", type: .note, text: "Read-only note"),
            ]
        )

        try registry.accountStore().save(
            StoredAccountRecord(accountID: "google", displayName: "Julien", credentials: ["cookie": "SID=secret-cookie"])
        )

        let store = registry.settingsStore(for: "yt-helper")
        try store.saveSettingsDict([
            "useGoogle": .bool(false),
            "concurrency": .int(99),
            "quality": .string("removed-option"),
            "order": .array([.string("b"), .string("stale")]),
            "info": .string("should-not-leak"),
            "account": .string("forged-account"),
        ])
        try store.saveSecretsDict([
            "password": .string("p"),
            "_accountSession": .string("s"),
            "unrelatedSecret": .string("keep-me"),
        ])

        // Display-only keys stripped; ints clamped; enum falls back to default; orderedList drops stale and appends missing.
        // Borrowed account MUST be absent while useGoogle == false.
        let denied = registry.settings(for: manifest)
        XCTAssertNil(denied[PluginContract.borrowedAccountKey])
        XCTAssertNil(denied["info"])
        XCTAssertEqual(denied["concurrency"], .int(4))
        XCTAssertEqual(denied["quality"], .string("best"))
        XCTAssertEqual(denied["order"], .array([.string("b"), .string("a")]))

        // Turn on explicit user permission -> borrowed credentials forwarded under PluginContract.borrowedAccountKey.
        var dict = store.loadSettingsDict()
        dict["useGoogle"] = .bool(true)
        try store.saveSettingsDict(dict)
        let allowed = registry.settings(for: manifest)
        XCTAssertEqual(allowed[PluginContract.borrowedAccountKey], .object(["cookie": .string("SID=secret-cookie")]))

        // Clearing account secrets leaves unrelated secret intact.
        XCTAssertTrue(store.hasAccountSecrets)
        try store.clearAccountSecrets()
        XCTAssertFalse(store.hasAccountSecrets)
        XCTAssertEqual(store.loadSecretsDict()["unrelatedSecret"], .string("keep-me"))
    }

    // MARK: - RPC Secret Log Redaction & 16 MiB Line Guard

    #if !os(Windows)
    func testExternalPluginRedactsSensitiveRPCLogs() async throws {
        let python = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: python) else {
            throw XCTSkip("python3 not available")
        }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("redact-plugin.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys
        for line in sys.stdin:
            line = line.strip()
            if not line: continue
            msg = json.loads(line)
            rid = msg.get("id")
            method = msg.get("method")
            if method == "initialize":
                print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{"roles":["playlistSource"],"version":"1.0.0"}}), flush=True)
            elif method == "account/login":
                print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{"status":"signedIn","displayName":"User"}}), flush=True)
            elif method == "source/fetch":
                res = {"playlist":{"source":"mock","sourceID":"1","title":"Ok","revision":"r1"},"tracks":[]}
                print(json.dumps({"jsonrpc":"2.0","id":rid,"result":res}), flush=True)
            elif method == "shutdown":
                print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{}}), flush=True)
                os._exit(0)
        """
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let execKey = PluginPlatform.current.executableKeys[0]
        let manifest = PluginManifest(
            id: "redact", name: "Redact", version: "1.0.0", description: "Redact",
            roles: ["playlistSource"], executable: [execKey: "redact-plugin.py"]
        )
        let loggedTexts = LockedLogBox()
        let ext = ExternalPlugin(
            manifest: manifest,
            rootURL: dir,
            executableURL: scriptURL,
            paths: PluginPaths(data: dir.path, cache: dir.path, temp: dir.path),
            settingsProvider: { ["secretToken": .string("INIT-SECRET-999")] },
            onLogLine: { entry in loggedTexts.append(entry) }
        )
        await ext.setRPCLoggingEnabled(true)
        await ext.setShareLease(true)

        _ = try await ext.login(key: "account", fields: ["password": "LOGIN-SECRET-888"])
        await ext.notifySettingsChanged(["secretToken": .string("CHANGED-SECRET-777")])
        _ = try await ext.fetch(url: URL(string: "https://example.com/p")!)
        await ext.setShareLease(false)
        await ext.shutdown(timeoutSeconds: 2.0)

        let rpcLines = loggedTexts.entries.filter { $0.kind == .rpc }.map(\.text)
        XCTAssertTrue(rpcLines.contains("→ initialize (contents hidden)"))
        XCTAssertTrue(rpcLines.contains("→ account/login (contents hidden)"))
        XCTAssertTrue(rpcLines.contains("→ settings/changed (contents hidden)"))
        XCTAssertTrue(rpcLines.contains { $0.contains("source") && $0.contains("fetch") })
        let allText = loggedTexts.entries.map(\.text).joined(separator: "\n")
        XCTAssertFalse(allText.contains("INIT-SECRET-999"))
        XCTAssertFalse(allText.contains("LOGIN-SECRET-888"))
        XCTAssertFalse(allText.contains("CHANGED-SECRET-777"))
    }

    func testExternalPluginRejectsMessagesExceeding16MiB() async throws {
        let python = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: python) else {
            throw XCTSkip("python3 not available")
        }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("huge-plugin.py")
        let script = """
        #!/usr/bin/env python3
        import json, sys, time
        for line in sys.stdin:
            msg = json.loads(line.strip())
            if msg.get("method") == "initialize":
                print(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":{"roles":["playlistSource"],"version":"1.0.0"}}), flush=True)
            elif msg.get("method") == "source/fetch":
                sys.stdout.buffer.write(b"x" * (16 * 1024 * 1024 + 1024))
                sys.stdout.buffer.flush()
                time.sleep(5)
        """
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let execKey = PluginPlatform.current.executableKeys[0]
        let manifest = PluginManifest(
            id: "huge", name: "Huge", version: "1.0.0", description: "Huge",
            roles: ["playlistSource"], executable: [execKey: "huge-plugin.py"]
        )
        let ext = ExternalPlugin(
            manifest: manifest, rootURL: dir, executableURL: scriptURL,
            paths: PluginPaths(data: dir.path, cache: dir.path, temp: dir.path), settingsProvider: { [:] }
        )

        do {
            _ = try await ext.fetch(url: URL(string: "https://example.com/huge")!)
            XCTFail("Expected .messageTooLarge")
        } catch let err as PluginError {
            XCTAssertEqual(err.code, .messageTooLarge)
        }
        let state = await ext.currentState()
        if case .error = state {
            // expected
        } else {
            XCTFail("Expected .error state after >16 MiB message, got \(state)")
        }
        await ext.shutdown(timeoutSeconds: 1.0)
    }
    #endif
}

private final class LockedLogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [PluginLogEntry] = []

    var entries: [PluginLogEntry] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    func append(_ entry: PluginLogEntry) {
        lock.lock(); defer { lock.unlock() }
        items.append(entry)
    }
}
