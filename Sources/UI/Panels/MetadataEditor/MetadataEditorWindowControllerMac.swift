#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import MacTheme
import LibraryKit
import PluginKit

// MARK: - Window Controller

@MainActor
final class MetadataEditorWindowController: NSWindowController, NSWindowDelegate {
    typealias Tab = MetadataEditorTab

    typealias Draft = MetadataDraft<NSImage>

    var rows: [TrackRow] = []
    var currentIndex: Int = 0
    var artworkFolder: URL?
    var edits: MetadataEdits?
    let lookup = MetadataLookup()

    var draft = Draft()
    var isMultiEdit: Bool { draft.isSeveral }

    let editorUndoManager = UndoManager()
    var isApplyingUndo = false
    /// The draft as it was when this control or text view started being edited.
    var pendingUndo: (editor: ObjectIdentifier, draft: Draft)?
    var pendingSliderUndo: Draft?

    var selectedTab: Tab = .details
    var isSaving = false
    let autocompleteController = MetadataAutocompleteController()

    // Root views
    let headerGlass = FrostedSurface(tier: .content)
    let bodyGlass = FrostedSurface(tier: .sidebar)
    let headerOpaqueFallback = NSView()
    let bodyOpaqueFallback = NSView()
    let headerArtworkControl = HeaderArtworkControl()
    var headerArtworkView: NSImageView { headerArtworkControl.imageView }
    let headerTitleLabel = NSTextField(labelWithString: "")
    let headerArtistLabel = NSTextField(labelWithString: "")
    let headerAlbumLabel = NSTextField(labelWithString: "")
    let headerFavoriteButton = CircleFavoriteButton()

    let tabBarContainer = MetadataTabBarView()
    var tabButtons: [Tab: NSButton] = [:]
    let contentContainer = NSView()
    var tabViews: [Tab: NSView] = [:]

    // Bottom bar
    let prevButton = HoverActionButton()
    let nextButton = HoverActionButton()
    let lookupControl = SlidingHintActionControl(hoverText: MetadataEditorPresentation.autoFillMetadata)
    var lookupButton: HoverActionButton { lookupControl.button }
    let searchArtworkControl = SlidingHintActionControl(hoverText: MetadataEditorPresentation.findArtwork)
    var searchArtworkButton: HoverActionButton { searchArtworkControl.button }
    let addArtworkControl = SlidingHintActionControl(hoverText: MetadataEditorPresentation.chooseArtwork)
    let customLyricsCheckbox = NSButton(checkboxWithTitle: MetadataEditorPresentation.customLyrics, target: nil, action: nil)
    let leftBottomStack = NSStackView()
    var lyricsVisibilityGeneration = 0
    var isCustomLyricsDisappearing = false
    let errorLabel = NSTextField(labelWithString: "")
    let cancelButton = NSButton(title: MetadataEditorPresentation.cancel, target: nil, action: nil)
    let okButton = NSButton(title: MetadataEditorPresentation.confirm, target: nil, action: nil)
    var isOptionKeyPressed = false
    var lookupTask: Task<Void, Never>?
    var lyricsTask: Task<Void, Never>?
    var pendingLookupMatches: [MetadataMatch] = []
    private var flagsMonitor: Any?
    private final class ListAppearanceObserverToken {}
    private let listAppearanceToken = ListAppearanceObserverToken()

