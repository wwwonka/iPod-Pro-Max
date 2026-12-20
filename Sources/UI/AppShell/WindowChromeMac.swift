#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme
import SwiftCrossUI

/// macOS draws its own traffic lights; the player header belongs to the content.
let drawsWindowControls = false

extension View {
    /// - Parameter colorScheme: unused on macOS, where AppKit follows the system appearance.
    func windowChrome(colorScheme: Binding<ColorScheme>) -> some View {
        inspectWindow { MacChrome.shared.install(on: $0) }
    }
}

@MainActor func toggleSidebar() { MacChrome.shared.toggleSidebar() }
@MainActor func performWindowAction(_ action: WindowAction) {}

/// macOS draws its traffic lights itself.
struct WindowControls: View {
    var body: some View { EmptyView() }
}

/// See WindowChrome.swift. Empty and as wide as the title's clearance.
struct TitleClearance: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> ViewSize {
        ViewSize(titleClearance(sidebarWidth: MacChrome.shared.currentSidebarWidth), 0)
    }
}

/// Transparent window chrome with a stable player header over full-size content
/// and the native sidebar split view.
@MainActor
final class MacChrome: NSObject, NSSearchFieldDelegate {
    static let shared = MacChrome()

    weak var window: NSWindow?
    /// The window starts as a small square and grows when the launch is ready (`MacLaunchTransition`).
    /// `IPPM_NO_LAUNCH_PANEL=1` shows it at once, as before.
    static let launchPanelEnabled = ProcessInfo.processInfo.environment["IPPM_NO_LAUNCH_PANEL"] == nil
    var launch = PlayerHeaderRules.Launch()
    private var launchTimeoutTask: Task<Void, Never>?

    // MARK: Sidebar

    var sidebar = SidebarChromeState(defaultWidth: sidebarWidth)

    weak var sidebarAnchor: NSView?
    var onSidebarChange: ((Bool) -> Void)?
    var onSidebarWidth: ((Int) -> Void)?
    var onPersistSidebarWidth: ((Double) -> Void)?
    var sidebarRetry: DispatchWorkItem?
    weak var observedSidebarSplit: NSCustomSplitView?
    var splitDelegateProxy: SidebarSplitDelegateProxy?
    var sidebarFrameObserver: NSObjectProtocol?
    var benchStarted = false
    var isAnimatingSidebar = false
    var sidebarAnimationGeneration = 0
    weak var sidebarOutlineView: NSOutlineView?
    var containerMask: ContainerMask?

    var isSidebarVisible: Bool { sidebar.isOpen }
    var isSidebarAvailable: Bool { sidebar.isAvailable }
    var sidebarShown: Bool { sidebar.isShown }
    var persistedSidebarWidth: CGFloat { CGFloat(sidebar.persistedWidth) }
    var isSliding: Bool { false }
    var pinnedSidebarContentWidth: Double? { isAnimatingSidebar ? sidebar.persistedWidth : nil }
    /// What already lies left of the main view, for the title's clearance.
    var currentSidebarWidth: Double { mediaRailWidth }

