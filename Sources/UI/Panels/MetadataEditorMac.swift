import Foundation

#if canImport(AppKitBackend)
import AppKit
import AVFoundation
import AudioToolbox
import CryptoKit
import UniformTypeIdentifiers
import iPodKit
import MediaKit

struct LibraryAutocompleteValues {
    var titles: [String] = []
    var artists: [String] = []
    var albums: [String] = []
    var albumArtists: [String] = []
    var composers: [String] = []
    var groupings: [String] = []
    var genres: [String] = []
}

/// Coordinates opening and saving from the macOS Metadata Editor window (`MUS-21` → `MUS-32`).
@MainActor
final class MetadataEditorController {
    static let shared = MetadataEditorController()

    typealias TrackLookup = @MainActor (UUID) -> LibraryTrack?
    typealias GenreProvider = @MainActor () -> [String]
    typealias SuggestionsProvider = @MainActor () -> LibraryAutocompleteValues
    typealias SaveHandler = @MainActor (
        _ tracks: [LibraryTrack],
        _ customArtworkData: Data?,
        _ additionalArtworkData: [Data]?,
        _ perTrackArtworkData: [UUID: Data]?,
        _ completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Void

    private var trackLookup: TrackLookup?
    private var genreProvider: GenreProvider?
    private var suggestionsProvider: SuggestionsProvider?
    private var artworkFolder: URL?
    private var onSaveTracks: SaveHandler?
    private var windowController: MetadataEditorWindowController?

    private init() {}

    func configure(
        artworkFolder: URL?,
        trackLookup: @escaping TrackLookup,
        genreProvider: @escaping GenreProvider,
        suggestionsProvider: SuggestionsProvider? = nil,
        onSaveTracks: @escaping SaveHandler
    ) {
        self.artworkFolder = artworkFolder
        self.trackLookup = trackLookup
        self.genreProvider = genreProvider
        self.suggestionsProvider = suggestionsProvider
        self.onSaveTracks = onSaveTracks
    }

    /// Saves a new cover on these songs without opening the editor (a picture dropped on an album).
    func setArtwork(_ data: Data, for rows: [TrackRow]) {
        guard let trackLookup, let onSaveTracks else { return }
        let tracks = rows.compactMap { UUID(uuidString: $0.id).flatMap(trackLookup) }
        guard !tracks.isEmpty else { return }
        onSaveTracks(tracks, data, nil, nil) { result in
            if case .failure(let error) = result { NSLog("[imagedrop] cover not saved: %@", String(describing: error)) }
        }
    }

    func open(rows: [TrackRow], index: Int) {
        open(rows: rows, indices: [index])
    }

    func open(rows: [TrackRow], indices: [Int]) {
        let valid = indices.filter { rows.indices.contains($0) }
        guard !valid.isEmpty else { return }
        if windowController == nil {
            windowController = MetadataEditorWindowController()
        }
        windowController?.configure(
            rows: rows,
            indices: valid,
            artworkFolder: artworkFolder,
            trackLookup: trackLookup,
            genreProvider: genreProvider,
            suggestionsProvider: suggestionsProvider,
            onSaveTracks: onSaveTracks
        )
        windowController?.presentWindow()
    }
}

// MARK: - Draft Model

private struct ArtworkSlot {
    var data: Data?
    var image: NSImage
}

private struct MetadataDraft {
    var track: LibraryTrack
    var artworks: [ArtworkSlot] = []
    var selectedArtworkIndex: Int = 0
    var artworksModified: Bool = false
    var resetPlayCount: Bool = false

    var customArtworkData: Data? {
        get { artworks.first?.data }
        set {
            if let data = newValue {
                if data.isEmpty {
                    artworks = []
                    selectedArtworkIndex = 0
                } else if artworks.isEmpty {
                    let img = customArtworkImage ?? NSImage(data: data) ?? NSImage()
                    artworks = [ArtworkSlot(data: data, image: img)]
                    selectedArtworkIndex = 0
                } else {
                    artworks[0].data = data
                }
            } else if !artworks.isEmpty {
                artworks[0].data = nil
            }
        }
    }

    var customArtworkImage: NSImage? {
        get { artworks.first?.image }
        set {
            if let img = newValue {
                if artworks.isEmpty {
                    artworks = [ArtworkSlot(data: nil, image: img)]
                    selectedArtworkIndex = 0
                } else {
                    artworks[0].image = img
                }
            } else if !artworks.isEmpty {
                artworks.remove(at: 0)
                selectedArtworkIndex = min(selectedArtworkIndex, max(0, artworks.count - 1))
            }
        }
    }

    // Options helpers
    var hasStartTime: Bool
    var startTimeMs: Int
    var hasStopTime: Bool
    var stopTimeMs: Int

    init(track: LibraryTrack, artworkImage: NSImage?) {
        self.track = track
        if let artworkImage {
            self.artworks = [ArtworkSlot(data: nil, image: artworkImage)]
        }
        self.hasStartTime = track.startTimeMs != nil
        self.startTimeMs = track.startTimeMs ?? 0
        self.hasStopTime = track.stopTimeMs != nil
        self.stopTimeMs = track.stopTimeMs ?? max(0, track.durationMs)
    }

    init(track: LibraryTrack, artworks: [ArtworkSlot]) {
        self.track = track
        self.artworks = artworks
        self.hasStartTime = track.startTimeMs != nil
        self.startTimeMs = track.startTimeMs ?? 0
        self.hasStopTime = track.stopTimeMs != nil
        self.stopTimeMs = track.stopTimeMs ?? max(0, track.durationMs)
    }

    func finalizedTrack() -> LibraryTrack {
        var t = track
        if resetPlayCount {
            t.playCount = 0
            t.lastPlayed = nil
        }
        t.startTimeMs = hasStartTime ? max(0, min(startTimeMs, max(0, t.durationMs))) : nil
        if hasStopTime {
            let minStop = t.startTimeMs ?? 0
            let maxStop = max(minStop, t.durationMs)
            t.stopTimeMs = max(minStop, min(stopTimeMs, maxStop))
        } else {
            t.stopTimeMs = nil
        }
        // Typed lyrics decide; otherwise the file keeps the lyrics it has (or doesn't).
        if t.customLyrics == true { t.hasLyrics = LyricsText.isReal(t.lyrics) }
        t.dateModified = Date()
        return t
    }
}

// MARK: - Window Controller

@MainActor
private final class MetadataEditorWindowController: NSWindowController, NSWindowDelegate {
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

    private enum EditedField: Hashable {
        case title, artist, album, albumArtist, composer, showComposer, grouping, genre, section
        case year, trackNumber, trackCount, discNumber, discCount, compilation
        case rating, favorite, bpm, resetPlayCount, comments
        case artwork, lyrics, customLyrics
        case mediaKind, startTime, stopTime, rememberPosition, skipShuffling, volumeAdjustment, eqPreset
        case sortTitle, sortAlbum, sortAlbumArtist, sortArtist, sortComposer
    }

    private var rows: [TrackRow] = []
    private var currentIndex: Int = 0
    private var multiTracks: [LibraryTrack] = []
    private var multiArtworkByTrackID: [UUID: Data] = [:]
    private var dirtyFields: Set<EditedField> = []
    private var isMultiEdit: Bool { multiTracks.count > 1 }
    private var artworkFolder: URL?
    private var trackLookup: MetadataEditorController.TrackLookup?
    private var genreProvider: MetadataEditorController.GenreProvider?
    private var suggestionsProvider: MetadataEditorController.SuggestionsProvider?
    private var onSaveTracks: MetadataEditorController.SaveHandler?

    private struct EditorSnapshot {
        var draft: MetadataDraft?
        var multiTracks: [LibraryTrack]
        var dirtyFields: Set<EditedField>
        var multiArtworkByTrackID: [UUID: Data]
    }

    private let editorUndoManager = UndoManager()
    private var isApplyingUndo = false
    private var pendingControlUndoSnapshot: (fieldID: ObjectIdentifier, snapshot: EditorSnapshot)?
    private var pendingTextViewUndoSnapshot: (viewID: ObjectIdentifier, snapshot: EditorSnapshot)?
    private var pendingSliderUndoSnapshot: EditorSnapshot?

    private var draft: MetadataDraft?
    private var selectedTab: Tab = .details
    private var isSaving = false
    private let autocompleteController = MetadataAutocompleteController()

    // Root views
    private let headerGlass = FrostedSurface(tier: .content)
    private let bodyGlass = FrostedSurface(tier: .sidebar)
    private let headerOpaqueFallback = NSView()
    private let bodyOpaqueFallback = NSView()
    private let headerArtworkControl = HeaderArtworkControl()
    private var headerArtworkView: NSImageView { headerArtworkControl.imageView }
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let headerArtistLabel = NSTextField(labelWithString: "")
    private let headerAlbumLabel = NSTextField(labelWithString: "")
    private let headerFavoriteButton = CircleFavoriteButton()

    private let tabBarContainer = MetadataTabBarView()
    private var tabButtons: [Tab: NSButton] = [:]
    private let contentContainer = NSView()
    private var tabViews: [Tab: NSView] = [:]

    // Bottom bar
    private let prevButton = HoverActionButton()
    private let nextButton = HoverActionButton()
    private let lookupControl = SlidingHintActionControl(hoverText: "Auto-Fill Metadata")
    private var lookupButton: HoverActionButton { lookupControl.button }
    private let searchArtworkControl = SlidingHintActionControl(hoverText: "Find Album Art Online")
    private var searchArtworkButton: HoverActionButton { searchArtworkControl.button }
    private let addArtworkControl = SlidingHintActionControl(hoverText: "Choose Artwork File…")
    private var addArtworkButton: HoverActionButton { addArtworkControl.button }
    private let customLyricsCheckbox = NSButton(checkboxWithTitle: "Custom Lyrics", target: nil, action: nil)
    private let leftBottomStack = NSStackView()
    private var lyricsVisibilityGeneration = 0
    private var isCustomLyricsDisappearing = false
    private let errorLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let okButton = NSButton(title: "OK", target: nil, action: nil)
    private var isOptionKeyPressed = false
    private var lookupTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var pendingLookupMatches: [MetadataMatch] = []
    private var flagsMonitor: Any?
    private final class ListAppearanceObserverToken {}
    private let listAppearanceToken = ListAppearanceObserverToken()

