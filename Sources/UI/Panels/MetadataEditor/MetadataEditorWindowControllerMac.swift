#if canImport(AppKitBackend)
import AppKit
import AppLogic
import AudioToolbox
import AVFoundation
import Foundation
import MacTheme
import LibraryKit
import PluginKit
import UniformTypeIdentifiers

// MARK: - Window Controller

@MainActor
final class MetadataEditorWindowController: NSWindowController, NSWindowDelegate {
    enum Tab: Int, CaseIterable {
        case details, artwork, lyrics, options, sorting, file

        var title: String {
            switch self {
            case .details: return "Details"
            case .artwork: return "Artwork"
            case .lyrics: return "Lyrics"
            case .options: return "Options"
            case .sorting: return "Sorting"
            case .file: return "File"
            }
        }
    }

    enum EditedField: Hashable {
        case title, artist, album, albumArtist, composer, showComposer, grouping, genre, section
        case year, trackNumber, trackCount, discNumber, discCount, compilation
        case rating, favorite, bpm, resetPlayCount, comments
        case artwork, lyrics, customLyrics
        case mediaKind, startTime, stopTime, rememberPosition, skipShuffling, volumeAdjustment, eqPreset
        case sortTitle, sortAlbum, sortAlbumArtist, sortArtist, sortComposer
    }

    var rows: [TrackRow] = []
    var currentIndex: Int = 0
    var multiTracks: [LibraryTrack] = []
    var multiArtworkByTrackID: [UUID: Data] = [:]
    var dirtyFields: Set<EditedField> = []
    var isMultiEdit: Bool { multiTracks.count > 1 }
    var artworkFolder: URL?
    var trackLookup: MetadataEditorController.TrackLookup?
    var genreProvider: MetadataEditorController.GenreProvider?
    private var suggestionsProvider: MetadataEditorController.SuggestionsProvider?
    var onSaveTracks: MetadataEditorController.SaveHandler?

    struct EditorSnapshot {
        var draft: MetadataDraft?
        var multiTracks: [LibraryTrack]
        var dirtyFields: Set<EditedField>
        var multiArtworkByTrackID: [UUID: Data]
    }

    let editorUndoManager = UndoManager()
    var isApplyingUndo = false
    var pendingControlUndoSnapshot: (fieldID: ObjectIdentifier, snapshot: EditorSnapshot)?
    var pendingTextViewUndoSnapshot: (viewID: ObjectIdentifier, snapshot: EditorSnapshot)?
    var pendingSliderUndoSnapshot: EditorSnapshot?

    var draft: MetadataDraft?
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
    let lookupControl = SlidingHintActionControl(hoverText: "Auto-Fill Metadata")
    var lookupButton: HoverActionButton { lookupControl.button }
    let searchArtworkControl = SlidingHintActionControl(hoverText: "Find Album Art Online")
    var searchArtworkButton: HoverActionButton { searchArtworkControl.button }
    let addArtworkControl = SlidingHintActionControl(hoverText: "Choose Artwork File…")
    private var addArtworkButton: HoverActionButton { addArtworkControl.button }
    let customLyricsCheckbox = NSButton(checkboxWithTitle: "Custom Lyrics", target: nil, action: nil)
    let leftBottomStack = NSStackView()
    var lyricsVisibilityGeneration = 0
    var isCustomLyricsDisappearing = false
    let errorLabel = NSTextField(labelWithString: "")
    let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    let okButton = NSButton(title: "OK", target: nil, action: nil)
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
    let showComposerCheckbox = NSButton(checkboxWithTitle: "Show composer in all views", target: nil, action: nil)
    let groupingField = NSTextField()
    let genreCombo = NSComboBox()
    let yearField = NSTextField()
    let trackNumField = NSTextField()
    let trackTotalField = NSTextField()
    let discNumField = NSTextField()
    let discTotalField = NSTextField()
    let sectionControl = NSSegmentedControl(labels: MusicSection.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    let compilationCheckbox = NSButton(checkboxWithTitle: "Album is a compilation of songs by various artists", target: nil, action: nil)
    let ratingControl = StarRatingControl()
    let bpmField = NSTextField()
    let playCountLabel = NSTextField(labelWithString: "")
    let resetPlayCountButton = NSButton(title: "Reset", target: nil, action: nil)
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
    let rememberPositionCheckbox = NSButton(checkboxWithTitle: "Remember playback position", target: nil, action: nil)
    let skipShufflingCheckbox = NSButton(checkboxWithTitle: "Skip when shuffling", target: nil, action: nil)
    let volumeSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    let volumeValueLabel = NSTextField(labelWithString: "None")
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
    var prefetchedArtworks: [UUID: [ArtworkSlot]] = [:]
    var inspectedTrackID: UUID?
    var cachedGenres: [String]?
    var cachedSuggestions: LibraryAutocompleteValues?
    private var transparencyObserver: NSObjectProtocol?
    var detailsScrollView: NSScrollView?
    var sortingScrollView: NSScrollView?
    var fileScrollView: NSScrollView?
    private var userResizedWindow = false

    private static let defaultWindowSize = NSSize(width: 560, height: 776)

    static let mediumDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short
        return fmt
    }()

