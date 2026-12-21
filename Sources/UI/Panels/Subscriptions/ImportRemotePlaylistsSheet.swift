import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

/// Modal sheet to browse and multi-import existing playlists from signed-in music plug-ins without copying URLs.
struct ImportRemotePlaylistsSheet: View {
    @Binding var isPresented: Bool
    /// Called once every chosen playlist is imported, with what to tell the user, if anything.
    var onDone: (String?) -> Void

    @State private var form = Watched(AppModel.shared.playlistImport(), \.didChange)
    @State private var plugins = AppModel.shared.plugins

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Import Playlists from Account")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Choose playlists from your signed-in music accounts to subscribe without copying URLs.")
                        .font(.system(size: 12))
                        .foregroundColor(MacColor.secondaryText)
                }
                Spacer()
                if form.value.isLoading, case .playlists = form.value.page {
                    ProgressView()
                }
                Button("Refresh") { form.value.refresh() }
                    .disabled(!form.value.canRefresh)
            }

            if !form.value.services.isEmpty {
                HStack(spacing: 8) {
                    ForEach(form.value.services, id: \.id) { plugin in
                        let selected = plugin.id == form.value.service?.id
                        Button {
                            form.value.choose(plugin)
                        } label: {
                            HStack(spacing: 6) {
                                PluginBadgeView(badge: plugin.badgeSVG, size: 15)
                                Text(form.value.name(of: plugin))
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(selected
                                ? Color(red: 0.25, green: 0.50, blue: 0.95, opacity: 0.18)
                                : Color(red: 0.5, green: 0.5, blue: 0.5, opacity: 0.10))
                            .cornerRadius(6)
                        }
                        .buttonStyle(.borderless)
                        .disabled(isImporting)
                    }
                    Spacer()
                }
            }

            TextField("Filter playlists…", text: Binding(get: { form.value.search }, set: { form.value.search = $0 }))
                .frame(maxWidth: .infinity)
                .disabled(isImporting)

            contentArea
                .frame(height: 290)
                .frame(maxWidth: .infinity)
                .background(Color(red: 0.5, green: 0.5, blue: 0.5, opacity: 0.08))
                .cornerRadius(8)

            if form.value.offersUnofficialFilter {
                HStack(spacing: 8) {
                    Toggle(SubscriptionController.keepUnofficialOutTitle, isOn: Binding(get: { form.value.keepsUnofficialOut }, set: { form.value.keepsUnofficialOut = $0 }))
                        .disabled(isImporting)
                    Spacer()
                }
            }

            if form.value.offersFavorites {
                HStack(spacing: 8) {
                    Toggle("Also add Liked Songs tracks to Favorites", isOn: Binding(get: { form.value.likedAsFavorites }, set: { form.value.likedAsFavorites = $0 }))
                        .disabled(isImporting)
                    Spacer()
                }
            }

            if let problem = form.value.problem {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 0.85, green: 0.25, blue: 0.20))
            }

            HStack(spacing: 10) {
                Button("Accounts…") {
                    isPresented = false
                    AppCommands.openSettings?()
                }
                .disabled(isImporting)

                if let all = form.value.isAllSelected {
                    Button(all ? "Clear Selection" : "Select All") { form.value.toggleAll() }
                        .disabled(isImporting || form.value.isLoading)
                }

                Spacer()

                Button("Cancel") {
                    isPresented = false
                }
                .disabled(isImporting)

                if isImporting {
                    ProgressView()
                }

                let count = form.value.selectedCount
                Button(count > 0 ? "Import (\(count))" : "Import") {
                    Task {
                        guard await form.value.start() else { return }
                        isPresented = false
                        onDone(form.value.notice)
                    }
                }
                .disabled(isImporting || form.value.isLoading || count == 0)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { form.value.open() }
    }

    private var isImporting: Bool { form.value.isImporting }

    @ViewBuilder
    private var contentArea: some View {
        switch form.value.page {
        case .noService:
            centered(spacing: 8) {
                Text("No account-capable playlist plug-ins are installed.")
                    .font(.system(size: 13, weight: .medium))
                Text("Install a service plug-in (such as Spotify or YouTube Music) in Settings › Accounts.")
                    .font(.system(size: 12))
                    .foregroundColor(MacColor.secondaryText)
            }
        case .disabled(let plugin, let consent):
            centered {
                Text("\(plugin.name) plug-in is currently disabled.")
                    .font(.system(size: 13, weight: .medium))
                if let consent {
                    Text(consent)
                        .font(.system(size: 12))
                        .foregroundColor(MacColor.secondaryText)
                }
                Button("Enable \(plugin.name)") { plugins.enable(plugin) }
            }
        case .loading:
            centered {
                ProgressView()
                Text("Loading your \(form.value.serviceName) playlists…")
                    .font(.system(size: 12))
                    .foregroundColor(MacColor.secondaryText)
            }
        case .signIn(let plugin):
            centered { signIn(plugin) }
        case .message(let text):
            centered(spacing: 8) {
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(MacColor.secondaryText)
            }
        case .playlists(let rows):
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows, id: \.id) { playlistRow($0) }
                }
                .padding(8)
            }
        }
    }

    private func centered<Content: View>(spacing: Int = 10, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: spacing) {
            Spacer()
            content()
            Spacer()
        }
        .padding(16)
    }

    @ViewBuilder
    private func signIn(_ plugin: DiscoveredPlugin) -> some View {
        let account = plugins.accounts[plugin.id], name = form.value.serviceName
        switch account.phase {
        case .signingIn, .waitingForBrowser:
            ProgressView()
            Text("Complete sign in to \(name) in the login window…")
                .font(.system(size: 13, weight: .medium))
            Button("Cancel Sign In") { plugins.accounts.cancelSignIn(plugin.id) }
        case .signedIn, .signedOut:
            Symbol(
                name: "person.crop.circle.badge.exclamationmark",
                size: 24,
                pointSize: 20,
                tint: .color(SystemColor(light: 0xB87300, dark: 0xF5B82E))
            )
            Text("Sign in to \(name) to list your playlists.")
                .font(.system(size: 13, weight: .medium))
            Text("After signing in, your playlists will appear here automatically.")
                .font(.system(size: 12))
                .foregroundColor(MacColor.secondaryText)
            if let problem = account.errorMessage, !problem.isEmpty {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 0.85, green: 0.25, blue: 0.20))
            }
            HStack(spacing: 10) {
                Button("Sign In to \(name)…") { plugins.accounts.signIn(plugin.id) }
                if plugins.accounts.canImportFromBrowser(plugin.id) {
                    Button("Import from Browser…") { plugins.accounts.importFromBrowser(plugin.id) }
                }
                Button("Plug-in Settings…") {
                    isPresented = false
                    AppCommands.openSettings?()
                }
            }
            if let choice = plugins.accounts.browserChoice, choice.pluginID == plugin.id {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Multiple browser sessions found — choose one:")
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                    ForEach(choice.sessions) { candidate in
                        HStack(spacing: 8) {
                            Text(candidate.title)
                                .font(.system(size: 12))
                            Button("Use") { plugins.accounts.choose(candidate) }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func playlistRow(_ row: PlaylistImport.Row) -> some View {
        HStack(spacing: 10) {
            if row.isSubscribed {
                Symbol(
                    name: "checkmark.circle.fill",
                    size: 16,
                    pointSize: 13,
                    tint: .color(SystemColor(light: 0x1D8348, dark: 0x58D68D))
                )
            } else {
                Toggle("", isOn: Binding(get: { row.isSelected }, set: { if $0 != row.isSelected { form.value.toggle(row.id) } }))
                    .disabled(isImporting)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 13, weight: .medium))
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                }
            }

            Spacer()

            if !row.isSubscribed {
                Button(row.isSelected ? "Selected" : "Select") { form.value.toggle(row.id) }
                    .buttonStyle(.borderless)
                    .disabled(isImporting)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(row.isSelected && !row.isSubscribed
            ? Color(red: 0.25, green: 0.50, blue: 0.95, opacity: 0.12)
            : Color.clear)
        .cornerRadius(6)
    }
}