    // Details controls
    private let songField = NSTextField()
    private let artistField = NSTextField()
    private let albumField = NSTextField()
    private let albumArtistField = NSTextField()
    private let composerField = NSTextField()
    private let showComposerCheckbox = NSButton(checkboxWithTitle: "Show composer in all views", target: nil, action: nil)
    private let groupingField = NSTextField()
    private let genreCombo = NSComboBox()
    private let yearField = NSTextField()
    private let trackNumField = NSTextField()
    private let trackTotalField = NSTextField()
    private let discNumField = NSTextField()
    private let discTotalField = NSTextField()
    private let sectionControl = NSSegmentedControl(labels: MusicSection.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let compilationCheckbox = NSButton(checkboxWithTitle: "Album is a compilation of songs by various artists", target: nil, action: nil)
    private let ratingControl = StarRatingControl()
    private let bpmField = NSTextField()
    private let playCountLabel = NSTextField(labelWithString: "")
    private let resetPlayCountButton = NSButton(title: "Reset", target: nil, action: nil)
    private let commentsTextView = NSTextView()
    private var commentsScrollView: NSScrollView?
    private var commentsHeightConstraint: NSLayoutConstraint?
    private weak var commentsBoxView: MetadataCommentsBoxView?

    // Artwork controls
    private let artworkTabHost = ArtworkTabHostView()
    private var artworkDropBox: ArtworkDropContainer { artworkTabHost.primaryDropBox }
    private var largeArtworkView: NSImageView { artworkTabHost.primaryDropBox.imageView }

    // Lyrics controls
    private let lyricsTextView = NSTextView()
    private var lyricsScrollView: NSScrollView?
    private let lyricsEmptyStateView = NSStackView()

    // Options controls
    private let mediaKindPopup = NSPopUpButton()
    private let startCheckbox = NSButton(checkboxWithTitle: "start", target: nil, action: nil)
    private let startTimeField = NSTextField()
    private let stopCheckbox = NSButton(checkboxWithTitle: "stop", target: nil, action: nil)
    private let stopTimeField = NSTextField()
    private let rememberPositionCheckbox = NSButton(checkboxWithTitle: "Remember playback position", target: nil, action: nil)
    private let skipShufflingCheckbox = NSButton(checkboxWithTitle: "Skip when shuffling", target: nil, action: nil)
    private let volumeSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    private let volumeValueLabel = NSTextField(labelWithString: "None")
    private let eqPopup = NSPopUpButton()

    // Sorting controls
    private let sortNameField = NSTextField()
    private let sortNameAsField = NSTextField()
    private let sortAlbumField = NSTextField()
    private let sortAlbumAsField = NSTextField()
    private let sortAlbumArtistField = NSTextField()
    private let sortAlbumArtistAsField = NSTextField()
    private let sortArtistField = NSTextField()
    private let sortArtistAsField = NSTextField()
    private let sortComposerField = NSTextField()
    private let sortComposerAsField = NSTextField()

    // File controls
    private let fileKindLabel = makeMetadataReadOnlyLabel()
    private let fileDurationLabel = makeMetadataReadOnlyLabel()
    private let fileSizeLabel = makeMetadataReadOnlyLabel()
    private let fileBitRateLabel = makeMetadataReadOnlyLabel()
    private let fileSampleRateLabel = makeMetadataReadOnlyLabel()
    private let fileChannelsLabel = makeMetadataReadOnlyLabel()
    private let fileVolumeLabel = makeMetadataReadOnlyLabel()
    private let fileID3Label = makeMetadataReadOnlyLabel()
    private let fileID3RowTitle = NSTextField(labelWithString: "id3 tag")
    private let fileEncodedWithLabel = makeMetadataReadOnlyLabel()
    private let fileFormatLabel = makeMetadataReadOnlyLabel()
    private let fileDateModifiedLabel = makeMetadataReadOnlyLabel()
    private let fileDateAddedLabel = makeMetadataReadOnlyLabel()
    private let filePathControl = NSPathControl()
    private var fileInspectTask: Task<Void, Never>?
    private var artworkLoadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchedArtworks: [UUID: [ArtworkSlot]] = [:]
    private var inspectedTrackID: UUID?
    private var cachedGenres: [String]?
    private var cachedSuggestions: LibraryAutocompleteValues?
    private var transparencyObserver: NSObjectProtocol?
    private var detailsScrollView: NSScrollView?
    private var sortingScrollView: NSScrollView?
    private var fileScrollView: NSScrollView?
    private var userResizedWindow = false

    private static let defaultWindowSize = NSSize(width: 560, height: 776)

    private static let mediumDateFormatter: DateFormatter = {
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

    private func updateLookupOptionHint(optionPressed: Bool) {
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

    // MARK: - UI Construction

    private func buildUI() {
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
    private static func makeExtendedLookupIcon() -> NSImage {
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

    // MARK: - Loading & Populating

    private func loadCurrentTrack(animateArtwork: Bool = false) {
        guard rows.indices.contains(currentIndex) else { return }
        let previousArtKey = (draft?.artworksModified == false) ? draft?.track.artworkKey : nil
        let previousArtData = draft?.artworks.first?.data
        let previousHadArt = !(draft?.artworks.isEmpty ?? true)

        let row = rows[currentIndex]
        let track = UUID(uuidString: row.id).flatMap { trackLookup?($0) } ?? fallbackTrack(from: row)
        multiTracks = [track]
        multiArtworkByTrackID.removeAll()
        dirtyFields.removeAll()
        editorUndoManager.removeAllActions()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        artworkLoadTask?.cancel()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        inspectedTrackID = nil
        headerArtworkControl.clearSelection()
        artworkDropBox.clearSelection()
        resetMultiEditPlaceholders()

        errorLabel.isHidden = true
        errorLabel.stringValue = ""
        artworkDropBox.clearSelection()
        populateGenres()

        if let prefetched = prefetchedArtworks[track.id] {
            let sameCover = Self.isSameCover(
                previousKey: previousArtKey,
                previousData: previousArtData,
                previousHadArt: previousHadArt,
                nextKey: track.artworkKey,
                nextSlots: prefetched
            )
            let shouldFadeNow = animateArtwork && !sameCover
            draft = MetadataDraft(track: track, artworks: prefetched)
            populateAllFields(animateArtwork: shouldFadeNow, refreshArtwork: true)
            updateHeader(includeArtwork: false)
        } else if let cachedImage = cachedArtworkImage(for: track.artworkKey) {
            let sameKey = previousHadArt
                && !(previousArtKey ?? "").isEmpty
                && previousArtKey == track.artworkKey
            let shouldFadeNow = animateArtwork && !sameKey
            draft = MetadataDraft(track: track, artworkImage: cachedImage)
            populateAllFields(animateArtwork: shouldFadeNow, refreshArtwork: true)
            updateHeader(includeArtwork: false)
            loadArtworkAsyncIfNeeded(
                for: track,
                previousArtworkKey: previousArtKey,
                previousArtworkData: previousArtData,
                previousHadArt: previousHadArt,
                hadSyncDisplay: true,
                animateIfDifferent: false
            )
        } else {
            draft = MetadataDraft(track: track, artworkImage: nil)
            // When stepping between tracks and artwork isn't preloaded yet, defer the artwork view update
            // until async decoding completes so we never crossfade through a transient placeholder frame.
            populateAllFields(animateArtwork: false, refreshArtwork: !animateArtwork)
            updateHeader(includeArtwork: false)
            loadArtworkAsyncIfNeeded(
                for: track,
                previousArtworkKey: previousArtKey,
                previousArtworkData: previousArtData,
                previousHadArt: previousHadArt,
                hadSyncDisplay: false,
                animateIfDifferent: animateArtwork
            )
        }

        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
        if selectedTab == .file {
            inspectFileTechnicalDetails(for: track)
        }
        scheduleArtworkPrefetch()
    }

    private func loadMultipleTracks(indices: [Int]) {
        let tracks = indices.compactMap { idx -> LibraryTrack? in
            guard rows.indices.contains(idx) else { return nil }
            let row = rows[idx]
            return UUID(uuidString: row.id).flatMap { trackLookup?($0) } ?? fallbackTrack(from: row)
        }
        guard let first = tracks.first else { return }
        multiTracks = tracks
        multiArtworkByTrackID.removeAll()
        dirtyFields.removeAll()
        editorUndoManager.removeAllActions()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        artworkLoadTask?.cancel()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        inspectedTrackID = nil
        headerArtworkControl.clearSelection()
        artworkDropBox.clearSelection()
        resetMultiEditPlaceholders()

        let keys = tracks.map { ($0.artworkKey?.isEmpty == false) ? $0.artworkKey : nil }
        let sharedArtKey = keys.first ?? nil
        let sameArt = keys.allSatisfy { $0 == sharedArtKey }
        let cachedImage = sameArt ? cachedArtworkImage(for: sharedArtKey) : nil
        draft = MetadataDraft(track: first, artworkImage: cachedImage)

        populateGenres()
        populateMultiEditFields(tracks: tracks)
        updateHeader()
        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
        if sameArt, sharedArtKey != nil {
            loadArtworkAsyncIfNeeded(for: first)
        }
        if selectedTab == .file {
            switchTab(to: .details, animated: false)
        }
    }

    private func resetMultiEditPlaceholders() {
        let textFields = [
            songField, artistField, albumField, albumArtistField, composerField,
            groupingField, genreCombo, yearField, trackNumField, trackTotalField,
            discNumField, discTotalField, bpmField,
            sortNameField, sortNameAsField, sortAlbumField, sortAlbumAsField,
            sortAlbumArtistField, sortAlbumArtistAsField, sortArtistField, sortArtistAsField,
            sortComposerField, sortComposerAsField, startTimeField, stopTimeField,
        ]
        for field in textFields {
            field.placeholderString = nil
        }
        for box in [showComposerCheckbox, compilationCheckbox, customLyricsCheckbox, startCheckbox, stopCheckbox, rememberPositionCheckbox, skipShufflingCheckbox] {
            box.allowsMixedState = false
        }
    }

    private func sharedValue<T: Equatable>(_ tracks: [LibraryTrack], _ keyPath: (LibraryTrack) -> T) -> T? {
        guard let first = tracks.first else { return nil }
        let val = keyPath(first)
        return tracks.dropFirst().allSatisfy { keyPath($0) == val } ? val : nil
    }

    private func applyText(_ field: NSTextField, tracks: [LibraryTrack], _ extract: (LibraryTrack) -> String) {
        if let common = sharedValue(tracks, extract) {
            field.stringValue = common
            field.placeholderString = nil
        } else {
            field.stringValue = ""
            field.placeholderString = "Mixed"
        }
    }

    private func applyCheckbox(_ box: NSButton, tracks: [LibraryTrack], _ extract: (LibraryTrack) -> Bool) {
        if let common = sharedValue(tracks, extract) {
            box.allowsMixedState = false
            box.state = common ? .on : .off
        } else {
            box.allowsMixedState = true
            box.state = .mixed
        }
    }

    private func populateMultiEditFields(tracks: [LibraryTrack]) {
        applyText(songField, tracks: tracks) { $0.title }
        applyText(artistField, tracks: tracks) { $0.artist ?? "" }
        applyText(albumField, tracks: tracks) { $0.album ?? "" }
        applyText(albumArtistField, tracks: tracks) { $0.albumArtist ?? "" }
        applyText(composerField, tracks: tracks) { $0.composer ?? "" }
        applyCheckbox(showComposerCheckbox, tracks: tracks) { $0.showComposerInAllViews ?? false }
        applyText(groupingField, tracks: tracks) { $0.grouping ?? "" }
        applyText(genreCombo, tracks: tracks) { $0.genre ?? "" }
        applyText(yearField, tracks: tracks) { $0.year > 0 ? "\($0.year)" : "" }
        applyText(trackNumField, tracks: tracks) { $0.trackNumber > 0 ? "\($0.trackNumber)" : "" }
        applyText(trackTotalField, tracks: tracks) { $0.trackCount > 0 ? "\($0.trackCount)" : "" }
        applyText(discNumField, tracks: tracks) { $0.discNumber > 0 ? "\($0.discNumber)" : "" }
        applyText(discTotalField, tracks: tracks) { $0.discCount > 0 ? "\($0.discCount)" : "" }
        applyCheckbox(compilationCheckbox, tracks: tracks) { $0.compilation }
        if let common = sharedValue(tracks, { MusicSection.resolve(explicit: $0.section, genre: $0.genre, compilation: $0.compilation) }) {
            sectionControl.selectedSegment = MusicSection.allCases.firstIndex(of: common) ?? -1
        } else {
            sectionControl.selectedSegment = -1
        }
        applyText(bpmField, tracks: tracks) { $0.bpm > 0 ? "\($0.bpm)" : "" }
        commentsTextView.string = sharedValue(tracks) { $0.comment ?? "" } ?? ""
        updateCommentsHeight()

        if let commonRating = sharedValue(tracks, { $0.rating }) {
            draft?.track.rating = commonRating
        } else {
            draft?.track.rating = 0
        }
        if let commonFav = sharedValue(tracks, { $0.isFavorite ?? false }) {
            draft?.track.isFavorite = commonFav
        } else {
            draft?.track.isFavorite = false
        }
        updateRatingAndFavorite()
        let totalPlays = tracks.reduce(0) { $0 + $1.playCount }
        playCountLabel.stringValue = "\(totalPlays) (total)"

        refreshArtworkDisplay()

        applyCheckbox(customLyricsCheckbox, tracks: tracks) { $0.customLyrics ?? !($0.lyrics ?? "").isEmpty }
        lyricsTextView.string = sharedValue(tracks) { $0.lyrics ?? "" } ?? ""
        lyricsTextView.isEditable = (customLyricsCheckbox.state == .on)
        updateLyricsEmptyState()

        let allowVideo = tracks.allSatisfy {
            IPodVideo.isVideoFile(URL(fileURLWithPath: $0.path)) || $0.mediaKind == .video
        }
        reloadMediaKindChoices(allowVideo: allowVideo)
        if let commonKind = sharedValue(tracks, { $0.mediaKind }) {
            selectMediaKind(commonKind)
        }
        applyCheckbox(startCheckbox, tracks: tracks) { $0.startTimeMs != nil }
        startTimeField.stringValue = ""
        startTimeField.isEnabled = (startCheckbox.state == .on)
        applyCheckbox(stopCheckbox, tracks: tracks) { $0.stopTimeMs != nil }
        stopTimeField.stringValue = ""
        stopTimeField.isEnabled = (stopCheckbox.state == .on)
        applyCheckbox(rememberPositionCheckbox, tracks: tracks) { $0.rememberPlaybackPosition ?? false }
        applyCheckbox(skipShufflingCheckbox, tracks: tracks) { $0.skipWhenShuffling ?? false }

        let vol = sharedValue(tracks) { $0.volumeAdjustment ?? 0 } ?? 0
        volumeSlider.integerValue = vol
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"

        let eq = sharedValue(tracks) { $0.eqPreset ?? "None" } ?? "None"
        eqPopup.selectItem(withTitle: eqPopup.item(withTitle: eq) != nil ? eq : "None")

        applyText(sortNameField, tracks: tracks) { $0.title }
        applyText(sortNameAsField, tracks: tracks) { $0.sortTitle ?? "" }
        applyText(sortAlbumField, tracks: tracks) { $0.album ?? "" }
        applyText(sortAlbumAsField, tracks: tracks) { $0.sortAlbum ?? "" }
        applyText(sortAlbumArtistField, tracks: tracks) { $0.albumArtist ?? "" }
        applyText(sortAlbumArtistAsField, tracks: tracks) { $0.sortAlbumArtist ?? "" }
        applyText(sortArtistField, tracks: tracks) { $0.artist ?? "" }
        applyText(sortArtistAsField, tracks: tracks) { $0.sortArtist ?? "" }
        applyText(sortComposerField, tracks: tracks) { $0.composer ?? "" }
        applyText(sortComposerAsField, tracks: tracks) { $0.sortComposer ?? "" }
    }

    private func cachedArtworkImage(for key: String?) -> NSImage? {
        guard let key, !key.isEmpty, let artworkFolder else { return nil }
        let url = artworkFolder.appendingPathComponent("\(key).jpg")
        return ThumbnailStore.shared.cached(url, pixels: 1000)
            ?? ThumbnailStore.shared.cached(url, pixels: 600)
            ?? ThumbnailStore.shared.cached(url, pixels: 128)
    }

    private nonisolated static func resolveTrackArtworks(
        path: String,
        artworkKey: String?,
        artworkFolder: URL?
    ) async -> [(Data?, NSImage)] {
        var cachedPrimary: NSImage?
        if let artworkKey, !artworkKey.isEmpty, let artworkFolder {
            let url = artworkFolder.appendingPathComponent("\(artworkKey).jpg")
            cachedPrimary = await ThumbnailStore.shared.image(url, pixels: 1000)
        }
        let fileArtworks = await Task.detached(priority: .utility) { () -> [(Data, NSImage)] in
            guard !path.isEmpty else { return [] }
            let rawList = PortableTagReader.readArtworks(URL(fileURLWithPath: path))
            return rawList.compactMap { data -> (Data, NSImage)? in
                guard let image = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                return (data, image)
            }
        }.value

        if !fileArtworks.isEmpty {
            return fileArtworks.map { ($0.0, $0.1) }
        }
        if let cachedPrimary {
            return [(nil, cachedPrimary)]
        }
        return []
    }

    private static func isSameCover(
        previousKey: String?,
        previousData: Data?,
        previousHadArt: Bool,
        nextKey: String?,
        nextSlots: [ArtworkSlot]
    ) -> Bool {
        let nextHadArt = !nextSlots.isEmpty
        if !previousHadArt && !nextHadArt { return true }
        if previousHadArt != nextHadArt { return false }
        if let prev = previousData, let next = nextSlots.first?.data {
            return prev == next
        }
        if let pk = previousKey, !pk.isEmpty, pk == nextKey {
            return true
        }
        return false
    }

    private func scheduleArtworkPrefetch() {
        prefetchTask?.cancel()
        guard !isMultiEdit, !rows.isEmpty else { return }

        let offsets = [-1, 1, -2, 2]
        let validWindowIndices = Set(
            offsets.compactMap { offset -> Int? in
                let idx = currentIndex + offset
                return rows.indices.contains(idx) ? idx : nil
            }
        )
        let keepIDs = Set(
            rows.indices
                .filter { abs($0 - currentIndex) <= 6 }
                .compactMap { UUID(uuidString: rows[$0].id) }
        )
        prefetchedArtworks = prefetchedArtworks.filter { keepIDs.contains($0.key) }

        var targets: [(UUID, String, String?)] = []
        for offset in offsets {
            let idx = currentIndex + offset
            guard validWindowIndices.contains(idx) else { continue }
            let row = rows[idx]
            let track = UUID(uuidString: row.id).flatMap { trackLookup?($0) } ?? fallbackTrack(from: row)
            if prefetchedArtworks[track.id] == nil {
                targets.append((track.id, track.path, track.artworkKey))
            }
        }
        guard !targets.isEmpty else { return }

        let folder = artworkFolder
        prefetchTask = Task(priority: .utility) { [weak self] in
            for (trackID, path, key) in targets {
                if Task.isCancelled { return }
                let resolved = await Self.resolveTrackArtworks(path: path, artworkKey: key, artworkFolder: folder)
                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.prefetchedArtworks[trackID] = resolved.map { ArtworkSlot(data: $0.0, image: $0.1) }
                }
            }
        }
    }

    private func loadArtworkAsyncIfNeeded(
        for track: LibraryTrack,
        previousArtworkKey: String? = nil,
        previousArtworkData: Data? = nil,
        previousHadArt: Bool = false,
        hadSyncDisplay: Bool = false,
        animateIfDifferent: Bool = false
    ) {
        let targetID = track.id
        let key = track.artworkKey
        let folder = artworkFolder
        let path = track.path
        artworkLoadTask = Task { [weak self] in
            let resolved = await Self.resolveTrackArtworks(path: path, artworkKey: key, artworkFolder: folder)
            guard !Task.isCancelled, let self, self.draft?.track.id == targetID else { return }

            let slots = resolved.map { ArtworkSlot(data: $0.0, image: $0.1) }
            self.prefetchedArtworks[targetID] = slots

            guard self.draft?.artworksModified != true else { return }
            let hadMultiChange = (self.draft?.artworks.count ?? 0) != slots.count
            self.draft?.artworks = slots
            self.draft?.selectedArtworkIndex = 0

            let sameCover = Self.isSameCover(
                previousKey: previousArtworkKey,
                previousData: previousArtworkData,
                previousHadArt: previousHadArt,
                nextKey: key,
                nextSlots: slots
            )
            let shouldFade = animateIfDifferent && !sameCover

            if !hadSyncDisplay {
                // Only animate when transitioning to a genuinely different visual (or from/to placeholder),
                // or show the final resolved state silently when stepping onto an identical cover.
                self.refreshArtworkDisplay(animated: shouldFade)
            } else if hadMultiChange {
                // Primary art was already on screen synchronously; refresh drawer thumbnails silently.
                self.refreshArtworkDisplay(animated: false)
            }
        }
    }

    private nonisolated static func decodeThumbnailImage(data: Data, maxPixels: Int = 1000) -> NSImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: .zero)
    }

    private func refreshArtworkDisplay(animated: Bool = false) {
        guard let draft else {
            artworkDropBox.setImage(placeholderArtworkImage(size: 260), isPlaceholder: true, animated: animated)
            headerArtworkControl.setImage(placeholderArtworkImage(size: 86), animated: animated)
            artworkTabHost.configure(artworks: [], selectedIndex: 0, isMultiEdit: isMultiEdit)
            return
        }
        let slots = draft.artworks
        if slots.isEmpty {
            artworkDropBox.setImage(placeholderArtworkImage(size: 260), isPlaceholder: true, animated: animated)
            headerArtworkControl.setImage(placeholderArtworkImage(size: 86), animated: animated)
            artworkTabHost.configure(artworks: [], selectedIndex: 0, isMultiEdit: isMultiEdit)
            return
        }
        let idx = min(max(0, draft.selectedArtworkIndex), slots.count - 1)
        artworkDropBox.setImage(slots[0].image, isPlaceholder: false, animated: animated)
        headerArtworkControl.setImage(slots[0].image, animated: animated)
        artworkTabHost.configure(artworks: slots.map(\.image), selectedIndex: idx, isMultiEdit: isMultiEdit)
    }

    private func populateGenres() {
        if cachedGenres == nil {
            let genres = genreProvider?() ?? []
            cachedGenres = genres
            genreCombo.removeAllItems()
            if !genres.isEmpty {
                genreCombo.addItems(withObjectValues: genres)
            }
        }
    }

    private func fallbackTrack(from row: TrackRow) -> LibraryTrack {
        LibraryTrack(
            id: UUID(uuidString: row.id) ?? UUID(),
            path: row.path ?? "",
            title: row.title,
            artist: row.artist.isEmpty ? nil : row.artist,
            album: row.album.isEmpty ? nil : row.album,
            year: Int(row.year) ?? 0,
            trackNumber: Int(row.number) ?? 0,
            fileExtension: URL(fileURLWithPath: row.path ?? "").pathExtension,
            hasLyrics: row.hasLyrics,
            isFavorite: row.isFavorite,
            dateAdded: row.dateAdded ?? Date(),
            artworkKey: row.artworkKey
        )
    }

    private func populateAllFields(animateArtwork: Bool = false, refreshArtwork: Bool = true) {
        guard let draft else { return }
        let t = draft.track

        // Details
        songField.stringValue = t.title
        artistField.stringValue = t.artist ?? ""
        albumField.stringValue = t.album ?? ""
        albumArtistField.stringValue = t.albumArtist ?? ""
        composerField.stringValue = t.composer ?? ""
        showComposerCheckbox.state = (t.showComposerInAllViews ?? false) ? .on : .off
        groupingField.stringValue = t.grouping ?? ""
        genreCombo.stringValue = t.genre ?? ""
        yearField.stringValue = t.year > 0 ? "\(t.year)" : ""
        trackNumField.stringValue = t.trackNumber > 0 ? "\(t.trackNumber)" : ""
        trackTotalField.stringValue = t.trackCount > 0 ? "\(t.trackCount)" : ""
        discNumField.stringValue = t.discNumber > 0 ? "\(t.discNumber)" : ""
        discTotalField.stringValue = t.discCount > 0 ? "\(t.discCount)" : ""
        compilationCheckbox.state = t.compilation ? .on : .off
        refreshSectionControl()
        bpmField.stringValue = t.bpm > 0 ? "\(t.bpm)" : ""
        commentsTextView.string = t.comment ?? ""
        updateCommentsHeight()
        updateRatingAndFavorite()
        updatePlayCountLabel()

        // Artwork
        if refreshArtwork {
            refreshArtworkDisplay(animated: animateArtwork)
        }

        // Lyrics
        let customLyrics = t.customLyrics ?? (t.lyrics != nil && !t.lyrics!.isEmpty)
        customLyricsCheckbox.state = customLyrics ? .on : .off
        lyricsTextView.string = t.lyrics ?? ""
        lyricsTextView.isEditable = customLyrics
        updateLyricsEmptyState()

        // Options
        let allowVideo = IPodVideo.isVideoFile(URL(fileURLWithPath: t.path)) || t.mediaKind == .video
        reloadMediaKindChoices(allowVideo: allowVideo)
        selectMediaKind(t.mediaKind)
        startCheckbox.state = draft.hasStartTime ? .on : .off
        startTimeField.stringValue = Self.formatTimeMs(draft.startTimeMs, thousandths: false)
        startTimeField.isEnabled = draft.hasStartTime

        stopCheckbox.state = draft.hasStopTime ? .on : .off
        stopTimeField.stringValue = Self.formatTimeMs(draft.stopTimeMs, thousandths: true)
        stopTimeField.isEnabled = draft.hasStopTime

        rememberPositionCheckbox.state = (t.rememberPlaybackPosition ?? false) ? .on : .off
        skipShufflingCheckbox.state = (t.skipWhenShuffling ?? false) ? .on : .off

        let vol = t.volumeAdjustment ?? 0
        volumeSlider.integerValue = vol
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"

        let eq = t.eqPreset ?? "None"
        if eqPopup.item(withTitle: eq) != nil {
            eqPopup.selectItem(withTitle: eq)
        } else {
            eqPopup.selectItem(withTitle: "None")
        }

        // Sorting
        sortNameField.stringValue = t.title
        sortNameAsField.stringValue = t.sortTitle ?? ""
        sortAlbumField.stringValue = t.album ?? ""
        sortAlbumAsField.stringValue = t.sortAlbum ?? ""
        sortAlbumArtistField.stringValue = t.albumArtist ?? ""
        sortAlbumArtistAsField.stringValue = t.sortAlbumArtist ?? ""
        sortArtistField.stringValue = t.artist ?? ""
        sortArtistAsField.stringValue = t.sortArtist ?? ""
        sortComposerField.stringValue = t.composer ?? ""
        sortComposerAsField.stringValue = t.sortComposer ?? ""
        updateSortingPlaceholders()
    }

    private func reloadMediaKindChoices(allowVideo: Bool) {
        let selected = mediaKindPopup.titleOfSelectedItem
        mediaKindPopup.removeAllItems()
        var titles = ["Music", "Podcast", "Audiobook"]
        if allowVideo { titles.append("Video") }
        mediaKindPopup.addItems(withTitles: titles)
        if let selected, titles.contains(selected) {
            mediaKindPopup.selectItem(withTitle: selected)
        }
    }

    private func selectMediaKind(_ kind: MediaKind) {
        switch kind {
        case .song: mediaKindPopup.selectItem(withTitle: "Music")
        case .podcast: mediaKindPopup.selectItem(withTitle: "Podcast")
        case .audiobook: mediaKindPopup.selectItem(withTitle: "Audiobook")
        case .video:
            if mediaKindPopup.item(withTitle: "Video") != nil {
                mediaKindPopup.selectItem(withTitle: "Video")
            }
        }
    }

    private func updateHeader(animatedArtwork: Bool = false, includeArtwork: Bool = true) {
        if isMultiEdit {
            headerTitleLabel.stringValue = "Multiple Items"
            headerArtistLabel.stringValue = "\(multiTracks.count) songs"
            headerAlbumLabel.stringValue = ""
            if includeArtwork {
                headerArtworkControl.setImage(draft?.customArtworkImage ?? placeholderArtworkImage(size: 86), animated: animatedArtwork)
            }
            return
        }
        guard let draft else { return }
        let t = draft.track
        headerTitleLabel.stringValue = t.title.isEmpty ? "Untitled" : t.title
        headerArtistLabel.stringValue = t.artist ?? ""
        headerAlbumLabel.stringValue = t.album ?? ""
        if includeArtwork {
            headerArtworkControl.setImage(draft.customArtworkImage ?? placeholderArtworkImage(size: 86), animated: animatedArtwork)
        }
    }

    private func updateSortingPlaceholders() {
        guard !isMultiEdit else { return }
        sortNameAsField.placeholderString = sortNameField.stringValue
        sortAlbumAsField.placeholderString = sortAlbumField.stringValue
        sortAlbumArtistAsField.placeholderString = sortAlbumArtistField.stringValue
        sortArtistAsField.placeholderString = sortArtistField.stringValue
        sortComposerAsField.placeholderString = sortComposerField.stringValue
    }

    private func updateRatingAndFavorite() {
        guard let draft else { return }
        ratingControl.rating = draft.track.rating
        let isFav = draft.track.isFavorite ?? false
        let iconBase = ListAppearance.shared.favoriteIcon == .star ? "star" : "heart"
        let symbol = isFav ? "\(iconBase).fill" : iconBase
        let dark = window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            headerFavoriteButton.title = ""
            headerFavoriteButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Favorite")?.withSymbolConfiguration(cfg)
        } else {
            headerFavoriteButton.title = isFav ? "♥" : "♡"
        }
        headerFavoriteButton.contentTintColor = isFav ? .controlAccentColor : .secondaryLabelColor
        headerFavoriteButton.circleFillColor = dark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)
    }

