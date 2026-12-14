import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

/// One setting a plug-in declares in its manifest (`PLG-8`).
struct PluginSettingRow: View {
    var plugin: DiscoveredPlugin
    var setting: PluginSettingDefinition
    var controller: PluginController

    @State private var isRevealed = false
    /// What the user is typing in a number, until it is accepted.
    @State private var typed: String?

    private var settings: PluginSettings { controller.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch settings.value(of: setting, of: plugin.id) {
            case .toggle(let isOn): toggle(isOn)
            case .text(let value): text(value)
            case .secret(let value): secret(value)
            case .number(let value): number(value)
            case .choice(let selected, let options): choice(selected, options)
            case .order(let items): order(items)
            case .folder(let folder):
                FolderSettingRow(title: setting.title, folder: folder, picker: "Choose \(setting.label ?? "Folder")",
                                 reset: { settings.resetFolder(setting, of: plugin.id) },
                                 choose: { save(.string($0.path)) })
            case .account: PluginAccountSetting(plugin: plugin, setting: setting, controller: controller)
            case .action(let state): action(state)
            case .note(let text): SettingsDetail(text)
            }
            if let help = setting.help, !help.isEmpty { SettingsDetail(help) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func save(_ value: JSONValue, now: Bool = true) { settings.set(value, for: setting, of: plugin.id, now: now) }

    private func toggle(_ isOn: Bool) -> some View {
        HStack {
            Text(setting.title)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { save(.bool($0)) })).toggleStyle(.switch)
        }
    }

    private func text(_ value: String) -> some View {
        HStack(spacing: 8) {
            Text(setting.title)
            Spacer()
            TextField(setting.placeholder ?? "", text: Binding(get: { value }, set: { save(.string($0), now: false) }))
                .frame(width: 220)
        }
    }

    private func secret(_ value: String) -> some View {
        let text = Binding<String>(get: { value }, set: { save(.string($0), now: false) })
        return HStack(spacing: 8) {
            Text(setting.title)
            Spacer()
            if isRevealed {
                TextField(setting.placeholder ?? "", text: text).frame(width: 185)
            } else {
                SecureField(setting.placeholder ?? "", text: text).frame(width: 185)
            }
            Button(isRevealed ? "Hide" : "Show") { isRevealed.toggle() }
        }
    }

    private func number(_ value: Int) -> some View {
        func accept(_ number: Int) {
            typed = nil
            settings.set(number, for: setting, of: plugin.id, now: true)
        }
        func parsed(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespaces)) }
        let text = Binding<String>(
            get: { typed ?? "\(value)" },
            set: {
                typed = $0
                if let number = parsed($0) { settings.set(number, for: setting, of: plugin.id, now: false) }
            })
        return HStack(spacing: 6) {
            Text(setting.title)
            Spacer()
            TextField("", text: text)
                .onSubmit { accept(typed.flatMap(parsed) ?? value) }
                .frame(width: 64)
            if let unit = setting.unit, !unit.isEmpty { SettingsDetail(unit) }
            Button("−") { accept(value - 1) }
            Button("+") { accept(value + 1) }
        }
    }

    private func choice(_ selected: PluginEnumOption?, _ options: [PluginEnumOption]) -> some View {
        HStack {
            Text(setting.title)
            Spacer()
            if !options.isEmpty {
                Picker(of: options.map(Choice.init), selection: Binding(
                    get: { selected.map(Choice.init) },
                    set: { if let next = $0 { save(.string(next.option.value)) } }))
            }
        }
    }

    private func order(_ items: [PluginEnumOption]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label = setting.label {
                Text(label).font(.system(size: 12, weight: .medium))
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 8) {
                    Text(item.label).font(.system(size: 12))
                    Spacer()
                    ReorderButtons(index: index, count: items.count) { settings.move(setting, of: plugin.id, from: index, to: $0) }
                }
            }
        }
    }

    private func action(_ state: PluginSettings.ActionState) -> some View {
        HStack(spacing: 10) {
            Button(setting.title) { settings.run(setting, of: plugin.id) }.disabled(state.running)
            if state.running { ProgressView() }
            if let message = state.message, !message.isEmpty {
                SettingsDetail(message, isProblem: state.isError).lineLimit(1)
            }
            Spacer()
        }
    }
}

private struct Choice: Equatable, CustomStringConvertible {
    var option: PluginEnumOption
    var description: String { option.label }
}
