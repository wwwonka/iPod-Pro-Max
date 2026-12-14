import Foundation
import PluginKit

/// The user's accounts at online services (`PLG-10`): signing in and out, through the plug-in, the
/// web or a browser of this computer, and keeping the sign-in alive. Plug-ins of one service, such
/// as Google's, share an account: whatever happens to it happens to all of them.
@MainActor
public final class ServiceAccounts {
    /// The accounts the plug-ins declare.
    public private(set) var all: [DiscoveredAccount] = []
    /// How this computer signs in to web services, set by the app at launch.
    public var webSignIns = WebSignInServices()
    /// Browsers of this computer that are signed in, when the user must choose one.
    public private(set) var browserChoice: (pluginID: String, sessions: [BrowserSession])?

    /// The user left this plug-in's account.
    var onSignedOut: (String) -> Void = { _ in }

    private let plugins: InstalledPlugins
    /// By account, or by plug-in for those with an account of their own.
    private var states: [String: PluginAccountState] = [:]
    private var signIns: [String: Task<Void, Never>] = [:]
    private var waitingForBrowser: [String: CheckedContinuation<PluginAccountStatus, Error>] = [:]
    private var renewing: Task<Void, Never>?

    init(plugins: InstalledPlugins) { self.plugins = plugins }

    // MARK: Reading

    /// The state of this plug-in's account, shared or not.
    public subscript(pluginID: String) -> PluginAccountState { states[key(pluginID)] ?? PluginAccountState() }

    public func isSignedIn(_ pluginID: String) -> Bool {
        if case .signedIn = self[pluginID].phase { return true }
        return false
    }

    public func canImportFromBrowser(_ pluginID: String) -> Bool { webSignIns[pluginID]?.browserSessions != nil }

    private func accountID(_ pluginID: String) -> String? { plugins[pluginID]?.manifest?.account?.id }
    private func key(_ pluginID: String) -> String { accountID(pluginID) ?? pluginID }
    private func sharing(_ accountID: String) -> [DiscoveredPlugin] { plugins.inUse.filter { $0.manifest?.account?.id == accountID } }
    private func setting(_ pluginID: String) -> PluginSettingDefinition? { plugins[pluginID]?.manifest?.accountSettingDefinition }

    private func change(_ pluginID: String, _ edit: (inout PluginAccountState) -> Void) {
        edit(&states[key(pluginID), default: PluginAccountState()])
        plugins.didChange.send()
    }

    // MARK: What the user types and chooses

    public func setField(_ field: String, to value: String, of pluginID: String) { change(pluginID) { $0.setField(field, value: value) } }

    public func setMode(_ mode: String, of pluginID: String) { change(pluginID) { $0.setMode(mode) } }

    // MARK: Signing in

    /// Signs in with the fields typed. The service may ask to go on in a window or in the browser.
    public func signIn(_ pluginID: String) {
        guard let runtime = plugins.runtime(pluginID), let setting = setting(pluginID) else { return }
        let typed = self[pluginID].fields
        begin(pluginID) { [self] in
            let first = try await runtime.login(key: setting.key, fields: typed)
            try Task.checkCancellation()
            guard let url = first.openURL.flatMap(URL.init(string:)) else {
                save(typed, of: pluginID)
                if await renewed(with: typed, pluginID) { return }
                return apply(first, to: pluginID)
            }
            if let web = webSignIns.signIn(for: pluginID) {
                change(pluginID) { $0.waitForBrowser(url, openFailed: false) }
                let fields = try await web.interactiveLoginFields()
                try Task.checkCancellation()
                let status = try await runtime.login(key: setting.key, fields: fields)
                try Task.checkCancellation()
                save(fields, of: pluginID)
                apply(status, to: pluginID)
            } else {
                let opened = SafeStorage.openURL(url)
                change(pluginID) { $0.waitForBrowser(url, openFailed: !opened) }
                let status = try await browserAnswer(to: pluginID)
                try Task.checkCancellation()
                apply(status, to: pluginID)
            }
        }
    }