    private func updatePlayCountLabel() {
        guard let draft else { return }
        let count = draft.resetPlayCount ? 0 : draft.track.playCount
        if !draft.resetPlayCount, let last = draft.track.lastPlayed {
            playCountLabel.stringValue = "\(count)  (Last played: \(Self.mediumDateFormatter.string(from: last)))"
        } else {
            playCountLabel.stringValue = "\(count)"
        }
    }

    private func updateNavButtons() {
        prevButton.isHidden = isMultiEdit
        nextButton.isHidden = isMultiEdit
        prevButton.isEnabled = !isSaving && !isMultiEdit && currentIndex > 0
        nextButton.isEnabled = !isSaving && !isMultiEdit && currentIndex + 1 < rows.count
        okButton.isEnabled = !isSaving
        cancelButton.isEnabled = !isSaving
        lookupButton.isEnabled = !isSaving && !multiTracks.isEmpty
        searchArtworkButton.isEnabled = !isSaving && !isMultiEdit
    }

    private func updateVisibleTabButtons() {
        tabButtons[.file]?.isHidden = isMultiEdit
    }

    private var visibleTabs: [Tab] {
        isMultiEdit ? Tab.allCases.filter { $0 != .file } : Tab.allCases
    }

    private func animateBottomStackLayout() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            ctx.allowsImplicitAnimation = true
            leftBottomStack.superview?.layoutSubtreeIfNeeded()
        }
    }

    private func updateBottomBarVisibility(animated: Bool = false) {
        let hideLookup = ![.details, .artwork, .lyrics].contains(selectedTab)
        let hideSearchArtwork = isMultiEdit || (selectedTab != .artwork)
        let hideAddArtwork = (selectedTab != .artwork)
        let hideCustomLyrics = (selectedTab != .lyrics)

        func syncActionControl(_ control: SlidingHintActionControl, hidden: Bool) {
            if hidden {
                control.collapseHintImmediately()
                if !control.isHidden {
                    if animated {
                        guard !control.isDisappearing else { return }
                        control.isDisappearing = true
                        control.button.playDisappear { [weak self, weak control] in
                            guard let self, let control, control.isDisappearing else { return }
                            control.isDisappearing = false
                            control.isHidden = true
                            self.animateBottomStackLayout()
                        }
                    } else {
                        control.isDisappearing = false
                        control.button.cancelVisibilityTransition()
                        control.isHidden = true
                    }
                }
            } else {
                let wasHiddenOrDisappearing = control.isHidden || control.isDisappearing
                control.isDisappearing = false
                control.isHidden = false
                if animated && wasHiddenOrDisappearing {
                    control.button.playAppear()
                } else if !animated {
                    control.button.cancelVisibilityTransition()
                }
            }
        }

        let hadDisappearingButtons = animated && (!searchArtworkControl.isHidden || !addArtworkControl.isHidden) && (hideSearchArtwork && hideAddArtwork)

        syncActionControl(lookupControl, hidden: hideLookup)
        syncActionControl(searchArtworkControl, hidden: hideSearchArtwork)
        syncActionControl(addArtworkControl, hidden: hideAddArtwork)

        lyricsVisibilityGeneration += 1
        let lyricsGen = lyricsVisibilityGeneration
        if hideCustomLyrics {
            if !customLyricsCheckbox.isHidden {
                if animated {
                    if !isCustomLyricsDisappearing {
                        isCustomLyricsDisappearing = true
                        NSAnimationContext.runAnimationGroup({ ctx in
                            ctx.duration = 0.20
                            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                            customLyricsCheckbox.animator().alphaValue = 0
                        }, completionHandler: { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self, self.lyricsVisibilityGeneration == lyricsGen, self.isCustomLyricsDisappearing else { return }
                                self.isCustomLyricsDisappearing = false
                                self.customLyricsCheckbox.isHidden = true
                                self.customLyricsCheckbox.alphaValue = 1
                            }
                        })
                    }
                } else {
                    isCustomLyricsDisappearing = false
                    customLyricsCheckbox.isHidden = true
                    customLyricsCheckbox.alphaValue = 1
                }
            }
        } else {
            let wasHiddenOrDisappearing = customLyricsCheckbox.isHidden || isCustomLyricsDisappearing
            isCustomLyricsDisappearing = false
            if animated && wasHiddenOrDisappearing {
                customLyricsCheckbox.alphaValue = 0
                customLyricsCheckbox.isHidden = false
                let startFade = {
                    guard self.lyricsVisibilityGeneration == lyricsGen else { return }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.24
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                        self.customLyricsCheckbox.animator().alphaValue = 1
                    }
                }
                if hadDisappearingButtons {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                        MainActor.assumeIsolated { startFade() }
                    }
                } else {
                    startFade()
                }
            } else {
                customLyricsCheckbox.isHidden = false
                customLyricsCheckbox.alphaValue = 1
            }
        }

        updateLookupOptionHint(optionPressed: isOptionKeyPressed)

        if animated {
            animateBottomStackLayout()
        }
    }

    private func switchTab(to tab: Tab, animated: Bool = true) {
        let resolvedTab = (isMultiEdit && tab == .file) ? .details : tab
        autocompleteController.dismiss()
        artworkTabHost.clearSelection()
        headerArtworkControl.clearSelection()
        let shouldAnimateHighlight = animated && (resolvedTab != selectedTab)
        selectedTab = resolvedTab
        for sub in contentContainer.subviews { sub.removeFromSuperview() }
        if let view = tabViews[resolvedTab] {
            view.alphaValue = 1
            view.layer?.transform = CATransform3DIdentity
            contentContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            ])
        }

        for (key, btn) in tabButtons {
            let active = key == resolvedTab
            let titleColor: NSColor = active ? .labelColor : .secondaryLabelColor
            btn.attributedTitle = NSAttributedString(
                string: key.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .medium),
                    .foregroundColor: titleColor,
                ]
            )
        }
        tabBarContainer.selectTab(button: tabButtons[resolvedTab], animated: shouldAnimateHighlight)

        // Context-sensitive bottom-bar controls (MUS-27, MUS-28, Lookup)
        updateBottomBarVisibility(animated: shouldAnimateHighlight)

        if resolvedTab == .file, !isMultiEdit, let track = draft?.track, inspectedTrackID != track.id {
            inspectFileTechnicalDetails(for: track)
        }
    }

    private func handleTabBarDownArrow() {
        guard selectedTab == .artwork, !(draft?.artworks.isEmpty ?? true) else { return }
        artworkTabHost.focusPrimaryArtwork()
    }

    private func stepTab(by delta: Int) {
        let tabs = visibleTabs
        guard !tabs.isEmpty else { return }
        guard let currentPos = tabs.firstIndex(of: selectedTab) else {
            switchTab(to: tabs[0], animated: true)
            return
        }
        let nextPos = (currentPos + delta + tabs.count) % tabs.count
        switchTab(to: tabs[nextPos], animated: true)
    }

    private func placeholderArtworkImage(size: CGFloat) -> NSImage? {
        AlbumArtwork.placeholder(for: size <= 120 ? headerArtworkView : largeArtworkView)
    }

    // MARK: - Actions & Syncing

    @objc private func tabButtonClicked(_ sender: NSButton) {
        guard let tab = Tab(rawValue: sender.tag) else { return }
        switchTab(to: tab, animated: true)
        window?.makeFirstResponder(tabBarContainer)
    }

    @objc private func previousTrackClicked() {
        _ = stepTrack(by: -1)
    }

    @objc private func nextTrackClicked() {
        _ = stepTrack(by: 1)
    }

    @discardableResult
    private func stepTrack(by delta: Int) -> Bool {
        guard !isSaving, !isMultiEdit else { return false }
        let target = currentIndex + delta
        guard rows.indices.contains(target) else { return false }
        currentIndex = target
        loadCurrentTrack(animateArtwork: true)
        return true
    }

    @objc private func cancelClicked() {
        autocompleteController.dismiss()
        fileInspectTask?.cancel()
        lookupTask?.cancel()
        lyricsTask?.cancel()
        window?.close()
    }

    @objc private func okClicked() {
        autocompleteController.dismiss()
        window?.makeFirstResponder(nil)
        commitTextViewsToDraft()
        guard let draft else {
            window?.close()
            return
        }
        let tracksToSave: [LibraryTrack]
        if isMultiEdit {
            let sourceDraft = draft.finalizedTrack()
            tracksToSave = multiTracks.map { applyDirtyFields(from: sourceDraft, draftModel: draft, to: $0) }
        } else {
            tracksToSave = [draft.finalizedTrack()]
        }
        let primaryArtworkData: Data?
        let extraArtworkData: [Data]?
        let perTrackArtworkData: [UUID: Data]?
        if !isMultiEdit && draft.artworksModified {
            var resolvedPrimary = draft.artworks.first?.data
            if resolvedPrimary == nil, let key = draft.track.artworkKey, !key.isEmpty, let folder = artworkFolder {
                resolvedPrimary = try? Data(contentsOf: folder.appendingPathComponent("\(key).jpg"))
            }
            primaryArtworkData = resolvedPrimary ?? Data()
            extraArtworkData = draft.artworks.dropFirst().compactMap(\.data)
            perTrackArtworkData = nil
        } else {
            primaryArtworkData = (!isMultiEdit || dirtyFields.contains(.artwork)) ? draft.customArtworkData : nil
            extraArtworkData = nil
            perTrackArtworkData = (isMultiEdit && !dirtyFields.contains(.artwork) && !multiArtworkByTrackID.isEmpty)
                ? multiArtworkByTrackID
                : nil
        }
        guard let onSaveTracks else {
            window?.close()
            return
        }

        isSaving = true
        updateNavButtons()

        let activityID = "metadata-save-" + UUID().uuidString
        PlayerActivityController.shared.begin(activityID, kind: .importing, title: "Saving song information")
        onSaveTracks(tracksToSave, primaryArtworkData, extraArtworkData, perTrackArtworkData) { [weak self] result in
            switch result {
            case .success: PlayerActivityController.shared.finish(activityID)
            case .failure(let error): PlayerActivityController.shared.finish(activityID, error: error.localizedDescription)
            }
            guard let self else { return }
            self.isSaving = false
            self.updateNavButtons()
            switch result {
            case .success:
                self.fileInspectTask?.cancel()
                self.lookupTask?.cancel()
                self.lyricsTask?.cancel()
                self.window?.close()
            case .failure: break
            }
        }
    }

    private func applyDirtyFields(from source: LibraryTrack, draftModel: MetadataDraft, to target: LibraryTrack) -> LibraryTrack {
        var t = target
        for field in dirtyFields {
            switch field {
            case .title: t.title = source.title
            case .artist: t.artist = source.artist
            case .album: t.album = source.album
            case .albumArtist: t.albumArtist = source.albumArtist
            case .composer: t.composer = source.composer
            case .showComposer: t.showComposerInAllViews = source.showComposerInAllViews
            case .grouping: t.grouping = source.grouping
            case .genre: t.genre = source.genre
            case .section: t.section = source.section
            case .year: t.year = source.year
            case .trackNumber: t.trackNumber = source.trackNumber
            case .trackCount: t.trackCount = source.trackCount
            case .discNumber: t.discNumber = source.discNumber
            case .discCount: t.discCount = source.discCount
            case .compilation: t.compilation = source.compilation
            case .rating: t.rating = source.rating
            case .favorite: t.isFavorite = source.isFavorite
            case .bpm: t.bpm = source.bpm
            case .resetPlayCount:
                t.playCount = 0
                t.lastPlayed = nil
            case .comments: t.comment = source.comment
            case .artwork: t.artworkKey = source.artworkKey
            case .lyrics: t.lyrics = source.lyrics
            case .customLyrics: t.customLyrics = source.customLyrics
            case .mediaKind: t.kind = source.kind
            case .startTime:
                t.startTimeMs = draftModel.hasStartTime ? max(0, min(draftModel.startTimeMs, max(0, t.durationMs))) : nil
            case .stopTime:
                if draftModel.hasStopTime {
                    let minStop = t.startTimeMs ?? 0
                    t.stopTimeMs = max(minStop, min(draftModel.stopTimeMs, max(minStop, t.durationMs)))
                } else {
                    t.stopTimeMs = nil
                }
            case .rememberPosition: t.rememberPlaybackPosition = source.rememberPlaybackPosition
            case .skipShuffling: t.skipWhenShuffling = source.skipWhenShuffling
            case .volumeAdjustment: t.volumeAdjustment = source.volumeAdjustment
            case .eqPreset: t.eqPreset = source.eqPreset
            case .sortTitle: t.sortTitle = source.sortTitle
            case .sortAlbum: t.sortAlbum = source.sortAlbum
            case .sortAlbumArtist: t.sortAlbumArtist = source.sortAlbumArtist
            case .sortArtist: t.sortArtist = source.sortArtist
            case .sortComposer: t.sortComposer = source.sortComposer
            }
        }
        // Typed lyrics decide; otherwise the file keeps the lyrics it has (or doesn't).
        if t.customLyrics == true { t.hasLyrics = LyricsText.isReal(t.lyrics) }
        t.dateModified = Date()
        return t
    }

    @objc private func lookupClicked() {
        let extendedLookup = NSApp.currentEvent?.modifierFlags.contains(.option) == true
        performLookup(extendedLookup: extendedLookup)
    }

    @objc private func runStandardLookupMenuItem() {
        performLookup(extendedLookup: false)
    }

    @objc private func runExtendedLookupMenuItem() {
        performLookup(extendedLookup: true)
    }

    private func showLookupContextMenu(with event: NSEvent) {
        if isMultiEdit {
            performLookup(extendedLookup: false)
            return
        }
        let menu = NSMenu(title: "Lookup")
        let quickItem = NSMenuItem(title: "Auto-Fill Metadata & Artwork", action: #selector(runStandardLookupMenuItem), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)
        let extItem = NSMenuItem(title: "Extended Lookup…", action: #selector(runExtendedLookupMenuItem), keyEquivalent: "")
        extItem.target = self
        menu.addItem(extItem)
        NSMenu.popUpContextMenu(menu, with: event, for: lookupButton)
    }

    private func performLookup(extendedLookup: Bool) {
        if !isMultiEdit && selectedTab == .lyrics && !extendedLookup {
            performLyricsLookup()
            return
        }
        if isMultiEdit {
            performMultiTrackLookup()
            return
        }
        guard let track = draft?.track else { return }
        lookupTask?.cancel()
        lookupButton.isEnabled = false

        let query = MetadataQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationMs: track.durationMs,
            filePath: track.path
        )

        lookupTask = Task { @MainActor [weak self] in
            let matches = await MetadataFinderService.shared.search(query: query, forceAllProviders: extendedLookup)
            guard !Task.isCancelled, let self else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            guard let best = matches.first else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No metadata matches found."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("No metadata matches found.")
                return
            }

            self.pendingLookupMatches = matches
            if extendedLookup {
                let menu = NSMenu(title: "Extended Metadata Lookup")
                for (idx, match) in matches.prefix(14).enumerated() {
                    let item = NSMenuItem(title: match.summaryLabel, action: #selector(self.lookupMatchSelected(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = idx
                    menu.addItem(item)
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: self.lookupButton.bounds.height + 4), in: self.lookupButton)
            } else {
                self.applyLookupMatch(best, allMatches: matches)
            }
        }
    }

    private func performMultiTrackLookup() {
        let tracksSnapshot = multiTracks
        guard tracksSnapshot.count > 1 else { return }
        let expectedIDs = tracksSnapshot.map(\.id)
        lookupTask?.cancel()
        lookupButton.isEnabled = false
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.stringValue = "Looking up \(tracksSnapshot.count) tracks…"
        errorLabel.isHidden = false

        let sharedAlbumOverride = albumField.placeholderString == nil && !albumField.stringValue.isEmpty ? albumField.stringValue : nil
        let sharedArtistOverride = artistField.placeholderString == nil && !artistField.stringValue.isEmpty ? artistField.stringValue : nil
        let fetchLyricsToo = (selectedTab == .lyrics)

        lookupTask = Task { @MainActor [weak self] in
            let workerCount = max(1, min(ProcessInfo.processInfo.activeProcessorCount, tracksSnapshot.count))

            if fetchLyricsToo {
                var lyricsByID: [UUID: LyricsResolver.Resolution] = [:]
                await withTaskGroup(of: (UUID, LyricsResolver.Resolution).self) { group in
                    var iterator = tracksSnapshot.makeIterator()
                    func enqueueNext() {
                        guard let track = iterator.next() else { return }
                        let q = LyricsQuery(
                            title: track.title,
                            artist: track.artist ?? sharedArtistOverride,
                            album: track.album ?? sharedAlbumOverride,
                            durationSeconds: track.durationMs > 0 ? track.durationMs / 1000 : nil
                        )
                        group.addTask(priority: .utility) {
                            let resolver = LyricsResolver(providers: LyricsResolver.defaultChain())
                            let outcome = await resolver.resolve(query: q, rejectNonCJKForCJKQuery: false)
                            return (track.id, outcome)
                        }
                    }
                    for _ in 0..<workerCount { enqueueNext() }
                    for await (id, outcome) in group {
                        lyricsByID[id] = outcome
                        enqueueNext()
                    }
                }
                guard !Task.isCancelled, let self, self.multiTracks.map(\.id) == expectedIDs else { return }
                self.lookupButton.isEnabled = true
                self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

                self.recordUndo("Fetch Lyrics")
                var updated = self.multiTracks
                var foundCount = 0
                for idx in updated.indices {
                    guard let outcome = lyricsByID[updated[idx].id] else { continue }
                    switch outcome {
                    case .matched(.lyrics(let plainText, _, _)):
                        updated[idx].lyrics = plainText
                        updated[idx].customLyrics = true
                        updated[idx].hasLyrics = LyricsText.isReal(plainText)
                        foundCount += 1
                    case .matched(.instrumental):
                        updated[idx].lyrics = nil
                        updated[idx].customLyrics = false
                        updated[idx].hasLyrics = false
                    case .notFound:
                        break
                    }
                }
                self.multiTracks = updated
                self.populateMultiEditFields(tracks: self.multiTracks)
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = foundCount > 0
                    ? "Fetched lyrics for \(foundCount) of \(updated.count) tracks."
                    : "No valid lyrics found."
                self.errorLabel.isHidden = false
                return
            }

            // Resolve metadata per track across active processor count.
            var matchesByID: [UUID: MetadataMatch] = [:]
            var artworkCandidatesByID: [UUID: [URL]] = [:]
            await withTaskGroup(of: (UUID, [MetadataMatch]).self) { group in
                var iterator = tracksSnapshot.makeIterator()
                func enqueueNext() {
                    guard let track = iterator.next() else { return }
                    let q = MetadataQuery(
                        title: track.title,
                        artist: track.artist ?? sharedArtistOverride,
                        album: track.album ?? sharedAlbumOverride,
                        durationMs: track.durationMs,
                        filePath: track.path
                    )
                    group.addTask(priority: .utility) {
                        let matches = await MetadataFinderService.shared.search(query: q, forceAllProviders: false)
                        return (track.id, matches)
                    }
                }
                for _ in 0..<workerCount { enqueueNext() }
                for await (id, matches) in group {
                    if let best = matches.first {
                        matchesByID[id] = best
                        var urls: [URL] = []
                        if let u = best.artworkURL { urls.append(u) }
                        for alt in matches {
                            if let au = alt.artworkURL,
                               (alt.album?.caseInsensitiveCompare(best.album ?? "") == .orderedSame
                                || alt.title.caseInsensitiveCompare(best.title) == .orderedSame),
                               !urls.contains(au) {
                                urls.append(au)
                            }
                        }
                        if !urls.isEmpty { artworkCandidatesByID[id] = urls }
                    }
                    enqueueNext()
                }
            }

            guard !Task.isCancelled, let self, self.multiTracks.map(\.id) == expectedIDs else { return }

            // Deduplicate artwork downloads when tracks share the same candidate artwork URLs.
            var uniqueGroups: [URL: [UUID]] = [:]
            var orderedFirstURLs: [URL] = []
            for (trackID, urls) in artworkCandidatesByID {
                guard let primaryURL = urls.first else { continue }
                if uniqueGroups[primaryURL] == nil { orderedFirstURLs.append(primaryURL) }
                uniqueGroups[primaryURL, default: []].append(trackID)
            }

            var fetchedArtworkByPrimaryURL: [URL: Data] = [:]
            let artWorkers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, orderedFirstURLs.count))
            await withTaskGroup(of: (URL, Data?).self) { group in
                var urlIter = orderedFirstURLs.makeIterator()
                func enqueueArt() {
                    guard let primaryURL = urlIter.next(),
                          let sampleTrackID = uniqueGroups[primaryURL]?.first,
                          let candidates = artworkCandidatesByID[sampleTrackID] else { return }
                    group.addTask(priority: .utility) {
                        let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: candidates)
                        return (primaryURL, resolved?.data)
                    }
                }
                for _ in 0..<artWorkers { enqueueArt() }
                for await (url, data) in group {
                    if let data { fetchedArtworkByPrimaryURL[url] = data }
                    enqueueArt()
                }
            }

            guard !Task.isCancelled, self.multiTracks.map(\.id) == expectedIDs else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            guard !matchesByID.isEmpty else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No metadata matches found."
                self.errorLabel.isHidden = false
                return
            }

            self.recordUndo("Auto-Fill Metadata")
            var updatedTracks = self.multiTracks
            var matchedCount = 0
            for idx in updatedTracks.indices {
                let id = updatedTracks[idx].id
                if let match = matchesByID[id] {
                    matchedCount += 1
                    Self.applyMatch(match, to: &updatedTracks[idx])
                }
                if let urls = artworkCandidatesByID[id],
                   let firstURL = urls.first,
                   let data = fetchedArtworkByPrimaryURL[firstURL] {
                    self.multiArtworkByTrackID[id] = data
                }
            }
            self.multiTracks = updatedTracks

            // Preview shared album art in header / Artwork tab when matched tracks share artwork.
            let fetchedArtworkValues = updatedTracks.compactMap { self.multiArtworkByTrackID[$0.id] }
            if let firstArt = fetchedArtworkValues.first,
               fetchedArtworkValues.count == updatedTracks.count,
               fetchedArtworkValues.dropFirst().allSatisfy({ $0 == firstArt }),
               let img = Self.decodeThumbnailImage(data: firstArt, maxPixels: 1000) {
                self.draft?.artworks = [ArtworkSlot(data: firstArt, image: img)]
                self.draft?.selectedArtworkIndex = 0
                self.draft?.artworksModified = false
                self.dirtyFields.remove(.artwork)
            } else if let firstArt = fetchedArtworkValues.first,
                      let img = Self.decodeThumbnailImage(data: firstArt, maxPixels: 1000),
                      self.draft?.artworks.isEmpty == true {
                self.draft?.artworks = [ArtworkSlot(data: firstArt, image: img)]
                self.draft?.selectedArtworkIndex = 0
            }

            self.populateMultiEditFields(tracks: self.multiTracks)
            self.updateHeader()
            self.errorLabel.textColor = .secondaryLabelColor
            self.errorLabel.stringValue = "Auto-filled \(matchedCount) of \(updatedTracks.count) tracks."
            self.errorLabel.isHidden = false
        }
    }

    private static func applyMatch(_ match: MetadataMatch, to track: inout LibraryTrack) {
        if !match.title.isEmpty { track.title = match.title }
        if let artist = match.artist, !artist.isEmpty { track.artist = artist }
        if let album = match.album, !album.isEmpty { track.album = album }
        if let albumArtist = match.albumArtist, !albumArtist.isEmpty { track.albumArtist = albumArtist }
        if let year = match.year, year > 0 { track.year = year }
        if let trackNum = match.trackNumber, trackNum > 0 { track.trackNumber = trackNum }
        if let trackCount = match.trackCount, trackCount > 0 { track.trackCount = trackCount }
        if let discNum = match.discNumber, discNum > 0 { track.discNumber = discNum }
        if let discCount = match.discCount, discCount > 0 { track.discCount = discCount }
        if let genre = match.genre, !genre.isEmpty { track.genre = genre }
    }

    @objc private func searchArtworkClicked() {
        guard !isMultiEdit, let track = draft?.track else { return }
        lookupTask?.cancel()
        errorLabel.isHidden = true
        searchArtworkButton.isEnabled = false

        let query = MetadataQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationMs: track.durationMs,
            filePath: track.path
        )

        lookupTask = Task { @MainActor [weak self] in
            let matches = await MetadataFinderService.shared.search(query: query, forceAllProviders: true)
            let urls = matches.compactMap(\.artworkURL)
            let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: urls)
            guard !Task.isCancelled, let self else { return }
            self.searchArtworkButton.isEnabled = true
            guard let resolved, let image = NSImage(data: resolved.data) else {
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No album artwork found online."
                self.errorLabel.isHidden = false
                return
            }
            self.setPrimaryOrReplaceArtwork(data: resolved.data, image: image)
        }
    }

    @objc private func lookupMatchSelected(_ sender: NSMenuItem) {
        guard pendingLookupMatches.indices.contains(sender.tag) else { return }
        applyLookupMatch(pendingLookupMatches[sender.tag], allMatches: pendingLookupMatches)
    }

    private func applyLookupMatch(_ match: MetadataMatch, allMatches: [MetadataMatch]) {
        guard var d = draft else { return }
        recordUndo("Auto-Fill Metadata")
        Self.applyMatch(match, to: &d.track)
        draft = d
        populateAllFields()
        updateHeader()

        var artworkCandidates: [URL] = []
        if let artworkURL = match.artworkURL { artworkCandidates.append(artworkURL) }
        for alt in allMatches {
            if let altURL = alt.artworkURL,
               (alt.album?.caseInsensitiveCompare(match.album ?? "") == .orderedSame
                || alt.title.caseInsensitiveCompare(match.title) == .orderedSame) {
                artworkCandidates.append(altURL)
            }
        }
        if !artworkCandidates.isEmpty {
            let targetTrackID = d.track.id
            Task { @MainActor [weak self] in
                guard let resolved = await MetadataFinderService.shared.fetchFirstWorkingArtwork(from: artworkCandidates),
                      let image = Self.decodeThumbnailImage(data: resolved.data, maxPixels: 1000),
                      let self,
                      self.draft?.track.id == targetTrackID else { return }
                self.setPrimaryOrReplaceArtwork(data: resolved.data, image: image, actionName: "Auto-Fill Artwork")
            }
        }
    }

    private func performLyricsLookup() {
        guard !isMultiEdit, let track = draft?.track else { return }
        lyricsTask?.cancel()
        errorLabel.isHidden = true
        lookupButton.isEnabled = false

        let query = LyricsQuery(
            title: songField.stringValue,
            artist: artistField.stringValue.isEmpty ? nil : artistField.stringValue,
            album: albumField.stringValue.isEmpty ? nil : albumField.stringValue,
            durationSeconds: track.durationMs > 0 ? track.durationMs / 1000 : nil
        )

        lyricsTask = Task { @MainActor [weak self] in
            let resolver = LyricsResolver(providers: LyricsResolver.defaultChain())
            let outcome = await resolver.resolve(query: query, rejectNonCJKForCJKQuery: false)
            guard !Task.isCancelled, let self else { return }
            self.lookupButton.isEnabled = true
            self.updateLookupOptionHint(optionPressed: NSApp.currentEvent?.modifierFlags.contains(.option) == true)

            switch outcome {
            case .matched(.lyrics(let plainText, _, _)):
                self.recordUndo("Fetch Lyrics")
                self.lyricsTextView.string = plainText
                self.customLyricsCheckbox.state = .on
                self.lyricsTextView.isEditable = true
                self.draft?.track.lyrics = plainText
                self.draft?.track.customLyrics = true
                self.draft?.track.hasLyrics = LyricsText.isReal(plainText)
                self.dirtyFields.insert(.lyrics)
                self.dirtyFields.insert(.customLyrics)
                self.updateLyricsEmptyState()
            case .matched(.instrumental):
                self.recordUndo("Fetch Lyrics")
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "Instrumental track — no lyrics tag will be written."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("Instrumental track — no lyrics tag will be written.")
                self.lyricsTextView.string = ""
                self.customLyricsCheckbox.state = .off
                self.lyricsTextView.isEditable = false
                self.draft?.track.lyrics = nil
                self.draft?.track.customLyrics = false
                self.draft?.track.hasLyrics = false
                self.dirtyFields.insert(.lyrics)
                self.dirtyFields.insert(.customLyrics)
                self.updateLyricsEmptyState()
            case .notFound:
                self.errorLabel.textColor = .secondaryLabelColor
                self.errorLabel.stringValue = "No valid lyrics found."
                self.errorLabel.isHidden = false
                PlayerActivityController.shared.notice("No lyrics found.")
            }
        }
    }

    @objc private func addArtworkClicked() {
        openArtworkFilePicker(replacePrimary: false)
    }

    private func choosePrimaryArtworkClicked() {
        openArtworkFilePicker(replacePrimary: true)
    }

    private func openArtworkFilePicker(replacePrimary: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if #available(macOS 11, *) {
            panel.allowedContentTypes = [.image]
        } else {
            panel.allowedFileTypes = ["png", "jpg", "jpeg", "tiff", "heic", "webp"]
        }
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                let loaded = await Task.detached(priority: .userInitiated) { () -> (Data, NSImage)? in
                    guard let data = try? Data(contentsOf: url),
                          let img = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                    return (data, img)
                }.value
                guard let self, let (data, image) = loaded else { return }
                if replacePrimary {
                    self.setPrimaryOrReplaceArtwork(data: data, image: image)
                } else {
                    self.addOrSetArtwork(data: data, image: image)
                }
            }
        }
    }

    private func deletePrimaryArtworkFromHeader() {
        guard let d = draft, !d.artworks.isEmpty else { return }
        recordUndo("Remove Artwork")
        var copy = d
        copy.artworks.remove(at: 0)
        copy.selectedArtworkIndex = min(copy.selectedArtworkIndex, max(0, copy.artworks.count - 1))
        if copy.artworks.isEmpty {
            copy.track.artworkKey = nil
        }
        copy.artworksModified = true
        draft = copy
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    private func handleDroppedArtworkData(_ data: Data, addAsOther: Bool) {
        Task { @MainActor [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { () -> (Data, NSImage)? in
                guard let img = Self.decodeThumbnailImage(data: data, maxPixels: 1000) else { return nil }
                return (data, img)
            }.value
            guard let self, let (rawData, image) = decoded else { return }
            if addAsOther && !(self.draft?.artworks.isEmpty ?? true) && !self.isMultiEdit {
                self.addOrSetArtwork(data: rawData, image: image)
            } else if !addAsOther && !(self.draft?.artworks.isEmpty ?? true) && !self.isMultiEdit {
                self.promoteNewPrimaryDemotingExisting(data: rawData, image: image)
            } else {
                self.setPrimaryOrReplaceArtwork(data: rawData, image: image)
            }
        }
    }

    private func promoteNewPrimaryDemotingExisting(data: Data, image: NSImage) {
        guard var d = draft else { return }
        recordUndo("Change Album Artwork")
        if !d.artworks.isEmpty && d.artworks[0].data == nil,
           let key = d.track.artworkKey, !key.isEmpty, let folder = artworkFolder {
            d.artworks[0].data = try? Data(contentsOf: folder.appendingPathComponent("\(key).jpg"))
        }
        d.artworks.insert(ArtworkSlot(data: data, image: image), at: 0)
        d.selectedArtworkIndex = 0
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    private func setPrimaryOrReplaceArtwork(data: Data, image: NSImage, actionName: String = "Set Artwork") {
        guard var d = draft else { return }
        recordUndo(actionName)
        if d.artworks.isEmpty {
            d.artworks = [ArtworkSlot(data: data, image: image)]
        } else {
            d.artworks[0] = ArtworkSlot(data: data, image: image)
        }
        d.selectedArtworkIndex = 0
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    private func addOrSetArtwork(data: Data, image: NSImage) {
        guard var d = draft else { return }
        recordUndo("Add Artwork")
        let slot = ArtworkSlot(data: data, image: image)
        if isMultiEdit || d.artworks.isEmpty {
            d.artworks = [slot]
            d.selectedArtworkIndex = 0
        } else {
            // Appends as "Other Artwork" when artwork already exists (just like Apple Music).
            d.artworks.append(slot)
            d.selectedArtworkIndex = d.artworks.count - 1
        }
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    private func deleteArtworkClicked() {
        guard var d = draft, !d.artworks.isEmpty else { return }
        recordUndo("Remove Artwork")
        let removeIdx = min(max(0, d.selectedArtworkIndex), d.artworks.count - 1)
        d.artworks.remove(at: removeIdx)
        d.selectedArtworkIndex = min(removeIdx, max(0, d.artworks.count - 1))
        if d.artworks.isEmpty {
            d.track.artworkKey = nil
        }
        d.artworksModified = true
        draft = d
        dirtyFields.insert(.artwork)
        refreshArtworkDisplay()
    }

    @objc private func pathControlClicked(_ sender: NSPathControl) {
        guard let url = sender.clickedPathItem?.url ?? sender.url else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func customLyricsToggled() {
        let enabled = customLyricsCheckbox.state == .on
        if !enabled {
            let hasAnyLyrics = !lyricsTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || draft?.track.hasLyrics == true
            guard hasAnyLyrics else {
                recordUndo("Turn Off Custom Lyrics")
                draft?.track.customLyrics = false
                draft?.track.hasLyrics = false
                dirtyFields.insert(.customLyrics)
                lyricsTextView.isEditable = false
                updateLyricsEmptyState()
                return
            }
            guard let window else { return }
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = isMultiEdit
                ? "Turning off custom lyrics will remove the custom lyrics from these songs."
                : "Turning off custom lyrics will remove the custom lyrics from this song."
            alert.informativeText = "Are you sure you want to remove the custom lyrics?"
            let removeBtn = alert.addButton(withTitle: "Remove Custom Lyrics")
            if #available(macOS 11, *) {
                removeBtn.hasDestructiveAction = true
            }
            let cancelBtn = alert.addButton(withTitle: "Cancel")
            cancelBtn.keyEquivalent = "\u{1b}"
            alert.beginSheetModal(for: window) { [weak self] response in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if response == .alertFirstButtonReturn {
                        self.recordUndo("Remove Custom Lyrics")
                        self.lyricsTextView.string = ""
                        self.draft?.track.lyrics = nil
                        self.draft?.track.customLyrics = false
                        self.draft?.track.hasLyrics = false
                        self.dirtyFields.insert(.lyrics)
                        self.dirtyFields.insert(.customLyrics)
                        self.lyricsTextView.isEditable = false
                        self.updateLyricsEmptyState()
                    } else {
                        self.customLyricsCheckbox.state = .on
                        self.draft?.track.customLyrics = true
                        self.lyricsTextView.isEditable = true
                        self.updateLyricsEmptyState()
                    }
                }
            }
            return
        }
        recordUndo("Enable Custom Lyrics")
        draft?.track.customLyrics = true
        dirtyFields.insert(.customLyrics)
        lyricsTextView.isEditable = true
        updateLyricsEmptyState()
        window?.makeFirstResponder(lyricsTextView)
    }

    private func updateLyricsEmptyState() {
        let isCustomOn = (customLyricsCheckbox.state == .on)
        lyricsEmptyStateView.isHidden = isCustomOn
        lyricsScrollView?.isHidden = !isCustomOn
    }

    @objc private func favoriteClicked() {
        guard var d = draft else { return }
        recordUndo("Toggle Favorite")
        d.track.isFavorite = !(d.track.isFavorite ?? false)
        draft = d
        dirtyFields.insert(.favorite)
        updateRatingAndFavorite()
    }

    @objc private func resetPlayCountClicked() {
        recordUndo("Reset Play Count")
        draft?.resetPlayCount = true
        dirtyFields.insert(.resetPlayCount)
        updatePlayCountLabel()
    }

    @objc private func detailsFieldChanged(_ sender: NSTextField) {
        syncFieldToDraft(sender)
    }

    /// Stores the track's section in `IPPM_SECTION` without overwriting true genres like Baroque or Film Score.
    @objc private func sectionChanged() {
        let index = sectionControl.selectedSegment
        guard MusicSection.allCases.indices.contains(index), draft != nil else { return }
        recordUndo("Change Section")
        let section = MusicSection.allCases[index]
        draft?.track.section = section
        dirtyFields.insert(.section)
    }

    /// Shows the track's resolved section (explicit `IPPM_SECTION`, or legacy genre/compilation fallback).
    private func refreshSectionControl() {
        guard let track = draft?.track else { sectionControl.selectedSegment = -1; return }
        if isMultiEdit, compilationCheckbox.state == .mixed && track.section == nil {
            sectionControl.selectedSegment = -1
            return
        }
        let section = MusicSection.resolve(explicit: track.section, genre: track.genre, compilation: track.compilation)
        sectionControl.selectedSegment = MusicSection.allCases.firstIndex(of: section) ?? -1
    }

    @objc private func detailsCheckboxChanged() {
        recordUndo("Change Details")
        if showComposerCheckbox.state != .mixed {
            draft?.track.showComposerInAllViews = showComposerCheckbox.state == .on
            dirtyFields.insert(.showComposer)
        }
        if compilationCheckbox.state != .mixed {
            draft?.track.compilation = compilationCheckbox.state == .on
            dirtyFields.insert(.compilation)
            refreshSectionControl()
        }
    }

    @objc private func optionsChanged() {
        guard var d = draft else { return }
        recordUndo("Change Options")
        switch mediaKindPopup.titleOfSelectedItem {
        case "Podcast": d.track.kind = .podcast
        case "Audiobook": d.track.kind = .audiobook
        case "Video": d.track.kind = .video
        default: d.track.kind = .song
        }
        dirtyFields.insert(.mediaKind)
        if startCheckbox.state != .mixed {
            d.hasStartTime = startCheckbox.state == .on
            startTimeField.isEnabled = d.hasStartTime
            dirtyFields.insert(.startTime)
        }
        if stopCheckbox.state != .mixed {
            d.hasStopTime = stopCheckbox.state == .on
            stopTimeField.isEnabled = d.hasStopTime
            dirtyFields.insert(.stopTime)
        }
        if rememberPositionCheckbox.state != .mixed {
            d.track.rememberPlaybackPosition = rememberPositionCheckbox.state == .on
            dirtyFields.insert(.rememberPosition)
        }
        if skipShufflingCheckbox.state != .mixed {
            d.track.skipWhenShuffling = skipShufflingCheckbox.state == .on
            dirtyFields.insert(.skipShuffling)
        }
        let eq = eqPopup.titleOfSelectedItem ?? "None"
        d.track.eqPreset = (eq == "None") ? nil : eq
        dirtyFields.insert(.eqPreset)
        draft = d
    }

    @objc private func optionsTimeEdited() {
        guard var d = draft else { return }
        let before = captureSnapshot()
        let duration = max(0, d.track.durationMs)
        var changed = false
        if let parsedStart = Self.parseTimeMs(startTimeField.stringValue) {
            let clampedStart = max(0, min(parsedStart, duration))
            if clampedStart != d.startTimeMs { changed = true }
            d.startTimeMs = clampedStart
            dirtyFields.insert(.startTime)
            startTimeField.stringValue = Self.formatTimeMs(d.startTimeMs, thousandths: false)
        }
        if let parsedStop = Self.parseTimeMs(stopTimeField.stringValue) {
            let clampedStop = max(d.startTimeMs, min(parsedStop, duration))
            if clampedStop != d.stopTimeMs { changed = true }
            d.stopTimeMs = clampedStop
            dirtyFields.insert(.stopTime)
            stopTimeField.stringValue = Self.formatTimeMs(d.stopTimeMs, thousandths: true)
        }
        draft = d
        if changed {
            recordUndo("Change Time", from: before)
        }
    }

    @objc private func volumeSliderChanged() {
        let before = captureSnapshot()
        if NSApp.currentEvent?.type == .leftMouseDragged {
            if pendingSliderUndoSnapshot == nil {
                pendingSliderUndoSnapshot = before
            }
        } else {
            let snap = pendingSliderUndoSnapshot ?? before
            pendingSliderUndoSnapshot = nil
            recordUndo("Change Volume", from: snap)
        }
        let vol = volumeSlider.integerValue
        draft?.track.volumeAdjustment = (vol == 0) ? nil : vol
        dirtyFields.insert(.volumeAdjustment)
        volumeValueLabel.stringValue = vol == 0 ? "None" : "\(vol > 0 ? "+" : "")\(vol)%"
    }

    @objc private func textDidChangeNotification(_ notification: Notification) {
        guard let obj = notification.object as? NSControl else { return }
        syncFieldToDraft(obj)
    }

    private func syncFieldToDraft(_ control: NSControl) {
        guard var d = draft else { return }
        switch control {
        case songField:
            d.track.title = songField.stringValue
            sortNameField.stringValue = songField.stringValue
            dirtyFields.insert(.title)
        case sortNameField:
            d.track.title = sortNameField.stringValue
            songField.stringValue = sortNameField.stringValue
            dirtyFields.insert(.title)
        case artistField:
            d.track.artist = artistField.stringValue.isEmpty ? nil : artistField.stringValue
            sortArtistField.stringValue = artistField.stringValue
            dirtyFields.insert(.artist)
        case sortArtistField:
            d.track.artist = sortArtistField.stringValue.isEmpty ? nil : sortArtistField.stringValue
            artistField.stringValue = sortArtistField.stringValue
            dirtyFields.insert(.artist)
        case albumField:
            d.track.album = albumField.stringValue.isEmpty ? nil : albumField.stringValue
            sortAlbumField.stringValue = albumField.stringValue
            dirtyFields.insert(.album)
        case sortAlbumField:
            d.track.album = sortAlbumField.stringValue.isEmpty ? nil : sortAlbumField.stringValue
            albumField.stringValue = sortAlbumField.stringValue
            dirtyFields.insert(.album)
        case albumArtistField:
            d.track.albumArtist = albumArtistField.stringValue.isEmpty ? nil : albumArtistField.stringValue
            sortAlbumArtistField.stringValue = albumArtistField.stringValue
            dirtyFields.insert(.albumArtist)
        case sortAlbumArtistField:
            d.track.albumArtist = sortAlbumArtistField.stringValue.isEmpty ? nil : sortAlbumArtistField.stringValue
            albumArtistField.stringValue = sortAlbumArtistField.stringValue
            dirtyFields.insert(.albumArtist)
        case composerField:
            d.track.composer = composerField.stringValue.isEmpty ? nil : composerField.stringValue
            sortComposerField.stringValue = composerField.stringValue
            dirtyFields.insert(.composer)
        case sortComposerField:
            d.track.composer = sortComposerField.stringValue.isEmpty ? nil : sortComposerField.stringValue
            composerField.stringValue = sortComposerField.stringValue
            dirtyFields.insert(.composer)
        case groupingField:
            d.track.grouping = groupingField.stringValue.isEmpty ? nil : groupingField.stringValue
            dirtyFields.insert(.grouping)
        case genreCombo:
            d.track.genre = genreCombo.stringValue.isEmpty ? nil : genreCombo.stringValue
            dirtyFields.insert(.genre)
            refreshSectionControl()
        case yearField:
            d.track.year = Int(yearField.stringValue) ?? 0
            dirtyFields.insert(.year)
        case trackNumField:
            d.track.trackNumber = Int(trackNumField.stringValue) ?? 0
            dirtyFields.insert(.trackNumber)
        case trackTotalField:
            d.track.trackCount = Int(trackTotalField.stringValue) ?? 0
            dirtyFields.insert(.trackCount)
        case discNumField:
            d.track.discNumber = Int(discNumField.stringValue) ?? 0
            dirtyFields.insert(.discNumber)
        case discTotalField:
            d.track.discCount = Int(discTotalField.stringValue) ?? 0
            dirtyFields.insert(.discCount)
        case bpmField:
            d.track.bpm = Int(bpmField.stringValue) ?? 0
            dirtyFields.insert(.bpm)
        case sortNameAsField:
            d.track.sortTitle = sortNameAsField.stringValue.isEmpty ? nil : sortNameAsField.stringValue
            dirtyFields.insert(.sortTitle)
        case sortAlbumAsField:
            d.track.sortAlbum = sortAlbumAsField.stringValue.isEmpty ? nil : sortAlbumAsField.stringValue
            dirtyFields.insert(.sortAlbum)
        case sortAlbumArtistAsField:
            d.track.sortAlbumArtist = sortAlbumArtistAsField.stringValue.isEmpty ? nil : sortAlbumArtistAsField.stringValue
            dirtyFields.insert(.sortAlbumArtist)
        case sortArtistAsField:
            d.track.sortArtist = sortArtistAsField.stringValue.isEmpty ? nil : sortArtistAsField.stringValue
            dirtyFields.insert(.sortArtist)
        case sortComposerAsField:
            d.track.sortComposer = sortComposerAsField.stringValue.isEmpty ? nil : sortComposerAsField.stringValue
            dirtyFields.insert(.sortComposer)
        default:
            break
        }
        draft = d
        updateHeader()
        updateSortingPlaceholders()
    }

    private func commitTextViewsToDraft() {
        guard var d = draft else { return }
        let comment = commentsTextView.string
        if !isMultiEdit || comment != (sharedValue(multiTracks) { $0.comment ?? "" } ?? "") {
            d.track.comment = comment.isEmpty ? nil : comment
            dirtyFields.insert(.comments)
        }
        let lyrics = lyricsTextView.string
        if !isMultiEdit || lyrics != (sharedValue(multiTracks) { $0.lyrics ?? "" } ?? "") {
            d.track.lyrics = lyrics.isEmpty ? nil : lyrics
            dirtyFields.insert(.lyrics)
        }
        if customLyricsCheckbox.state != .mixed {
            d.track.customLyrics = customLyricsCheckbox.state == .on
        }
        draft = d
        optionsTimeEdited()
    }

    // MARK: - File Technical Info (MUS-31, off main thread)

    private func inspectFileTechnicalDetails(for track: LibraryTrack) {
        fileInspectTask?.cancel()
        inspectedTrackID = track.id
        fileKindLabel.stringValue = Self.kindDescription(for: track.fileExtension)
        fileDurationLabel.stringValue = Self.formatTimeMs(track.durationMs, thousandths: false)
        fileSizeLabel.stringValue = track.fileSize > 0 ? ByteCountFormatter.string(fromByteCount: track.fileSize, countStyle: .file) : ""
        fileBitRateLabel.stringValue = track.bitrate > 0 ? "\(track.bitrate) kbps" : ""
        fileSampleRateLabel.stringValue = track.sampleRate > 0 ? String(format: "%.3f kHz", Double(track.sampleRate) / 1000.0) : ""
        fileChannelsLabel.stringValue = ""
        let vol = track.volumeAdjustment ?? 0
        fileVolumeLabel.stringValue = vol == 0 ? "" : "\(vol > 0 ? "+" : "")\(vol)%"
        fileID3Label.stringValue = ""
        fileID3Label.isHidden = true
        fileID3RowTitle.isHidden = true
        fileEncodedWithLabel.stringValue = ""
        fileFormatLabel.stringValue = ""

        fileDateModifiedLabel.stringValue = track.dateModified.map { Self.mediumDateFormatter.string(from: $0) } ?? ""
        fileDateAddedLabel.stringValue = Self.mediumDateFormatter.string(from: track.dateAdded)
        filePathControl.url = track.path.isEmpty ? nil : URL(fileURLWithPath: track.path)

        let path = track.path
        guard !path.isEmpty else { return }
        fileInspectTask = Task { [weak self] in
            let info = await Task.detached(priority: .utility) {
                await Self.readAudioFileInfo(at: path)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let channels = info.channels { self.fileChannelsLabel.stringValue = channels }
            if let format = info.format { self.fileFormatLabel.stringValue = format }
            if let id3 = info.id3Tag {
                self.fileID3Label.stringValue = id3
                self.fileID3Label.isHidden = false
                self.fileID3RowTitle.isHidden = false
            }
            if let encoder = info.encodedWith { self.fileEncodedWithLabel.stringValue = encoder }
            if let modified = info.dateModified { self.fileDateModifiedLabel.stringValue = Self.mediumDateFormatter.string(from: modified) }
            if let size = info.fileSize, size > 0 {
                self.fileSizeLabel.stringValue = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            }
        }
    }

    private struct FileInfo {
        var channels: String?
        var format: String?
        var id3Tag: String?
        var encodedWith: String?
        var dateModified: Date?
        var fileSize: Int64?
    }

    private static func readAudioFileInfo(at path: String) async -> FileInfo {
        var info = FileInfo()
        let url = URL(fileURLWithPath: path)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path) {
            info.dateModified = attrs[.modificationDate] as? Date
            if let num = attrs[.size] as? NSNumber { info.fileSize = num.int64Value }
        }
        // Check ID3v2 header
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let header = try? handle.read(upToCount: 5),
               header.count >= 4,
               header[0] == 0x49, header[1] == 0x44, header[2] == 0x33 {
                info.id3Tag = "v2.\(header[3])"
            }
        }

        let asset = AVURLAsset(url: url)
        if #available(macOS 12, *) {
            if let tracks = try? await asset.loadTracks(withMediaType: .audio), let first = tracks.first,
               let descs = try? await first.load(.formatDescriptions), let desc = descs.first {
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    switch asbd.mChannelsPerFrame {
                    case 1: info.channels = "Mono"
                    case 2: info.channels = "Stereo"
                    case let n where n > 2: info.channels = "\(n) channels"
                    default: break
                    }
                    var asbdCopy = asbd
                    var nameSize: UInt32 = 0
                    var cfName: Unmanaged<CFString>?
                    let propSize = UInt32(MemoryLayout<CFString?>.size)
                    if AudioFormatGetPropertyInfo(kAudioFormatProperty_FormatName, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &asbdCopy, &nameSize) == noErr {
                        var mutablePropSize = propSize
                        if AudioFormatGetProperty(kAudioFormatProperty_FormatName, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &asbdCopy, &mutablePropSize, &cfName) == noErr,
                           let str = cfName?.takeRetainedValue() as String? {
                            info.format = str
                        }
                    }
                }
            }

            if let metadata = try? await asset.load(.metadata) {
                for item in metadata {
                    let keyStr = (item.commonKey?.rawValue ?? "") + " " + (item.identifier?.rawValue ?? "")
                    if keyStr.localizedCaseInsensitiveContains("encoder") || keyStr.contains("TSSE") || keyStr.contains("too") {
                        if let val = try? await item.load(.stringValue), !val.isEmpty {
                            info.encodedWith = val
                            break
                        }
                    }
                }
            }
        }
        return info
    }

    private static func kindDescription(for ext: String) -> String {
        let lower = ext.lowercased()
        switch lower {
        case "mp3": return "MPEG audio file"
        case "m4a", "aac": return "Apple MPEG-4 audio"
        case "flac": return "FLAC audio file"
        case "wav": return "Waveform audio"
        case "aiff", "aif": return "AIFF audio"
        case "alac": return "Apple Lossless audio"
        default:
            if #available(macOS 11, *), let type = UTType(filenameExtension: lower), let desc = type.localizedDescription {
                return desc
            }
            return lower.isEmpty ? "Audio file" : "\(lower.uppercased()) audio file"
        }
    }

    // MARK: - Undo / Redo

    private func captureSnapshot() -> EditorSnapshot {
        EditorSnapshot(
            draft: draft,
            multiTracks: multiTracks,
            dirtyFields: dirtyFields,
            multiArtworkByTrackID: multiArtworkByTrackID
        )
    }

    private static func hasUndoableDifference(from a: EditorSnapshot, to b: EditorSnapshot) -> Bool {
        if a.dirtyFields != b.dirtyFields { return true }
        if a.multiTracks != b.multiTracks { return true }
        if a.multiArtworkByTrackID != b.multiArtworkByTrackID { return true }
        if a.draft?.track != b.draft?.track { return true }
        if a.draft?.artworks.count != b.draft?.artworks.count { return true }
        if a.draft?.artworks.map(\.data) != b.draft?.artworks.map(\.data) { return true }
        if a.draft?.resetPlayCount != b.draft?.resetPlayCount { return true }
        if a.draft?.hasStartTime != b.draft?.hasStartTime || a.draft?.startTimeMs != b.draft?.startTimeMs { return true }
        if a.draft?.hasStopTime != b.draft?.hasStopTime || a.draft?.stopTimeMs != b.draft?.stopTimeMs { return true }
        return false
    }

    private func recordUndo(_ actionName: String, from previousSnapshot: EditorSnapshot? = nil) {
        guard !isApplyingUndo else { return }
        let snap = previousSnapshot ?? captureSnapshot()
        editorUndoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(snap, actionName: actionName)
        }
        editorUndoManager.setActionName(actionName)
    }

    private func restoreSnapshot(_ snapshot: EditorSnapshot, actionName: String) {
        let current = captureSnapshot()
        isApplyingUndo = true
        defer { isApplyingUndo = false }

        editorUndoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(current, actionName: actionName)
        }
        editorUndoManager.setActionName(actionName)

        autocompleteController.dismiss()
        pendingControlUndoSnapshot = nil
        pendingTextViewUndoSnapshot = nil
        pendingSliderUndoSnapshot = nil
        if window?.firstResponder is NSTextView {
            window?.makeFirstResponder(tabBarContainer)
        }

        draft = snapshot.draft
        multiTracks = snapshot.multiTracks
        dirtyFields = snapshot.dirtyFields
        multiArtworkByTrackID = snapshot.multiArtworkByTrackID

        if isMultiEdit {
            populateMultiEditFields(tracks: multiTracks)
        } else {
            populateAllFields()
        }
        updateHeader()
        updateRatingAndFavorite()
        updateSortingPlaceholders()
        updateVisibleTabButtons()
        updateNavButtons()
        updateBottomBarVisibility()
    }

    @discardableResult
    private func performEditorUndo() -> Bool {
        guard editorUndoManager.canUndo else { return false }
        editorUndoManager.undo()
        return true
    }

    @discardableResult
    private func performEditorRedo() -> Bool {
        guard editorUndoManager.canRedo else { return false }
        editorUndoManager.redo()
        return true
    }

    private func observeEditingForUndo() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyControlDidBeginEditing(_:)),
            name: NSControl.textDidBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyControlDidEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidBeginEditing(_:)),
            name: NSText.didBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidChange(_:)),
            name: NSText.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(anyTextViewDidEndEditing(_:)),
            name: NSText.didEndEditingNotification,
            object: nil
        )
    }

    @objc private func anyTextViewDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView, tv === commentsTextView else { return }
        updateCommentsHeight()
    }

    private func updateCommentsHeight() {
        guard let layoutManager = commentsTextView.layoutManager,
              let textContainer = commentsTextView.textContainer,
              let commentsHeightConstraint else { return }
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let inset = commentsTextView.textContainerInset
        let contentHeight = ceil(usedRect.height + inset.height * 2 + 2)
        let clamped = min(110, max(22, contentHeight))
        if abs(commentsHeightConstraint.constant - clamped) > 0.5 {
            commentsHeightConstraint.constant = clamped
        }
        let needsScroll = contentHeight > 110
        if commentsScrollView?.hasVerticalScroller != needsScroll {
            commentsScrollView?.hasVerticalScroller = needsScroll
        }
    }

    @objc private func anyControlDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        pendingControlUndoSnapshot = (ObjectIdentifier(control), captureSnapshot())
    }

    @objc private func anyControlDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let control = notification.object as? NSControl,
              control.window === window else { return }
        syncFieldToDraft(control)
        if let pending = pendingControlUndoSnapshot, pending.fieldID == ObjectIdentifier(control) {
            let current = captureSnapshot()
            if Self.hasUndoableDifference(from: pending.snapshot, to: current) {
                recordUndo("Edit Metadata", from: pending.snapshot)
            }
            pendingControlUndoSnapshot = nil
        }
    }

    @objc private func anyTextViewDidBeginEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        pendingTextViewUndoSnapshot = (ObjectIdentifier(tv), captureSnapshot())
    }

    @objc private func anyTextViewDidEndEditing(_ notification: Notification) {
        guard !isApplyingUndo,
              let tv = notification.object as? NSTextView,
              tv === commentsTextView || tv === lyricsTextView else { return }
        commitTextViewsToDraft()
        if let pending = pendingTextViewUndoSnapshot, pending.viewID == ObjectIdentifier(tv) {
            let current = captureSnapshot()
            if Self.hasUndoableDifference(from: pending.snapshot, to: current) {
                recordUndo(tv === lyricsTextView ? "Edit Lyrics" : "Edit Comments", from: pending.snapshot)
            }
            pendingTextViewUndoSnapshot = nil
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

// MARK: - Helpers

@MainActor
private func makeMetadataReadOnlyLabel(wraps: Bool = false) -> NSTextField {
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

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ClickToDeselectView: NSView {
    var onClickOutside: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClickOutside?()
        super.mouseDown(with: event)
    }
}

/// Draws a mathematically true circular fill behind the favorite symbol.
private final class CircleFavoriteButton: NSButton {
    var circleFillColor: NSColor = NSColor.white.withAlphaComponent(0.08) {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        if side > 0 {
            let circleRect = NSRect(
                x: (bounds.width - side) * 0.5,
                y: (bounds.height - side) * 0.5,
                width: side,
                height: side
            )
            circleFillColor.setFill()
            NSBezierPath(ovalIn: circleRect).fill()
        }
        super.draw(dirtyRect)
    }
}

/// Bottom-bar icon button that renders via an internal `NSImageView` (supporting SF Symbol `.appear`
/// transitions like MediaRail pinned icons), reports hover states, and forwards right-click context actions.
/// The bottom bar's buttons all share one square, so their glyphs line up on one centre line.
private enum MetadataEditorMetrics {
    static let actionButton = NSSize(width: 28, height: 28)
}

private final class HoverActionButton: NSButton {
    var hoverText = ""
    var onHoverChanged: ((Bool) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    private(set) var isHovered = false
    private let glyphView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var transitionGeneration = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glyphView.translatesAutoresizingMaskIntoConstraints = false
        glyphView.imageAlignment = .alignCenter
        glyphView.imageScaling = .scaleProportionallyDown
        addSubview(glyphView)
        NSLayoutConstraint.activate([
            glyphView.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyphView.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyphView.widthAnchor.constraint(equalTo: widthAnchor),
            glyphView.heightAnchor.constraint(equalTo: heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    var symbolImage: NSImage? {
        didSet { glyphView.image = symbolImage }
    }

    var glyphTintColor: NSColor? = .secondaryLabelColor {
        didSet { glyphView.contentTintColor = glyphTintColor }
    }

    override var isEnabled: Bool {
        didSet { glyphView.alphaValue = isEnabled ? 1.0 : 0.45 }
    }

    func playAppear() {
        transitionGeneration += 1
        let gen = transitionGeneration
        alphaValue = 1
        glyphView.alphaValue = isEnabled ? 1.0 : 0.45
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
            glyphView.addSymbolEffect(.disappear, options: .default, animated: false)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                self.glyphView.addSymbolEffect(.appear)
            }
        } else {
            alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                animator().alphaValue = 1
            }
        }
    }

    func playDisappear(completion: @escaping () -> Void) {
        transitionGeneration += 1
        let gen = transitionGeneration
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
            glyphView.addSymbolEffect(.disappear)
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                animator().alphaValue = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            completion()
        }
    }

    func cancelVisibilityTransition() {
        transitionGeneration += 1
        alphaValue = 1
        if #available(macOS 14, *) {
            glyphView.removeAllSymbolEffects()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHoverChanged?(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick {
            onRightClick(event)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}

/// Action button wrapper that calmly reveals a contextual hint label beside the icon after a brief hover dwell.
private final class SlidingHintActionControl: NSView {
    let button = HoverActionButton()
    var onDefaultTint: (() -> NSColor)?
    var isDisappearing = false

    private let hintClipView = NSView()
    private let hintLabel = NSTextField(labelWithString: "")
    private var hintWidthConstraint: NSLayoutConstraint!
    private var isHovered = false
    private var isHintExpanded = false
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var currentHintText: String

    init(hoverText: String) {
        self.currentHintText = hoverText
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        button.hoverText = hoverText
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)

        hintClipView.translatesAutoresizingMaskIntoConstraints = false
        hintClipView.wantsLayer = true
        hintClipView.layer?.masksToBounds = true
        hintClipView.alphaValue = 0

        hintLabel.stringValue = hoverText
        hintLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byClipping
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintClipView.addSubview(hintLabel)

        addSubview(button)
        addSubview(hintClipView)

        hintWidthConstraint = hintClipView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),

            hintClipView.leadingAnchor.constraint(equalTo: button.trailingAnchor),
            hintClipView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hintClipView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            hintClipView.heightAnchor.constraint(equalTo: button.heightAnchor),
            hintWidthConstraint,

            hintLabel.leadingAnchor.constraint(equalTo: hintClipView.leadingAnchor, constant: 4),
            hintLabel.centerYAnchor.constraint(equalTo: hintClipView.centerYAnchor),
        ])

        button.onHoverChanged = { [weak self] hovering in
            self?.setHovered(hovering)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setHoverText(_ text: String) {
        currentHintText = text
        button.hoverText = text
        hintLabel.stringValue = text
        if isHintExpanded {
            animateHintWidth(to: targetExpandedWidth(), duration: 0.24)
        }
    }

    func collapseHintImmediately() {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        isHovered = false
        isHintExpanded = false
        button.glyphTintColor = onDefaultTint?() ?? .secondaryLabelColor
        hintWidthConstraint.constant = 0
        hintClipView.alphaValue = 0
    }

    private func targetExpandedWidth() -> CGFloat {
        guard !currentHintText.isEmpty else { return 0 }
        return ceil(hintLabel.intrinsicContentSize.width) + 10
    }

    private func setHovered(_ hovering: Bool) {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        isHovered = hovering
        button.glyphTintColor = hovering ? .labelColor : (onDefaultTint?() ?? .secondaryLabelColor)

        if hovering {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isHovered else { return }
                self.isHintExpanded = true
                self.animateHintWidth(to: self.targetExpandedWidth(), alpha: 1, duration: 0.28)
            }
            hoverDwellWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
        } else {
            isHintExpanded = false
            animateHintWidth(to: 0, alpha: 0, duration: 0.20)
        }
    }

    private func animateHintWidth(to width: CGFloat, alpha: CGFloat? = nil, duration: CFTimeInterval = 0.28) {
        hintWidthConstraint.constant = width
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            ctx.allowsImplicitAnimation = true
            self.superview?.layoutSubtreeIfNeeded()
            if let alpha {
                self.hintClipView.animator().alphaValue = alpha
            }
        }
    }
}

/// Interactive top-header artwork thumbnail: single-click highlights with an outer-to-inner accent frame,
/// Backspace removes artwork, and double-click opens an image file picker.
private final class HeaderArtworkControl: NSView {
    let imageView = NSImageView()
    var onDoubleClick: (() -> Void)?
    var onDeleteArtwork: (() -> Void)?

    private let selectionBorderView = NSView()
    private var isSelected = false {
        didSet {
            if isSelected != oldValue {
                ArtworkDropContainer.animateSelectionBorder(selectionBorderView, selected: isSelected)
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 10
        selectionBorderView.layer?.borderWidth = 2.5
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),

            selectionBorderView.topAnchor.constraint(equalTo: topAnchor, constant: -3),
            selectionBorderView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 3),
            selectionBorderView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -3),
            selectionBorderView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 3),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        isSelected = false
        return super.resignFirstResponder()
    }

    func setImage(_ image: NSImage?, animated: Bool = false) {
        if animated && imageView.image !== image && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            imageView.layer?.add(fade, forKey: "headerArtworkFade")
        }
        imageView.image = image
    }

    func clearSelection() {
        isSelected = false
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isSelected = true
        if event.clickCount >= 2 {
            onDoubleClick?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if isSelected && (event.keyCode == 51 || event.keyCode == 117) {
            onDeleteArtwork?()
            return
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected { onDeleteArtwork?() }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected { onDeleteArtwork?() }
    }
}

/// NSWindow subclass forwarding Cmd+Z / Cmd+Shift+Z and Edit menu Undo/Redo actions cleanly to Get Info's UndoManager.
private final class MetadataEditorWindow: NSWindow {
    var onUndo: (() -> Bool)?
    var onRedo: (() -> Bool)?
    var canUndoExternal: (() -> Bool)?
    var canRedoExternal: (() -> Bool)?
    var undoTitleExternal: (() -> String)?
    var redoTitleExternal: (() -> String)?
    var onPreviousTrack: (() -> Bool)?
    var onNextTrack: (() -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command && !(firstResponder is NSTextView) {
                if event.keyCode == 123 {
                    _ = onPreviousTrack?()
                    return true
                } else if event.keyCode == 124 {
                    _ = onNextTrack?()
                    return true
                }
            }
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                if flags == .command {
                    if let tv = firstResponder as? NSTextView, tv.undoManager?.canUndo == true {
                        return super.performKeyEquivalent(with: event)
                    }
                    if onUndo?() == true { return true }
                } else if flags == [.command, .shift] {
                    if let tv = firstResponder as? NSTextView, tv.undoManager?.canRedo == true {
                        return super.performKeyEquivalent(with: event)
                    }
                    if onRedo?() == true { return true }
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc func undo(_ sender: Any?) {
        _ = onUndo?()
    }

    @objc func redo(_ sender: Any?) {
        _ = onRedo?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) {
            let enabled = canUndoExternal?() ?? false
            if let menuItem = item as? NSMenuItem {
                let name = undoTitleExternal?() ?? ""
                menuItem.title = name.isEmpty ? "Undo" : "Undo \(name)"
            }
            return enabled
        }
        if item.action == #selector(redo(_:)) {
            let enabled = canRedoExternal?() ?? false
            if let menuItem = item as? NSMenuItem {
                let name = redoTitleExternal?() ?? ""
                menuItem.title = name.isEmpty ? "Redo" : "Redo \(name)"
            }
            return enabled
        }
        return super.validateUserInterfaceItem(item)
    }
}

/// Multi-line comments container backed by a real non-interactive `NSTextField` bezel so its fill,
/// vibrancy, corner radius, and border match every single-line text field in the Details tab pixel-for-pixel.
private final class MetadataCommentsBoxView: NSView {
    private final class BackdropTextField: NSTextField {
        override var acceptsFirstResponder: Bool { false }
        override var canBecomeKeyView: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let backdropField = BackdropTextField()
    var onLayoutChanged: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backdropField.isEditable = true
        backdropField.isSelectable = false
        backdropField.isBezeled = true
        backdropField.bezelStyle = .squareBezel
        backdropField.drawsBackground = true
        backdropField.focusRingType = .none
        backdropField.refusesFirstResponder = true
        backdropField.stringValue = ""
        backdropField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropField)

        NSLayoutConstraint.activate([
            backdropField.topAnchor.constraint(equalTo: topAnchor),
            backdropField.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdropField.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropField.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layout() {
        super.layout()
        onLayoutChanged?()
    }

    func embed(_ scrollView: NSScrollView) {
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
        ])
    }
}

/// Interactive 5-star rating control: smaller filled stars with subtle opacity when unset, full opacity when set,
/// supporting both single-click toggling and continuous click-and-drag across stars.
private final class StarRatingControl: NSView {
    var rating: Int = 0 {
        didSet {
            let clamped = max(0, min(5, rating))
            if rating != clamped { rating = clamped; return }
            updateStars()
        }
    }
    /// Called once when the interaction completes (`mouseUp`) with `(newRating, initialRatingBeforeDrag)`.
    var onChange: ((Int, Int) -> Void)?

    private var starViews: [NSImageView] = []
    private let starWidth: CGFloat = 14
    private let starSpacing: CGFloat = 2
    private var dragInitialRating: Int = 0
    private var dragChangedDuringMove = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = starSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        let filledImg: NSImage?
        if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            filledImg = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Star")?.withSymbolConfiguration(cfg)
        } else {
            filledImg = nil
        }

        for _ in 1...5 {
            let iv = NSImageView()
            iv.image = filledImg
            iv.imageAlignment = .alignCenter
            iv.imageScaling = .scaleNone
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iv.widthAnchor.constraint(equalToConstant: starWidth),
                iv.heightAnchor.constraint(equalToConstant: 16),
            ])
            starViews.append(iv)
            stack.addArrangedSubview(iv)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: starWidth * 5 + starSpacing * 4 + 4),
            heightAnchor.constraint(equalToConstant: 18),
        ])
        updateStars()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func updateStars() {
        for (idx, iv) in starViews.enumerated() {
            let active = (idx + 1) <= rating
            iv.contentTintColor = .labelColor
            iv.alphaValue = active ? 1.0 : 0.22
        }
    }

    private func ratingAt(pointInWindow: NSPoint) -> Int {
        let local = convert(pointInWindow, from: nil)
        if local.x <= 2 { return 0 }
        let stride = starWidth + starSpacing
        let idx = Int((local.x / stride).rounded(.down)) + 1
        return max(0, min(5, idx))
    }

    override func mouseDown(with event: NSEvent) {
        dragInitialRating = rating
        dragChangedDuringMove = false
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if hit != rating {
            rating = hit
            dragChangedDuringMove = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if hit != rating {
            rating = hit
            dragChangedDuringMove = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if !dragChangedDuringMove && hit > 0 && hit == dragInitialRating {
            rating = 0
        }
        onChange?(rating, dragInitialRating)
    }
}

/// Hosts the Apple Music-style Artwork tab: centered Album Artwork by default, smoothly sliding left to open
/// the vertical divider and Other Artwork drawer when multiple artworks exist or an image is dragged to the right side.
private final class ArtworkTabHostView: NSView {
    let primaryDropBox = ArtworkDropContainer()

    var onDropArtwork: ((Data, Bool) -> Void)?
    var onSelectArtworkIndex: ((Int) -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onReturnToTabBar: (() -> Void)?
    var onDoubleClickPrimary: (() -> Void)?

    private let primaryContainer = NSView()
    private let albumHeaderLabel = NSTextField(labelWithString: "Album Artwork")
    private let dividerView = NSView()
    private let otherPanelContainer = NSView()
    private let otherHeaderLabel = NSTextField(labelWithString: "Other Artwork")
    private let otherScrollView = NSScrollView()
    private let otherStack = NSStackView()
    private let otherDragHighlightRing = NSView()

    private var otherWidthConstraint: NSLayoutConstraint!
    private var dividerWidthConstraint: NSLayoutConstraint!
    private var primaryCenterYConstraint: NSLayoutConstraint!
    private var dropHeightMaxConstraint: NSLayoutConstraint!
    private var thumbViews: [OtherArtworkThumbView] = []
    private var artworkCount = 0
    private var isMultiEdit = false
    private var selectedIndex = 0
    private var isDragPreviewRight = false
    private var isSplitOpen = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .tiff, .png])

        primaryContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(primaryContainer)

        albumHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        albumHeaderLabel.textColor = .labelColor
        albumHeaderLabel.alphaValue = 0
        albumHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        primaryContainer.addSubview(albumHeaderLabel)

        primaryDropBox.translatesAutoresizingMaskIntoConstraints = false
        primaryDropBox.onDeleteArtwork = { [weak self] in
            self?.onSelectArtworkIndex?(0)
            self?.onDeleteSelected?()
        }
        primaryDropBox.onReturnToTabBar = { [weak self] in
            self?.onReturnToTabBar?()
        }
        primaryDropBox.onSelectedChanged = { [weak self] selected in
            guard let self, selected else { return }
            self.selectedIndex = 0
            self.onSelectArtworkIndex?(0)
            self.updateThumbSelectionStates(selectedIndex: 0)
        }
        primaryDropBox.onDoubleClick = { [weak self] in
            self?.onDoubleClickPrimary?()
        }
        primaryContainer.addSubview(primaryDropBox)

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.separatorColor.cgColor
        dividerView.alphaValue = 0
        addSubview(dividerView)

        otherPanelContainer.translatesAutoresizingMaskIntoConstraints = false
        otherPanelContainer.wantsLayer = true
        otherPanelContainer.layer?.masksToBounds = false
        otherPanelContainer.alphaValue = 0
        addSubview(otherPanelContainer)

        otherHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        otherHeaderLabel.textColor = .labelColor
        otherHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        otherPanelContainer.addSubview(otherHeaderLabel)

        otherScrollView.borderType = .noBorder
        otherScrollView.drawsBackground = false
        otherScrollView.hasVerticalScroller = true
        otherScrollView.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        otherStack.orientation = .vertical
        otherStack.alignment = .centerX
        otherStack.spacing = 12
        otherStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(otherStack)
        otherScrollView.documentView = docView
        otherPanelContainer.addSubview(otherScrollView)

        otherDragHighlightRing.translatesAutoresizingMaskIntoConstraints = false
        otherDragHighlightRing.wantsLayer = true
        otherDragHighlightRing.alphaValue = 0
        otherDragHighlightRing.layer?.cornerRadius = 10
        otherDragHighlightRing.layer?.borderWidth = 2.5
        otherDragHighlightRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        otherDragHighlightRing.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        otherPanelContainer.addSubview(otherDragHighlightRing)

        dividerWidthConstraint = dividerView.widthAnchor.constraint(equalToConstant: 0)
        otherWidthConstraint = otherPanelContainer.widthAnchor.constraint(equalToConstant: 0)

        let dropWidthMax = primaryDropBox.widthAnchor.constraint(lessThanOrEqualTo: primaryContainer.widthAnchor, constant: -16)
        dropHeightMaxConstraint = primaryDropBox.heightAnchor.constraint(lessThanOrEqualTo: primaryContainer.heightAnchor, constant: -26)
        primaryCenterYConstraint = primaryDropBox.centerYAnchor.constraint(equalTo: primaryContainer.centerYAnchor, constant: 6)
        let dropPref = primaryDropBox.widthAnchor.constraint(equalToConstant: ArtworkDropContainer.boxSide)
        dropPref.priority = .defaultHigh

        NSLayoutConstraint.activate([
            primaryContainer.topAnchor.constraint(equalTo: topAnchor),
            primaryContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            primaryContainer.leadingAnchor.constraint(equalTo: leadingAnchor),

            dividerView.leadingAnchor.constraint(equalTo: primaryContainer.trailingAnchor, constant: 6),
            dividerView.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            dividerWidthConstraint,

            otherPanelContainer.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: 6),
            otherPanelContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            otherPanelContainer.topAnchor.constraint(equalTo: topAnchor),
            otherPanelContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            otherWidthConstraint,

            albumHeaderLabel.topAnchor.constraint(equalTo: primaryContainer.topAnchor, constant: 2),
            albumHeaderLabel.leadingAnchor.constraint(equalTo: primaryDropBox.leadingAnchor, constant: 6),

            primaryDropBox.centerXAnchor.constraint(equalTo: primaryContainer.centerXAnchor),
            primaryCenterYConstraint,
            primaryDropBox.widthAnchor.constraint(equalTo: primaryDropBox.heightAnchor),
            primaryDropBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            dropWidthMax,
            dropHeightMaxConstraint,
            dropPref,

            otherHeaderLabel.topAnchor.constraint(equalTo: otherPanelContainer.topAnchor, constant: 4),
            otherHeaderLabel.leadingAnchor.constraint(equalTo: otherPanelContainer.leadingAnchor, constant: 8),

            otherScrollView.topAnchor.constraint(equalTo: otherHeaderLabel.bottomAnchor, constant: 8),
            otherScrollView.bottomAnchor.constraint(equalTo: otherPanelContainer.bottomAnchor, constant: -8),
            otherScrollView.leadingAnchor.constraint(equalTo: otherPanelContainer.leadingAnchor),
            otherScrollView.trailingAnchor.constraint(equalTo: otherPanelContainer.trailingAnchor),

            docView.topAnchor.constraint(equalTo: otherScrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: otherScrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: otherScrollView.contentView.trailingAnchor),
            docView.widthAnchor.constraint(equalTo: otherScrollView.contentView.widthAnchor),

            otherStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 6),
            otherStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -6),
            otherStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 6),
            otherStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -6),

            otherDragHighlightRing.topAnchor.constraint(equalTo: otherScrollView.topAnchor),
            otherDragHighlightRing.bottomAnchor.constraint(equalTo: otherScrollView.bottomAnchor),
            otherDragHighlightRing.leadingAnchor.constraint(equalTo: otherScrollView.leadingAnchor, constant: 6),
            otherDragHighlightRing.trailingAnchor.constraint(equalTo: otherScrollView.trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func configure(artworks: [NSImage], selectedIndex: Int, isMultiEdit: Bool) {
        self.artworkCount = artworks.count
        self.isMultiEdit = isMultiEdit
        self.selectedIndex = selectedIndex

        for view in otherStack.arrangedSubviews {
            otherStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        thumbViews.removeAll()

        if artworks.count > 1 && !isMultiEdit {
            for idx in 1..<artworks.count {
                let thumb = OtherArtworkThumbView(image: artworks[idx], index: idx)
                thumb.onSelect = { [weak self] chosen in
                    guard let self else { return }
                    self.selectedIndex = chosen
                    self.primaryDropBox.clearSelection()
                    self.updateThumbSelectionStates(selectedIndex: chosen)
                    self.onSelectArtworkIndex?(chosen)
                }
                thumb.onDelete = { [weak self] chosen in
                    guard let self else { return }
                    self.onSelectArtworkIndex?(chosen)
                    self.onDeleteSelected?()
                }
                thumb.onReturnToTabBar = { [weak self] in
                    self?.onReturnToTabBar?()
                }
                thumbViews.append(thumb)
                otherStack.addArrangedSubview(thumb)
            }
        }
        updateThumbSelectionStates(selectedIndex: selectedIndex)
        updateSplitState(animated: window != nil)
    }

    func focusPrimaryArtwork() {
        clearOtherThumbSelections()
        primaryDropBox.selectArtwork()
        onSelectArtworkIndex?(0)
    }

    func clearSelection() {
        primaryDropBox.clearSelection()
        clearOtherThumbSelections()
    }

    private func clearOtherThumbSelections() {
        for thumb in thumbViews {
            thumb.setSelected(false, makeResponder: false)
        }
    }

    private func updateThumbSelectionStates(selectedIndex: Int) {
        for thumb in thumbViews {
            let match = (thumb.artworkIndex == selectedIndex)
            thumb.setSelected(match, makeResponder: match)
        }
        if selectedIndex != 0 {
            primaryDropBox.clearSelection()
        }
    }

    private func updateSplitState(animated: Bool) {
        let shouldOpen = !isMultiEdit && (artworkCount > 1 || (isDragPreviewRight && artworkCount >= 1))
        guard shouldOpen != isSplitOpen || !animated else { return }
        isSplitOpen = shouldOpen

        dividerWidthConstraint.constant = shouldOpen ? 1 : 0
        otherWidthConstraint.constant = shouldOpen ? 168 : 0

        let applyAlpha = {
            self.albumHeaderLabel.alphaValue = shouldOpen ? 1 : 0
            self.dividerView.alphaValue = shouldOpen ? 1 : 0
            self.otherPanelContainer.alphaValue = shouldOpen ? 1 : 0
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                ctx.allowsImplicitAnimation = true
                self.albumHeaderLabel.animator().alphaValue = shouldOpen ? 1 : 0
                self.dividerView.animator().alphaValue = shouldOpen ? 1 : 0
                self.otherPanelContainer.animator().alphaValue = shouldOpen ? 1 : 0
                self.layoutSubtreeIfNeeded()
            }
        } else {
            applyAlpha()
            layoutSubtreeIfNeeded()
        }
    }

    private func setOtherHighlight(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            otherDragHighlightRing.animator().alphaValue = highlighted ? 1 : 0
        }
    }

    private func isRightOtherArtworkZone(draggingInfo: NSDraggingInfo) -> Bool {
        guard artworkCount >= 1 && !isMultiEdit else { return false }
        let localX = convert(draggingInfo.draggingLocation, from: nil).x
        if artworkCount > 1 {
            return localX >= dividerView.frame.minX
        }
        // Single artwork: keep hysteresis thresholds strictly tied to bounds.width so
        // animating dividerView.frame.minX (~2/3 width) never flips the zone under a still cursor.
        let enterThreshold = bounds.width * 0.58
        let exitThreshold = bounds.width * 0.48
        return localX >= (isDragPreviewRight ? exitThreshold : enterThreshold)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ArtworkDropContainer.acceptsDrag(sender) else { return [] }
        updateDragZone(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ArtworkDropContainer.acceptsDrag(sender) else { return [] }
        updateDragZone(for: sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let addAsOther = isRightOtherArtworkZone(draggingInfo: sender)
        primaryDropBox.setDropHighlighted(false)
        setOtherHighlight(false)
        isDragPreviewRight = false
        updateSplitState(animated: true)
        guard let data = ArtworkDropContainer.droppedImageData(from: sender.draggingPasteboard) else { return false }
        onDropArtwork?(data, addAsOther)
        return true
    }

    private func updateDragZone(for sender: NSDraggingInfo) {
        let rightZone = isRightOtherArtworkZone(draggingInfo: sender)
        if rightZone != isDragPreviewRight {
            isDragPreviewRight = rightZone
            updateSplitState(animated: true)
        }
        primaryDropBox.setDropHighlighted(!rightZone)
        setOtherHighlight(rightZone)
    }
}

/// Selectable thumbnail card inside the Other Artwork column with the same outer-to-inner selection border and Delete support.
private final class OtherArtworkThumbView: NSView {
    let artworkIndex: Int
    var onSelect: ((Int) -> Void)?
    var onDelete: ((Int) -> Void)?
    var onReturnToTabBar: (() -> Void)?

    private let imageView = NSImageView()
    private let selectionBorderView = NSView()
    private var isSelected = false {
        didSet {
            if isSelected != oldValue {
                ArtworkDropContainer.animateSelectionBorder(selectionBorderView, selected: isSelected)
            }
        }
    }

    init(image: NSImage, index: Int) {
        self.artworkIndex = index
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = false

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 8
        selectionBorderView.layer?.borderWidth = 3.0
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 120),
            heightAnchor.constraint(equalToConstant: 120),

            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            selectionBorderView.topAnchor.constraint(equalTo: topAnchor),
            selectionBorderView.bottomAnchor.constraint(equalTo: bottomAnchor),
            selectionBorderView.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionBorderView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }

    func setSelected(_ selected: Bool, makeResponder: Bool) {
        isSelected = selected
        if makeResponder {
            window?.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onSelect?(artworkIndex)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:
            if isSelected {
                onDelete?(artworkIndex)
                return
            }
        case 126: // Up arrow returns to section tabs
            onReturnToTabBar?()
            return
        default:
            break
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected { onDelete?(artworkIndex) }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected { onDelete?(artworkIndex) }
    }
}

/// Fixed square artwork well supporting smooth outer-to-inner frame-only selection + Backspace deletion,
/// and centering smaller images at native size.
private final class ArtworkDropContainer: NSView {
    static let boxSide: CGFloat = 430

    let imageView = NSImageView()
    var onDeleteArtwork: (() -> Void)?
    var onReturnToTabBar: (() -> Void)?
    var onSelectedChanged: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?

    private let selectionBorderView = NSView()
    private let dragHighlightRing = NSView()
    private var imageWidthConstraint: NSLayoutConstraint!
    private var imageHeightConstraint: NSLayoutConstraint!
    private var lastImage: NSImage?
    private var lastIsPlaceholder = true
    private var isSelected = false { didSet { if isSelected != oldValue { animateSelectionRing(selected: isSelected) } } }

    override var acceptsFirstResponder: Bool { !lastIsPlaceholder && lastImage != nil }

    func selectArtwork() {
        guard !lastIsPlaceholder && lastImage != nil else { return }
        window?.makeFirstResponder(self)
        isSelected = true
        onSelectedChanged?(true)
    }

    override func resignFirstResponder() -> Bool {
        if !(window?.firstResponder is OtherArtworkThumbView) {
            isSelected = false
        }
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            if !lastIsPlaceholder && lastImage != nil {
                window?.makeFirstResponder(self)
                isSelected = true
                onSelectedChanged?(true)
            }
            onDoubleClick?()
            return
        }
        guard !lastIsPlaceholder && lastImage != nil else {
            isSelected = false
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        isSelected = true
        onSelectedChanged?(true)
    }

    override func keyDown(with event: NSEvent) {
        if isSelected && !lastIsPlaceholder && (event.keyCode == 51 || event.keyCode == 117) {
            onDeleteArtwork?()
            return
        }
        if event.keyCode == 126 { // Up arrow returns to section tabs
            onReturnToTabBar?()
            return
        }
        super.keyDown(with: event)
    }

    override func deleteBackward(_ sender: Any?) {
        if isSelected && !lastIsPlaceholder {
            onDeleteArtwork?()
        }
    }

    override func deleteForward(_ sender: Any?) {
        if isSelected && !lastIsPlaceholder {
            onDeleteArtwork?()
        }
    }

    func setImage(_ image: NSImage?, animated: Bool = false) {
        if animated && imageView.image !== image && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            imageView.layer?.add(fade, forKey: "headerArtworkFade")
        }
        imageView.image = image
    }

    func clearSelection() {
        isSelected = false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageAlignment = .alignCenter
        imageView.imageScaling = .scaleProportionallyDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        imageWidthConstraint = imageView.widthAnchor.constraint(equalToConstant: Self.boxSide - 8)
        imageHeightConstraint = imageView.heightAnchor.constraint(equalToConstant: Self.boxSide - 8)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageWidthConstraint,
            imageHeightConstraint,
        ])

        // Border-only animated selection ring surrounding the artwork (outer -> inner settle on click).
        selectionBorderView.translatesAutoresizingMaskIntoConstraints = false
        selectionBorderView.wantsLayer = true
        selectionBorderView.alphaValue = 0
        selectionBorderView.layer?.cornerRadius = 10
        selectionBorderView.layer?.borderWidth = 3.0
        selectionBorderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        selectionBorderView.layer?.backgroundColor = nil
        addSubview(selectionBorderView)
        NSLayoutConstraint.activate([
            selectionBorderView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor, constant: -4),
            selectionBorderView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 4),
            selectionBorderView.topAnchor.constraint(equalTo: imageView.topAnchor, constant: -4),
            selectionBorderView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 4),
        ])

        dragHighlightRing.translatesAutoresizingMaskIntoConstraints = false
        dragHighlightRing.wantsLayer = true
        dragHighlightRing.alphaValue = 0
        dragHighlightRing.layer?.cornerRadius = 10
        dragHighlightRing.layer?.borderWidth = 2.5
        dragHighlightRing.layer?.borderColor = NSColor.controlAccentColor.cgColor
        dragHighlightRing.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        addSubview(dragHighlightRing)
        NSLayoutConstraint.activate([
            dragHighlightRing.topAnchor.constraint(equalTo: topAnchor),
            dragHighlightRing.bottomAnchor.constraint(equalTo: bottomAnchor),
            dragHighlightRing.leadingAnchor.constraint(equalTo: leadingAnchor),
            dragHighlightRing.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setImage(_ image: NSImage?, isPlaceholder: Bool, animated: Bool = false) {
        let changed = (lastIsPlaceholder != isPlaceholder) || (lastImage !== image)
        lastImage = image
        lastIsPlaceholder = isPlaceholder
        if isPlaceholder || image == nil {
            isSelected = false
        }
        if animated && changed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            layer?.add(fade, forKey: "dropArtworkCrossfade")
        }
        imageView.layer?.backgroundColor = isPlaceholder ? NSColor.quaternaryLabelColor.cgColor : NSColor.clear.cgColor
        imageView.image = image
        updateImageConstraints()
    }

    override func layout() {
        super.layout()
        updateImageConstraints()
    }

    private func updateImageConstraints() {
        let rawSide = min(bounds.width, bounds.height) > 0 ? min(bounds.width, bounds.height) : Self.boxSide
        let containerSide = max(40, rawSide - 8)
        guard let image = lastImage, !lastIsPlaceholder else {
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = containerSide
            imageHeightConstraint.constant = containerSide
            return
        }
        let naturalSize = Self.naturalPointSize(of: image)
        if naturalSize.width > 0, naturalSize.height > 0,
           naturalSize.width < containerSide, naturalSize.height < containerSide {
            imageView.imageScaling = .scaleNone
            imageWidthConstraint.constant = naturalSize.width
            imageHeightConstraint.constant = naturalSize.height
        } else if naturalSize.width > 0, naturalSize.height > 0 {
            let scale = min(containerSide / naturalSize.width, containerSide / naturalSize.height)
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = (naturalSize.width * scale).rounded()
            imageHeightConstraint.constant = (naturalSize.height * scale).rounded()
        } else {
            imageView.imageScaling = .scaleProportionallyDown
            imageWidthConstraint.constant = containerSide
            imageHeightConstraint.constant = containerSide
        }
    }

    private static func naturalPointSize(of image: NSImage) -> NSSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return NSSize(width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))
        }
        return image.size
    }

    private func animateSelectionRing(selected: Bool) {
        layoutSubtreeIfNeeded()
        Self.animateSelectionBorder(selectionBorderView, selected: selected)
    }

    static func animateSelectionBorder(_ borderView: NSView, selected: Bool) {
        borderView.layoutSubtreeIfNeeded()
        borderView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        guard let layer = borderView.layer else { return }
        layer.removeAllAnimations()
        if selected {
            let bounds = borderView.bounds
            let cx = bounds.midX
            let cy = bounds.midY
            var outerTransform = CATransform3DMakeTranslation(cx, cy, 0)
            outerTransform = CATransform3DScale(outerTransform, 1.075, 1.075, 1)
            outerTransform = CATransform3DTranslate(outerTransform, -cx, -cy, 0)

            let timing = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            let scaleAnim = CABasicAnimation(keyPath: "transform")
            scaleAnim.fromValue = NSValue(caTransform3D: outerTransform)
            scaleAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            scaleAnim.duration = 0.26
            scaleAnim.timingFunction = timing

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.0
            fadeAnim.toValue = 1.0
            fadeAnim.duration = 0.22
            fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

            borderView.alphaValue = 1
            layer.transform = CATransform3DIdentity
            layer.add(scaleAnim, forKey: "outerToInnerBorder")
            layer.add(fadeAnim, forKey: "borderFadeIn")
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                borderView.animator().alphaValue = 0
            }
        }
    }

    func setDropHighlighted(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dragHighlightRing.animator().alphaValue = highlighted ? 1 : 0
        }
    }

    static func droppedImageData(from pasteboard: NSPasteboard) -> Data? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                let ext = url.pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "bmp", "gif"].contains(ext),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
                if #available(macOS 11, *),
                   let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                   type.conforms(to: .image),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
            }
        }
        return pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
    }

    static func acceptsDrag(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                let ext = url.pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "bmp", "gif"].contains(ext) {
                    return true
                }
                if #available(macOS 11, *),
                   let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                   type.conforms(to: .image) {
                    return true
                }
            }
        }
        return pb.availableType(from: [.png, .tiff]) != nil
    }
}