    // Details controls
    let songField = NSTextField()
    let artistField = NSTextField()
    let albumField = NSTextField()
    let albumArtistField = NSTextField()
    let composerField = NSTextField()
    let showComposerCheckbox = NSButton(checkboxWithTitle: MetadataEditorPresentation.showComposer, target: nil, action: nil)
    let groupingField = NSTextField()
    let genreCombo = NSComboBox()
    let yearField = NSTextField()
    let trackNumField = NSTextField()
    let trackTotalField = NSTextField()
    let discNumField = NSTextField()
    let discTotalField = NSTextField()
    let sectionControl = NSSegmentedControl(labels: MusicSection.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    let compilationCheckbox = NSButton(checkboxWithTitle: MetadataEditorPresentation.compilation, target: nil, action: nil)
    let ratingControl = StarRatingControl()
    let bpmField = NSTextField()
    let playCountLabel = NSTextField(labelWithString: "")
    let resetPlayCountButton = NSButton(title: MetadataEditorPresentation.reset, target: nil, action: nil)
    let commentsTextView = NSTextView()
    var commentsScrollView: NSScrollView?
    var commentsHeightConstraint: NSLayoutConstraint?
    weak var commentsBoxView: MetadataCommentsBoxView?

    // Artwork controls
    let artworkTabHost = ArtworkTabHostView()
    var artworkDropBox: ArtworkDropContainer { artworkTabHost.primaryDropBox }
    var largeArtworkView: NSImageView { artworkTabHost.primaryDropBox.imageView }

    // Lyrics controls
    let lyricsTextView = NSTextView()
    var lyricsScrollView: NSScrollView?
    let lyricsEmptyStateView = NSStackView()

    // Options controls
    let mediaKindPopup = NSPopUpButton()
    let startCheckbox = NSButton(checkboxWithTitle: "start", target: nil, action: nil)
    let startTimeField = NSTextField()
    let stopCheckbox = NSButton(checkboxWithTitle: "stop", target: nil, action: nil)
    let stopTimeField = NSTextField()
    let rememberPositionCheckbox = NSButton(checkboxWithTitle: MetadataEditorPresentation.rememberPosition, target: nil, action: nil)
    let skipShufflingCheckbox = NSButton(checkboxWithTitle: MetadataEditorPresentation.skipShuffling, target: nil, action: nil)
    let volumeSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    let volumeValueLabel = NSTextField(labelWithString: MetadataEditorPresentation.noVolumeAdjustment)
    let eqPopup = NSPopUpButton()

    // Sorting controls
    let sortNameField = NSTextField()
    let sortNameAsField = NSTextField()
    let sortAlbumField = NSTextField()
    let sortAlbumAsField = NSTextField()
    let sortAlbumArtistField = NSTextField()
    let sortAlbumArtistAsField = NSTextField()
    let sortArtistField = NSTextField()
    let sortArtistAsField = NSTextField()
    let sortComposerField = NSTextField()
    let sortComposerAsField = NSTextField()

    /// What each field edits. The Sorting page shows some of the Details ones again.
    lazy var textFields: [(field: NSTextField, text: Draft.Text)] = [
        (songField, .title), (artistField, .artist), (albumField, .album), (albumArtistField, .albumArtist),
        (composerField, .composer), (groupingField, .grouping), (genreCombo, .genre), (yearField, .year),
        (trackNumField, .trackNumber), (trackTotalField, .trackCount), (discNumField, .discNumber), (discTotalField, .discCount),
        (bpmField, .bpm),
        (sortNameField, .title), (sortArtistField, .artist), (sortAlbumField, .album), (sortAlbumArtistField, .albumArtist),
        (sortComposerField, .composer),
        (sortNameAsField, .sortTitle), (sortArtistAsField, .sortArtist), (sortAlbumAsField, .sortAlbum),
        (sortAlbumArtistAsField, .sortAlbumArtist), (sortComposerAsField, .sortComposer),
    ]
    lazy var switches: [(box: NSButton, option: Draft.Switch)] = [
        (showComposerCheckbox, .showComposer), (compilationCheckbox, .compilation), (customLyricsCheckbox, .customLyrics),
        (startCheckbox, .startTime), (stopCheckbox, .stopTime),
        (rememberPositionCheckbox, .rememberPosition), (skipShufflingCheckbox, .skipShuffling),
    ]

    // File controls
    let fileKindLabel = makeMetadataReadOnlyLabel()
    let fileDurationLabel = makeMetadataReadOnlyLabel()
    let fileSizeLabel = makeMetadataReadOnlyLabel()
    let fileBitRateLabel = makeMetadataReadOnlyLabel()
    let fileSampleRateLabel = makeMetadataReadOnlyLabel()
    let fileChannelsLabel = makeMetadataReadOnlyLabel()
    let fileVolumeLabel = makeMetadataReadOnlyLabel()
    let fileID3Label = makeMetadataReadOnlyLabel()
    let fileID3RowTitle = NSTextField(labelWithString: "id3 tag")
    let fileEncodedWithLabel = makeMetadataReadOnlyLabel()
    let fileFormatLabel = makeMetadataReadOnlyLabel()
    let fileDateModifiedLabel = makeMetadataReadOnlyLabel()
    let fileDateAddedLabel = makeMetadataReadOnlyLabel()
    let filePathControl = NSPathControl()
    var fileInspectTask: Task<Void, Never>?
    var artworkLoadTask: Task<Void, Never>?
    var prefetchTask: Task<Void, Never>?
    var prefetchedArtworks: [UUID: [Draft.Picture]] = [:]
    var inspectedTrackID: UUID?
    var cachedGenres: [String]?
    var cachedSuggestions: MetadataSuggestions?
    private var transparencyObserver: NSObjectProtocol?
    var detailsScrollView: NSScrollView?
    var sortingScrollView: NSScrollView?
    var fileScrollView: NSScrollView?
    private var userResizedWindow = false

    init() {
        let window = MetadataEditorWindow(
            contentRect: NSRect(origin: .zero, size: MetadataEditorStyle.defaultWindowSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = ""
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = nil
        if #available(macOS 11, *) {
            window.titlebarSeparatorStyle = .none
        }
        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(buttonType)?.isHidden = true
        }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.minSize = MetadataEditorStyle.minimumWindowSize
        window.maxSize = MetadataEditorStyle.maximumWindowSize
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self

        window.onUndo = { [weak self] in self?.performEditorUndo() ?? false }
        window.onRedo = { [weak self] in self?.performEditorRedo() ?? false }
        window.canUndoExternal = { [weak self] in self?.editorUndoManager.canUndo ?? false }
        window.canRedoExternal = { [weak self] in self?.editorUndoManager.canRedo ?? false }
        window.undoTitleExternal = { [weak self] in self?.editorUndoManager.undoActionName ?? "" }
        window.redoTitleExternal = { [weak self] in self?.editorUndoManager.redoActionName ?? "" }
        window.onPreviousTrack = { [weak self] in self?.stepTrack(by: -1) ?? false }
        window.onNextTrack = { [weak self] in self?.stepTrack(by: 1) ?? false }

        buildUI()
        observeReduceTransparency()
        observeEditingForUndo()
        AppModel.shared.appearance.didChange.observe(listAppearanceToken) { [weak self] in
            self?.updateRatingAndFavorite()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let transparencyObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(transparencyObserver)
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
    }

    func presentWindow() {
        guard let window else { return }
        installModifierMonitorIfNeeded()
        if window.isVisible {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(tabBarContainer)
            return
        }

        restoreDefaultSizeIfNeeded(window)
        positionWindowOnMainScreen(window)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = reduceMotion ? ViewTransitionTiming.reducedFade : ViewTransitionTiming.modalOpenDuration

        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        window.makeFirstResponder(tabBarContainer)

        let rootView = window.contentView
        let rootLayer = rootView?.layer
        if !reduceMotion, let layer = rootLayer {
            let bounds = layer.bounds
            let originalAnchor = layer.anchorPoint
            let originalPosition = layer.position
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)

            let scale = CGFloat(ViewTransitionTiming.modalInitialScale)
            layer.transform = CATransform3DMakeScale(scale, scale, 1.0)
            layer.removeAllAnimations()

            let curve = ViewTransitionTiming.modalOpenCurve
            let timing = CAMediaTimingFunction(
                controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3)
            )
            let zoomAnim = CABasicAnimation(keyPath: "transform")
            zoomAnim.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(scale, scale, 1.0))
            zoomAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            zoomAnim.duration = duration
            zoomAnim.timingFunction = timing
            layer.transform = CATransform3DIdentity
            layer.add(zoomAnim, forKey: "modalZoomIn")

            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = timing
                window.animator().alphaValue = 1.0
            }, completionHandler: { [weak layer, weak window] in
                MainActor.assumeIsolated {
                    if let layer {
                        layer.transform = CATransform3DIdentity
                        layer.anchorPoint = originalAnchor
                        layer.position = originalPosition
                    }
                    window?.invalidateShadow()
                }
            })
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1.0
            }
        }
    }

    private func restoreDefaultSizeIfNeeded(_ window: NSWindow) {
        guard !userResizedWindow else { return }
        let frame = screenVisibleFrame(for: window)
        var target = MetadataEditorStyle.defaultWindowSize
        if let frame {
            target.width = min(target.width, max(window.minSize.width, frame.width - MetadataEditorStyle.screenSizeAllowance))
            target.height = min(target.height, max(window.minSize.height, frame.height - MetadataEditorStyle.screenSizeAllowance))
        }
        let current = window.contentView?.frame.size ?? window.frame.size
        if abs(current.width - target.width) > MetadataEditorStyle.resizeTolerance
            || abs(current.height - target.height) > MetadataEditorStyle.resizeTolerance {
            window.setContentSize(target)
        }
    }

    private func screenVisibleFrame(for window: NSWindow) -> NSRect? {
        let anchor = NSApp.windows.first { $0 !== window && $0.isVisible && $0.screen != nil }
        return (anchor?.screen ?? window.screen ?? NSScreen.main)?.visibleFrame
    }

    private func positionWindowOnMainScreen(_ window: NSWindow) {
        guard let frame = screenVisibleFrame(for: window) else {
            window.center()
            return
        }
        let size = window.frame.size
        // Slightly above geometric vertical center so the modal feels visually lifted like Apple Music.
        let slackY = max(0, frame.height - size.height)
        let targetY = min(max(frame.minY, frame.minY + slackY * MetadataEditorStyle.verticalPlacement), frame.maxY - size.height)
        window.setFrameOrigin(NSPoint(
            x: (frame.midX - size.width / 2).rounded(),
            y: targetY.rounded()
        ))
    }

    private func installModifierMonitorIfNeeded() {
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                self?.updateLookupOptionHint(optionPressed: event.modifierFlags.contains(.option))
            }
            return event
        }
    }

    func updateLookupOptionHint(optionPressed: Bool) {
        let hint = MetadataEditorPresentation.lookupHint(
            tab: selectedTab,
            optionPressed: optionPressed,
            isKeyWindow: window?.isKeyWindow == true,
            editsSeveralTracks: isMultiEdit
        )
        isOptionKeyPressed = hint == .extended
        if isOptionKeyPressed {
            lookupButton.symbolImage = Self.makeExtendedLookupIcon()
        } else if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: MetadataEditorStyle.lookupSymbolSize, weight: .medium)
            lookupButton.symbolImage = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: MetadataEditorPresentation.lookupMetadata)?.withSymbolConfiguration(cfg)
        }
        lookupButton.setAccessibilityLabel(hint.accessibilityLabel)
        lookupControl.setHoverText(hint.hoverText)
        lookupButton.toolTip = nil
        lookupButton.glyphTintColor = lookupButton.isHovered ? .labelColor : .secondaryLabelColor
    }

    func configure(
        rows: [TrackRow],
        indices: [Int],
        edits: MetadataEdits?
    ) {
        self.rows = rows
        self.currentIndex = indices.first ?? 0
        self.edits = edits
        self.artworkFolder = edits?.artworkFolder
        self.cachedGenres = nil
        self.cachedSuggestions = edits?.suggestions
        prefetchTask?.cancel()
        prefetchedArtworks.removeAll()
        autocompleteController.dismiss()
        if indices.count > 1 {
            loadMultipleTracks(indices: indices)
        } else {
            loadCurrentTrack()
        }
        updateVisibleTabButtons()
        switchTab(to: .details, animated: false)
        for scroll in [detailsScrollView, sortingScrollView, fileScrollView].compactMap({ $0 }) {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    @objc func cancelClicked() {
        autocompleteController.dismiss()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        window?.close()
    }

    @objc func pathControlClicked(_ sender: NSPathControl) {
        guard let url = sender.clickedPathItem?.url ?? sender.url else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        editorUndoManager
    }

    // MARK: - Transparency & Window Delegate

    private func observeReduceTransparency() {
        transparencyObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                self?.headerOpaqueFallback.isHidden = !reduced
                self?.bodyOpaqueFallback.isHidden = !reduced
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        autocompleteController.dismiss()
        artworkLoadTask?.cancel()
        prefetchTask?.cancel()
        fileInspectTask?.cancel()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        userResizedWindow = true
    }

    func windowDidResize(_ notification: Notification) {
        if window?.inLiveResize == true {
            userResizedWindow = true
        }
    }
}
#endif