    func nativeSplit() -> NSCustomSplitView? {
        func find(_ view: NSView) -> NSCustomSplitView? {
            if let split = view as? NSCustomSplitView { return split }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }

    // MARK: Player & Header

    let queueButton = ToolbarPlaybackButton()
    private var queueToken: ChangeObservation?
    let player = ToolbarPlayerMac(controller: AppModel.shared.playback)
    var playerHeader: PlayerHeaderMac?
    private var onBackAction: (() -> Void)?
    private lazy var frameBackdrop = ContentReflectionView(frame: .zero)
    private var headerContentObservation: NSKeyValueObservation?
    private var liveResizeObserver: NSObjectProtocol?

    deinit { if let liveResizeObserver { NotificationCenter.default.removeObserver(liveResizeObserver) } }

    var canStartSelectionPlayback: Bool { player.canPlaySelection }
    func startSelectionPlayback() { player.toggle() }
    @objc private func showPlayerQueue() { PlayerQueuePopover.shared.toggle(from: queueButton) }
    @objc private func navigateBack() { onBackAction?() }

    func setBackAction(_ action: (() -> Void)?, animated: Bool? = nil) {
        onBackAction = action
        let shouldShow = action != nil
        let changed = player.showsBackButton != shouldShow
        let shouldAnimate = animated ?? (playerHeader?.window != nil && !MacLaunchTransition.shared.isRunning)
        player.setShowsBackButton(shouldShow, animated: shouldAnimate)
        if changed { layoutPlayerHeader() }
    }

    /// Mounts the real `PlayerHeaderMac` (window controls, Back chevron, player, search) on an
    /// isolated test window connected to `model`, without global app lifecycle side effects.
    static func installHeaderForTesting(on window: NSWindow, model: AppModel) -> MacChrome {
        let chrome = MacChrome()
        chrome.window = window
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = nil
        chrome.installPlayerHeader(in: window)
        chrome.keepTrafficLightsCentered(in: window)
        chrome.observe(model)
        return chrome
    }

    private var pageObservers: [ChangeObservation] = []

    func observe(_ model: AppModel) {
        player.onStart = { model.play($0, in: $1) }
        var initialSync = true
        let update = { [weak self] in
            guard let self else { return }
            let available = model.shown.sidebarAvailable
            if isSidebarAvailable != available { setSidebarAvailable(available) }
            player.playbackSelection = model.shown.playbackSelection
            let canGoBack = model.navigation.canGoBack && !model.navigation.isDevicePage
            setBackAction(canGoBack ? { [weak model] in model?.navigation.closeDetail() } : nil,
                          animated: initialSync ? false : nil)
        }
        let loadIcons = { model.devices.all.forEach { MacVolumeIconLoader.shared.prewarm($0.mountPoint) } }
        pageObservers = [model.didChange.observe(update), model.podcasts.didChange.observe(update),
                         model.devices.didChange.observe(loadIcons)]
        update()
        initialSync = false
        loadIcons()
    }

    // MARK: Window Glass & Traffic Lights

    /// The first of the two glass panels: the whole window, under everything. The sidebar's own
    /// panel sits over it and the (opaque) main view over both.
    let windowGlass = NSVisualEffectView()
    let chromeRelief = GlassFrameRelief(frame: .zero)
    var opaqueExitBackdrop: OpaqueExitBackdropView?
    var opaqueExitGeneration = 0

    var trafficLightObservers: [NSObjectProtocol] = []
    var nativeButtonFrameObservers: [NSObjectProtocol] = []
    var observedNativeButtonViews: [NSView] = []
    var hostedTrafficLights: [NSButton] = []
    var trafficLightOverlays: [TrafficLightDelayOverlay] = []
    var fullScreenEntryPending = false
    var trafficLightHideWork: DispatchWorkItem?
    var hidingTrafficLights = false
    var nativeTitlebarRevealed = false
    var holdingTrafficLightReveal = false
    private var trafficLightArea: NSTrackingArea?
    var settleFullScreenPresentation: ((Bool) -> Void)?
    var exitButtonLayoutSamples = 0
    var exitButtonClippedSamples = 0
    var titlebarSuppressionObservations: [NSKeyValueObservation] = []
    var suppressedTitlebar: (host: NSWindow, content: NSView, hidden: Bool, opaque: Bool, color: NSColor, ignoresMouse: Bool)?
    var relayoutTitleArea: (() -> Void)?
    var titleAreaRelayoutPending = false

    // MARK: Search

    let searchField = PlayerSearchField()
    let searchButton = ToolbarPlaybackButton()
    var search = PlayerHeaderRules.Search()
    var onSearchChange: (String) -> Void = { _ in }
    private var searchDismissObservers: [NSObjectProtocol] = []
    var focusRingPrimeObserver: NSObjectProtocol?
    var hasPrimedFocusRing = false
    var searchResizeObserver: NSObjectProtocol?
    var findMonitor: Any?
    private var outsideSearchMonitor: Any?
    var searchFilterWork: DispatchWorkItem?
    lazy var globalSearchPanel = GlobalSearchPanelMac(
        onOpen: { [weak self] result in self?.openGlobalSearchResult(result) },
        onThumbnail: { result in Self.globalSearchThumbnail(result) })
    var globalSearchTask: Task<Void, Never>?
    var globalSearchGeneration = 0
    var lastWindowActivationAt: TimeInterval = 0
    var reactivatedSearchFromToolbarAt: TimeInterval = 0

    // MARK: Page Fill

    var frameFilled = false
    let sinkShare: CGFloat = 0.55
    var previewing = false

    // MARK: Install & Launch

    func install(on window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        if let liveResizeObserver = liveResizeObserver { NotificationCenter.default.removeObserver(liveResizeObserver) }
        liveResizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window else { return }
                MacLaunchTransition.layoutForCurrentSize(window)
            }
        }
        if Self.launchPanelEnabled {
            window.alphaValue = 0
            if launch.ready { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.revealWhenReady() } } }
        }
        MacWindowLifecycle.shared.beforeTerminate = { try await ApplicationLifecycle.shared.prepareForExit() }
        MacWindowLifecycle.shared.onTerminationError = { ApplicationLifecycle.shared.report($0) }
        MacWindowLifecycle.shared.afterHide = {
            Task {
                do { try await ApplicationLifecycle.shared.savePreferences() }
                catch { ApplicationLifecycle.shared.report(error) }
            }
        }
        MacWindowLifecycle.shared.install(on: window)
        // The portable app does not persist window state in the host's defaults.
        _ = window.setFrameAutosaveName("")
        window.isRestorable = false
        if let theme = ProcessInfo.processInfo.environment["IPPM_QA_APPEARANCE"] {
            let appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
            NSApp.appearance = appearance
            window.appearance = appearance
        }
        window.styleMask.insert(.fullSizeContentView)
        window.collectionBehavior.insert(.fullScreenPrimary)
        if let nativeWindow = window as? NSCustomWindow { nativeWindow.acceptsKeyWithoutTitle = true }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        installWindowGlass(on: window)
        window.toolbar = nil
        installPlayerHeader(in: window)
        if let content = window.contentView, globalSearchPanel.superview == nil {
            content.addSubview(globalSearchPanel)
        }
        installFindMenuItem()
        installFindShortcut(window)
        installFocusRingPrimer(on: window)
        observeWindowWidthForSearch(window)
        benchSidebarWhenReady()
        keepTrafficLightsCentered(in: window)
        #if APP_CHECKS
        snapshotIfRequested(window)
        #endif
        if Self.launchPanelEnabled { MacLaunchTransition.shared.prepare(window) }
        window.level = .normal
        if let frontMode = ProcessInfo.processInfo.environment["IPPM_FRONT"] {
            if ProcessInfo.processInfo.environment["IPPM_SNAPSHOT"] != nil {
                window.level = .floating
                window.setFrameOrigin(NSPoint(x: WindowChromeMetrics.snapshotWindowOriginX, y: WindowChromeMetrics.snapshotWindowOriginY))
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if frontMode == "inactive" {
                let r = WindowChromeMetrics.inactiveCompanionRect
                let other = NSWindow(contentRect: NSRect(x: r.x, y: r.y, width: r.width, height: r.height),
                                     styleMask: [.titled], backing: .buffered, defer: false)
                other.level = .floating
                other.makeKeyAndOrderFront(nil)
            }
        }
    }

    func beginLaunch() {
        guard Self.launchPanelEnabled else { return }
        LaunchReadiness.shared.onReady = { [weak self] in self?.launchReady() }
        launchTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: WindowChromeMetrics.launchTimeoutNanoseconds)
            guard !Task.isCancelled else { return }
            self?.launchReady()
        }
    }

    private func launchReady() {
        launch.markReady()
        launchTimeoutTask?.cancel()
        launchTimeoutTask = nil
        revealWhenReady()
    }

    private func revealWhenReady() {
        guard let window, launch.reveal(hasWindow: true) else { return }
        MacLaunchTransition.shared.expand(window)
    }

    private func installWindowGlass(on window: NSWindow) {
        windowGlass.material = .underWindowBackground
        windowGlass.blendingMode = .behindWindow
        windowGlass.state = .active
        windowGlass.identifier = NSUserInterfaceItemIdentifier("windowGlass")
        windowGlass.autoresizingMask = [.width, .height]
        chromeRelief.frame = windowGlass.bounds
        windowGlass.addSubview(chromeRelief)
        attachWindowGlass()
    }

    func attachWindowGlass() {
        guard let content = window?.contentView else { return }
        if windowGlass.superview !== content {
            windowGlass.removeFromSuperview()
            windowGlass.frame = content.bounds
            content.addSubview(windowGlass, positioned: .below, relativeTo: nil)
        }
    }

    // MARK: NSSearchFieldDelegate

    func controlTextDidBeginEditing(_ notification: Notification) {
        searchField.setEditing(true)
        scheduleGlobalSearch(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField else { return false }
        let marked = textView.hasMarkedText()
        guard !marked else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if globalSearchPanel.isHidden == false {
                dismissGlobalSearch(restoreFocus: true)
            } else {
                endSearchEditing(flushDisplay: true)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !globalSearchPanel.isHidden, globalSearchPanel.selectedResult != nil else { return false }
            globalSearchPanel.moveSelection(by: -1)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !globalSearchPanel.isHidden, globalSearchPanel.selectedResult != nil else { return false }
            globalSearchPanel.moveSelection(by: 1)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            guard !globalSearchPanel.isHidden else { return false }
            globalSearchPanel.openSelected()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        searchField.setEditing(false)
        dismissGlobalSearch(restoreFocus: false)
        guard !search.isSuspended,
              let field = notification.object as? NSSearchField,
              search.endEditing(text: field.stringValue) else { return }
        updateSearchVisibility(relayoutSynchronously: true)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.keyEquivalent == "f" ? search.canFind : true
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        let marked = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if marked {
            dismissGlobalSearch(restoreFocus: false)
            return
        }
        scheduleGlobalSearch(field.stringValue)
        guard field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        searchFilterWork?.cancel()
        let value = field.stringValue
        if let delay = PlayerHeaderRules.Search.filterDelay(text: value, typed: NSApp.currentEvent?.type == .keyDown) {
            let work = DispatchWorkItem { [weak self] in self?.deliverSearchChange(value) }
            searchFilterWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            deliverSearchChange(value)
        }
    }

    // MARK: Header Setup & Layout

    private func installPlayerHeader(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let header = PlayerHeaderMac(frame: NSRect(x: 0, y: content.bounds.height - CGFloat(titleBarHeight),
                                                 width: content.bounds.width, height: CGFloat(titleBarHeight)))
        header.identifier = NSUserInterfaceItemIdentifier("playerHeader")
        header.autoresizingMask = [.width, .minYMargin]
        header.wantsLayer = true
        header.layer?.masksToBounds = false
        if #available(macOS 14.0, *) { header.clipsToBounds = false }
        header.onPointerPresence = { [weak self] in self?.player.setHeaderHovered($0) }
        header.onLayout = { [weak self] in
            guard let self else { return }
            if let relayout = self.relayoutTitleArea { relayout() }
            else { self.layoutPlayerHeader() }
        }
        playerHeader = header
        let trafficArea = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        header.addTrackingArea(trafficArea)
        trafficLightArea = trafficArea

        queueButton.setSymbol("list.bullet", size: 14)
        queueButton.isBordered = false
        queueButton.target = self
        queueButton.action = #selector(showPlayerQueue)
        queueButton.setAccessibilityLabel("Up Next")
        queueButton.toolTip = "Up Next"
        queueButton.isEnabled = AppModel.shared.playback.track != nil
        queueToken = AppModel.shared.playback.didChange.observe { [weak self] in
            self?.queueButton.isEnabled = AppModel.shared.playback.track != nil
        }

        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchFieldAction(_:))
        searchField.controlSize = .regular
        searchField.setPrompt("Search")
        searchField.setAccessibilityLabel("Search")
        searchField.willDeactivateWindow = { [weak self] in self?.suspendSearchEditingForDeactivation() }

        if outsideSearchMonitor == nil {
            outsideSearchMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { _ = self?.handleSearchPointerDown(event) }
                return event
            }
        }
        if searchDismissObservers.isEmpty {
            observeSearchDismiss([(NSPopover.willShowNotification, nil), (NSMenu.didBeginTrackingNotification, nil)]) { [weak self] in
                self?.endSearchEditing(flushDisplay: true)
            }
            observeSearchDismiss([(NSApplication.didResignActiveNotification, nil), (NSWindow.didResignKeyNotification, window)]) { [weak self] in
                self?.suspendSearchEditingForDeactivation()
            }
            observeSearchDismiss([
                (NSApplication.didBecomeActiveNotification, nil),
                (NSWindow.didBecomeKeyNotification, window),
                (MacWindowLifecycle.visualActivationDidChange, nil),
            ]) { [weak self] in
                if let self, MacWindowLifecycle.shared.isWindowVisuallyActive(self.window) {
                    self.restoreSearchFocusOnActivationIfNeeded()
                }
            }
        }

        searchButton.setSymbol("magnifyingglass", size: 15)
        searchButton.isBordered = false
        searchButton.target = self
        searchButton.action = #selector(expandSearch(_:))
        searchButton.setAccessibilityLabel("Search")
        searchButton.toolTip = "Search"
        searchField.isHidden = !search.hasOwner
        searchButton.isHidden = true

        player.backButton.target = self
        player.backButton.action = #selector(navigateBack)

        for view in [player.backButton, player.transport, player.volumeView, player.route, player.lcd, queueButton, searchField, searchButton] {
            header.addSubview(view)
        }
        content.addSubview(header, positioned: .above, relativeTo: nil)
        attachFrameBackdrop(to: content, below: header)
        // inspectWindow runs before the backend installs its final content root; follow that replacement.
        headerContentObservation = window.observe(\.contentView, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attachPlayerHeader() }
        }
        layoutPlayerHeader()
    }

    private func observeSearchDismiss(_ entries: [(Notification.Name, Any?)], handler: @escaping @MainActor () -> Void) {
        for (name, object) in entries {
            searchDismissObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            })
        }
    }

    private func attachPlayerHeader() {
        attachWindowGlass()
        guard let header = playerHeader, let content = window?.contentView else { return }
        let topNonSearch = content.subviews.last { $0 !== globalSearchPanel }
        if header.superview !== content || topNonSearch !== header {
            header.removeFromSuperview()
            header.frame = NSRect(x: 0, y: content.bounds.height - CGFloat(titleBarHeight),
                                  width: content.bounds.width, height: CGFloat(titleBarHeight))
            if globalSearchPanel.superview === content {
                content.addSubview(header, positioned: .below, relativeTo: globalSearchPanel)
            } else {
                content.addSubview(header, positioned: .above, relativeTo: nil)
            }
        }
        attachFrameBackdrop(to: content, below: header)
        layoutPlayerHeader()
    }

    private func attachFrameBackdrop(to content: NSView, below header: NSView) {
        frameBackdrop.identifier = NSUserInterfaceItemIdentifier("windowFrameBackdrop")
        frameBackdrop.autoresizingMask = [.width, .height]
        frameBackdrop.frame = content.bounds
        if frameBackdrop.superview !== content {
            frameBackdrop.removeFromSuperview()
            content.addSubview(frameBackdrop, positioned: .below, relativeTo: header)
        }
    }

    func layoutPlayerHeader() {
        guard let header = playerHeader else { return }
        if let content = header.superview, content.subviews.last(where: { $0 !== globalSearchPanel }) !== header {
            attachPlayerHeader()
            return
        }
        typealias M = WindowChromeMetrics
        player.trailingControlsWidth = !searchField.isHidden ? M.trailingControlsWithField
            : !searchButton.isHidden ? M.trailingControlsWithButton : M.trailingControlsEmpty
        player.layout(in: header)
        queueButton.frame = NSRect(x: player.lcd.frame.maxX + M.queueButtonXGap, y: M.queueButtonY,
                                   width: M.queueButtonWidth, height: M.queueButtonHeight)
        searchField.frame = NSRect(x: floor(header.bounds.width - M.searchFieldTrailing), y: M.searchFieldY,
                                   width: M.searchFieldWidth, height: M.searchFieldHeight)
        searchButton.frame = NSRect(x: floor(header.bounds.width - M.searchButtonTrailing), y: M.searchButtonY,
                                    width: M.searchButtonWidth, height: M.searchButtonHeight)
    }

    // MARK: Sidebar Geometry & Window Frame

    /// Top of the section heading's capital glyphs in another view's coordinates.
    func sectionHeadingCapTop(in view: NSView) -> CGFloat? {
        guard sidebarShown, let anchor = sidebarAnchor,
              let outline = findSidebarOutlineView(in: anchor),
              let cell = outline.view(atColumn: 0, row: 0, makeIfNecessary: false) as? Sidebar.SidebarCell,
              let label = cell.headerLabel, let font = label.font else { return nil }
        let offset = label.firstBaselineOffsetFromTop - font.capHeight
        let y = label.isFlipped ? label.bounds.minY + offset : label.bounds.maxY - offset
        return view.convert(NSPoint(x: 0, y: y), from: label).y
    }

    /// The window's frame to keep for this computer; nil in full screen or before it is shown.
    func windowFrameToSave() -> [Double]? {
        guard let window, window.isVisible,
              !window.styleMask.contains(.fullScreen),
              !MacLaunchTransition.shared.isRunning else { return nil }
        let f = window.frame
        return WindowFrameRules.rounded(WindowRect(x: f.minX, y: f.minY, width: f.width, height: f.height))
    }

    /// Puts the window where it was on this computer, if that is still on a screen.
    func restoreWindowFrame(_ values: [Double]) {
        guard window != nil else { return }
        let screens = NSScreen.screens.map {
            let v = $0.visibleFrame
            return WindowRect(x: v.minX, y: v.minY, width: v.width, height: v.height)
        }
        guard let restored = WindowFrameRules.restored(values, visibleScreens: screens), let window else { return }
        let frame = NSRect(x: restored.x, y: restored.y, width: restored.width, height: restored.height)
        if MacLaunchTransition.shared.replaceFinalFrame(frame) { return }
        window.setFrame(frame, display: true)
    }
}

@MainActor
final class OpaqueExitBackdropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { alphaValue >= 0.999 }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor
final class FocusRingPrimerView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .exterior } set {} }
    override var focusRingMaskBounds: NSRect { bounds }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func drawFocusRingMask() {
        NSColor.black.withAlphaComponent(0.01).setFill()
        bounds.fill()
    }
}
#endif
