import AppLogic
import PluginKit
import SwiftCrossUI

/// The account of one plug-in, inside its card (`PLG-10`).
struct PluginAccountSetting: View {
    var plugin: DiscoveredPlugin
    var setting: PluginSettingDefinition
    var controller: PluginController

    @Environment(\.presentAlert) private var presentAlert

    private var accounts: ServiceAccounts { controller.accounts }

    var body: some View {
        let state = accounts[plugin.id]
        VStack(alignment: .leading, spacing: 8) {
            if let label = setting.label {
                Text(label).font(.system(size: 12, weight: .medium))
            }
            if setting.autoIdentity == true { modes(state.mode) }

            if setting.autoIdentity == true && state.mode == "auto" {
                automaticIdentity(state)
            } else {
                switch state.phase {
                case .signedIn:
                    HStack {
                        Text(state.title).font(.system(size: 12))
                        Spacer()
                        Button("Sign Out") { accounts.signOut(plugin.id) }
                    }
                case .signingIn, .waitingForBrowser:
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(state.title).font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
                            Spacer()
                            Button("Cancel") { accounts.cancelSignIn(plugin.id) }
                        }
                        if let link = state.linkToOpen { SignInLink(address: link) }
                    }
                case .signedOut:
                    signIn(state)
                }
            }

            if let problem = state.errorMessage, !problem.isEmpty { SettingsDetail(problem, isProblem: true) }
        }
    }

    private func modes(_ current: String) -> some View {
        HStack(spacing: 8) {
            ForEach(["auto", "account"], id: \.self) { mode in
                let selected = current == mode
                Text(mode == "auto" ? "Automatic identity" : "My account")
                    .font(.system(size: 12))
                    .foregroundColor(selected ? AppAccent.color : MacColor.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 1, opacity: selected ? 0.11 : 0.03)))
                    .onTapGesture { accounts.setMode(mode, of: plugin.id) }
            }
        }
    }

    private func automaticIdentity(_ state: PluginAccountState) -> some View {
        HStack {
            if case .signedIn = state.phase {
                Text(state.title).font(.system(size: 12))
            } else {
                Text("Automatic identity").font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
            }
            Spacer()
            Button("New Identity") {
                Task {
                    if await presentAlert(controller.questionBeforeNewIdentity(for: plugin)) != nil { accounts.signOut(plugin.id) }
                }
            }
        }
    }

    private func signIn(_ state: PluginAccountState) -> some View {
        let fields = setting.fields ?? []
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(fields, id: \.key) { field in
                HStack(spacing: 8) {
                    Text(field.label).frame(width: 110, alignment: .leading)
                    AccountField(field: field, pluginID: plugin.id, accounts: accounts)
                }
            }
            HStack {
                if accounts.canImportFromBrowser(plugin.id) {
                    Button("Import from Browser…") { accounts.importFromBrowser(plugin.id) }
                }
                Spacer()
                Button(setting.oauth == true ? "Sign In…" : "Sign In") { accounts.signIn(plugin.id) }
                    .disabled(!state.isComplete(fields))
            }
            if let choice = accounts.browserChoice, choice.pluginID == plugin.id {
                BrowserChoice(service: plugin.name, sessions: choice.sessions, accounts: accounts)
            }
        }
    }
}
