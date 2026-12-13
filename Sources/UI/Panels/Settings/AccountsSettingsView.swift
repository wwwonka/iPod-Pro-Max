import Foundation
import PluginKit
import SwiftCrossUI

/// Settings → Accounts (ADR-008): built dynamically from plug-in manifests.
/// Groups plug-ins by shared `account`, shows the iPod sections each account feeds,
/// and lets the user connect, import from browser, sign out, or add `.ippmplugin` packages.
struct AccountsSettingsTabView: View {
    @Environment(\.chooseFile) private var chooseFile
    @Environment(\.presentAlert) private var presentAlert

    @State private var revision = 0
    @State private var expandedManualAccountIDs: Set<String> = []
    @State private var showAddAccountPicker = false

    private var controller: PluginController { .shared }
    private var hasLibrary: Bool { SettingsController.shared.hasLibrary }

    private var allAccounts: [DiscoveredAccount] {
        controller.accounts
    }

    private var activeAccounts: [DiscoveredAccount] {
        allAccounts.filter { isAccountConnectedOrActive($0.id) }
    }

    private var disconnectedAccounts: [DiscoveredAccount] {
        allAccounts.filter { !isAccountConnectedOrActive($0.id) }
    }

    var body: some View {
        let _ = revision
        VStack(alignment: .leading, spacing: 22) {
            if !hasLibrary {
                Caption("Open an iPod library to connect and store accounts.")
            }

            if allAccounts.isEmpty {
                emptyState
                footerButtons(showAddAccountButton: false)
            } else {
                connectedSection
                addAccountSection
                footerButtons(showAddAccountButton: !activeAccounts.isEmpty && !disconnectedAccounts.isEmpty && !showAddAccountPicker)
            }

            Caption("Account tokens and cookies are stored on this iPod, unencrypted.")
        }
        .task {
            controller.settingsPluginsTabActive = true
            controller.observe("accounts-tab") { revision += 1 }
            controller.onAccountsTabOpened()
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        card {
            VStack(alignment: .leading, spacing: 8) {
                Text("No account services available.")
                    .font(.system(size: 13, weight: .medium))
                Text("Drag a .ippmplugin file onto Settings or click Add Plug-in… below.")
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
            }
            .padding(12)
        }
    }

    // MARK: - Connected Accounts

    @ViewBuilder
    private var connectedSection: some View {
        if activeAccounts.isEmpty {
            group("Connected Accounts") {
                Text("No accounts connected yet. Add an account below to sync your online playlists and media.")
                    .font(.system(size: 12))
                    .foregroundColor(MacColor.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
        } else {
            group("Connected Accounts") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(activeAccounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 { Divider() }
                        connectedAccountRow(account)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func connectedAccountRow(_ account: DiscoveredAccount) -> some View {
        let state = controller.accountState(for: account.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                accountIcon(account, size: 24)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(account.name)
                            .font(.system(size: 13, weight: .semibold))
                        if account.hasCommunityPlugin {
                            badgePill("Community", accent: false)
                        }
                        if account.isUnpacked {
                            badgePill("Unpacked", accent: true)
                        }
                    }

                    statusSubtitle(account: account, state: state)
                }

                Spacer()

                switch state.phase {
                case .signedIn:
                    HStack(spacing: 8) {
                        if state.sessionExpired {
                            if supportsBrowserImport(for: account) {
                                Button("Import from Browser…") {
                                    startBrowserImport(account: account)
                                }
                                .disabled(!hasLibrary || !account.isAvailable)
                            }
                            Button("Sign In Again…") { startSignIn(account: account) }
                                .disabled(!hasLibrary || !account.isAvailable)
                        }
                        if account.hasCommunityPlugin || account.isUnpacked {
                            Button("Remove…") { promptRemoveCommunity(account) }
                                .buttonStyle(.borderless)
                                .foregroundColor(MacColor.secondaryText)
                        }
                        Button("Sign Out") { controller.signOut(account: account) }
                    }
                case .signingIn, .waitingForBrowser:
                    HStack(spacing: 8) {
                        ProgressView()
                        Button("Cancel") { controller.cancelSignIn(account: account) }
                    }
                case .signedOut:
                    Button("Sign In…") { startSignIn(account: account) }
                        .disabled(!hasLibrary || !account.isAvailable)
                }
            }

            if !account.sections.isEmpty {
                sectionsRow(account: account)
            }

            if case .waitingForBrowser(let url, let openFailed) = state.phase, openFailed {
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                        .lineLimit(1)
                    Button("Copy Link") { copyToClipboard(url.absoluteString) }
                }
            }

            browserImportChoicesView(for: account)

            if let err = state.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func statusSubtitle(account: DiscoveredAccount, state: PluginController.AccountUIState) -> some View {
        switch state.phase {
        case .signedIn(let name):
            let detail = serviceHint(for: account)
            Text(detail.isEmpty ? "Signed in as \(name)" : "Signed in as \(name) · \(detail)")
                .font(.system(size: 11))
                .foregroundColor(MacColor.secondaryText)
                .lineLimit(1)
        case .signingIn:
            Text("Signing in…")
                .font(.system(size: 11))
                .foregroundColor(MacColor.secondaryText)
        case .waitingForBrowser:
            Text("Waiting for the browser…")
                .font(.system(size: 11))
                .foregroundColor(MacColor.secondaryText)
        case .signedOut:
            Text("Not signed in")
                .font(.system(size: 11))
                .foregroundColor(MacColor.secondaryText)
        }
    }

    // MARK: - Add an Account

    @ViewBuilder
    private var addAccountSection: some View {
        if !disconnectedAccounts.isEmpty && (activeAccounts.isEmpty || showAddAccountPicker) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Add an account")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.leading, 2)
                    Spacer()
                    if !activeAccounts.isEmpty {
                        Button("Hide") {
                            showAddAccountPicker = false
                        }
                        .buttonStyle(.borderless)
                        .foregroundColor(MacColor.secondaryText)
                    }
                }

                card {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(disconnectedAccounts.enumerated()), id: \.element.id) { index, account in
                            if index > 0 { Divider() }
                            addAccountRow(account)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func addAccountRow(_ account: DiscoveredAccount) -> some View {
        let state = controller.accountState(for: account.id)
        let manualExpanded = expandedManualAccountIDs.contains(account.id)
        let fields = account.fields
        let missingRequired = fields.contains { f in
            f.isRequired && (state.fields[f.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                accountIcon(account, size: 22)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.name)
                            .font(.system(size: 13, weight: .medium))
                        if account.hasCommunityPlugin {
                            badgePill("Community", accent: false)
                        }
                        if account.isUnpacked {
                            badgePill("Unpacked", accent: true)
                        }
                    }

                    let subtitleParts = addAccountSubtitleParts(for: account)
                    if !subtitleParts.isEmpty {
                        Text(subtitleParts.joined(separator: " · "))
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if !account.fields.isEmpty {
                    Button(manualExpanded ? "Hide Cookie" : "Cookie…") {
                        if manualExpanded {
                            expandedManualAccountIDs.remove(account.id)
                        } else {
                            expandedManualAccountIDs.insert(account.id)
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundColor(MacColor.secondaryText)
                    .disabled(!hasLibrary || !account.isAvailable)
                }

                if supportsBrowserImport(for: account) {
                    Button("Import from Browser…") {
                        startBrowserImport(account: account)
                    }
                    .disabled(!hasLibrary || !account.isAvailable)
                }

                Button(account.oauth ? "Sign In…" : "Sign In") {
                    startSignIn(account: account)
                }
                .disabled(!hasLibrary || !account.isAvailable || (!account.oauth && missingRequired))
            }

            if !account.isAvailable {
                Text("Not available on \(PluginPlatform.osDisplayName)")
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
            }

            if manualExpanded && !fields.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let help = account.help, !help.isEmpty {
                        Text(help)
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    }
                    ForEach(fields, id: \.key) { field in
                        let binding = Binding<String>(
                            get: { state.fields[field.key] ?? "" },
                            set: { controller.updateAccountField(accountID: account.id, key: field.key, value: $0) }
                        )
                        HStack(spacing: 8) {
                            Text(field.label)
                                .font(.system(size: 12))
                                .frame(width: 120, alignment: .leading)
                            if field.isSecret {
                                SecureField(field.placeholder ?? "", text: binding)
                            } else {
                                TextField(field.placeholder ?? "", text: binding)
                            }
                            Button("Sign In") {
                                startSignIn(account: account)
                            }
                            .disabled(!hasLibrary || !account.isAvailable || (state.fields[field.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .padding(.top, 2)
            }

            browserImportChoicesView(for: account)

            if let err = state.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.red)
            }

            if account.hasCommunityPlugin || account.isUnpacked {
                HStack {
                    Spacer()
                    Button("Remove…") { promptRemoveCommunity(account) }
                        .buttonStyle(.borderless)
                        .foregroundColor(MacColor.secondaryText)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Footer

    private func footerButtons(showAddAccountButton: Bool) -> some View {
        HStack(spacing: 10) {
            if showAddAccountButton {
                Button("Add an account…") { showAddAccountPicker = true }
            }
            Button("Add Plug-in…") { pickAndInstallPackage() }
                .disabled(!hasLibrary)
            Spacer()
        }
    }

    // MARK: - Helpers & Actions

    @ViewBuilder
    private func browserImportChoicesView(for account: DiscoveredAccount) -> some View {
        if controller.browserImportPluginID == account.primaryPluginID && !controller.browserImportChoices.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(account.name) session found in multiple browsers — choose one:")
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
                ForEach(controller.browserImportChoices) { candidate in
                    HStack {
                        Text(candidate.displayTitle)
                            .font(.system(size: 12))
                        Spacer()
                        Button("Import") {
                            controller.selectBrowserImportCandidate(candidate)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        controller.cancelBrowserImportChoices()
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.top, 2)
        }
    }

    private func isAccountConnectedOrActive(_ accountID: String) -> Bool {
        let state = controller.accountState(for: accountID)
        switch state.phase {
        case .signedIn, .signingIn, .waitingForBrowser:
            return true
        case .signedOut:
            return false
        }
    }

    private func supportsBrowserImport(for account: DiscoveredAccount) -> Bool {
        guard BrowserCookieImporter.isSupportedOnPlatform else { return false }
        return account.pluginIDs.contains("spotify") || account.pluginIDs.contains("youtube-music")
    }

    private func serviceHint(for account: DiscoveredAccount) -> String {
        let services = account.serviceNames.filter { $0.caseInsensitiveCompare(account.name) != .orderedSame }
        return services.joined(separator: ", ")
    }

    private func addAccountSubtitleParts(for account: DiscoveredAccount) -> [String] {
        var parts: [String] = []
        let svc = serviceHint(for: account)
        if !svc.isEmpty {
            parts.append(svc)
        }
        if !account.sections.isEmpty {
            parts.append(account.sections.map(\.displayName).joined(separator: ", "))
        }
        return parts
    }

    private func startSignIn(account: DiscoveredAccount) {
        if let prompt = controller.consentPrompt(forAccount: account) {
            Task {
                await presentAlert("\(prompt.title)\n\n\(prompt.message)") {
                    Button("Continue") {
                        controller.grantConsentAndEnable(forAccount: account)
                        controller.signIn(account: account)
                    }
                    Button("Cancel") {}
                }
            }
        } else {
            controller.signIn(account: account)
        }
    }

    private func startBrowserImport(account: DiscoveredAccount) {
        if let prompt = controller.consentPrompt(forAccount: account) {
            Task {
                await presentAlert("\(prompt.title)\n\n\(prompt.message)") {
                    Button("Continue") {
                        controller.grantConsentAndEnable(forAccount: account)
                        controller.importAccountFromBrowser(account: account)
                    }
                    Button("Cancel") {}
                }
            }
        } else {
            controller.importAccountFromBrowser(account: account)
        }
    }

    private func promptRemoveCommunity(_ account: DiscoveredAccount) {
        Task {
            await presentAlert("Remove community plug-in for “\(account.name)”?\n\nDo you also want to remove its stored account data from this iPod?") {
                Button("Keep Account Data") {
                    controller.removeCommunityPlugins(forAccount: account, deleteData: false)
                }
                Button("Delete Data Too") {
                    controller.removeCommunityPlugins(forAccount: account, deleteData: true)
                }
                Button("Cancel") {}
            }
        }
    }

    private func pickAndInstallPackage() {
        Task {
            guard let file = await chooseFile(
                title: "Choose a Plug-in Package (.ippmplugin)",
                defaultButtonLabel: "Add Plug-in",
                allowSelectingFiles: true,
                allowSelectingDirectories: false
            ) else { return }
            controller.inspectPackageForInstall(at: file)
        }
    }

    @ViewBuilder
    private func accountIcon(_ account: DiscoveredAccount, size: Double) -> some View {
        if account.id == "google" {
            Symbol(name: "google", size: size, pointSize: size * 0.78, tint: .primary)
        } else {
            PluginBadgeView(badge: account.badgeSVG, size: size)
        }
    }

    private func sectionsRow(account: DiscoveredAccount) -> some View {
        HStack(spacing: 6) {
            Text("Sections:")
                .font(.system(size: 11))
                .foregroundColor(MacColor.secondaryText)
            ForEach(account.sections, id: \.self) { section in
                Text(section.displayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(MacColor.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.5, opacity: 0.14)))
            }
        }
    }

    private func badgePill(_ title: String, accent: Bool) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(accent ? .white : MacColor.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(accent ? AppAccent.color : Color(white: 0.5, opacity: 0.14))
            )
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).padding(.leading, 2)
            card(content)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ZStack {
                RoundedRectangle(cornerRadius: 8).fill(MacColor.groupFill)
                RoundedRectangle(cornerRadius: 8).stroke(MacColor.groupBorder)
            })
    }
}