/// Section tab bar without an outer capsule background, sliding a single highlight rectangle across text tabs
/// and handling Left/Right/Down arrow navigation.
private final class MetadataTabBarView: NSView {
    var onNavigate: ((Int) -> Void)?
    var onNavigateDown: (() -> Void)?
    private let highlightView = NSView()
    private weak var selectedButton: NSButton?
    private var isAnimatingPill = false

    var highlightLayer: CALayer? { highlightView.layer }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        highlightView.wantsLayer = true
        highlightView.layer?.cornerRadius = 7
        addSubview(highlightView)
        updateHighlightFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setButtons(_ buttons: [NSButton], stack: NSStackView) {
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
        ])
    }

    func selectTab(button: NSButton?, animated: Bool) {
        selectedButton = button
        guard let button else {
            highlightView.isHidden = true
            isAnimatingPill = false
            return
        }
        highlightView.isHidden = false
        layoutSubtreeIfNeeded()
        let targetFrame = convert(button.bounds, from: button)
        guard targetFrame.width > 0 else { return }
        if !animated || highlightView.frame.isEmpty {
            isAnimatingPill = false
            highlightView.frame = targetFrame
        } else {
            isAnimatingPill = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                highlightView.animator().frame = targetFrame
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAnimatingPill = false
                    if let currentButton = self.selectedButton, currentButton.window != nil {
                        let settledFrame = self.convert(currentButton.bounds, from: currentButton)
                        if settledFrame.width > 0 {
                            self.highlightView.frame = settledFrame
                        }
                    }
                }
            })
        }
    }

    override func layout() {
        super.layout()
        guard !isAnimatingPill else { return }
        if let button = selectedButton, button.window != nil {
            let targetFrame = convert(button.bounds, from: button)
            if targetFrame.width > 0 {
                highlightView.frame = targetFrame
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlightFill()
    }

    private func updateHighlightFill() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        highlightView.layer?.backgroundColor = (dark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.08)).cgColor
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: // Left arrow
            onNavigate?(-1)
        case 124: // Right arrow
            onNavigate?(1)
        case 125: // Down arrow
            onNavigateDown?()
        default:
            super.keyDown(with: event)
        }
    }
}

