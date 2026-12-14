import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

/// Preferences → Plug-ins (`PLG-8`, `PLG-9`, `PLG-10`, `PLG-11`, `PLG-13`, `PLG-14`).
/// Compiles identically on macOS, Linux (GTK), and Windows (WinUI).
struct PluginsSettingsTabView: View {
    @Environment(\.chooseFile) private var chooseFile
    @Environment(\.presentAlert) private var presentAlert
    @Environment(\.openWindow) private var openWindow

    @State private var revision = 0
    @State private var revealedSecrets: Set<String> = []
    @State private var intDrafts: [String: String] = [:]

    private var controller: PluginController { plugins.value }
    private var signIns: ServiceAccounts { controller.accounts }
    private var hasLibrary: Bool { AppModel.shared.settings.hasLibrary }

    private var advancedPlugins: [DiscoveredPlugin] {
        controller.plugins.filter { plugin in
            if plugin.isUnpacked || plugin.overriddenByUnpacked { return true }
            // Account-backed services live in Settings › Accounts (ADR-008);
            // sensitive download sources (Soulseek, yt-dlp) live in Advanced.
            return plugin.manifest?.account == nil
        }
    }

    @State private var plugins = Watched(AppModel.shared.plugins, \.didChange)
    @State private var sharing = Watched(AppModel.shared.sharing, \.didChange)
    @State private var subscribed = Watched(AppModel.shared.subscriptions.playlists, \.didChange)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Download Sources & Advanced")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, 2)
                Caption("Peer-to-peer and video download sources are disabled by default. Only enable sources you choose to use and are permitted to access.")
                    .padding(.leading, 2)
            }

            if advancedPlugins.isEmpty {
                emptyState
            } else {
                ForEach(advancedPlugins, id: \.id) { plugin in
                    pluginCard(plugin)
                }

                if !controller.downloadSources.isEmpty {
                    downloadSourcesCard
                }
            }

            downloadsCard
            footerSection
        }
        .task {
            controller.installer.isReviewedInSettings = true
            signIns.check()
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 14) {
            Text("No plug-ins installed.")
                .foregroundColor(MacColor.secondaryText)
            Button("Install Plug-in…") { pickAndInstallPackage() }
                .disabled(!hasLibrary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 44)
        .padding(.bottom, 12)
    }

    // MARK: - Plug-in Card

    private func pluginCard(_ plugin: DiscoveredPlugin) -> some View {
        let enabled = controller.isEnabled(plugin.id) && plugin.isEnabledEligible
        let (procState, statusUpdate) = controller.runtime(of: plugin.id)
        let isRunning = procState == .starting || procState == .running
        let errorMessage = cardErrorMessage(plugin: plugin, procState: procState, status: statusUpdate)
        let isUnavailable: Bool = {
            if case .unavailable = plugin.availability { return true }
            return false
        }()

        return card {
            VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack(alignment: .top, spacing: 10) {
                    PluginBadgeView(badge: plugin.badgeSVG, size: 24)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(plugin.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(isUnavailable || (!enabled && !plugin.overriddenByUnpacked) ? MacColor.secondaryText : Color.adaptive(light: .black, dark: .white))
                                .lineLimit(1)
                            if !plugin.version.isEmpty {
                                Text(plugin.version)
                                    .font(.system(size: 11))
                                    .foregroundColor(MacColor.secondaryText)
                            }
                            if plugin.isUnpacked {
                                Text("Unpacked")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(AppAccent.color))
                            }
                            if isRunning {
                                ProgressView()
                            }
                            if errorMessage != nil {
                                Text("●")
                                    .font(.system(size: 10))
                                    .foregroundColor(MacColor.red)
                            }
                        }

                        if let desc = plugin.manifest?.description, !desc.isEmpty {
                            Text(desc)
                                .font(.system(size: 11))
                                .foregroundColor(MacColor.secondaryText)
                                .lineLimit(1)
                        }

                        if let roles = plugin.manifest?.knownRoles, !roles.isEmpty {
                            roleBadgesRow(roles)
                                .padding(.top, 2)
                        }
                    }

                    Spacer()

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { enabled },
                            set: { newValue in handleToggle(plugin: plugin, enable: newValue) }
                        )
                    )
                    .toggleStyle(.switch)
                    .disabled(!plugin.isEnabledEligible || !hasLibrary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                // Notices & Errors
                if plugin.overriddenByUnpacked {
                    Divider()
                    Text("Overridden by unpacked plug-in")
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                } else if case .unavailable(let reason) = plugin.availability {
                    Divider()
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }

                if let errorMessage {
                    Divider()
                    HStack(spacing: 8) {
                        Text(errorMessage)
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.red)
                            .lineLimit(1)
                        Spacer()
                        if case .error = procState {
                            Button("Restart") {
                                Task { await controller.restart(plugin.id) }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }

                // Runtime status text for share/connection when present
                if enabled, let statusMsg = statusUpdate?.message, !statusMsg.isEmpty, statusUpdate?.state != .error {
                    Divider()
                    Text(statusMsg)
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }

                // Share index status summary (SUB-17)
                if enabled, plugin.manifest?.knownRoles.contains(.share) == true {
                    Divider()
                    Text(sharing.value.summary)
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }

                // Body (manifest settings)
                if enabled {
                    ForEach(Array(controller.settings.shown(of: plugin).enumerated()), id: \.offset) { _, def in
                        Divider()
                        settingRow(plugin: plugin, definition: def, values: controller.settings[plugin.id])
                    }
                }

                // Card management / developer actions
                if plugin.isUnpacked || controller.developerMode || !plugin.isUnpacked {
                    Divider()
                    HStack(spacing: 10) {
                        if plugin.isUnpacked {
                            Button("Reload") { controller.installer.reloadUnpacked(plugin) }
                            Button("Show Log") {
                                controller.logs.open(plugin.id)
                                openWindow(id: "plugin-log")
                            }
                            Spacer()
                            Button("Remove") { controller.installer.removeUnpacked(plugin) }
                                .buttonStyle(.borderless)
                                .foregroundColor(MacColor.secondaryText)
                        } else {
                            if controller.developerMode {
                                Button("Show Log") {
                                    controller.logs.open(plugin.id)
                                    openWindow(id: "plugin-log")
                                }
                            }
                            Spacer()
                            Button("Remove Plug-in…") { promptRemoveInstalled(plugin) }
                                .buttonStyle(.borderless)
                                .foregroundColor(MacColor.secondaryText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func cardErrorMessage(
        plugin: DiscoveredPlugin,
        procState: ExternalPluginProcessState,
        status: PluginStatusUpdate?
    ) -> String? {
        if case .error(let msg) = plugin.availability { return msg }
        if case .error(let msg) = procState { return msg }
        if status?.state == .error, let msg = status?.message, !msg.isEmpty { return msg }
        return nil
    }

    private func roleBadgesRow(_ roles: [PluginRole]) -> some View {
        // Wrap cleanly in chunks of 4 on narrow windows
        let rows = stride(from: 0, to: roles.count, by: 4).map {
            Array(roles[$0..<min($0 + 4, roles.count)])
        }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowRoles in
                HStack(spacing: 4) {
                    ForEach(rowRoles, id: \.self) { role in
                        Text(role.badgeLabel)
                            .font(.system(size: 10))
                            .foregroundColor(MacColor.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.5, opacity: 0.14)))
                    }
                }
            }
        }
    }

    // MARK: - Enable / Disable / Remove Alerts

    private func handleToggle(plugin: DiscoveredPlugin, enable: Bool) {
        if enable {
            if let consent = controller.needsConsent(for: plugin) {
                let title = consent.alertTitle(pluginName: plugin.name)
                let body = consent.alertMessage(pluginName: plugin.name, serviceName: plugin.manifest?.serviceName)
                Task {
                    await presentAlert("\(title)\n\n\(body)") {
                        Button("Enable") {
                            controller.enable(plugin)
                        }
                        Button("Cancel") {}
                    }
                }
            } else {
                controller.enable(plugin)
            }
        } else {
            Task {
                if await controller.isRunning(plugin.id) {
                    await presentAlert("\(plugin.name) is in use. Disable it anyway?") {
                        Button("Disable") {
                            Task { await controller.disable(plugin.id) }
                        }
                        Button("Cancel") {}
                    }
                } else {
                    await controller.disable(plugin.id)
                }
            }
        }
    }

    private func promptRemoveInstalled(_ plugin: DiscoveredPlugin) {
        Task {
            await presentAlert("Remove “\(plugin.name)”?\n\nDo you also want to delete its settings and account data from this iPod?") {
                Button("Keep Settings") {
                    controller.installer.uninstall(plugin.id, deletingSettings: false)
                }
                Button("Delete Settings Too") {
                    controller.installer.uninstall(plugin.id, deletingSettings: true)
                }
                Button("Cancel") {}
            }
        }
    }

    // MARK: - Generic Manifest Setting Renderer (PLG-8)

    @ViewBuilder
    private func settingRow(
        plugin: DiscoveredPlugin,
        definition def: PluginSettingDefinition,
        values: [String: JSONValue]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch def.type {
            case .bool:
                let current = values[def.key]?.boolValue ?? def.defaultValue?.boolValue ?? false
                HStack {
                    Text(def.label ?? def.key)
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { current },
                            set: { controller.settings.set(.bool($0), for: def, of: plugin.id, now: true) }
                        )
                    )
                    .toggleStyle(.switch)
                }

            case .string:
                let current = values[def.key]?.stringValue ?? def.defaultValue?.stringValue ?? ""
                HStack(spacing: 8) {
                    Text(def.label ?? def.key)
                    Spacer()
                    TextField(
                        def.placeholder ?? "",
                        text: Binding(
                            get: { current },
                            set: { controller.settings.set(.string($0), for: def, of: plugin.id, now: false) }
                        )
                    )
                    .frame(width: 220)
                }

            case .secret:
                let secretKey = "\(plugin.id)::\(def.key)"
                let revealed = revealedSecrets.contains(secretKey)
                let current = values[def.key]?.stringValue ?? ""
                let binding = Binding<String>(
                    get: { current },
                    set: { controller.settings.set(.string($0), for: def, of: plugin.id, now: false) }
                )
                HStack(spacing: 8) {
                    Text(def.label ?? def.key)
                    Spacer()
                    if revealed {
                        TextField(def.placeholder ?? "", text: binding).frame(width: 185)
                    } else {
                        SecureField(def.placeholder ?? "", text: binding).frame(width: 185)
                    }
                    Button(revealed ? "Hide" : "Show") {
                        if revealed { revealedSecrets.remove(secretKey) }
                        else { revealedSecrets.insert(secretKey) }
                    }
                }

            case .int:
                let lo = def.min ?? Int.min
                let hi = def.max ?? Int.max
                let current = values[def.key]?.intValue ?? def.defaultValue?.intValue ?? max(0, lo)
                let draftKey = "\(plugin.id)::\(def.key)"
                let textBinding = Binding<String>(
                    get: { intDrafts[draftKey] ?? "\(current)" },
                    set: { raw in
                        intDrafts[draftKey] = raw
                        if let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) {
                            let clamped = min(max(parsed, lo), hi)
                            controller.settings.set(.int(clamped), for: def, of: plugin.id, now: false)
                        }
                    }
                )
                HStack(spacing: 6) {
                    Text(def.label ?? def.key)
                    Spacer()
                    TextField("", text: textBinding)
                        .onSubmit {
                            let parsed = Int((intDrafts[draftKey] ?? "\(current)").trimmingCharacters(in: .whitespaces)) ?? current
                            let clamped = min(max(parsed, lo), hi)
                            intDrafts.removeValue(forKey: draftKey)
                            controller.settings.set(.int(clamped), for: def, of: plugin.id, now: true)
                        }
                        .frame(width: 64)
                    if let unit = def.unit, !unit.isEmpty {
                        Text(unit).font(.system(size: 11)).foregroundColor(MacColor.secondaryText)
                    }
                    Button("−") {
                        let next = min(max(current - 1, lo), hi)
                        intDrafts.removeValue(forKey: draftKey)
                        controller.settings.set(.int(next), for: def, of: plugin.id, now: true)
                    }
                    Button("+") {
                        let next = min(max(current + 1, lo), hi)
                        intDrafts.removeValue(forKey: draftKey)
                        controller.settings.set(.int(next), for: def, of: plugin.id, now: true)
                    }
                }

            case .enum:
                let options = (def.options ?? []).map { EnumChoice(value: $0.value, label: $0.label) }
                let currentVal = values[def.key]?.stringValue ?? def.defaultValue?.stringValue ?? options.first?.value
                let selected = options.first { $0.value == currentVal } ?? options.first
                HStack {
                    Text(def.label ?? def.key)
                    Spacer()
                    if !options.isEmpty {
                        Picker(
                            of: options,
                            selection: Binding(
                                get: { selected },
                                set: { next in
                                    guard let next else { return }
                                    controller.settings.set(.string(next.value), for: def, of: plugin.id, now: true)
                                }
                            )
                        )
                    }
                }

            case .orderedList:
                let optionMap = Dictionary(uniqueKeysWithValues: (def.options ?? []).map { ($0.value, $0.label) })
                let currentOrder = values[def.key]?.stringArrayValue
                    ?? (def.options ?? []).map(\.value)
                VStack(alignment: .leading, spacing: 6) {
                    if let label = def.label {
                        Text(label).font(.system(size: 12, weight: .medium))
                    }
                    ForEach(Array(currentOrder.enumerated()), id: \.offset) { idx, itemKey in
                        HStack(spacing: 8) {
                            Text(optionMap[itemKey] ?? itemKey).font(.system(size: 12))
                            Spacer()
                            Button("↑") {
                                guard idx > 0 else { return }
                                var copy = currentOrder
                                copy.swapAt(idx, idx - 1)
                                controller.settings.set(.array(copy.map { .string($0) }), for: def, of: plugin.id, now: true)
                            }
                            .disabled(idx == 0)
                            Button("↓") {
                                guard idx + 1 < currentOrder.count else { return }
                                var copy = currentOrder
                                copy.swapAt(idx, idx + 1)
                                controller.settings.set(.array(copy.map { .string($0) }), for: def, of: plugin.id, now: true)
                            }
                            .disabled(idx + 1 >= currentOrder.count)
                        }
                    }
                }

            case .folder:
                let path = values[def.key]?.stringValue ?? ""
                let missing = controller.settings.isFolderMissing(def, of: plugin.id)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(def.label ?? def.key)
                        Text(path.isEmpty ? "Not set" : path)
                            .font(.system(size: 11))
                            .foregroundColor(missing ? MacColor.red : MacColor.secondaryText)
                            .lineLimit(1)
                        if missing {
                            Text("Folder not found")
                                .font(.system(size: 11))
                                .foregroundColor(MacColor.red)
                        }
                    }
                    Spacer()
                    if def.defaultValue != nil {
                        Button("Reset") {
                            controller.settings.resetFolder(def, of: plugin.id)
                        }
                    }
                    Button("Choose…") {
                        Task {
                            guard let folder = await chooseFile(
                                title: "Choose \(def.label ?? "Folder")",
                                defaultButtonLabel: "Choose",
                                allowSelectingFiles: false,
                                allowSelectingDirectories: true
                            ) else { return }
                            controller.settings.set(.string(folder.path), for: def, of: plugin.id, now: true)
                        }
                    }
                }

            case .account:
                accountBlock(plugin: plugin, setting: def)

            case .action:
                let state = controller.settings.action(def, of: plugin.id)
                HStack(spacing: 10) {
                    Button(def.label ?? def.key) {
                        controller.settings.run(def, of: plugin.id)
                    }
                    .disabled(state.running)
                    if state.running { ProgressView() }
                    if let msg = state.message, !msg.isEmpty {
                        Text(msg)
                            .font(.system(size: 11))
                            .foregroundColor(state.isError ? MacColor.red : MacColor.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                }

            case .note:
                Text(def.text ?? def.label ?? "")
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
            }

            if let help = def.help, !help.isEmpty {
                Text(help)
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Account Block (PLG-10)

    @ViewBuilder
    private func accountBlock(plugin: DiscoveredPlugin, setting: PluginSettingDefinition) -> some View {
        let state = signIns[plugin.id]
        VStack(alignment: .leading, spacing: 8) {
            if let label = setting.label {
                Text(label).font(.system(size: 12, weight: .medium))
            }

            if setting.autoIdentity == true {
                HStack(spacing: 8) {
                    ForEach(["auto", "account"], id: \.self) { mode in
                        let selected = state.mode == mode
                        Text(mode == "auto" ? "Automatic identity" : "My account")
                            .font(.system(size: 12))
                            .foregroundColor(selected ? AppAccent.color : MacColor.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 1, opacity: selected ? 0.11 : 0.03)))
                            .onTapGesture { signIns.setMode(mode, of: plugin.id) }
                    }
                }
            }

            if setting.autoIdentity == true && state.mode == "auto" {
                HStack {
                    if case .signedIn(let name) = state.phase {
                        Text("Signed in as \(name)").font(.system(size: 12))
                    } else {
                        Text("Automatic identity").font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
                    }
                    Spacer()
                    Button("New Identity") {
                        Task {
                            await presentAlert("Generate a new automatic identity for \(plugin.name)?") {
                                Button("New Identity") { signIns.signOut(plugin.id) }
                                Button("Cancel") {}
                            }
                        }
                    }
                }
            } else {
                switch state.phase {
                case .signedIn(let name):
                    HStack {
                        Text("Signed in as \(name)")
                            .font(.system(size: 12))
                        Spacer()
                        Button("Sign Out") { signIns.signOut(plugin.id) }
                    }

                case .signingIn:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Signing in…")
                            .font(.system(size: 12))
                            .foregroundColor(MacColor.secondaryText)
                        Spacer()
                        Button("Cancel") { signIns.cancelSignIn(plugin.id) }
                    }

                case .waitingForBrowser(let url, let openFailed):
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Waiting for the browser…")
                                .font(.system(size: 12))
                                .foregroundColor(MacColor.secondaryText)
                            Spacer()
                            Button("Cancel") { signIns.cancelSignIn(plugin.id) }
                        }
                        if openFailed {
                            HStack(spacing: 8) {
                                Text(url.absoluteString)
                                    .font(.system(size: 11))
                                    .foregroundColor(MacColor.secondaryText)
                                    .lineLimit(1)
                                Button("Copy Link") { copyToClipboard(url.absoluteString) }
                            }
                        }
                    }

                case .signedOut:
                    let fields = setting.fields ?? []
                    let missingRequired = fields.contains { f in
                        f.isRequired && (state.fields[f.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(fields, id: \.key) { field in
                            let binding = Binding<String>(
                                get: { state.fields[field.key] ?? "" },
                                set: { signIns.setField(field.key, to: $0, of: plugin.id) }
                            )
                            HStack(spacing: 8) {
                                Text(field.label).frame(width: 110, alignment: .leading)
                                if field.isSecret {
                                    SecureField(field.placeholder ?? "", text: binding)
                                } else {
                                    TextField(field.placeholder ?? "", text: binding)
                                }
                            }
                        }
                        HStack {
                            if signIns.canImportFromBrowser(plugin.id) {
                                Button("Import from Browser…") {
                                    signIns.importFromBrowser(plugin.id)
                                }
                            }
                            Spacer()
                            Button(setting.oauth == true ? "Sign In…" : "Sign In") {
                                signIns.signIn(plugin.id)
                            }
                            .disabled(missingRequired)
                        }
                        if let choice = signIns.browserChoice, choice.pluginID == plugin.id {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(plugin.name) session found in multiple browsers — choose one:")
                                    .font(.system(size: 11))
                                    .foregroundColor(MacColor.secondaryText)
                                ForEach(choice.sessions) { candidate in
                                    HStack {
                                        Text(candidate.title)
                                            .font(.system(size: 12))
                                        Spacer()
                                        Button("Import") {
                                            signIns.choose(candidate)
                                        }
                                    }
                                }
                                HStack {
                                    Spacer()
                                    Button("Cancel") {
                                        signIns.cancelBrowserChoice()
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                }
            }

            if let err = state.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(MacColor.red)
            }
        }
    }

    // MARK: - Download Sources & Downloads Cards (PLG-9)

    private var downloadSourcesCard: some View {
        let resolvers = controller.downloadSources
        return group("Download Sources") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(resolvers.enumerated()), id: \.offset) { idx, resolver in
                    if idx > 0 { Divider() }
                    HStack(spacing: 10) {
                        PluginBadgeView(badge: resolver.badgeSVG, size: 18)
                        Text(resolver.name)
                        Spacer()
                        Button("↑") { controller.moveDownloadSource(from: idx, to: idx - 1) }
                            .disabled(idx == 0)
                        Button("↓") { controller.moveDownloadSource(from: idx, to: idx + 1) }
                            .disabled(idx + 1 >= resolvers.count)
                        Text("≡")
                            .foregroundColor(MacColor.secondaryText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var downloadsCard: some View {
        let downloads = controller.downloads
        let formats = downloads.quality.preferredFormats
        let ytdlpEnabled = controller.isEnabled("yt-dlp")
            && controller.plugin("yt-dlp")?.isEnabledEligible == true

        return group("Downloads") {
            VStack(alignment: .leading, spacing: 0) {
                // Preferred formats
                VStack(alignment: .leading, spacing: 6) {
                    Text("Preferred formats")
                        .font(.system(size: 12, weight: .medium))
                    ForEach(Array(formats.enumerated()), id: \.offset) { idx, fmt in
                        HStack(spacing: 8) {
                            Text(DownloadPreferences.name(ofFormat: fmt))
                                .font(.system(size: 12))
                            Spacer()
                            Button("↑") { downloads.moveFormat(from: idx, to: idx - 1) }
                                .disabled(idx == 0)
                            Button("↓") { downloads.moveFormat(from: idx, to: idx + 1) }
                                .disabled(idx + 1 >= formats.count)
                            Text("≡")
                                .foregroundColor(MacColor.secondaryText)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider()

                // Minimum bitrate
                HStack(spacing: 6) {
                    Text("Minimum bitrate")
                    Spacer()
                    TextField(
                        "192",
                        text: Binding(
                            get: { "\(downloads.quality.minimumBitrateKbps)" },
                            set: { raw in
                                if let val = Int(raw.trimmingCharacters(in: .whitespaces)) {
                                    downloads.setMinimumBitrate(val)
                                }
                            }
                        )
                    )
                    .frame(width: 64)
                    Text("kbps")
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                    Button("−") { downloads.setMinimumBitrate(downloads.quality.minimumBitrateKbps - 32) }
                    Button("+") { downloads.setMinimumBitrate(downloads.quality.minimumBitrateKbps + 32) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                if ytdlpEnabled {
                    Divider()
                    HStack {
                        Text("Accept YouTube when nothing else is found")
                        Spacer()
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { downloads.quality.acceptYouTubeFallback },
                                set: { downloads.setAcceptsYouTube($0) }
                            )
                        )
                        .toggleStyle(.switch)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                Divider()

                // Download folder
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download folder")
                        Text(downloads.folderTitle)
                            .font(.system(size: 11))
                            .foregroundColor(downloads.folderIsMissing ? MacColor.red : MacColor.secondaryText)
                            .lineLimit(1)
                        if downloads.folderIsMissing {
                            Text("Folder not found")
                                .font(.system(size: 11))
                                .foregroundColor(MacColor.red)
                        }
                    }
                    Spacer()
                    if downloads.folder != nil {
                        Button("Reset") { downloads.setFolder(nil) }
                    }
                    Button("Choose…") {
                        Task {
                            guard let folder = await chooseFile(
                                title: "Choose Download Folder",
                                defaultButtonLabel: "Choose",
                                allowSelectingFiles: false,
                                allowSelectingDirectories: true
                            ) else { return }
                            downloads.setFolder(folder)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Active subscription downloads status (SUB-13)
                if let active = subscribed.value.activity {
                    Divider()
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(active.text)
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                            .lineLimit(1)
                        Spacer()
                        Button("Show") { AppModel.shared.navigation.go(to: .playlist(active.playlistID)) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - Footer & Developer Mode (PLG-14)

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if !advancedPlugins.isEmpty {
                    Button("Install Plug-in…") { pickAndInstallPackage() }
                        .disabled(!hasLibrary)
                }
                if controller.developerMode {
                    Button("Load Unpacked…") { pickAndLoadUnpacked() }
                        .disabled(!hasLibrary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("Developer Mode")
                        .font(.system(size: 12))
                        .foregroundColor(MacColor.secondaryText)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { controller.developerMode },
                            set: { controller.setDeveloperMode($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .disabled(!hasLibrary)
                }
            }

            Caption("Plug-in passwords and tokens are stored on this iPod, unencrypted.")
        }
    }

    private func pickAndInstallPackage() {
        Task {
            guard let file = await chooseFile(
                title: "Choose a Plug-in Package (.ippmplugin)",
                defaultButtonLabel: "Install",
                allowSelectingFiles: true,
                allowSelectingDirectories: false
            ) else { return }
            controller.installer.open(file)
        }
    }

    private func pickAndLoadUnpacked() {
        Task {
            guard let folder = await chooseFile(
                title: "Choose an Unpacked Plug-in Folder",
                defaultButtonLabel: "Load",
                allowSelectingFiles: false,
                allowSelectingDirectories: true
            ) else { return }
            controller.installer.loadUnpacked(folder)
        }
    }

    // MARK: - Helpers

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

private struct EnumChoice: Equatable, CustomStringConvertible {
    var value: String
    var label: String
    var description: String { label }
}
