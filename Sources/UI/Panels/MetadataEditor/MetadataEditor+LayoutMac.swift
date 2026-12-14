#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation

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

        // A long message is cut short; it never squeezes the buttons beside it.
        errorLabel.lineBreakMode = .byTruncatingTail
        errorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        errorLabel.translatesAutoresizingMaskIntoConstraints = false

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

    // MARK: - Form Row Helper

    func formRow(_ title: String, field: NSView, width: CGFloat? = nil, alignTop: Bool = false) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        return formRow(customLabel: label, field: field, width: width, alignTop: alignTop)
    }

    func formRow(customLabel label: NSTextField, field: NSView, width: CGFloat? = nil, alignTop: Bool = false) -> NSView {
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

    static func makeReadOnlyLabel(wraps: Bool = false) -> NSTextField {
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
