import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

/// Modal sheet for pasting a playlist URL and subscribing via an installed playlist plug-in (`SUB-1`).
struct NewSubscriptionSheet: View {
    @Binding var isPresented: Bool
    /// Called once subscribed, with what to tell the user, if anything.
    var onDone: (String?) -> Void
    @State private var form: Watched<NewSubscription>

    init(isPresented: Binding<Bool>, address: String, onDone: @escaping (String?) -> Void) {
        _isPresented = isPresented
        self.onDone = onDone
        _form = State(wrappedValue: Watched(AppModel.shared.newSubscription(at: address), \.didChange))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Playlist Subscription")
                .font(.system(size: 16, weight: .semibold))

            Text("Paste a playlist URL from a supported source plug-in (for example Spotify or YouTube Music).")
                .font(.system(size: 12))
                .foregroundColor(MacColor.secondaryText)

            TextField("https://open.spotify.com/playlist/… or music.youtube.com/…", text: Binding(get: { form.value.address }, set: { form.value.address = $0 }))
                .frame(maxWidth: .infinity)

            statusRow

            if form.value.offersUnofficialFilter {
                Toggle(SubscriptionController.keepUnofficialOutTitle, isOn: Binding(get: { form.value.keepsUnofficialOut }, set: { form.value.keepsUnofficialOut = $0 }))
                    .disabled(form.value.isWorking)
            }

            if let question = form.value.question {
                VStack(alignment: .leading, spacing: 8) {
                    Text(question.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(question.detail)
                        .font(.system(size: 12))
                        .foregroundColor(MacColor.secondaryText)
                    HStack(spacing: 10) {
                        Spacer()
                        Button(question.cancel) { form.value.goBack() }
                        Button(question.action) { finish { await $0.confirm() } }
                    }
                }
                .padding(10)
                .background(Color(red: 0.5, green: 0.5, blue: 0.5, opacity: 0.10))
                .cornerRadius(8)
            }

            if let problem = form.value.problem {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 0.85, green: 0.25, blue: 0.20))
            }

            HStack(spacing: 10) {
                Button("Browse My Playlists…") {
                    isPresented = false
                    AppCommands.importRemotePlaylists?()
                }
                .disabled(form.value.isWorking)

                Button("Accounts…") {
                    isPresented = false
                    AppCommands.openSettings?()
                }
                .disabled(form.value.isWorking)

                Spacer()

                Button("Cancel") {
                    isPresented = false
                }
                .disabled(form.value.isWorking)

                if form.value.isWorking {
                    ProgressView()
                }

                Button("Subscribe") { finish { await $0.subscribe() } }
                    .disabled(!form.value.canSubscribe)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: 8) {
            switch form.value.status {
            case .waiting: note("Waiting for a playlist URL…")
            case .found(let plugin, let text):
                PluginBadgeView(badge: plugin.badgeSVG, size: 18)
                note(text)
            case .unsupported: note("No installed plug-in supports this URL.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(MacColor.secondaryText)
    }

    private func finish(_ answer: @escaping (NewSubscription) async -> Bool) {
        Task {
            guard await answer(form.value) else { return }
            isPresented = false
            onDone(form.value.notice)
        }
    }
}