    /// Uses a browser already signed in. With several, `browserChoice` asks which.
    public func importFromBrowser(_ pluginID: String) {
        guard let find = webSignIns[pluginID]?.browserSessions else { return }
        begin(pluginID) { [self] in
            let sessions = try await Task.detached(priority: .userInitiated) { try find() }.value
            try Task.checkCancellation()
            if sessions.count == 1 { return importSession(sessions[0], for: pluginID) }
            if !sessions.isEmpty { browserChoice = (pluginID, sessions) }
            change(pluginID) { $0.signOut() }
        }
    }

    public func choose(_ session: BrowserSession) {
        if let pluginID = browserChoice?.pluginID { importSession(session, for: pluginID) }
    }

    private func importSession(_ session: BrowserSession, for pluginID: String) {
        guard let runtime = plugins.runtime(pluginID), let setting = setting(pluginID) else { return }
        begin(pluginID) { [self] in
            let fields = try await Task.detached(priority: .userInitiated) { try session.loginFields() }.value
            try Task.checkCancellation()
            save(fields, of: pluginID)
            if await renewed(with: fields, pluginID) { return }
            let status = try await runtime.login(key: setting.key, fields: fields)
            try Task.checkCancellation()
            apply(status, to: pluginID)
        }
    }

    public func cancelBrowserChoice() {
        guard browserChoice != nil else { return }
        browserChoice = nil
        plugins.didChange.send()
    }

    public func cancelSignIn(_ pluginID: String) {
        browserChoice = nil
        webSignIns.signIn(for: pluginID)?.cancelInteractiveSignIn()
        signIns.removeValue(forKey: pluginID)?.cancel()
        waitingForBrowser.removeValue(forKey: pluginID)?.resume(throwing: PluginError(code: .cancelled, message: "Cancelled"))
        change(pluginID) { $0.cancelSignIn() }
    }

    /// Runs one sign-in at a time for a plug-in, and says why it failed.
    private func begin(_ pluginID: String, _ work: @escaping () async throws -> Void) {
        signIns[pluginID]?.cancel()
        browserChoice = nil
        change(pluginID) { $0.beginSignIn() }
        signIns[pluginID] = Task {
            do { try await work() } catch {
                if !Task.isCancelled { fail(error, pluginID) }
            }
        }
    }

    private func fail(_ error: Error, _ pluginID: String) {
        change(pluginID) { state in
            if let setting = setting(pluginID) { state.fail(message: error.localizedDescription, setting: setting) }
        }
    }

