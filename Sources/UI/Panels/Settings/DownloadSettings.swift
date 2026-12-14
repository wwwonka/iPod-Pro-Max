import AppLogic
import Foundation
import SwiftCrossUI

/// Where downloaded songs come from, in the order they are tried (`PLG-9`).
struct DownloadSourcesCard: View {
    var controller: PluginController

    var body: some View {
        let sources = controller.downloadSources
        SettingsGroup("Download Sources") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                    if index > 0 { Divider() }
                    HStack(spacing: 10) {
                        PluginBadgeView(badge: source.badgeSVG, size: 18)
                        Text(source.name)
                        Spacer()
                        ReorderButtons(index: index, count: sources.count, spacing: 10) { controller.moveDownloadSource(from: index, to: $0) }
                        Text("≡").foregroundColor(MacColor.secondaryText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }
}

/// Which files are accepted, and where they go (`PLG-9`).
struct DownloadsCard: View {
    var controller: PluginController

    @State private var subscribed = Watched(AppModel.shared.subscriptions.playlists, \.didChange)

    private var downloads: DownloadPreferences { controller.downloads }

    var body: some View {
        SettingsGroup("Downloads") {
            VStack(alignment: .leading, spacing: 0) {
                formats.padding(.horizontal, 12).padding(.vertical, 9)
                Divider()
                bitrate.padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
                simultaneous.padding(.horizontal, 12).padding(.vertical, 8)
                if controller.canDownloadFromYouTube {
                    Divider()
                    HStack {
                        Text("Accept YouTube when nothing else is found")
                        Spacer()
                        Toggle("", isOn: Binding(get: { downloads.quality.acceptYouTubeFallback }, set: { downloads.setAcceptsYouTube($0) }))
                            .toggleStyle(.switch)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                Divider()
                FolderSettingRow(title: "Download folder", folder: downloads.shownFolder, picker: "Choose Download Folder",
                                 reset: { downloads.setFolder(nil) }, choose: { downloads.setFolder($0) })
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                // The subscription being downloaded (SUB-13).
                if let active = subscribed.value.activity {
                    Divider()
                    HStack(spacing: 8) {
                        ProgressView()
                        SettingsDetail(active.text).lineLimit(1)
                        Spacer()
                        Button("Show") { AppModel.shared.navigation.go(to: .playlist(active.playlistID)) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var formats: some View {
        let formats = downloads.quality.preferredFormats
        return VStack(alignment: .leading, spacing: 6) {
            Text("Preferred formats").font(.system(size: 12, weight: .medium))
            ForEach(Array(formats.enumerated()), id: \.offset) { index, format in
                HStack(spacing: 8) {
                    Text(DownloadPreferences.name(ofFormat: format)).font(.system(size: 12))
                    Spacer()
                    ReorderButtons(index: index, count: formats.count) { downloads.moveFormat(from: index, to: $0) }
                    Text("≡").foregroundColor(MacColor.secondaryText)
                }
            }
        }
    }

    private var simultaneous: some View {
        let count = downloads.simultaneousCount
        return HStack(spacing: 6) {
            Text("Simultaneous downloads")
            Spacer()
            Text("\(count)")
            Button("−") { downloads.setSimultaneousCount(count - 1) }
            Button("+") { downloads.setSimultaneousCount(count + 1) }
        }
    }

    private var bitrate: some View {
        let current = downloads.quality.minimumBitrateKbps
        return HStack(spacing: 6) {
            Text("Minimum bitrate")
            Spacer()
            TextField("192", text: Binding(
                get: { "\(current)" },
                set: { if let kbps = Int($0.trimmingCharacters(in: .whitespaces)) { downloads.setMinimumBitrate(kbps) } }))
                .frame(width: 64)
            SettingsDetail("kbps")
            Button("−") { downloads.setMinimumBitrate(current - 32) }
            Button("+") { downloads.setMinimumBitrate(current + 32) }
        }
    }
}
