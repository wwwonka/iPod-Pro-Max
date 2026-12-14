#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension MetadataEditorWindowController {
    func buildFileTab() -> NSView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        fileScrollView = scroll

        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(formRow("kind", field: fileKindLabel))
        stack.addArrangedSubview(formRow("duration", field: fileDurationLabel))
        stack.addArrangedSubview(formRow("size", field: fileSizeLabel))
        stack.addArrangedSubview(formRow("bit rate", field: fileBitRateLabel))
        stack.addArrangedSubview(formRow("sample rate", field: fileSampleRateLabel))
        stack.addArrangedSubview(formRow("channels", field: fileChannelsLabel))
        stack.addArrangedSubview(formRow("volume", field: fileVolumeLabel))
        stack.addArrangedSubview(formRow(customLabel: fileID3RowTitle, field: fileID3Label))
        stack.addArrangedSubview(formRow("encoded with", field: fileEncodedWithLabel))
        stack.addArrangedSubview(formRow("format", field: fileFormatLabel))
        stack.addArrangedSubview(formRow("date modified", field: fileDateModifiedLabel))
        stack.addArrangedSubview(formRow("date added", field: fileDateAddedLabel))
        filePathControl.pathStyle = .standard
        filePathControl.isEditable = false
        filePathControl.backgroundColor = .clear
        filePathControl.font = .systemFont(ofSize: 12)
        filePathControl.focusRingType = .none
        filePathControl.target = self
        filePathControl.action = #selector(pathControlClicked(_:))
        filePathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(formRow("location", field: filePathControl))

        container.addSubview(stack)
        scroll.documentView = container
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            container.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }
}
#endif
