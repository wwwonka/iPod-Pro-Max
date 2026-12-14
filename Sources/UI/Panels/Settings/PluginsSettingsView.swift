import AppLogic
import SwiftCrossUI

/// Settings › Advanced: the plug-ins that are not online accounts, and what they download
/// (`PLG-8` to `PLG-14`).
struct PluginsSettingsTabView: View {
    @Environment(\.chooseFile) private var chooseFile

    @State private var plugins = Watched(AppModel.shared.plugins, \.didChange)
    @State private var sharing = Watched(AppModel.shared.sharing, \.didChange)

    private var controller: PluginController { plugins.value }
    private var hasLibrary: Bool { AppModel.shared.settings.hasLibrary }

    var body: some View {
        let shown = controller.advancedPlugins
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                SettingsTitle("Download Sources & Advanced")
                Caption("Peer-to-peer and video download sources are disabled by default. Only enable sources you choose to use and are permitted to access.")
                    .padding(.leading, 2)
            }

            if shown.isEmpty {
                VStack(spacing: 14) {
                    Text("No plug-ins installed.").foregroundColor(MacColor.secondaryText)
                    InstallPluginButton(title: "Install Plug-in…", confirm: "Install")
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 44)
                .padding(.bottom, 12)
            } else {
                ForEach(shown, id: \.id) { plugin in
                    PluginCardView(card: controller.card(of: plugin, sharing: sharing.value.summary), controller: controller)
                }
                if !controller.downloadSources.isEmpty { DownloadSourcesCard(controller: controller) }
            }

            DownloadsCard(controller: controller)
            footer(canInstall: !shown.isEmpty)
        }
        .task {
            controller.installer.isReviewedInSettings = true
            controller.accounts.check()
        }
    }

    private func footer(canInstall: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if canInstall { InstallPluginButton(title: "Install Plug-in…", confirm: "Install") }
                if controller.developerMode {
                    Button("Load Unpacked…", action: loadUnpacked).disabled(!hasLibrary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("Developer Mode").font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
                    Toggle("", isOn: Binding(get: { controller.developerMode }, set: { controller.setDeveloperMode($0) }))
                        .toggleStyle(.switch)
                        .disabled(!hasLibrary)
                }
            }
            Caption("Plug-in passwords and tokens are stored on this iPod, unencrypted.")
        }
    }

    private func loadUnpacked() {
        Task {
            guard let folder = await chooseFile(title: "Choose an Unpacked Plug-in Folder", defaultButtonLabel: "Load",
                allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
            controller.installer.loadUnpacked(folder)
        }
    }
}