    init() {
        let window = MetadataEditorWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultWindowSize),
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
        window.minSize = NSSize(width: 520, height: 600)
        window.maxSize = NSSize(width: 1120, height: 980)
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
        ListAppearance.shared.observe(listAppearanceToken) { [weak self] in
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
        var target = Self.defaultWindowSize
        if let frame {
            target.width = min(target.width, max(window.minSize.width, frame.width - 28))
            target.height = min(target.height, max(window.minSize.height, frame.height - 28))
        }
        let current = window.contentView?.frame.size ?? window.frame.size
        if abs(current.width - target.width) > 0.5 || abs(current.height - target.height) > 0.5 {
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
        let targetY = min(max(frame.minY, frame.minY + slackY * 0.64), frame.maxY - size.height)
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
        let isOption = optionPressed && (window?.isKeyWindow == true) && !isMultiEdit
        isOptionKeyPressed = isOption
        if isOption {
            lookupButton.symbolImage = Self.makeExtendedLookupIcon()
            lookupButton.setAccessibilityLabel("Extended Lookup")
            lookupControl.setHoverText("Extended Lookup")
        } else {
            if #available(macOS 11, *) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
                lookupButton.symbolImage = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: "Lookup Metadata")?.withSymbolConfiguration(cfg)
            }
            lookupButton.setAccessibilityLabel(selectedTab == .lyrics ? "Fetch Lyrics" : "Lookup Metadata")
            lookupControl.setHoverText(selectedTab == .lyrics ? "Fetch Lyrics" : "Auto-Fill Metadata")
        }
        lookupButton.toolTip = nil
        lookupButton.glyphTintColor = lookupButton.isHovered ? .labelColor : .secondaryLabelColor
    }

    func configure(
        rows: [TrackRow],
        indices: [Int],
        artworkFolder: URL?,
        trackLookup: MetadataEditorController.TrackLookup?,
        genreProvider: MetadataEditorController.GenreProvider?,
        suggestionsProvider: MetadataEditorController.SuggestionsProvider?,
        onSaveTracks: MetadataEditorController.SaveHandler?
    ) {
        self.rows = rows
        self.currentIndex = indices.first ?? 0
        self.artworkFolder = artworkFolder
        self.trackLookup = trackLookup
        self.genreProvider = genreProvider
        self.suggestionsProvider = suggestionsProvider
        self.onSaveTracks = onSaveTracks
        self.cachedGenres = nil
        self.cachedSuggestions = suggestionsProvider?()
        prefetchTask?.cancel()
        prefetchedArtworks.removeAll()
        editorUndoManager.removeAllActions()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        multiArtworkByTrackID.removeAll()
        headerArtworkControl.clearSelection()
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

    // MARK: - Formatting Helpers

    static func formatTimeMs(_ ms: Int, thousandths: Bool) -> String {
        let clamped = max(0, ms)
        let totalSeconds = clamped / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        let remMs = clamped % 1000
        if thousandths {
            return String(format: "%d:%02d.%03d", minutes, seconds, remMs)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func parseTimeMs(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":")
        if parts.count == 2, let mins = Int(parts[0]), let secs = Double(parts[1]) {
            return max(0, Int((Double(mins * 60) + secs) * 1000.0))
        }
        if let secs = Double(trimmed) {
            return max(0, Int(secs * 1000.0))
        }
        return nil
    }
}
#endif
