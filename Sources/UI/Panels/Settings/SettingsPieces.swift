import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

/// What the sections of Settings are made of.

/// A titled card, as in Mac settings: the title above, rows inside a lightly filled, outlined box.
struct SettingsGroup<Content: View>: View {
    var title: String
    var content: Content

    init(_ title: String, @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsTitle(title)
            SettingsCard { content }
        }
    }
}

struct SettingsTitle: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.system(size: 14, weight: .semibold)).padding(.leading, 2) }
}

struct SettingsCard<Content: View>: View {
    var content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ZStack {
                RoundedRectangle(cornerRadius: 8).fill(MacColor.groupFill)
                RoundedRectangle(cornerRadius: 8).stroke(MacColor.groupBorder)
            })
    }
}

/// The small text under or beside a setting.
struct SettingsDetail: View {
    var text: String
    var isProblem: Bool

    init(_ text: String, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
    }

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundColor(isProblem ? MacColor.red : MacColor.secondaryText)
    }
}

/// A word in a small box: a role, a section, where a plug-in comes from.
struct SettingsBadge: View {
    var text: String
    var weight: Font.Weight = .medium
    var isHighlighted = false

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: weight))
            .foregroundColor(isHighlighted ? .white : MacColor.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(isHighlighted ? AppAccent.color : Color(white: 0.5, opacity: 0.14)))
    }
}

/// Moves a row up or down its list.
struct ReorderButtons: View {
    var index: Int
    var count: Int
    var spacing = 8
    var move: (Int) -> Void

    var body: some View {
        HStack(spacing: spacing) {
            Button("↑") { move(index - 1) }.disabled(index == 0)
            Button("↓") { move(index + 1) }.disabled(index + 1 >= count)
        }
    }
}

/// A folder of this computer, and the buttons to change it.
struct FolderSettingRow: View {
    var title: String
    var folder: PluginSettingValue.Folder
    var picker: String
    var reset: () -> Void
    var choose: (URL) -> Void

    @Environment(\.chooseFile) private var chooseFile

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                SettingsDetail(folder.title, isProblem: folder.isMissing).lineLimit(1)
                if folder.isMissing { SettingsDetail("Folder not found", isProblem: true) }
            }
            Spacer()
            if folder.canReset { Button("Reset") { reset() } }
            Button("Choose…") {
                Task {
                    guard let chosen = await chooseFile(title: picker, defaultButtonLabel: "Choose",
                        allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
                    choose(chosen)
                }
            }
        }
    }
}

/// Opens a plug-in package; the user reviews it before anything is installed.
struct InstallPluginButton: View {
    var title: String
    var confirm: String

    @Environment(\.chooseFile) private var chooseFile

    var body: some View {
        Button(title) {
            Task {
                guard let file = await chooseFile(title: "Choose a Plug-in Package (.ippmplugin)", defaultButtonLabel: confirm,
                    allowSelectingFiles: true, allowSelectingDirectories: false) else { return }
                AppModel.shared.plugins.installer.open(file)
            }
        }
        .disabled(!AppModel.shared.settings.hasLibrary)
    }
}
