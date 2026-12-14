import AppLogic
import PluginKit
import SwiftCrossUI

/// A plug-in in Settings › Advanced: turning it on, how it is doing and its settings.
struct PluginCardView: View {
    var card: PluginCard
    var controller: PluginController

    @Environment(\.presentAlert) private var presentAlert
    @Environment(\.openWindow) private var openWindow

    private var plugin: DiscoveredPlugin { card.plugin }

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(Array(card.notices.enumerated()), id: \.offset) { _, text in line(text) }
                if let problem = card.problem {
                    Divider()
                    HStack(spacing: 8) {
                        SettingsDetail(problem, isProblem: true).lineLimit(1)
                        Spacer()
                        if card.canRestart { Button("Restart") { Task { await controller.restart(plugin.id) } } }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                ForEach(Array(card.activity.enumerated()), id: \.offset) { _, text in line(text) }
                ForEach(card.settings, id: \.key) { setting in
                    Divider()
                    PluginSettingRow(plugin: plugin, setting: setting, controller: controller)
                }
                Divider()
                actions
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            PluginBadgeView(badge: plugin.badgeSVG, size: 24).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(card.isDimmed ? MacColor.secondaryText : Color.adaptive(light: .black, dark: .white))
                        .lineLimit(1)
                    if !plugin.version.isEmpty { SettingsDetail(plugin.version) }
                    if plugin.isUnpacked { SettingsBadge(text: "Unpacked", isHighlighted: true) }
                    if card.isRunning { ProgressView() }
                    if card.problem != nil { Text("●").font(.system(size: 10)).foregroundColor(MacColor.red) }
                }
                if let description = plugin.manifest?.description, !description.isEmpty { SettingsDetail(description).lineLimit(1) }
                if let roles = plugin.manifest?.knownRoles, !roles.isEmpty { badges(roles).padding(.top, 2) }
            }
            Spacer()
            Toggle("", isOn: Binding(get: { card.isOn }, set: turn))
                .toggleStyle(.switch)
                .disabled(!plugin.isEnabledEligible || !AppModel.shared.settings.hasLibrary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// Four to a row, to fit a narrow window.
    private func badges(_ roles: [PluginRole]) -> some View {
        let rows = stride(from: 0, to: roles.count, by: 4).map { Array(roles[$0..<min($0 + 4, roles.count)]) }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4) {
                    ForEach(row, id: \.self) { SettingsBadge(text: $0.badgeLabel, weight: .regular) }
                }
            }
        }
    }

    @ViewBuilder
    private func line(_ text: String) -> some View {
        Divider()
        SettingsDetail(text).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if plugin.isUnpacked { Button("Reload") { controller.installer.reloadUnpacked(plugin) } }
            if card.showsLog {
                Button("Show Log") {
                    controller.logs.open(plugin.id)
                    openWindow(id: "plugin-log")
                }
            }
            Spacer()
            Button(plugin.isUnpacked ? "Remove" : "Remove Plug-in…", action: remove)
                .buttonStyle(.borderless)
                .foregroundColor(MacColor.secondaryText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func turn(on: Bool) {
        Task {
            let question = on ? controller.questionBeforeEnabling(plugin) : await controller.questionBeforeDisabling(plugin)
            if let question, await presentAlert(question) == nil { return }
            if on { controller.enable(plugin) } else { await controller.disable(plugin.id) }
        }
    }

    private func remove() {
        if plugin.isUnpacked { return controller.installer.removeUnpacked(plugin) }
        Task {
            guard let answer = await presentAlert(controller.questionBeforeRemoving(plugin)) else { return }
            controller.installer.uninstall(plugin.id, deletingSettings: answer == .alternative)
        }
    }
}
