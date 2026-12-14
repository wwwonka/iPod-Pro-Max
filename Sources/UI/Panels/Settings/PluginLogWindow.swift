import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

// MARK: - Developer Mode Live Log Window (PLG-14)

public struct PluginLogWindowView: View {
    public init() {}

    @State private var plugins = Watched(AppModel.shared.plugins, \.didChange)
    private var logs: PluginLogs { plugins.value.logs }

    public var body: some View {
        let pluginID = logs.openPluginID ?? ""
        let entries = logs[pluginID]
        let pluginName = plugins.value.plugins.first { $0.id == pluginID }?.name ?? (pluginID.isEmpty ? "Plug-in" : pluginID)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(pluginName) — Live Log")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Clear") {
                    if !pluginID.isEmpty { logs.clear(pluginID) }
                }
                Button("Copy") {
                    if !pluginID.isEmpty { copyToClipboard(logs.text(of: pluginID)) }
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if entries.isEmpty {
                        Text("No log output yet.")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    } else {
                        ForEach(entries) { entry in
                            Text(entry.text)
                                .font(.system(size: 11))
                                .foregroundColor(entryColor(entry.kind))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(width: 680, height: 420)
    }

    private func entryColor(_ kind: PluginLogEntry.Kind) -> Color {
        switch kind {
        case .error: MacColor.red
        case .rpc: MacColor.secondaryText
        case .stderr, .log: Color.adaptive(light: .black, dark: .white)
        }
    }
}
