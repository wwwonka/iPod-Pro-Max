#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension MetadataEditorWindowController {
    func buildDetailsTab() -> NSView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        detailsScrollView = scroll

        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let digitsFormatter = DigitsOnlyFormatter()

        autocompleteController.onCommit = { [weak self] control in
            guard let self else { return }
            self.syncFieldToDraft(control)
            self.finishPendingUndo(of: control, "Edit Metadata")
            self.pendingUndo = (ObjectIdentifier(control), self.draft)
        }
        autocompleteController.onTextChanged = { [weak self] control in
            self?.syncFieldToDraft(control)
        }

        let fieldValues: [(NSTextField, KeyPath<MetadataSuggestions, [String]>)] = [
            (songField, \.titles),
            (artistField, \.artists),
            (albumField, \.albums),
            (albumArtistField, \.albumArtists),
            (composerField, \.composers),
            (groupingField, \.groupings),
        ]
        for (field, kp) in fieldValues {
            field.target = self
            field.action = #selector(detailsFieldChanged(_:))
            autocompleteController.register(field) { [weak self] in
                self?.cachedSuggestions?[keyPath: kp] ?? []
            }
        }

        genreCombo.completes = true
        genreCombo.usesDataSource = false
        genreCombo.target = self
        NotificationCenter.default.addObserver(self, selector: #selector(textDidChangeNotification(_:)), name: NSControl.textDidChangeNotification, object: genreCombo)

        for numeric in [yearField, trackNumField, trackTotalField, discNumField, discTotalField, bpmField] {
            numeric.formatter = digitsFormatter
            NotificationCenter.default.addObserver(self, selector: #selector(textDidChangeNotification(_:)), name: NSControl.textDidChangeNotification, object: numeric)
        }

        showComposerCheckbox.target = self
        showComposerCheckbox.action = #selector(switchClicked(_:))
        compilationCheckbox.target = self
        compilationCheckbox.action = #selector(switchClicked(_:))
        sectionControl.target = self
        sectionControl.action = #selector(sectionChanged)

        stack.addArrangedSubview(formRow("song", field: songField))
        stack.addArrangedSubview(formRow("artist", field: artistField))
        stack.addArrangedSubview(formRow("album", field: albumField))
        stack.addArrangedSubview(formRow("album artist", field: albumArtistField))
        stack.addArrangedSubview(formRow("composer", field: composerField))
        stack.addArrangedSubview(formRow("", field: showComposerCheckbox))
        stack.addArrangedSubview(formRow("grouping", field: groupingField))
        stack.addArrangedSubview(formRow("genre", field: genreCombo))
        stack.addArrangedSubview(formRow("section", field: sectionControl))
        stack.addArrangedSubview(formRow("year", field: yearField, width: 80))

        // Track number of total
        let trackPair = makePairRow(left: trackNumField, right: trackTotalField)
        stack.addArrangedSubview(formRow("track", field: trackPair))

        let discPair = makePairRow(left: discNumField, right: discTotalField)
        stack.addArrangedSubview(formRow("disc number", field: discPair))
        stack.addArrangedSubview(formRow("compilation", field: compilationCheckbox))

        // Rating stars (smaller filled stars with click + drag)
        ratingControl.onChange = { [weak self] newRating, initialRating in
            guard let self else { return }
            var before = self.draft
            self.draft.rating = newRating
            if newRating != initialRating {
                before.rating = initialRating
                self.recordUndo("Set Rating", from: before)
            }
        }
        stack.addArrangedSubview(formRow("rating", field: ratingControl))

        stack.addArrangedSubview(formRow("bpm", field: bpmField, width: 80))

        // Play count + Reset
        playCountLabel.font = .systemFont(ofSize: 12)
        playCountLabel.textColor = .labelColor
        resetPlayCountButton.bezelStyle = .rounded
        resetPlayCountButton.controlSize = .small
        resetPlayCountButton.target = self
        resetPlayCountButton.action = #selector(resetPlayCountClicked)
        let playCountRow = NSStackView(views: [playCountLabel, resetPlayCountButton])
        playCountRow.orientation = .horizontal
        playCountRow.spacing = 10
        playCountRow.alignment = .centerY
        stack.addArrangedSubview(formRow("play count", field: playCountRow))

        // Comments: starts at single-line text field height (22 pt) and grows dynamically as text wraps or adds lines.
        let commentsBox = MetadataCommentsBoxView()
        let commentsScroll = NSScrollView()
        commentsScroll.borderType = .noBorder
        commentsScroll.drawsBackground = false
        commentsScroll.hasVerticalScroller = false
        commentsScroll.autohidesScrollers = true
        commentsScroll.translatesAutoresizingMaskIntoConstraints = false
        commentsTextView.font = .systemFont(ofSize: 13)
        commentsTextView.textColor = .labelColor
        commentsTextView.drawsBackground = false
        commentsTextView.isRichText = false
        commentsTextView.isEditable = true
        commentsTextView.isVerticallyResizable = true
        commentsTextView.textContainerInset = NSSize(width: 2, height: 2)
        commentsTextView.autoresizingMask = [.width]
        commentsTextView.textContainer?.widthTracksTextView = true
        commentsScroll.documentView = commentsTextView
        commentsBox.embed(commentsScroll)
        commentsScrollView = commentsScroll
        commentsBoxView = commentsBox
        commentsBox.onLayoutChanged = { [weak self] in
            self?.updateCommentsHeight()
        }
        let hConstraint = commentsBox.heightAnchor.constraint(equalToConstant: 22)
        commentsHeightConstraint = hConstraint
        hConstraint.isActive = true
        let commentsRow = formRow("comments", field: commentsBox, alignTop: true)
        stack.addArrangedSubview(commentsRow)
        commentsRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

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

    func makePairRow(left: NSTextField, right: NSTextField) -> NSView {
        left.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        let ofLabel = NSTextField(labelWithString: "of")
        ofLabel.font = .systemFont(ofSize: 12)
        ofLabel.textColor = .secondaryLabelColor
        let row = NSStackView(views: [left, ofLabel, right])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        NSLayoutConstraint.activate([
            left.widthAnchor.constraint(equalToConstant: 48),
            right.widthAnchor.constraint(equalToConstant: 48),
        ])
        return row
    }
}
#endif
