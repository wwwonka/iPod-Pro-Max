import AppLogic
import SwiftCrossUI

/// Draws a `PageSpec` with SwiftCrossUI's controls, where the OS has no renderer of its own yet
/// (the Mac has `NativePage`).
struct PlainPage: View {
    var spec: PageSpec
    var name: DeviceNameEdit
    var onEditName: (Bool) -> Void
    var onEvent: (PageEvent) -> Void
    @State private var draft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(spec.blocks, id: \.id) { block(for: $0) }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder
    private func block(for block: PageBlock) -> some View {
        switch block {
        case .header(let header): self.header(header)
        case let .banner(_, tone, icon, title, text): banner(tone, icon, title, text)
        case .storage(let storage): self.storage(storage)
        case let .status(_, title, text, button): status(title, text, button)
        case let .card(_, title, rows, enabled):
            GroupBox(title: title) {
                VStack(alignment: .leading, spacing: 10) { ForEach(rows, id: \.id) { row($0) } }
            }.disabled(!enabled)
        case let .buttons(_, leading, trailing):
            HStack(spacing: 12) {
                ForEach(leading, id: \.id) { button($0) }
                Spacer()
                ForEach(trailing, id: \.id) { button($0) }
            }
        }
    }

    // MARK: Header

    private func header(_ header: PageHeader) -> some View {
        HStack(alignment: .center, spacing: 18) {
            Symbol(name: "ipod", size: 80, pointSize: 56, tint: .accent)
                .background(RoundedRectangle(cornerRadius: 16).fill(MacColor.accent.opacity(0.1)))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 3) {
                    if name.isEditing {
                        TextField("Name", text: $draft)
                            .frame(width: max(72, min(520, draft.count * 16 + 20)), height: 34)
                            .font(.system(size: 26, weight: .bold))
                            .onSubmit { onEvent(.renamed(draft)) }
                        Button("Rename") { onEvent(.renamed(draft)) }
                        Button("Cancel") { onEditName(false) }
                    } else {
                        Text(header.name).font(.system(size: 26, weight: .bold))
                        if header.renamable {
                            Button {
                                draft = header.name
                                onEditName(true)
                            } label: {
                                Symbol(name: "pencil", size: 16, pointSize: 13, tint: .secondary).frame(width: 16, height: 31, alignment: .center)
                            }
                            .buttonStyle(.borderless)
                            .help("Rename")
                        }
                    }
                }
                Text(header.subtitle).foregroundColor(MacColor.secondaryText)
                HStack(spacing: 12) {
                    ForEach(header.details, id: \.text) { detail in
                        HStack(spacing: 4) {
                            if let icon = detail.icon { Symbol(name: icon, size: 12, pointSize: 10, tint: .tertiary) }
                            Text(detail.text)
                        }
                    }
                }
                .font(.system(size: 10))
                .foregroundColor(MacColor.tertiaryText)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func banner(_ tone: PageTone, _ icon: String, _ title: String, _ text: String) -> some View {
        let color = tone == .red ? MacColor.redTint : MacColor.orangeTint
        return HStack(alignment: .top, spacing: 12) {
            Symbol(name: icon, size: 20, pointSize: 15, tint: .color(color))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .bold))
                Text(text).font(.system(size: 12)).foregroundColor(MacColor.secondaryText)
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.color.opacity(0.08)))
    }

    // MARK: Storage

    private func storage(_ storage: PageStorage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 1) {
                    if storage.total > 0 {
                        ForEach(storage.segments.indices, id: \.self) { index in
                            color(storage.segments[index].tone)
                                .frame(width: geometry.size.width * Double(storage.segments[index].bytes) / Double(storage.total), height: 18)
                        }
                    }
                    MacColor.secondaryText.opacity(0.12).frame(height: 18)
                }
            }
            .frame(height: 18)
            .cornerRadius(6)
            HStack(spacing: 18) {
                ForEach(storage.legend, id: \.name) { item in
                    HStack(spacing: 5) {
                        Circle().fill(color(item.tone)).frame(width: 8, height: 8)
                        Text(item.name).bold()
                        Text(item.value)
                        if let detail = item.detail { Text("(\(detail))").foregroundColor(MacColor.secondaryText) }
                    }
                    .legendFixedSize()
                }
                if let total = storage.totalLabel { Text(total).foregroundColor(MacColor.secondaryText).legendFixedSize() }
            }
            .font(.system(size: 10))
            if let warning = storage.warning {
                HStack(spacing: 4) {
                    Symbol(name: "exclamationmark.triangle", size: 12, pointSize: 10, tint: .color(MacColor.orangeTint))
                    Text(warning).foregroundColor(MacColor.orange)
                }
                .font(.system(size: 10))
            }
        }
    }

    private func color(_ tone: PageTone) -> Color {
        switch tone {
        case .accent: MacColor.blue
        case .purple: MacColor.purple
        case .orange: MacColor.orange
        case .pink: MacColor.pink
        case .green: MacColor.green
        case .gray: MacColor.gray.opacity(0.6)
        case .red: MacColor.redTint.color
        case .free: MacColor.secondaryText.opacity(0.3)
        }
    }

    // MARK: Controls

    private func status(_ title: String, _ text: String, _ button: PageButton) -> some View {
        GroupBox {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .bold))
                    Text(text).foregroundColor(MacColor.secondaryText).font(.system(size: 12))
                }
                Spacer()
                self.button(button)
            }
        }
    }

    @ViewBuilder
    private func button(_ button: PageButton) -> some View {
        if button.prominent, let icon = button.icon {
            ProminentButton(title: button.title, icon: icon, enabled: button.enabled) { onEvent(.pressed(button.id)) }.help(button.help ?? "")
        } else if let icon = button.icon {
            LabelButton(title: button.title, icon: icon) { onEvent(.pressed(button.id)) }.disabled(!button.enabled)
        } else {
            Button(button.title) { onEvent(.pressed(button.id)) }.disabled(!button.enabled)
        }
    }

    @ViewBuilder
    private func row(_ row: PageRow) -> some View {
        switch row {
        case let .toggle(id, title, isOn, enabled, indent):
            CheckboxRow(title: title, isOn: Binding(get: { isOn }, set: { onEvent(.toggled(id, $0)) }))
                .disabled(!enabled).padding(.leading, indent ? 20 : 0)
        case let .choice(id, label, options, selected, style):
            let selection = Binding<String?>(get: { options[selected] }, set: { chosen in
                if let index = chosen.flatMap(options.firstIndex(of:)), index != selected { onEvent(.chose(id, index)) }
            })
            HStack(alignment: .top, spacing: 8) {
                if !label.isEmpty { Text(label) }
                if style == .radio { RadioGroup(options: options, selection: selection) } else { Picker(of: options, selection: selection) }
            }
        case let .caption(_, text, indent): Caption(text).padding(.leading, indent ? 20 : 0)
        case .divider: Divider()
        }
    }
}
