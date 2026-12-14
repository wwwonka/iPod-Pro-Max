import AppLogic
import PluginKit
import SwiftCrossUI

/// What Settings › Accounts and the plug-ins with an account of their own both show.

/// What the user types to sign in.
struct AccountField: View {
    var field: PluginAccountField
    var pluginID: String
    var accounts: ServiceAccounts

    var body: some View {
        let text = Binding<String>(
            get: { accounts[pluginID].fields[field.key] ?? "" },
            set: { accounts.setField(field.key, to: $0, of: pluginID) })
        if field.isSecret {
            SecureField(field.placeholder ?? "", text: text)
        } else {
            TextField(field.placeholder ?? "", text: text)
        }
    }
}

/// The page to open by hand when the browser did not open.
struct SignInLink: View {
    var address: String

    var body: some View {
        HStack(spacing: 8) {
            SettingsDetail(address).lineLimit(1)
            Button("Copy Link") { copyToClipboard(address) }
        }
    }
}

/// Several browsers are signed in: the user chooses one.
struct BrowserChoice: View {
    var service: String
    var sessions: [BrowserSession]
    var accounts: ServiceAccounts

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsDetail("\(service) session found in multiple browsers — choose one:")
            ForEach(sessions) { session in
                HStack {
                    Text(session.title).font(.system(size: 12))
                    Spacer()
                    Button("Import") { accounts.choose(session) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { accounts.cancelBrowserChoice() }.buttonStyle(.borderless)
            }
        }
        .padding(.top, 2)
    }
}
