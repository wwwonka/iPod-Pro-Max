#if !os(Windows)
import Foundation
import LibraryKit
import PluginKit
import XCTest
@testable import AppLogic

/// A real plug-in, small and offline, installed in a throwaway library.
@MainActor
final class PluginControllerTests: XCTestCase {
    private var library: TestLibrary!
    private var controller: PluginController!
    private let id = "logic-test-service"

    override func setUp() async throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { throw XCTSkip("python3 not available") }
        library = try TestLibrary()
        try library.open([])
        try install(id)
        try await open()
    }

    override func tearDown() async throws {
        await controller?.shutdown()
        library?.remove()
        TestPlugin.removeCaches(of: [id, id + "-2"])
    }

    // MARK: On and off

    func testFindsAPluginAndRemembersItIsOn() async throws {
        let plugin = try XCTUnwrap(controller.plugin(id))
        XCTAssertFalse(controller.isEnabled(id))
        XCTAssertEqual(controller.serviceName(for: id), "Test Service")

        controller.enable(plugin)
        XCTAssertTrue(controller.isEnabled(id))
        XCTAssertEqual(controller.downloadSources.map(\.id), [id])
        try await open()
        XCTAssertTrue(controller.isEnabled(id))

        await controller.disable(id)
        XCTAssertFalse(controller.isEnabled(id))
        XCTAssertTrue(controller.downloadSources.isEmpty)
    }

    func testAPluginThatSharesKeepsRunning() async throws {
        controller.enable(try XCTUnwrap(controller.plugin(id)))
        try await untilRunning(true)
        XCTAssertEqual(controller.sharing.count, 1)
        controller.open(library.store)
        try await Task.sleep(nanoseconds: 200_000_000)
        try await untilRunning(true)

        // It shares again by itself at the next launch.
        try await open()
        try await untilRunning(true)
        await controller.disable(id)
        try await untilRunning(false)
        XCTAssertTrue(controller.sharing.isEmpty)
    }

    func testAnActionSaysWhatItDid() async throws {
        let hello = try setting("hello")
        controller.settings.run(hello, of: id)
        XCTAssertEqual(controller.settings.value(of: hello, of: id), .action(.init(running: true)))
        try await until { self.controller.settings.value(of: hello, of: self.id) == .action(.init(message: "Hello!")) }
    }

    // MARK: Settings

    func testSettingsAreSavedTogether() async throws {
        XCTAssertEqual(controller.settings[id]["bonus"], .bool(false))
        controller.settings.set(.bool(true), for: try setting("bonus"), of: id, now: true)
        controller.settings.set(.int(7), for: try setting("count"), of: id, now: true)
        XCTAssertEqual(controller.settings[id]["bonus"], .bool(true))
        let files = library.base.appendingPathComponent("iPod")
        try await until { PluginRegistry(iPodRoot: files).settingsStore(for: self.id).loadSettingsDict().count == 2 }
        try await open()
        XCTAssertEqual(controller.settings[id]["bonus"], .bool(true))
        XCTAssertEqual(controller.settings[id]["count"], .int(7))
    }

    func testSettingsStayWithinWhatThePluginAccepts() {
        let options = ["a", "b", "c"].map { PluginEnumOption(value: $0, label: $0.uppercased()) }
        let count = PluginSettingDefinition(key: "n", type: .int, min: 2, max: 6)
        XCTAssertEqual(controller.settings.value(of: count, of: id), .number(2))
        controller.settings.set(99, for: count, of: id, now: true)
        XCTAssertEqual(controller.settings.value(of: count, of: id), .number(6))

        let choice = PluginSettingDefinition(key: "c", type: .enum, defaultValue: .string("b"), options: options)
        XCTAssertEqual(controller.settings.value(of: choice, of: id), .choice(options[1], of: options))
        controller.settings.set(.string("gone"), for: choice, of: id, now: true)
        XCTAssertEqual(controller.settings.value(of: choice, of: id), .choice(options[0], of: options))

        let order = PluginSettingDefinition(key: "o", type: .orderedList, options: options)
        controller.settings.move(order, of: id, from: 0, to: -1)
        XCTAssertEqual(controller.settings.value(of: order, of: id), .order(options))
        controller.settings.move(order, of: id, from: 0, to: 1)
        XCTAssertEqual(controller.settings.value(of: order, of: id), .order([options[1], options[0], options[2]]))
    }

    func testTheCardSaysHowThePluginIsDoing() async throws {
        var plugin = try XCTUnwrap(controller.plugin(id))
        var card = controller.card(of: plugin, sharing: "Sharing 3 songs")
        XCTAssertFalse(card.isOn)
        XCTAssertTrue(card.isDimmed)
        XCTAssertTrue(card.settings.isEmpty)
        XCTAssertNil(controller.questionBeforeEnabling(plugin))

        controller.enable(plugin)
        card = controller.card(of: plugin, sharing: "Sharing 3 songs")
        XCTAssertTrue(card.isOn)
        XCTAssertFalse(card.isDimmed)
        XCTAssertEqual(card.activity.last, "Sharing 3 songs")
        XCTAssertEqual(card.settings.map(\.key), ["bonus", "count", "folder", "hello"])
        try await untilRunning(true)
        let question = await controller.questionBeforeDisabling(plugin)
        XCTAssertEqual(question?.action, "Disable")

        plugin.availability = .unavailable("Not for this computer.")
        card = controller.card(of: plugin, sharing: "")
        XCTAssertEqual(card.notices, ["Not for this computer."])
        XCTAssertNil(card.problem)
        // It has an account: it is in Settings › Accounts.
        XCTAssertTrue(controller.advancedPlugins.isEmpty)
        XCTAssertEqual(controller.accounts.available.map(\.id), ["test"])
        XCTAssertTrue(controller.accounts.connected.isEmpty)
    }

    func testFoldersBelongToThisComputer() async throws {
        let folder = try setting("folder")
        let usual = controller.settings[id]["folder"]
        controller.settings.set(.string("/nowhere"), for: folder, of: id, now: true)
        XCTAssertEqual(controller.settings.value(of: folder, of: id), .folder(.init(path: "/nowhere", isMissing: true)))
        try await until { self.library.store.currentHost()?.pluginFolders?[self.id]?["folder"] == "/nowhere" }

        controller.settings.resetFolder(folder, of: id)
        XCTAssertEqual(controller.settings.value(of: folder, of: id), .folder(.init(path: usual?.stringValue)))
        XCTAssertEqual(controller.settings[id]["folder"], usual)
        try await until { self.library.store.currentHost()?.pluginFolders == nil }
    }

    func testDownloadPreferencesAreSaved() async throws {
        let first = controller.downloads.quality.preferredFormats[0]
        controller.downloads.moveFormat(from: 0, to: 1)
        controller.downloads.setMinimumBitrate(1000)
        XCTAssertEqual(controller.downloads.quality.minimumBitrateKbps, 320)
        controller.downloads.setSimultaneousCount(50)
        XCTAssertEqual(controller.downloads.simultaneousCount, 8)
        controller.downloads.setFolder(library.music)
        XCTAssertFalse(controller.downloads.folderIsMissing)
        try await until { self.library.store.currentHost()?.downloadFolder == self.library.music.path }
        try await PortablePreferences.shared.flush()
        try await open()
        XCTAssertEqual(controller.downloads.quality.preferredFormats[1], first)
        XCTAssertEqual(controller.downloads.quality.minimumBitrateKbps, 320)
        XCTAssertEqual(controller.downloads.folder, library.music.path)
        XCTAssertEqual(controller.downloads.simultaneousCount, 8)
    }

    // MARK: Accounts

    func testSigningInWithAPassword() async throws {
        controller.enable(try XCTUnwrap(controller.plugin(id)))
        controller.accounts.setField("user", to: "wrong", of: id)
        controller.accounts.signIn(id)
        XCTAssertEqual(controller.accounts[id].phase, .signingIn)
        try await until { self.controller.accounts[self.id].phase == .signedOut }
        XCTAssertEqual(controller.accounts[id].errorMessage, "Wrong password.")

        controller.accounts.setField("user", to: "Björk", of: id)
        controller.accounts.signIn(id)
        try await until { self.controller.accounts.isSignedIn(self.id) }
        XCTAssertEqual(controller.accounts[id].phase, .signedIn("Björk"))
        // The name is shown at the next launch, before the service answers.
        try await until { PluginRegistry(iPodRoot: self.library.base.appendingPathComponent("iPod")).accountStore().load(accountID: "test")?.displayName == "Björk" }
        try await open()
        XCTAssertEqual(controller.accounts[id].phase, .signedIn("Björk"))

        var left: [String] = []
        controller.accounts.onSignedOut = { left.append($0) }
        controller.accounts.signOut(id)
        try await until { !self.controller.accounts.isSignedIn(self.id) }
        XCTAssertEqual(left, [id])
        try await open()
        XCTAssertFalse(controller.accounts.isSignedIn(id))
    }

    func testChoosingASignedInBrowser() async throws {
        let sessions = ["Safari", "Chrome"].map { name in BrowserSession(id: name, title: name) { ["user": name, "token": "secret"] } }
        controller.accounts.webSignIns = WebSignInServices([
            WebSignInService(pluginID: id, fieldPolicy: WebSignInFields(sessionKey: "token", savedSecretKeys: ["token"], placeholderNames: []),
                             signIn: { nil }, browserSessions: { sessions })])
        controller.enable(try XCTUnwrap(controller.plugin(id)))
        XCTAssertTrue(controller.accounts.canImportFromBrowser(id))
        controller.accounts.importFromBrowser(id)
        try await until { self.controller.accounts.browserChoice != nil }
        XCTAssertEqual(controller.accounts.browserChoice?.sessions.map(\.title), ["Safari", "Chrome"])

        controller.accounts.choose(sessions[1])
        XCTAssertNil(controller.accounts.browserChoice)
        try await until { self.controller.accounts[self.id].phase == .signedIn("Chrome") }
        let saved = PluginRegistry(iPodRoot: library.base.appendingPathComponent("iPod")).accountStore().load(accountID: "test")
        XCTAssertEqual(saved?.credentials["token"], "secret")
    }

    func testPluginsOfOneServiceShareTheAccount() async throws {
        let other = id + "-2"
        try install(other)
        try await open()
        XCTAssertEqual(controller.accounts.all.first { $0.id == "test" }?.pluginIDs.sorted(), [id, other])
        controller.enable(try XCTUnwrap(controller.plugin(id)))
        controller.accounts.setField("user", to: "Björk", of: id)
        controller.accounts.signIn(id)
        try await until { self.controller.accounts.isSignedIn(other) }
        controller.accounts.signOut(other)
        try await until { !self.controller.accounts.isSignedIn(self.id) }
    }

    // MARK: Developer Mode

    func testAnUnpackedCopyReplacesThePlugin() async throws {
        controller.setDeveloperMode(true)
        XCTAssertTrue(controller.developerMode)
        let folder = library.base.appendingPathComponent("Unpacked")
        try TestPlugin.write(id, name: "My Copy", in: folder)
        controller.installer.loadUnpacked(folder)
        try await until { self.controller.plugin(self.id)?.isUnpacked == true }
        XCTAssertEqual(controller.plugin(id)?.manifest?.name, "My Copy")
        controller.installer.removeUnpacked(try XCTUnwrap(controller.plugin(id)))
        try await until { self.controller.plugin(self.id)?.isUnpacked == false }
    }

    func testLogShowsExchangesOnlyWhileOpen() async throws {
        controller.enable(try XCTUnwrap(controller.plugin(id)))
        controller.logs.open(id)
        controller.settings.run(try setting("hello"), of: id)
        try await until { self.controller.logs.text(of: self.id).contains("Hello!") }
        controller.logs.clear(id)
        XCTAssertTrue(controller.logs[id].isEmpty)
    }

    func testUninstalling() async throws {
        controller.installer.uninstall(id, deletingSettings: true)
        try await until { self.controller.plugin(self.id) == nil }
    }

    // MARK: Helpers

    /// As after a launch: a new controller on the same folder.
    private func open() async throws {
        await controller?.shutdown()
        controller = PluginController()
        controller.open(library.store)
        try await until { self.controller.plugin(self.id) != nil }
    }

    private func until(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), line: line)
    }

    private func untilRunning(_ expected: Bool, line: UInt = #line) async throws {
        var running = await controller.isRunning(id)
        for _ in 0..<500 where running != expected {
            try await Task.sleep(nanoseconds: 20_000_000)
            running = await controller.isRunning(id)
        }
        XCTAssertEqual(running, expected, line: line)
    }

    private func setting(_ key: String) throws -> PluginSettingDefinition {
        try XCTUnwrap(controller.plugin(id)?.manifest?.settings?.first { $0.key == key })
    }

    private func install(_ id: String) throws { try TestPlugin.write(id, in: library.plugins.appendingPathComponent(id)) }
}
#endif