    /// The plug-in reports the end of a sign-in done in the browser; gives up after five minutes.
    private func browserAnswer(to pluginID: String) async throws -> PluginAccountStatus {
        try await withThrowingTaskGroup(of: PluginAccountStatus.self) { group in
            group.addTask { @MainActor in
                try await withCheckedThrowingContinuation { answer in
                    self.waitingForBrowser[pluginID]?.resume(throwing: PluginError(code: .cancelled, message: "Cancelled"))
                    self.waitingForBrowser[pluginID] = answer
                }
            }
            // Always answers, so that a sign-in given up doesn't wait forever.
            group.addTask { @MainActor in
                var error = PluginError(code: .startTimeout, message: "Sign in timed out after 5 minutes.")
                if (try? await Task.sleep(nanoseconds: 300_000_000_000)) == nil { error = PluginError(code: .cancelled, message: "Cancelled") }
                self.waitingForBrowser.removeValue(forKey: pluginID)?.resume(throwing: error)
                throw error
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    /// A plug-in says where its account stands, in answer to a sign-in or by itself.
    func received(_ status: PluginAccountStatus, from pluginID: String) {
        if let waiting = waitingForBrowser.removeValue(forKey: pluginID) { waiting.resume(returning: status) }
        else { apply(status, to: pluginID) }
    }

    private func apply(_ status: PluginAccountStatus, to pluginID: String) {
        guard let setting = setting(pluginID), let registry = plugins.registry else { return }
        var name: PluginAccountState.Persistence = .unchanged
        change(pluginID) { name = $0.apply(status, setting: setting) }
        guard case .cacheDisplayName(let name) = name else { return }
        let files = registry.settingsStore(for: pluginID), accounts = registry.accountStore(), accountID = accountID(pluginID)
        Task.detached(priority: .utility) {
            try? files.setCachedAccountDisplayName(name)
            guard let name, let accountID else { return }
            var record = accounts.load(accountID: accountID) ?? StoredAccountRecord(accountID: accountID)
            record.displayName = name
            record.updatedAt = Date()
            try? accounts.save(record)
        }
    }

    // MARK: Signing out

    public func signOut(_ pluginID: String) {
        guard let registry = plugins.registry else { return }
        cancelBrowserChoice()
        let accountID = accountID(pluginID)
        let shared = accountID.map { sharing($0).map(\.id) } ?? [pluginID]
        Task {
            for id in webSignIns.pluginIDs where shared.contains(id) { await webSignIns.signIn(for: id)?.signOut() }
            if let accountID {
                try? registry.accountStore().clear(accountID: accountID)
                tellBorrowers(of: accountID)
            }
            for id in shared {
                _ = try? await registry.runtime(for: id)?.logout()
                try? registry.settingsStore(for: id).clearAccountSecrets()
                onSignedOut(id)
            }
            change(pluginID) { $0.signOut(clearExpiry: accountID != nil) }
        }
    }

    /// The plug-ins of this account are gone, and what was saved of it must go too.
    func forget(_ account: DiscoveredAccount) {
        try? plugins.registry?.accountStore().clear(accountID: account.id)
        tellBorrowers(of: account.id)
        states[account.id] = nil
    }

    // MARK: Staying signed in

    /// Asks the service where each account stands, without starting a plug-in that has none.
    public func check() {
        guard let registry = plugins.registry else { return }
        for plugin in plugins.inUse where plugins.enabled.contains(plugin.id) {
            guard setting(plugin.id) != nil, let runtime = registry.runtime(for: plugin.id) else { continue }
            let known = isSignedIn(plugin.id) || hasSavedSignIn(plugin.id)
            Task {
                let running = await runtime.isRunning()
                guard known || running, let status = try? await runtime.accountStatus() else { return }
                received(status, from: plugin.id)
                if status.status == "signedIn", webSignIns.signIn(for: plugin.id)?.fieldPolicy.needsAccountNameResolution(status.displayName) == true {
                    _ = await renew(plugin.id)
                }
            }
        }
    }

    /// At launch: gives plug-ins that lost their session the saved one, then renews each of them.
    func renewAll() {
        let signedIn = webSignIns.pluginIDs.filter { id in
            webSignIns.signIn(for: id) != nil && plugins.enabled.contains(id) && plugins[id]?.isEnabledEligible == true
                && (isSignedIn(id) || hasSavedSignIn(id))
        }
        guard !signedIn.isEmpty else { return }
        renewing?.cancel()
        renewing = Task(priority: .utility) {
            for id in signedIn where !Task.isCancelled { await restore(id) }
            for id in signedIn where !Task.isCancelled { _ = await renew(id) }
        }
    }

    private func restore(_ pluginID: String) async {
        guard let runtime = plugins.runtime(pluginID), let web = webSignIns.signIn(for: pluginID),
              (try? await runtime.accountStatus())?.status != "signedIn" else { return }
        let fields = web.fieldPolicy.restoredLoginFields { savedSecret($0, of: pluginID) }
        guard !fields.isEmpty, let status = try? await runtime.login(key: "account", fields: fields), status.status == "signedIn" else { return }
        apply(status, to: pluginID)
    }

    /// Renews a web session without asking the user. False when this can't be done.
    func renew(_ pluginID: String, forPlaylist playlistID: String? = nil) async -> Bool {
        guard let runtime = plugins.runtime(pluginID), let web = webSignIns.signIn(for: pluginID) else { return false }
        return await WebSignInFlow.refresh(
            web, savedSecret: { self.savedSecret($0, of: pluginID) }, preferredPlaylistID: playlistID,
            login: { fields in
                self.save(fields, of: pluginID)
                guard let status = try? await runtime.login(key: "account", fields: fields) else { return false }
                self.apply(status, to: pluginID)
                return status.status == "signedIn"
            },
            expired: { self.markExpired(pluginID) })
    }

    func markExpired(_ pluginID: String) { change(pluginID) { $0.markSessionExpired() } }

    /// Some web services only answer after their session was renewed with the fields just given.
    private func renewed(with fields: [String: String], _ pluginID: String) async -> Bool {
        guard let web = webSignIns.signIn(for: pluginID), await web.seedLoginFields(fields) else { return false }
        return await renew(pluginID)
    }

    // MARK: Saved sign-ins

    private func hasSavedSignIn(_ pluginID: String) -> Bool {
        accountID(pluginID).flatMap { plugins.registry?.accountStore().load(accountID: $0)?.hasCredentials } == true
            || plugins.files(pluginID)?.hasAccountSecrets == true
    }

    private func savedSecret(_ key: String, of pluginID: String) -> String? {
        let shared = accountID(pluginID).flatMap { plugins.registry?.accountStore().load(accountID: $0)?.credentials[key] }
        return shared?.trimmed ?? plugins.files(pluginID)?.loadSecretsDict()[key]?.stringValue?.trimmed
    }

    /// Keeps what signing in gave with the account, and with every plug-in that shares it.
    private func save(_ fields: [String: String], of pluginID: String) {
        guard let registry = plugins.registry else { return }
        let accountID = accountID(pluginID)
        for id in accountID.map({ sharing($0).map(\.id) }) ?? [pluginID] {
            let files = registry.settingsStore(for: id)
            let before = files.loadSecretsDict()
            var secrets = before
            for key in webSignIns[id]?.fieldPolicy.savedSecretKeys ?? [] {
                if let value = fields[key]?.trimmed { secrets[key] = .string(value) }
            }
            if secrets != before { try? files.saveSecretsDict(secrets) }
        }
        guard let accountID else { return }
        let accounts = registry.accountStore(), before = accounts.load(accountID: accountID)
        var record = before ?? StoredAccountRecord(accountID: accountID)
        for (key, value) in webSignIns.persistentAccountFields(fields) {
            guard let value = value.trimmed else { continue }
            if key == "displayName" { record.displayName = value } else { record.credentials[key] = value }
        }
        guard record.displayName != before?.displayName || record.credentials != before?.credentials ?? [:] else { return }
        record.updatedAt = Date()
        try? accounts.save(record)
        tellBorrowers(of: accountID)
    }

    /// Gives plug-ins allowed to borrow this account its session as it is now, or takes it back.
    private func tellBorrowers(of accountID: String) {
        for plugin in plugins.inUse where plugin.manifest?.borrowsAccount?.id == accountID { plugins.sendSettings(to: plugin.id) }
    }

    // MARK: Reading the disk

    /// The name of each account signed in when the app last ran. Accounts saved before plug-ins
    /// shared them are moved to a record of their own. Call it off the main actor.
    nonisolated static func readNames(_ found: [DiscoveredPlugin], registry: PluginRegistry) -> [String: String] {
        let own = found.filter { !$0.overriddenByUnpacked && $0.manifest != nil }
        var names: [String: String] = [:]
        for plugin in own where plugin.manifest?.account == nil {
            names[plugin.id] = registry.settingsStore(for: plugin.id).cachedAccountDisplayName()
        }
        let accounts = registry.accountStore()
        for account in DiscoveredAccount.group(from: found) {
            let files = account.pluginIDs.map(registry.settingsStore(for:))
            let oldName = files.lazy.compactMap { $0.cachedAccountDisplayName() }.first { !$0.isEmpty }
            if let record = accounts.load(accountID: account.id) {
                names[account.id] = record.displayName ?? oldName
                continue
            }
            var secrets: [String: String] = [:]
            for file in files { secrets.merge(file.loadSecretsDict().compactMapValues { $0.stringValue?.trimmed }) { $1 } }
            guard !secrets.isEmpty || oldName != nil else { continue }
            try? accounts.save(StoredAccountRecord(accountID: account.id, displayName: oldName, credentials: secrets))
            names[account.id] = oldName
        }
        return names.filter { !$0.value.isEmpty }
    }

    /// Shows the accounts of the plug-ins found, signed in under the names they had.
    func show(names: [String: String]) {
        all = DiscoveredAccount.group(from: plugins.all)
        for (key, name) in names { states[key, default: PluginAccountState()].restoreCachedName(name) }
    }
}

private extension String {
    /// Nil when nothing is left.
    var trimmed: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
