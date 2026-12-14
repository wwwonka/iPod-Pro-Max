#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

// MARK: Header

final class PageHeaderView: PageBlockView, NSTextFieldDelegate {
    private let icon = MacVolumeIconImageView(side: CGFloat(MacVolumeIcon.side))
    private let editor = InlineNameEditorView(frame: .zero)
    private let controls = MacRenameControls.Coordinator()
    private let subtitle = PageStyle.label("", color: .secondaryLabelColor)
    private let details = PageStyle.stack([], vertical: false, spacing: PageControlStyle.detailGap)
    private var editorWidth: NSLayoutConstraint!
    private var nameEdit = PageNameEditing()
    private var detailSpecs: [PageDetail] = []
    private let nameFormatter = DeviceNameFormatter()

    override init() {
        super.init()
        editor.translatesAutoresizingMaskIntoConstraints = false
        editorWidth = editor.widthAnchor.constraint(equalToConstant: PageControlStyle.initialNameWidth)
        NSLayoutConstraint.activate([editorWidth, editor.heightAnchor.constraint(equalToConstant: PageControlStyle.nameHeight)])
        editor.field.delegate = self
        editor.field.target = self
        editor.field.action = #selector(submit)
        editor.controls.coordinator = controls
        controls.onEdit = { [weak self] in self?.setEditing(true) }
        controls.onConfirm = { [weak self] in self?.submit() }
        controls.onCancel = { [weak self] in self?.setEditing(false) }
        let labels = PageStyle.stack([editor, subtitle, details], vertical: true, spacing: PageControlStyle.labelGap)
        labels.setCustomSpacing(0, after: editor)
        let row = PageStyle.stack([icon, labels], vertical: false, spacing: PageControlStyle.headerGap)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accepts(_ block: PageBlock) -> Bool { if case .header = block { return true }; return false }
    override func update(_ block: PageBlock) {
        guard case let .header(header) = block else { return }
        icon.configure(volumeRoot: URL(fileURLWithPath: header.volumePath), device: header.device)
        nameFormatter.rules = header.nameRules
        if editor.field.formatter !== nameFormatter { editor.field.formatter = nameFormatter }
        nameEdit.receive(header.name)
        editor.controls.isHidden = !header.renamable
        if !nameEdit.isEditing, editor.field.stringValue != nameEdit.name { editor.field.stringValue = nameEdit.name }
        if subtitle.stringValue != header.subtitle { subtitle.stringValue = header.subtitle }
        if detailSpecs != header.details {
            detailSpecs = header.details
            details.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for detail in header.details {
                var parts: [NSView] = []
                if let symbol = detail.icon { parts.append(PageStyle.symbol(symbol, pointSize: PageControlStyle.detailSize, color: .tertiaryLabelColor)) }
                parts.append(PageStyle.label(detail.text, size: PageControlStyle.detailSize, color: .tertiaryLabelColor))
                details.addArrangedSubview(PageStyle.stack(parts, vertical: false, spacing: PageControlStyle.labelGap))
            }
        }
        resize()
    }

    private func resize() {
        let font = NSFont.systemFont(ofSize: PageControlStyle.nameSize, weight: .bold)
        let text = nameEdit.isEditing ? editor.field.stringValue : nameEdit.name
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        let widths = PageControlStyle.nameWidths(measured: measured)
        editor.update(textWidth: widths.text, editing: nameEdit.isEditing)
        editorWidth.constant = widths.editor
    }

    private func setEditing(_ on: Bool) {
        guard nameEdit.setEditing(on) else { return }
        let field = editor.field
        field.isEditable = on
        field.isSelectable = on
        if on {
            window?.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: field.stringValue.utf16.count)
        } else {
            if field.currentEditor() != nil { window?.makeFirstResponder(nil) }
            field.stringValue = nameEdit.name
        }
        resize()
    }

    @objc private func submit() {
        guard nameEdit.isEditing else { return }
        let proposed = nameEdit.proposedName(editor.field.stringValue)
        setEditing(false)
        guard let proposed else { return }
        nameEdit.receive(proposed)
        editor.field.stringValue = proposed
        resize()
        send(.renamed(proposed))
    }

    func controlTextDidChange(_ obj: Notification) { resize() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Escape reaches a field editor as `complete:` (Command-period as `cancelOperation:`):
        // either one leaves the name as it was before editing.
        if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.complete(_:)) {
            setEditing(false)
            return true
        }
        return false
    }
}
#endif
