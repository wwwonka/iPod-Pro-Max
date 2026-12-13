#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

extension MetadataEditorWindowController {
    // MARK: - UI Construction

    func buildUI() {
        guard let root = window?.contentView else { return }
        root.wantsLayer = true

        headerGlass.translatesAutoresizingMaskIntoConstraints = false
        bodyGlass.translatesAutoresizingMaskIntoConstraints = false

        bodyOpaqueFallback.translatesAutoresizingMaskIntoConstraints = false
        bodyOpaqueFallback.wantsLayer = true
        bodyOpaqueFallback.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bodyOpaqueFallback.isHidden = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        bodyGlass.addSubview(bodyOpaqueFallback)

        buildHeader()
        let tabBar = buildTabBar()
        let bottomBar = buildBottomBar()

        contentContainer.wantsLayer = true
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(headerGlass)
        root.addSubview(bodyGlass)
        root.addSubview(tabBar)
        root.addSubview(contentContainer)
        root.addSubview(bottomBar)

        NSLayoutConstraint.activate([
            headerGlass.topAnchor.constraint(equalTo: root.topAnchor),
            headerGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            bodyGlass.topAnchor.constraint(equalTo: headerGlass.bottomAnchor),
            bodyGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bodyGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bodyGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            bodyOpaqueFallback.topAnchor.constraint(equalTo: bodyGlass.topAnchor),
            bodyOpaqueFallback.bottomAnchor.constraint(equalTo: bodyGlass.bottomAnchor),
            bodyOpaqueFallback.leadingAnchor.constraint(equalTo: bodyGlass.leadingAnchor),
            bodyOpaqueFallback.trailingAnchor.constraint(equalTo: bodyGlass.trailingAnchor),

            tabBar.topAnchor.constraint(equalTo: headerGlass.bottomAnchor, constant: 10),
            tabBar.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            contentContainer.topAnchor.constraint(equalTo: tabBar.bottomAnchor, constant: 6),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -16),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            bottomBar.heightAnchor.constraint(equalToConstant: 36),
        ])

        tabViews[.details] = buildDetailsTab()
        tabViews[.artwork] = buildArtworkTab()
        tabViews[.lyrics] = buildLyricsTab()
        tabViews[.options] = buildOptionsTab()
        tabViews[.sorting] = buildSortingTab()
        tabViews[.file] = buildFileTab()

