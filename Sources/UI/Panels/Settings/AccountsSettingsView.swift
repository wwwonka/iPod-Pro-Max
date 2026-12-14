import AppLogic
import PluginKit
import SwiftCrossUI

/// Settings › Accounts (ADR-008): the accounts the plug-ins declare, connected or not, and the iPod
/// sections each one feeds.
struct AccountsSettingsTabView: View {
    @State private var plugins = Watched(AppModel.shared.plugins, \.didChange)
    @State private var isAdding = false

    private var controller: PluginController { plugins.value }
    private var accounts: ServiceAccounts { controller.accounts }
    private var hasLibrary: Bool { AppModel.shared.settings.hasLibrary }

    var body: some View {
        let connected = accounts.connected, available = accounts.available
        let showsAvailable = !available.isEmpty && (connected.isEmpty || isAdding)
        VStack(alignment: .leading, spacing: 22) {
            if !hasLibrary {
                Caption("Open an iPod library to connect and store accounts.")
            }

            if accounts.all.isEmpty {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No account services available.").font(.system(size: 13, weight: .medium))
                        SettingsDetail("Drag a .ippmplugin file onto Settings or click Add Plug-in… below.")
                    }
                    .padding(12)
                }
            } else {
                SettingsGroup("Connected Accounts") {
                    if connected.isEmpty {
                        Text("No accounts connected yet. Add an account below to sync your online playlists and media.")
                            .font(.system(size: 12))
                            .foregroundColor(MacColor.secondaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    } else {
                        rows(connected) { ConnectedAccountRow(account: $0, controller: controller) }
                    }
                }
                if showsAvailable {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SettingsTitle("Add an account")
                            Spacer()
                            if !connected.isEmpty {
                                Button("Hide") { isAdding = false }
                                    .buttonStyle(.borderless)
                                    .foregroundColor(MacColor.secondaryText)
                            }
                        }
                        SettingsCard { rows(available) { AvailableAccountRow(account: $0, controller: controller) } }
                    }
                }
            }

            HStack(spacing: 10) {
                if !available.isEmpty, !showsAvailable {
                    Button("Add an account…") { isAdding = true }
                }
                InstallPluginButton(title: "Add Plug-in…", confirm: "Add Plug-in")
                Spacer()
            }

            Caption("Account tokens and cookies are stored on this iPod, unencrypted.")
        }
        .task {
            controller.installer.isReviewedInSettings = true
            accounts.check()
        }
    }

    private func rows<Row: View>(_ shown: [DiscoveredAccount], @ViewBuilder _ row: @escaping (DiscoveredAccount) -> Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Divider() }
                row(account)
            }
        }
    }
}
