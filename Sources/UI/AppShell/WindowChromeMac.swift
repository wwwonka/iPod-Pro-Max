#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import iPodKit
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
        /// Longest the launch may wait: a slow iPod must never keep the app from showing.
        private static let launchTimeout: UInt64 = 4_000_000_000
        /// Reveals the window once, when ready (shared rules).
        var launch = PlayerHeaderRules.Launch()
        private var launchTimeoutTask: Task<Void, Never>?
        /// The sidebar's list view, registered when AppKit creates it.
        weak var sidebarAnchor: NSView?
        /// A marker inside the main view's content.
        weak var contentAnchor: NSView?
        /// The view holding the content, which the app moves when the sidebar opens or closes: the
        /// marker's wrapper, the content stack, then the padding around it.
        var contentContainer: NSView? { contentAnchor?.superview?.superview?.superview }
        /// Tells the app whether the sidebar is open, so the content leaves it room.
        var onSidebarChange: ((Bool) -> Void)?
        /// Tells the app the sidebar's width while its edge is dragged.
        var onSidebarWidth: ((Int) -> Void)?
        var sidebarOpen = true
        /// Preserve actions made while the portable settings are still loading.
        var sidebarPreferencesRestored = false
        var sidebarChangedBeforeRestore = false
        var sidebarWidthBeforeRestore: Double?
        var pendingSidebarWidth: Double?
        var onPersistSidebarWidth: ((Double) -> Void)?
        /// Only one short-lived retry can be pending, even if multiple views update together.
        var sidebarRetry: DispatchWorkItem?
        weak var observedSidebarSplit: NSCustomSplitView?
        var splitDelegateProxy: SidebarSplitDelegateProxy?
        var sidebarFrameObserver: NSObjectProtocol?
        var persistedSidebarWidth: CGFloat = CGFloat(sidebarWidth)
        var isSidebarVisible: Bool { sidebarOpen }
        var isSidebarAvailable: Bool { sidebarAvailable }
        /// The sidebar is SwiftCrossUI's own NSSplitView, which owns its geometry (IPPM_LEGACY_SPLIT=1 brings the old overlay back).
        static let nativeSplitMode = ProcessInfo.processInfo.environment["IPPM_LEGACY_SPLIT"] == nil
        var benchStarted = false
        func nativeSplit() -> NSCustomSplitView? {
            func find(_ view: NSView) -> NSCustomSplitView? {
                if let split = view as? NSCustomSplitView { return split }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            return window?.contentView.flatMap(find)
        }
        /// Open, and the page has a sidebar.
        var sidebarShown: Bool { sidebarOpen && sidebarAvailable }
        var slideRevision = 0
        let queueButton = ToolbarPlaybackButton()
        private var queueToken: SwiftCrossUI.Cancellable?
        let player = ToolbarPlayerMac(controller: .shared)
        var canStartSelectionPlayback: Bool { player.canPlaySelection }
        func startSelectionPlayback() { player.toggle() }
        @objc private func showPlayerQueue() { PlayerQueuePopover.shared.toggle(from: queueButton) }
        func setPlaybackSelection(rows: [TrackRow], selectedIDs: [String], onStart: @escaping (TrackRow, [TrackRow]) -> Void) {
            player.onStart = onStart
            player.selectionRows = rows
            player.selectedIDs = selectedIDs
        }

        var isSliding: Bool { false }
        var isLiveResizing: Bool { window?.inLiveResize == true }
        /// The sidebar's rows always fill their panel: nothing is pinned during the slide.
        var pinnedSidebarContentWidth: Double? {
            isAnimatingSidebar ? Double(persistedSidebarWidth) : nil
        }
        /// What already lies left of the main view, for the title's clearance.
        var currentSidebarWidth: Double { mediaRailWidth }

        private var liveResizeObserver: NSObjectProtocol?
        func install(on window: NSWindow) {
            guard self.window !== window else { return }
            self.window = window
            // Settle the final viewport after AppKit ends a live resize. The visible
            // iPod page also lays itself out during the resize, without a frozen tree.
            liveResizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    MacLaunchTransition.layoutForCurrentSize(window)
                }
            }
            if Self.launchPanelEnabled {
                window.alphaValue = 0
                // Ready before the window existed: reveal once its chrome and content are laid out.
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
                NSApp.appearance = appearance; window.appearance = appearance
            }
            window.styleMask.insert(.fullSizeContentView)
            // Full-screen eligibility must survive the titlebar-free full-screen style.
            window.collectionBehavior.insert(.fullScreenPrimary)
            if let nativeWindow = window as? NSCustomWindow {
                nativeWindow.acceptsKeyWithoutTitle = true
            }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Glass all over: the window paints nothing itself, its effect views do.
            window.isOpaque = false
            window.backgroundColor = .clear
            installWindowGlass(on: window)
            // Controls belong to the content, never to AppKit's sliding full-screen toolbar.
            window.toolbar = nil
            installPlayerHeader(in: window)
            installFindMenuItem()
            installFindShortcut(window)
            installFocusRingPrimer(on: window)
            observeWindowWidthForSearch(window)
            shapeAreaWhenReady()
            keepTrafficLightsCentered(in: window)
            #if APP_CHECKS
            snapshotIfRequested(window)
            #endif
            if Self.launchPanelEnabled { MacLaunchTransition.shared.prepare(window) }
            // Foreground requests must retain an ordinary Mission Control window.
            // Floating is reserved for explicit screenshot runs.
            window.level = .normal
            if ProcessInfo.processInfo.environment["IPPM_FRONT"] != nil {
                if ProcessInfo.processInfo.environment["IPPM_SNAPSHOT"] != nil {
                    window.level = .floating
                    window.setFrameOrigin(NSPoint(x: 120, y: 120))
                }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                // `IPPM_FRONT=inactive`: a second window takes the key, so this one is shown inactive.
                if ProcessInfo.processInfo.environment["IPPM_FRONT"] == "inactive" {
                    let other = NSWindow(contentRect: NSRect(x: 1400, y: 120, width: 160, height: 120),
                                         styleMask: [.titled], backing: .buffered, defer: false)
                    other.level = .floating
                    other.makeKeyAndOrderFront(nil)
                }
            }
        }

        /// Arms the launch: waits for the app to be ready, with a time limit. Called first thing at launch.
        func beginLaunch() {
            guard Self.launchPanelEnabled else { return }
            LaunchReadiness.shared.onReady = { [weak self] in self?.launchReady() }
            launchTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.launchTimeout)
                guard !Task.isCancelled else { return }
                self?.launchReady()
            }
        }

        /// Everything the first page shows is loaded (or the time limit passed).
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

        /// The first of the two glass panels: the whole window, under everything. The sidebar's own
        /// panel sits over it and the (opaque) main view over both.
        let windowGlass = NSVisualEffectView()
        let chromeRelief = GlassFrameRelief(frame: .zero)
        var opaqueExitBackdrop: OpaqueExitBackdropView?
        var opaqueExitGeneration = 0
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

        // MARK: Traffic lights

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
        /// Relayout after search visibility changes and native title-area events.
        var relayoutTitleArea: (() -> Void)?
        var titleAreaRelayoutPending = false

        // MARK: Search

        var playerHeader: PlayerHeaderMac?
        private lazy var frameBackdrop = ContentReflectionView(frame: .zero)
        private var headerContentObservation: NSKeyValueObservation?
        let searchField = PlayerSearchField()
        let searchButton = ToolbarPlaybackButton()
        /// Which page owns the search, and its narrow-window expansion (shared rules).
        var search = PlayerHeaderRules.Search()
        var onSearchChange: (String) -> Void = { _ in }
        private var searchDismissObservers: [NSObjectProtocol] = []
        var focusRingPrimeObserver: NSObjectProtocol?
        var hasPrimedFocusRing = false

        // Like the Finder's: in a narrow window the search field gives way to a magnifier button, and
        // a click on it brings the field back (focused) until it loses focus empty.
        var searchResizeObserver: NSObjectProtocol?

        func controlTextDidBeginEditing(_ notification: Notification) { searchField.setEditing(true) }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard control === searchField, commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            endSearchEditing(flushDisplay: true)
            return true
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            searchField.setEditing(false)
            guard !search.isSuspended,
                  let field = notification.object as? NSSearchField, search.endEditing(text: field.stringValue) else { return }
            updateSearchVisibility(relayoutSynchronously: true)
        }

        @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
            // Only "Find…" is ours to validate here; it is available while a page has a search field.
            item.keyEquivalent == "f" ? search.canFind : true
        }

        var findMonitor: Any?
        private var outsideSearchMonitor: Any?

        var searchFilterWork: DispatchWorkItem?
        var lastWindowActivationAt: TimeInterval = 0
        var reactivatedSearchFromToolbarAt: TimeInterval = 0

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            searchFilterWork?.cancel()
            let value = field.stringValue
            if let delay = PlayerHeaderRules.Search.filterDelay(text: value, typed: NSApp.currentEvent?.type == .keyDown) {
                let work = DispatchWorkItem { [weak self] in
                    self?.deliverSearchChange(value)
                }
                searchFilterWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                deliverSearchChange(value)
            }
        }

        private func installPlayerHeader(in window: NSWindow) {
            guard let content = window.contentView else { return }
            let header = PlayerHeaderMac(frame: NSRect(x: 0, y: content.bounds.height - CGFloat(titleBarHeight), width: content.bounds.width, height: CGFloat(titleBarHeight)))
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
            header.addTrackingArea(trafficArea); trafficLightArea = trafficArea
            queueButton.setSymbol("list.bullet", size: 14)
            queueButton.isBordered = false; queueButton.target = self; queueButton.action = #selector(showPlayerQueue)
            queueButton.setAccessibilityLabel("Up Next"); queueButton.toolTip = "Up Next"
            queueButton.isEnabled = PlaybackController.shared.track != nil
            queueToken = PlaybackController.shared.didChange.observe { [weak self] in self?.queueButton.isEnabled = PlaybackController.shared.track != nil }
            searchField.delegate = self; searchField.sendsSearchStringImmediately = true
            searchField.target = self; searchField.action = #selector(searchFieldAction(_:))
            searchField.controlSize = .regular
            searchField.setPrompt("Search")
            searchField.setAccessibilityLabel("Search")
            searchField.willDeactivateWindow = { [weak self] in
                self?.suspendSearchEditingForDeactivation()
            }
            if outsideSearchMonitor == nil {
                outsideSearchMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                    MainActor.assumeIsolated { _ = self?.handleSearchPointerDown(event) }
                    return event
                }
            }
            if searchDismissObservers.isEmpty {
                for (name, object) in [
                    (NSPopover.willShowNotification, nil),
                    (NSMenu.didBeginTrackingNotification, nil)
                ] as [(Notification.Name, Any?)] {
                    searchDismissObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.endSearchEditing(flushDisplay: true) }
                    })
                }
                for (name, object) in [
                    (NSApplication.didResignActiveNotification, nil),
                    (NSWindow.didResignKeyNotification, window)
                ] as [(Notification.Name, Any?)] {
                    searchDismissObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.suspendSearchEditingForDeactivation() }
                    })
                }
                for (name, object) in [
                    (NSApplication.didBecomeActiveNotification, nil),
                    (NSWindow.didBecomeKeyNotification, window),
                    (MacWindowLifecycle.visualActivationDidChange, nil)
                ] as [(Notification.Name, Any?)] {
                    searchDismissObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            if let self, MacWindowLifecycle.shared.isWindowVisuallyActive(self.window) {
                                self.restoreSearchFocusOnActivationIfNeeded()
                            }
                        }
                    })
                }
            }
            searchButton.setSymbol("magnifyingglass", size: 15)
            searchButton.isBordered = false; searchButton.target = self; searchButton.action = #selector(expandSearch(_:))
            searchButton.setAccessibilityLabel("Search"); searchButton.toolTip = "Search"
            searchField.isHidden = !search.hasOwner; searchButton.isHidden = true
            for view in [player.transport, player.volumeView, player.route, player.lcd, queueButton, searchField, searchButton] { header.addSubview(view) }
            content.addSubview(header, positioned: .above, relativeTo: nil)
            attachFrameBackdrop(to: content, below: header)
            // inspectWindow runs before the backend installs its final content root.
            // Follow that replacement, rather than attaching to a discarded placeholder.
            headerContentObservation = window.observe(\.contentView, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.attachPlayerHeader() }
            }
            layoutPlayerHeader()
        }

        private func attachPlayerHeader() {
            attachWindowGlass()
            guard let header = playerHeader, let content = window?.contentView else { return }
            if header.superview !== content {
                header.removeFromSuperview()
                header.frame = NSRect(x: 0, y: content.bounds.height - CGFloat(titleBarHeight), width: content.bounds.width, height: CGFloat(titleBarHeight))
                content.addSubview(header, positioned: .above, relativeTo: nil)
            }
            attachFrameBackdrop(to: content, below: header)
            layoutPlayerHeader()
        }

        /// The rail and toolbar form one continuous frame. Sample in window coordinates,
        /// rather than terminating a separate backdrop at their inside corner.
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
            player.trailingControlsWidth = !searchField.isHidden ? 194 : !searchButton.isHidden ? 63 : 12
            player.layout(in: header)
            queueButton.frame = NSRect(x: player.lcd.frame.maxX + 8, y: 9, width: 39, height: 26)
            searchField.frame = NSRect(x: floor(header.bounds.width - 182), y: 10, width: 170, height: 24)
            searchButton.frame = NSRect(x: floor(header.bounds.width - 51), y: 9, width: 39, height: 26)
        }

        // MARK: Sidebar

        /// Top of the section heading's capital glyphs in another view's coordinates.
        /// Read the existing native label; aligning the detail must never move the sidebar.
        func sectionHeadingCapTop(in view: NSView) -> CGFloat? {
            guard sidebarShown, let anchor = sidebarAnchor,
                  let outline = findSidebarOutlineView(in: anchor),
                  let cell = outline.view(atColumn: 0, row: 0, makeIfNecessary: false) as? Sidebar.SidebarCell,
                  let label = cell.headerLabel, let font = label.font else { return nil }
            let offset = label.firstBaselineOffsetFromTop - font.capHeight
            let y = label.isFlipped ? label.bounds.minY + offset : label.bounds.maxY - offset
            return view.convert(NSPoint(x: 0, y: y), from: label).y
        }

        var resizeHandle: SidebarResizeHandle?
        var handleObserver: NSObjectProtocol?

        /// While the edge is dragged, the width is native: the app's layout takes ~40 ms, far too slow for
        /// every pointer move, so the sidebar's views are resized directly and so is the content, which
        /// keeps its right edge and takes whatever width the sidebar leaves (views as wide as the content
        /// follow it). The app lays out once, when the drag ends; the width stays ours until its layout
        /// has caught up (`liveWidth` is nil again), and whatever the app commits in between is put back.
        var liveWidth: CGFloat?
        var liveContentRight: CGFloat?
        var liveObserver: NSObjectProtocol?
        var applyingLive = false

        var areaObserver: NSObjectProtocol?
        var rim: PanelRim?

        /// Pages with nothing to navigate (an iPod's page, for now) have no sidebar and no toggle.
        var sidebarAvailable = true
        var isAnimatingSidebar = false
        var sidebarAnimationGeneration = 0
        weak var sidebarOutlineView: NSOutlineView?

        var wantsSidebar = true

        /// Restores the saved sidebar width once the split view exists, and reports each width the user
        /// drags it to. Native split mode only.
        /// One rounded shape for the sidebar and the main view together: the split view is clipped to a
        /// rounded rectangle (the area below the title bar, inside the margins), and the title bar stays
        /// whole. The pages inside are square: opening or closing the sidebar never changes a corner.
        var containerMask: ContainerMask?

        /// The window's frame to keep for this computer; nil in full screen or before it is shown.
        func windowFrameToSave() -> [Double]? {
            guard let window, window.isVisible, !window.styleMask.contains(.fullScreen), !MacLaunchTransition.shared.isRunning else { return nil }
            let f = window.frame
            return [f.minX, f.minY, f.width, f.height].map { (Double($0) * 2).rounded() / 2 }
        }

        /// Puts the window where it was on this computer, if that is still on a screen.
        func restoreWindowFrame(_ values: [Double]) {
            guard values.count == 4, let window else { return }
            var frame = NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
            guard frame.width >= 200, frame.height >= 200,
                  let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) }) else { return }
            let visible = screen.visibleFrame
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
            if MacLaunchTransition.shared.replaceFinalFrame(frame) { return }
            window.setFrame(frame, display: true)
        }

        /// The panel filled in with the frame's glass while the iPod page is shown, or (interactively)
        /// part of the way while a swipe heads there. The sidebar fades out by the same amount.
        var frameFilled = false
        /// The fill rises from behind the page: the content sinks a little and fades out faster
        /// than the fill itself, gone by `sinkShare` of the way; the rest fades evenly.
        let sinkShare: CGFloat = 0.55
        var previewing = false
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