private final class DigitsOnlyFormatter: Formatter {
    override func string(for obj: Any?) -> String? {
        obj as? String
    }

    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        obj?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(_ partialString: String, newEditingString newString: AutoreleasingUnsafeMutablePointer<NSString?>?, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        partialString.allSatisfy(\.isASCII) && partialString.allSatisfy { $0.isNumber }
    }
}

/// Encodes an image to JPEG (max 600 px) and stores it in `artworkFolder` under its SHA-1 key, returning the key.
enum MetadataArtworkSaver {
    static func saveCustomArtwork(_ data: Data, into artworkFolder: URL) -> String? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }

        let jpegData = out as Data
        let digest = Insecure.SHA1.hash(data: jpegData)
        let key = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
        let fileURL = artworkFolder.appendingPathComponent("\(key).jpg")
        do {
            try jpegData.write(to: fileURL, options: .atomic)
            return key
        } catch {
            return nil
        }
    }
}

/// Provides native library-backed dropdown suggestions below Metadata Editor text fields.
@MainActor
private final class MetadataAutocompleteController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onTextChanged: ((NSTextField) -> Void)?
    var onCommit: ((NSTextField) -> Void)?

    private struct Registration {
        weak var field: NSTextField?
        let provider: () -> [String]
    }

    private var registrations: [ObjectIdentifier: Registration] = [:]
    private weak var activeField: NSTextField?
    private var matches: [String] = []
    private var lastTextByField: [ObjectIdentifier: String] = [:]
    private var isDeleting = false
    private let rowHeight: CGFloat = 22
    private let maxVisibleRows = 10
    private var panel: NSPanel?
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let cellID = NSUserInterfaceItemIdentifier("suggestionCell")

    func register(_ field: NSTextField, values: @escaping () -> [String]) {
        registrations[ObjectIdentifier(field)] = Registration(field: field, provider: values)
        field.delegate = self
    }

    func dismiss() {
        matches = []
        activeField = nil
        isDeleting = false
        if let panel, let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        panel?.orderOut(nil)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        if let field = obj.object as? NSTextField {
            lastTextByField[ObjectIdentifier(field)] = field.stringValue
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let fid = ObjectIdentifier(field)
        let prevText = lastTextByField[fid] ?? ""
        let currentText = field.stringValue
        let grew = currentText.count > prevText.count && !isDeleting
        isDeleting = false
        lastTextByField[fid] = currentText
        activeField = field
        updateSuggestions(for: field, allowInlineCompletion: grew)
        onTextChanged?(field)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === activeField {
            lastTextByField[ObjectIdentifier(field)] = nil
            dismiss()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.deleteBackward(_:))
            || commandSelector == #selector(NSResponder.deleteForward(_:))
            || commandSelector == #selector(NSResponder.deleteWordBackward(_:))
            || commandSelector == #selector(NSResponder.deleteWordForward(_:)) {
            isDeleting = true
            return false
        }
        guard let panel, panel.isVisible, !matches.isEmpty else { return false }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let next = min(matches.count - 1, max(0, tableView.selectedRow + 1))
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let prev = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
            tableView.scrollRowToVisible(prev)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
            commitSuggestion(at: row)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismiss()
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            dismiss()
            return false
        }
        return false
    }

    private func updateSuggestions(for field: NSTextField, allowInlineCompletion: Bool) {
        guard let reg = registrations[ObjectIdentifier(field)], let hostWindow = field.window else {
            dismiss()
            return
        }
        var rawTyped = field.stringValue
        let query = rawTyped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            dismiss()
            return
        }
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let candidates = reg.provider()
        var prefixMatches: [String] = []
        var containsMatches: [String] = []
        for item in candidates {
            let folded = item.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if folded.hasPrefix(foldedQuery) {
                prefixMatches.append(item)
            } else if folded.contains(foldedQuery) {
                containsMatches.append(item)
            }
        }

        // Inline auto-completion: append the remaining suffix highlighted when typing forward at the end.
        if allowInlineCompletion,
           let best = prefixMatches.first,
           best.count > rawTyped.count,
           let editor = field.currentEditor() as? NSTextView {
            let typedUTF16 = (rawTyped as NSString).length
            let sel = editor.selectedRange
            if sel.location + sel.length == typedUTF16,
               best.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .hasPrefix(rawTyped.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)) {
                field.stringValue = best
                lastTextByField[ObjectIdentifier(field)] = best
                let fullUTF16 = (best as NSString).length
                if fullUTF16 > typedUTF16 {
                    editor.selectedRange = NSRange(location: typedUTF16, length: fullUTF16 - typedUTF16)
                }
                rawTyped = best
            }
        }

        let combined = Array((prefixMatches + containsMatches).prefix(30))
        if combined.isEmpty {
            dismiss()
            return
        }
        matches = combined
        showPanel(under: field, in: hostWindow)
    }

    private func ensurePanel(appearance: NSAppearance?) {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating

            let glass = NSVisualEffectView()
            glass.material = .menu
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 6
            glass.layer?.masksToBounds = true
            glass.layer?.borderWidth = 0.5
            glass.layer?.borderColor = NSColor.separatorColor.cgColor

            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col"))
            col.resizingMask = .autoresizingMask
            tableView.addTableColumn(col)
            tableView.headerView = nil
            if #available(macOS 11, *) {
                tableView.style = .plain
            }
            tableView.backgroundColor = .clear
            tableView.rowHeight = rowHeight
            tableView.intercellSpacing = NSSize(width: 0, height: 0)
            tableView.selectionHighlightStyle = .regular
            tableView.focusRingType = .none
            tableView.dataSource = self
            tableView.delegate = self
            tableView.target = self
            tableView.action = #selector(rowClicked)

            scrollView.documentView = tableView
            scrollView.drawsBackground = false
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.borderType = .noBorder
            scrollView.translatesAutoresizingMaskIntoConstraints = false

            glass.addSubview(scrollView)
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: glass.topAnchor, constant: 2),
                scrollView.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -2),
                scrollView.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            ])
            p.contentView = glass
            panel = p
        }
        panel?.appearance = appearance
    }

    private func showPanel(under field: NSTextField, in hostWindow: NSWindow) {
        ensurePanel(appearance: hostWindow.effectiveAppearance)
        guard let panel else { return }

        tableView.reloadData()
        tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        tableView.scrollRowToVisible(0)

        let visibleCount = min(maxVisibleRows, matches.count)
        let height = CGFloat(visibleCount) * rowHeight + 4
        let rectInWindow = field.convert(field.bounds, to: nil)
        let screenRect = hostWindow.convertToScreen(rectInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var y = screenRect.minY - height - 2
        if y < screenFrame.minY + 8 {
            y = screenRect.maxY + 2
        }
        let width = max(140, screenRect.width)
        if let col = tableView.tableColumns.first {
            col.width = width
        }
        panel.setFrame(NSRect(x: screenRect.minX, y: y, width: width, height: height), display: true)
        if panel.parent !== hostWindow {
            panel.parent?.removeChildWindow(panel)
            hostWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    @objc private func rowClicked() {
        let clicked = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        commitSuggestion(at: clicked)
    }

    private func commitSuggestion(at index: Int) {
        guard matches.indices.contains(index), let field = activeField else {
            dismiss()
            return
        }
        let value = matches[index]
        lastTextByField[ObjectIdentifier(field)] = value
        field.stringValue = value
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectedRange = NSRange(location: value.count, length: 0)
        }
        dismiss()
        onCommit?(field)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard matches.indices.contains(row) else { return nil }
        let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = cellID
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(label)
            v.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
                label.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
            return v
        }()
        cell.textField?.stringValue = matches[row]
        return cell
    }
}
#endif
