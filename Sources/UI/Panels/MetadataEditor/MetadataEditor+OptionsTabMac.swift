#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension MetadataEditorWindowController {
    func buildOptionsTab() -> NSView {
        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        mediaKindPopup.target = self
        mediaKindPopup.action = #selector(mediaKindChosen)
        stack.addArrangedSubview(formRow("media kind", field: mediaKindPopup, width: 160))

        startCheckbox.target = self
        startCheckbox.action = #selector(switchClicked(_:))
        startTimeField.translatesAutoresizingMaskIntoConstraints = false
        startTimeField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        startTimeField.target = self
        startTimeField.action = #selector(timeEdited)
        let startRow = NSStackView(views: [startCheckbox, startTimeField])
        startRow.orientation = .horizontal
        startRow.spacing = 8
        stack.addArrangedSubview(formRow("", field: startRow))

        stopCheckbox.target = self
        stopCheckbox.action = #selector(switchClicked(_:))
        stopTimeField.translatesAutoresizingMaskIntoConstraints = false
        stopTimeField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        stopTimeField.target = self
        stopTimeField.action = #selector(timeEdited)
        let stopRow = NSStackView(views: [stopCheckbox, stopTimeField])
        stopRow.orientation = .horizontal
        stopRow.spacing = 8
        stack.addArrangedSubview(formRow("", field: stopRow))

        rememberPositionCheckbox.target = self
        rememberPositionCheckbox.action = #selector(switchClicked(_:))
        skipShufflingCheckbox.target = self
        skipShufflingCheckbox.action = #selector(switchClicked(_:))
        let playbackStack = NSStackView(views: [rememberPositionCheckbox, skipShufflingCheckbox])
        playbackStack.orientation = .vertical
        playbackStack.alignment = .leading
        playbackStack.spacing = 6
        stack.addArrangedSubview(formRow("playback", field: playbackStack, alignTop: true))

        volumeSlider.isContinuous = true
        volumeSlider.numberOfTickMarks = 3
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeSliderChanged)
        volumeValueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        volumeValueLabel.textColor = .secondaryLabelColor

        let minLabel = NSTextField(labelWithString: "−100%")
        minLabel.font = .systemFont(ofSize: 10)
        minLabel.textColor = .secondaryLabelColor
        let midLabel = NSTextField(labelWithString: "None")
        midLabel.font = .systemFont(ofSize: 10)
        midLabel.textColor = .secondaryLabelColor
        let maxLabel = NSTextField(labelWithString: "+100%")
        maxLabel.font = .systemFont(ofSize: 10)
        maxLabel.textColor = .secondaryLabelColor

        let ticksRow = NSStackView(views: [minLabel, NSView(), midLabel, NSView(), maxLabel])
        ticksRow.orientation = .horizontal
        ticksRow.distribution = .fill

        let sliderRow = NSStackView(views: [volumeSlider, volumeValueLabel])
        sliderRow.orientation = .horizontal
        sliderRow.spacing = 8
        volumeValueLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true

        let volumeStack = NSStackView(views: [sliderRow, ticksRow])
        volumeStack.orientation = .vertical
        volumeStack.alignment = .leading
        volumeStack.spacing = 2
        stack.addArrangedSubview(formRow("volume adjust", field: volumeStack, alignTop: true))

        eqPopup.addItems(withTitles: Draft.equalizers)
        eqPopup.target = self
        eqPopup.action = #selector(equalizerChosen)
        stack.addArrangedSubview(formRow("equalizer", field: eqPopup, width: 180))

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
        return container
    }
}
#endif
