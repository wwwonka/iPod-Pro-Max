import AppLogic
import PluginKit
import SwiftCrossUI

/// An account signed in, or on the way.
struct ConnectedAccountRow: View {
    var account: DiscoveredAccount
    var controller: PluginController

    private var accounts: ServiceAccounts { controller.accounts }

    var body: some View {
        let state = accounts[account.primaryPluginID]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                AccountIcon(account: account, size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    AccountName(account: account, weight: .semibold)
                    SettingsDetail(account.title(state)).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 8) {
                    if case .signedIn = state.phase {
                        if state.sessionExpired {
                            if accounts.canImportFromBrowser(account) {
                                ConnectButton(title: "Import from Browser…", connection: .browser, account: account, controller: controller)
                            }
                            ConnectButton(title: "Sign In Again…", connection: .signIn, account: account, controller: controller)
                        }
                        if account.wasAdded { RemoveAccountButton(account: account, controller: controller) }
                        Button("Sign Out") { accounts.signOut(account.primaryPluginID) }
                    } else {
                        ProgressView()
                        Button("Cancel") { accounts.cancelSignIn(account.primaryPluginID) }
                    }
                }
            }

            if !account.sections.isEmpty {
                HStack(spacing: 6) {
                    SettingsDetail("Sections:")
                    ForEach(account.sections, id: \.self) { SettingsBadge(text: $0.displayName) }
                }
            }
            if let link = state.linkToOpen { SignInLink(address: link) }
            AccountFollowUp(account: account, accounts: accounts)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// An account the user can connect.
struct AvailableAccountRow: View {
    var account: DiscoveredAccount
    var controller: PluginController

    @State private var showsFields = false

    private var accounts: ServiceAccounts { controller.accounts }

    var body: some View {
        let state = accounts[account.primaryPluginID]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                AccountIcon(account: account, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    AccountName(account: account, weight: .medium)
                    if !account.summary.isEmpty { SettingsDetail(account.summary).lineLimit(1) }
                }
                Spacer()
                if !account.fields.isEmpty {
                    Button(showsFields ? "Hide Cookie" : "Cookie…") { showsFields.toggle() }
                        .buttonStyle(.borderless)
                        .foregroundColor(MacColor.secondaryText)
                        .disabled(!AppModel.shared.settings.hasLibrary || !account.isAvailable)
                }
                if accounts.canImportFromBrowser(account) {
                    ConnectButton(title: "Import from Browser…", connection: .browser, account: account, controller: controller)
                }
                ConnectButton(title: account.oauth ? "Sign In…" : "Sign In", connection: .signIn, account: account, controller: controller,
                              isReady: account.oauth || state.isComplete(account.fields))
            }

            if !account.isAvailable { SettingsDetail("Not available on \(PluginPlatform.osDisplayName)") }
            if showsFields && !account.fields.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let help = account.help, !help.isEmpty { SettingsDetail(help) }
                    ForEach(account.fields, id: \.key) { field in
                        HStack(spacing: 8) {
                            Text(field.label).font(.system(size: 12)).frame(width: 120, alignment: .leading)
                            AccountField(field: field, pluginID: account.primaryPluginID, accounts: accounts)
                            ConnectButton(title: "Sign In", connection: .signIn, account: account, controller: controller,
                                          isReady: state.isFilled(field))
                        }
                    }
                }
                .padding(.top, 2)
            }
            AccountFollowUp(account: account, accounts: accounts)
            if account.wasAdded {
                HStack {
                    Spacer()
                    RemoveAccountButton(account: account, controller: controller)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// What is left to choose, then what went wrong.
private struct AccountFollowUp: View {
    var account: DiscoveredAccount
    var accounts: ServiceAccounts

    var body: some View {
        if let choice = accounts.browserChoice, choice.pluginID == account.primaryPluginID {
            BrowserChoice(service: account.name, sessions: choice.sessions, accounts: accounts)
        }
        if let problem = accounts[account.primaryPluginID].errorMessage, !problem.isEmpty {
            SettingsDetail(problem, isProblem: true)
        }
    }
}

private struct AccountIcon: View {
    var account: DiscoveredAccount
    var size: Double

    var body: some View {
        if account.id == "google" {
            Symbol(name: "google", size: size, pointSize: size * 0.78, tint: .primary)
        } else {
            PluginBadgeView(badge: account.badgeSVG, size: size)
        }
    }
}

private struct AccountName: View {
    var account: DiscoveredAccount
    var weight: Font.Weight

    var body: some View {
        HStack(spacing: 6) {
            Text(account.name).font(.system(size: 13, weight: weight))
            if account.hasCommunityPlugin { SettingsBadge(text: "Community") }
            if account.isUnpacked { SettingsBadge(text: "Unpacked", isHighlighted: true) }
        }
    }
}

/// Connects the account, after the user accepts what its plug-ins do.
private struct ConnectButton: View {
    var title: String
    var connection: PluginController.Connection
    var account: DiscoveredAccount
    var controller: PluginController
    var isReady = true

    @Environment(\.presentAlert) private var presentAlert

    var body: some View {
        Button(title) {
            Task {
                if let question = controller.questionBeforeConnecting(account), await presentAlert(question) == nil { return }
                controller.connect(account, by: connection)
            }
        }
        .disabled(!AppModel.shared.settings.hasLibrary || !account.isAvailable || !isReady)
    }
}

private struct RemoveAccountButton: View {
    var account: DiscoveredAccount
    var controller: PluginController

    @Environment(\.presentAlert) private var presentAlert

    var body: some View {
        Button("Remove…") {
            Task {
                guard let answer = await presentAlert(controller.questionBeforeRemovingPlugins(of: account)) else { return }
                controller.removeAddedPlugins(of: account, deletingData: answer == .alternative)
            }
        }
        .buttonStyle(.borderless)
        .foregroundColor(MacColor.secondaryText)
    }
}