        switchTab(to: .details, animated: false)
    }

    private func buildHeader() {
        headerOpaqueFallback.translatesAutoresizingMaskIntoConstraints = false
        headerOpaqueFallback.wantsLayer = true
        headerOpaqueFallback.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        headerOpaqueFallback.isHidden = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        headerGlass.addSubview(headerOpaqueFallback)

        headerArtworkControl.translatesAutoresizingMaskIntoConstraints = false
        headerArtworkControl.onDoubleClick = { [weak self] in
            self?.choosePrimaryArtworkClicked()
        }
        headerArtworkControl.onDeleteArtwork = { [weak self] in
            self?.deletePrimaryArtworkFromHeader()
        }

        headerTitleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.maximumNumberOfLines = 1
        headerTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerArtistLabel.font = .systemFont(ofSize: 13)
        headerArtistLabel.textColor = .secondaryLabelColor
        headerArtistLabel.lineBreakMode = .byTruncatingTail
        headerArtistLabel.maximumNumberOfLines = 1
        headerArtistLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerAlbumLabel.font = .systemFont(ofSize: 13)
        headerAlbumLabel.textColor = .secondaryLabelColor
        headerAlbumLabel.lineBreakMode = .byTruncatingTail
        headerAlbumLabel.maximumNumberOfLines = 1
        headerAlbumLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [headerTitleLabel, headerArtistLabel, headerAlbumLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        headerFavoriteButton.title = ""
        headerFavoriteButton.imagePosition = .imageOnly
        headerFavoriteButton.imageScaling = .scaleNone
        headerFavoriteButton.isBordered = false
        (headerFavoriteButton.cell as? NSButtonCell)?.highlightsBy = .contentsCellMask
        headerFavoriteButton.focusRingType = .none
        headerFavoriteButton.setContentHuggingPriority(.required, for: .horizontal)
        headerFavoriteButton.setContentHuggingPriority(.required, for: .vertical)
        headerFavoriteButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        headerFavoriteButton.setContentCompressionResistancePriority(.required, for: .vertical)
        headerFavoriteButton.target = self
        headerFavoriteButton.action = #selector(favoriteClicked)
        headerFavoriteButton.toolTip = "Favorite"
        headerFavoriteButton.translatesAutoresizingMaskIntoConstraints = false

        headerGlass.addSubview(headerArtworkControl)
        headerGlass.addSubview(textStack)
        headerGlass.addSubview(headerFavoriteButton)

        NSLayoutConstraint.activate([
            headerOpaqueFallback.topAnchor.constraint(equalTo: headerGlass.topAnchor),
            headerOpaqueFallback.bottomAnchor.constraint(equalTo: headerGlass.bottomAnchor),
            headerOpaqueFallback.leadingAnchor.constraint(equalTo: headerGlass.leadingAnchor),
            headerOpaqueFallback.trailingAnchor.constraint(equalTo: headerGlass.trailingAnchor),

            headerArtworkControl.topAnchor.constraint(equalTo: headerGlass.topAnchor, constant: 18),
            headerArtworkControl.leadingAnchor.constraint(equalTo: headerGlass.leadingAnchor, constant: 20),
            headerArtworkControl.bottomAnchor.constraint(equalTo: headerGlass.bottomAnchor, constant: -16),
            headerArtworkControl.widthAnchor.constraint(equalToConstant: 86),
            headerArtworkControl.heightAnchor.constraint(equalToConstant: 86),

            textStack.centerYAnchor.constraint(equalTo: headerArtworkControl.centerYAnchor),
            textStack.leadingAnchor.constraint(equalTo: headerArtworkControl.trailingAnchor, constant: 16),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: headerFavoriteButton.leadingAnchor, constant: -12),

            headerFavoriteButton.trailingAnchor.constraint(equalTo: headerGlass.trailingAnchor, constant: -20),
            headerFavoriteButton.centerYAnchor.constraint(equalTo: headerArtworkControl.centerYAnchor),
            headerFavoriteButton.widthAnchor.constraint(equalToConstant: 30),
            headerFavoriteButton.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    private func buildTabBar() -> NSView {
        tabBarContainer.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.onNavigate = { [weak self] delta in
            self?.stepTab(by: delta)
        }
        tabBarContainer.onNavigateDown = { [weak self] in
            self?.handleTabBarDownArrow()
        }

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let measureFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        for tab in Tab.allCases {
            let button = NSButton(title: tab.title, target: self, action: #selector(tabButtonClicked(_:)))
            button.tag = tab.rawValue
            button.isBordered = false
            button.focusRingType = .none
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.translatesAutoresizingMaskIntoConstraints = false
            let textWidth = ceil((tab.title as NSString).size(withAttributes: [.font: measureFont]).width)
            let pillWidth = textWidth + 22
            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: 24),
                button.widthAnchor.constraint(equalToConstant: pillWidth),
            ])
            tabButtons[tab] = button
            stack.addArrangedSubview(button)
        }
        tabBarContainer.setButtons(Array(Tab.allCases.compactMap { tabButtons[$0] }), stack: stack)
        return tabBarContainer
    }

    private func buildBottomBar() -> NSView {
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false

        func configureAction(
            _ control: SlidingHintActionControl,
            symbol: String,
            pointSize: CGFloat = 15,
            buttonSize: NSSize = MetadataEditorMetrics.actionButton,
            accessibility: String,
            action: Selector
        ) {
            let button = control.button
            button.title = ""
            button.image = nil
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.imagePosition = .imageOnly
            button.glyphTintColor = .secondaryLabelColor
            button.toolTip = nil
            button.target = self
            button.action = action
            button.translatesAutoresizingMaskIntoConstraints = false
            if #available(macOS 11, *) {
                let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
                button.symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)?.withSymbolConfiguration(cfg)
            }
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: buttonSize.width),
                button.heightAnchor.constraint(equalToConstant: buttonSize.height),
            ])
            control.onDefaultTint = { .secondaryLabelColor }
        }

        for navBtn in [prevButton, nextButton] {
            navBtn.title = ""
            navBtn.isBordered = false
            navBtn.bezelStyle = .regularSquare
            navBtn.imagePosition = .imageOnly
            navBtn.glyphTintColor = .secondaryLabelColor
            navBtn.toolTip = nil
            navBtn.target = self
            navBtn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                navBtn.widthAnchor.constraint(equalToConstant: MetadataEditorMetrics.actionButton.width),
                navBtn.heightAnchor.constraint(equalToConstant: MetadataEditorMetrics.actionButton.height),
            ])
        }
        if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            prevButton.symbolImage = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous Song")?.withSymbolConfiguration(cfg)
            nextButton.symbolImage = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next Song")?.withSymbolConfiguration(cfg)
        }
        prevButton.action = #selector(previousTrackClicked)
        nextButton.action = #selector(nextTrackClicked)

        configureAction(
            lookupControl,
            symbol: "sparkle.magnifyingglass",
            pointSize: 16,
            accessibility: "Lookup Metadata",
            action: #selector(lookupClicked)
        )
        lookupButton.onRightClick = { [weak self] event in
            self?.showLookupContextMenu(with: event)
        }
        configureAction(
            searchArtworkControl,
            symbol: "photo.badge.magnifyingglass",
            pointSize: 15,
            accessibility: "Find Album Art",
            action: #selector(searchArtworkClicked)
        )
        configureAction(
            addArtworkControl,
            symbol: "photo.badge.plus",
            pointSize: 15,
            accessibility: "Add Artwork",
            action: #selector(addArtworkClicked)
        )

        customLyricsCheckbox.target = self
        customLyricsCheckbox.action = #selector(customLyricsToggled)
        customLyricsCheckbox.translatesAutoresizingMaskIntoConstraints = false

        for view in [
            prevButton,
            nextButton,
            lookupControl,
            searchArtworkControl,
            addArtworkControl,
        ] as [NSView] {
            leftBottomStack.addArrangedSubview(view)
        }
        leftBottomStack.orientation = .horizontal
        leftBottomStack.alignment = .centerY
        leftBottomStack.spacing = 4
        leftBottomStack.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        okButton.bezelStyle = .rounded
        okButton.keyEquivalent = "\r"
        okButton.target = self
        okButton.action = #selector(okClicked)
        okButton.translatesAutoresizingMaskIntoConstraints = false

        bar.addSubview(leftBottomStack)
        bar.addSubview(customLyricsCheckbox)
        bar.addSubview(errorLabel)
        bar.addSubview(cancelButton)
        bar.addSubview(okButton)

        NSLayoutConstraint.activate([
            leftBottomStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            leftBottomStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor, constant: 2),

            customLyricsCheckbox.leadingAnchor.constraint(equalTo: lookupControl.trailingAnchor, constant: 12),
            customLyricsCheckbox.centerYAnchor.constraint(equalTo: leftBottomStack.centerYAnchor),

            okButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            okButton.centerYAnchor.constraint(equalTo: leftBottomStack.centerYAnchor),
            okButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),

            cancelButton.trailingAnchor.constraint(equalTo: okButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: leftBottomStack.centerYAnchor),
            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),

            errorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leftBottomStack.trailingAnchor, constant: 8),
            errorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: customLyricsCheckbox.trailingAnchor, constant: 8),
            errorLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor, constant: -8),
            errorLabel.centerYAnchor.constraint(equalTo: leftBottomStack.centerYAnchor),
        ])

        return bar
    }

    /// Template magnifying glass with three horizontal dots inside the lens for Extended Lookup.
    static func makeExtendedLookupIcon() -> NSImage {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            let lensCenter = NSPoint(x: 8.7, y: 11.3)
            let lensRadius: CGFloat = 6.0
            let lensRect = NSRect(
                x: lensCenter.x - lensRadius,
                y: lensCenter.y - lensRadius,
                width: lensRadius * 2,
                height: lensRadius * 2
            )
            let circle = NSBezierPath(ovalIn: lensRect)
            circle.lineWidth = 1.6
            circle.stroke()

            let handle = NSBezierPath()
            handle.lineWidth = 1.85
            handle.lineCapStyle = .round
            let diag = lensRadius * 0.7071
            handle.move(to: NSPoint(x: lensCenter.x + diag + 0.35, y: lensCenter.y - diag - 0.35))
            handle.line(to: NSPoint(x: 17.6, y: 2.4))
            handle.stroke()

            let dotR: CGFloat = 0.85
            for dx: CGFloat in [-2.7, 0.0, 2.7] {
                let dot = NSBezierPath(ovalIn: NSRect(
                    x: lensCenter.x + dx - dotR,
                    y: lensCenter.y - dotR,
                    width: dotR * 2,
                    height: dotR * 2
                ))
                dot.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Details Tab (MUS-24)

    private func buildDetailsTab() -> NSView {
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
            self.updateHeader()
            self.updateSortingPlaceholders()
            if let pending = self.pendingControlUndoSnapshot, pending.fieldID == ObjectIdentifier(control) {
                let current = self.captureSnapshot()
                if Self.hasUndoableDifference(from: pending.snapshot, to: current) {
                    self.recordUndo("Edit Metadata", from: pending.snapshot)
                }
                self.pendingControlUndoSnapshot = (ObjectIdentifier(control), current)
            }
        }
        autocompleteController.onTextChanged = { [weak self] control in
            self?.syncFieldToDraft(control)
        }

        let fieldValues: [(NSTextField, KeyPath<LibraryAutocompleteValues, [String]>)] = [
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
        showComposerCheckbox.action = #selector(detailsCheckboxChanged)
        compilationCheckbox.target = self
        compilationCheckbox.action = #selector(detailsCheckboxChanged)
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
            guard let self, var d = self.draft else { return }
            let before = self.captureSnapshot()
            d.track.rating = newRating
            self.draft = d
            self.dirtyFields.insert(.rating)
            if newRating != initialRating {
                var prevSnap = before
                prevSnap.draft?.track.rating = initialRating
                self.recordUndo("Set Rating", from: prevSnap)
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

    private func makePairRow(left: NSTextField, right: NSTextField) -> NSView {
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

    // MARK: - Artwork Tab (MUS-27)

    private func buildArtworkTab() -> NSView {
        artworkTabHost.translatesAutoresizingMaskIntoConstraints = false
        artworkTabHost.onDropArtwork = { [weak self] data, isOtherZone in
            self?.handleDroppedArtworkData(data, addAsOther: isOtherZone)
        }
        artworkTabHost.onSelectArtworkIndex = { [weak self] index in
            guard let self, var d = self.draft else { return }
            d.selectedArtworkIndex = index
            self.draft = d
        }
        artworkTabHost.onDeleteSelected = { [weak self] in
            self?.deleteArtworkClicked()
        }
        artworkTabHost.onReturnToTabBar = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.tabBarContainer)
        }
        artworkTabHost.onDoubleClickPrimary = { [weak self] in
            self?.choosePrimaryArtworkClicked()
        }
        return artworkTabHost
    }

    // MARK: - Lyrics Tab (MUS-28)

    private func buildLyricsTab() -> NSView {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        lyricsScrollView = scroll

        lyricsTextView.font = .systemFont(ofSize: 13)
        lyricsTextView.isRichText = false
        lyricsTextView.isVerticallyResizable = true
        lyricsTextView.drawsBackground = false
        lyricsTextView.textContainerInset = NSSize(width: 20, height: 6)
        lyricsTextView.autoresizingMask = [.width]
        lyricsTextView.textContainer?.widthTracksTextView = true
        scroll.documentView = lyricsTextView

        let emptyTitle = NSTextField(labelWithString: "No Lyrics Available")
        emptyTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        emptyTitle.textColor = .secondaryLabelColor
        emptyTitle.alignment = .center

        let emptySubtitle = NSTextField(labelWithString: "There aren’t any lyrics available for this song.")
        emptySubtitle.font = .systemFont(ofSize: 12)
        emptySubtitle.textColor = .tertiaryLabelColor
        emptySubtitle.alignment = .center

        lyricsEmptyStateView.setViews([emptyTitle, emptySubtitle], in: .center)
        lyricsEmptyStateView.orientation = .vertical
        lyricsEmptyStateView.alignment = .centerX
        lyricsEmptyStateView.spacing = 4
        lyricsEmptyStateView.translatesAutoresizingMaskIntoConstraints = false
        lyricsEmptyStateView.isHidden = true

        host.addSubview(scroll)
        host.addSubview(lyricsEmptyStateView)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: host.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),

            lyricsEmptyStateView.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            lyricsEmptyStateView.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -10),
        ])
        return host
    }

    // MARK: - Options Tab (MUS-29)

    private func buildOptionsTab() -> NSView {
        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        reloadMediaKindChoices(allowVideo: false)
        mediaKindPopup.target = self
        mediaKindPopup.action = #selector(optionsChanged)
        stack.addArrangedSubview(formRow("media kind", field: mediaKindPopup, width: 160))

        startCheckbox.target = self
        startCheckbox.action = #selector(optionsChanged)
        startTimeField.translatesAutoresizingMaskIntoConstraints = false
        startTimeField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        startTimeField.target = self
        startTimeField.action = #selector(optionsTimeEdited)
        let startRow = NSStackView(views: [startCheckbox, startTimeField])
        startRow.orientation = .horizontal
        startRow.spacing = 8
        stack.addArrangedSubview(formRow("", field: startRow))

        stopCheckbox.target = self
        stopCheckbox.action = #selector(optionsChanged)
        stopTimeField.translatesAutoresizingMaskIntoConstraints = false
        stopTimeField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        stopTimeField.target = self
        stopTimeField.action = #selector(optionsTimeEdited)
        let stopRow = NSStackView(views: [stopCheckbox, stopTimeField])
        stopRow.orientation = .horizontal
        stopRow.spacing = 8
        stack.addArrangedSubview(formRow("", field: stopRow))

        rememberPositionCheckbox.target = self
        rememberPositionCheckbox.action = #selector(optionsChanged)
        skipShufflingCheckbox.target = self
        skipShufflingCheckbox.action = #selector(optionsChanged)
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

        eqPopup.addItems(withTitles: [
            "None", "Acoustic", "Bass Booster", "Bass Reducer", "Classical", "Dance",
            "Deep", "Electronic", "Flat", "Hip-Hop", "Jazz", "Latin", "Loudness",
            "Lounge", "Piano", "Pop", "R&B", "Rock", "Small Speakers", "Spoken Word",
            "Treble Booster", "Treble Reducer", "Vocal Booster",
        ])
        eqPopup.target = self
        eqPopup.action = #selector(optionsChanged)
        stack.addArrangedSubview(formRow("equalizer", field: eqPopup, width: 180))

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
        return container
    }

    // MARK: - Sorting Tab (MUS-30)

    private func buildSortingTab() -> NSView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        sortingScrollView = scroll

        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let suggestedFields: [(NSTextField, KeyPath<LibraryAutocompleteValues, [String]>)] = [
            (sortNameField, \.titles),
            (sortAlbumField, \.albums),
            (sortAlbumArtistField, \.albumArtists),
            (sortArtistField, \.artists),
            (sortComposerField, \.composers),
        ]
        for (field, kp) in suggestedFields {
            autocompleteController.register(field) { [weak self] in
                self?.cachedSuggestions?[keyPath: kp] ?? []
            }
        }
        for field in [sortNameAsField, sortAlbumAsField, sortAlbumArtistAsField, sortArtistAsField, sortComposerAsField] {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidChangeNotification(_:)), name: NSControl.textDidChangeNotification, object: field)
        }

        let pairs: [(String, NSTextField, NSTextField)] = [
            ("name", sortNameField, sortNameAsField),
            ("album", sortAlbumField, sortAlbumAsField),
            ("album artist", sortAlbumArtistField, sortAlbumArtistAsField),
            ("artist", sortArtistField, sortArtistAsField),
            ("composer", sortComposerField, sortComposerAsField),
        ]
        for (index, pair) in pairs.enumerated() {
            stack.addArrangedSubview(formRow(pair.0, field: pair.1))
            stack.addArrangedSubview(formRow("sort as", field: pair.2))
            if index < pairs.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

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

    // MARK: - File Tab (MUS-31)

    private func buildFileTab() -> NSView {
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

    // MARK: - Form Row Helper

    private func formRow(_ title: String, field: NSView, width: CGFloat? = nil, alignTop: Bool = false) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        return formRow(customLabel: label, field: field, width: width, alignTop: alignTop)
    }

    private func formRow(customLabel label: NSTextField, field: NSView, width: CGFloat? = nil, alignTop: Bool = false) -> NSView {
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false

        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(label)
        row.addSubview(field)

        var constraints: [NSLayoutConstraint] = [
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: 105),
            field.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 10),
            field.topAnchor.constraint(equalTo: row.topAnchor),
            field.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ]
        if alignTop {
            constraints.append(label.topAnchor.constraint(equalTo: row.topAnchor, constant: 2))
        } else {
            constraints.append(label.centerYAnchor.constraint(equalTo: field.centerYAnchor))
        }
        if let width {
            constraints.append(field.widthAnchor.constraint(equalToConstant: width))
            constraints.append(field.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor))
        } else {
            constraints.append(field.trailingAnchor.constraint(equalTo: row.trailingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }

    private static func makeReadOnlyLabel(wraps: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.isSelectable = true
        label.isBordered = false
        label.drawsBackground = false
        if wraps {
            label.lineBreakMode = .byCharWrapping
            label.maximumNumberOfLines = 0
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        } else {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        return label
    }
}
#endif
