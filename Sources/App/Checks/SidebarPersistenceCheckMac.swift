import AppLogic
#if APP_CHECKS
#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import LibraryKit

/// Exercises the real AppKit backend without touching a real iPod or its preferences.
@MainActor
func checkNativeSidebarPersistence() async {
    checkColumnResizeTarget()
    checkGlassFrameAlignment()
    let backend = AppKitBackend()
    func makeSplit() -> NSCustomSplitView {
        let split = backend.createSplitView(leadingChild: NSView(), trailingChild: NSView()) as! NSCustomSplitView
        backend.setSidebarWidthBounds(ofSplitView: split, minimum: 180, maximum: 400)
        return split
    }
    func window(_ split: NSCustomSplitView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = split
        window.layoutIfNeeded()
        split.layoutSubtreeIfNeeded()
        return window
    }
    /// Waits for the sidebar's slide, which takes longer on a busy Mac or behind a locked screen.
    func reopened(_ split: NSCustomSplitView, at width: CGFloat) async {
        for _ in 0..<60 where !split.isSidebarOpen || !split.dividerDragEnabled || abs(split.subviews[0].frame.width - width) >= 2 { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
    func verifyWidth(_ split: NSCustomSplitView, _ expected: CGFloat, _ message: String) {
        precondition(abs(split.subviews[0].frame.width - expected) < 2, "\(message): got \(split.subviews[0].frame.width), expected \(expected)")
        precondition(abs(CGFloat(backend.sidebarWidth(ofSplitView: split)) - expected) < 2, "\(message): backend width out of sync")
    }

    // Preferences can arrive before the window's first real layout.
    let open = makeSplit()
    open.applySidebarWidth(310)
    let firstWindow = window(open)
    verifyWidth(open, 310, "restored width on first layout")
    firstWindow.setContentSize(NSSize(width: 1100, height: 700))
    firstWindow.layoutIfNeeded()
    verifyWidth(open, 310, "restored width after resize")
    firstWindow.close()

    // The iPod page hides the sidebar regardless of the user's preference; returning to Music
    // must restore the remembered width, even if the first split layout happened while hidden.
    let device = makeSplit()
    device.applySidebarWidth(325)
    device.setSidebarOpenAtOnce(false)
    let deviceWindow = window(device)
    precondition(!device.isSidebarOpen && backend.sidebarWidth(ofSplitView: device) == 0, "sidebar must stay hidden on iPod")
    deviceWindow.setContentSize(NSSize(width: 1100, height: 700))
    deviceWindow.layoutIfNeeded()
    precondition(!device.isSidebarOpen && backend.sidebarWidth(ofSplitView: device) == 0, "resize must not reopen hidden sidebar")
    device.setSidebarOpenAtOnce(true)
    deviceWindow.layoutIfNeeded()
    verifyWidth(device, 325, "width restored after iPod → Music")
    device.setSidebarOpenAtOnce(false)
    deviceWindow.layoutIfNeeded()
    precondition(!device.isSidebarOpen && backend.sidebarWidth(ofSplitView: device) == 0, "user-closed sidebar must remain closed")
    device.setSidebarOpenAtOnce(true)
    deviceWindow.layoutIfNeeded()
    verifyWidth(device, 325, "width restored after user reopens")
    deviceWindow.close()

    // Exercise the actual MacChrome state machine as well as its native split backend. A closed
    // preference must survive a temporary iPod page without being written as a new user choice.
    if MacChrome.nativeSplitMode {
        let closed = makeSplit()
        let closedWindow = window(closed)
        let chrome = MacChrome.sidebarCheckChrome(window: closedWindow)
        chrome.setSidebarAvailable(false) // The iPod may be selected before the chrome is installed.
        var userChoices: [Bool] = []
        var reportedWidths: [Double] = []
        chrome.onSidebarChange = { userChoices.append($0) }
        chrome.setSidebarAvailable(false) // iPod page on launch
        chrome.restoreSidebar(open: false, width: 325) { reportedWidths.append($0) }
        precondition(!closed.isSidebarOpen && !closed.dividerDragEnabled, "closed preference on iPod")
        chrome.setSidebarAvailable(true) // Music, while the saved preference is closed
        precondition(!closed.isSidebarOpen && !closed.dividerDragEnabled, "return to Music must respect closed preference")
        closedWindow.setContentSize(NSSize(width: 1100, height: 700))
        closedWindow.layoutIfNeeded()
        precondition(!closed.isSidebarOpen && backend.sidebarWidth(ofSplitView: closed) == 0, "window resize must keep sidebar closed")
        chrome.toggleSidebar()
        await reopened(closed, at: 325)
        precondition(closed.isSidebarOpen && closed.dividerDragEnabled, "user toggle must open sidebar")
        verifyWidth(closed, 325, "MacChrome toggle must restore saved width")
        chrome.toggleSidebar()
        try? await Task.sleep(nanoseconds: 500_000_000)
        chrome.setSidebarAvailable(false)
        chrome.setSidebarAvailable(true)
        precondition(!closed.isSidebarOpen && !closed.dividerDragEnabled, "closed choice must survive another iPod round trip")
        precondition(userChoices == [false, true, false], "temporary iPod page must not change user preference")
        precondition(reportedWidths.isEmpty, "restoration must not be saved as a drag")
        closedWindow.close()

        // When the persisted choice is open, launching on iPod must not turn the first
        // click on Music into a no-op by confusing temporary hiding with the user's choice.
        let savedOpen = makeSplit()
        let savedOpenWindow = window(savedOpen)
        let openChrome = MacChrome.sidebarCheckChrome(window: savedOpenWindow)
        openChrome.setSidebarAvailable(false)
        openChrome.restoreSidebar(open: true, width: 295) { _ in preconditionFailure("restoring a width must not persist it") }
        precondition(!savedOpen.isSidebarOpen, "iPod temporarily hides open preference")
        openChrome.setSidebarAvailable(true)
        precondition(savedOpen.isSidebarOpen, "Music must restore open preference")
        verifyWidth(savedOpen, 295, "Music restores open preference width")
        openChrome.toggleSidebar()
        try? await Task.sleep(nanoseconds: 500_000_000)
        precondition(!savedOpen.isSidebarOpen, "first sidebar action after iPod must close sidebar")
        openChrome.toggleSidebar()
        await reopened(savedOpen, at: 295)
        precondition(savedOpen.isSidebarOpen, "second sidebar action after iPod must reopen sidebar")
        verifyWidth(savedOpen, 295, "toolbar reopens at saved width")
        savedOpenWindow.close()

        // A slow initial hierarchy must not lose preferences or enable a dead toolbar button.
        let deferredWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650), styleMask: [.titled], backing: .buffered, defer: false)
        deferredWindow.isReleasedWhenClosed = false
        deferredWindow.contentView = NSView()
        let deferred = MacChrome.sidebarCheckChrome(window: deferredWindow)

        deferred.setSidebarAvailable(false)
        deferred.restoreSidebar(open: false, width: 312) { _ in preconditionFailure("restore is not a drag") }
        deferred.setSidebarAvailable(true)
        deferred.toggleSidebar() // No split yet: the action must leave the saved choice unchanged.
        let deferredSplit = makeSplit()
        deferredWindow.contentView = deferredSplit
        deferredWindow.layoutIfNeeded()
        deferredSplit.layoutSubtreeIfNeeded()
        deferred.sidebarHierarchyDidChange()
        precondition(!deferredSplit.isSidebarOpen, "late split must retain the requested closed state")
        deferred.toggleSidebar()
        await reopened(deferredSplit, at: 312)
        precondition(deferredSplit.isSidebarOpen, "first enabled click must open the late split")
        verifyWidth(deferredSplit, 312, "late split restores saved width")
        deferredWindow.close()

        // A user may close or resize the sidebar before settings finish loading.
        let earlySplit = makeSplit()
        let earlyWindow = window(earlySplit)
        let earlyChrome = MacChrome.sidebarCheckChrome(window: earlyWindow)
        earlyChrome.setSidebarAvailable(true)
        earlySplit.onDragEnd?(337)
        earlyChrome.toggleSidebar()
        try? await Task.sleep(nanoseconds: 500_000_000)
        var earlyWidths: [Double] = []
        let chosen = earlyChrome.restoreSidebar(open: true, width: 240) { earlyWidths.append($0) }
        precondition(!chosen && !earlySplit.isSidebarOpen, "late settings must not undo the user's early close")
        precondition(earlyWidths == [337], "early resize must be saved after settings load")
        earlyChrome.toggleSidebar()
        await reopened(earlySplit, at: 337)
        verifyWidth(earlySplit, 337, "early user width must override the older saved width")
        earlyWindow.close()

        // Dragging the divider, with the events AppKit's own tracking loop reads: it stops at 128 pt,
        // snaps shut past 64 pt and stays shut for the rest of the gesture, the content takes the whole
        // width, and reopening restores the width from before the drag.
        let dragSplit = backend.createSplitView(leadingChild: NSView(), trailingChild: NSView()) as! NSCustomSplitView
        backend.setSidebarWidthBounds(ofSplitView: dragSplit, minimum: 0, maximum: 400)
        let dragWindow = window(dragSplit)
        let dragChrome = MacChrome.sidebarCheckChrome(window: dragWindow)
        var dragChoices: [Bool] = []
        var dragWidths: [Double] = []
        dragChrome.onSidebarChange = { dragChoices.append($0) }
        dragChrome.setSidebarAvailable(true)
        dragChrome.restoreSidebar(open: true, width: 300) { dragWidths.append($0) }
        dragWindow.layoutIfNeeded()
        verifyWidth(dragSplit, 300, "width before the drags")
        func dragDivider(through positions: [CGFloat]) {
            func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                let point = dragSplit.convert(NSPoint(x: x, y: dragSplit.bounds.midY), to: nil)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: dragWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            for x in positions { NSApp.postEvent(event(.leftMouseDragged, x), atStart: false) }
            NSApp.postEvent(event(.leftMouseUp, positions.last ?? 0), atStart: false)
            dragSplit.mouseDown(with: event(.leftMouseDown, dragSplit.subviews[0].frame.maxX + 0.5))
        }
        dragDivider(through: [280, 250])
        verifyWidth(dragSplit, 250, "a plain drag resizes the sidebar")
        precondition(dragWidths == [250], "a plain drag is saved once, when it ends")
        dragDivider(through: [200, 100, 70])
        precondition(dragSplit.isSidebarOpen, "the sidebar stays open down to half the narrowest width")
        verifyWidth(dragSplit, 128, "dragging stops at the narrowest width")
        dragDivider(through: [250])
        verifyWidth(dragSplit, 250, "dragged back out")
        dragWidths = []
        // Native AppKit may reopen while the same gesture returns past the threshold.
        dragDivider(through: [200, 100, 60, 90, 200])
        precondition(dragSplit.isSidebarOpen && dragChrome.isSidebarVisible, "dragging back right reopens live")
        precondition(dragWidths.last == Double(dragSplit.subviews[0].frame.width.rounded()), "reopened drag saves the final visible width")
        dragDivider(through: [250])
        verifyWidth(dragSplit, 250, "width before a completed collapse")
        dragWidths = []; dragChoices = []
        // Releasing below the threshold completes collapse; it must stay closed
        // through later layout, resizing and preference restoration.
        dragDivider(through: [200, 100, 60])
        try? await Task.sleep(nanoseconds: 200_000_000)
        precondition(!dragSplit.isSidebarOpen, "releasing below 64 pt leaves the sidebar closed")
        precondition(!dragChrome.isSidebarVisible && !dragSplit.dividerDragEnabled, "the chrome knows at once")
        try? await Task.sleep(nanoseconds: 200_000_000)
        dragWindow.layoutIfNeeded()
        precondition(!dragSplit.isSidebarOpen && backend.sidebarWidth(ofSplitView: dragSplit) == 0, "closed for SwiftCrossUI's layout too")
        precondition(abs(dragSplit.subviews[1].frame.width - dragSplit.bounds.width) < 1.5 && dragSplit.subviews[1].frame.minX < 1.5, "the content takes the whole width: got \(dragSplit.subviews[1].frame) in \(dragSplit.bounds.width)")
        precondition(dragChoices == [false], "the app is told once that the sidebar closed: \(dragChoices)")
        precondition(dragWidths == [250], "the width from before the drag is the one kept: \(dragWidths)")
        dragWindow.setContentSize(NSSize(width: 1100, height: 700))
        dragWindow.layoutIfNeeded()
        precondition(!dragSplit.isSidebarOpen && abs(dragSplit.subviews[1].frame.width - dragSplit.bounds.width) < 1.5, "a window resize keeps it closed and the content full width")
        dragChrome.toggleSidebar()
        await reopened(dragSplit, at: 250)
        precondition(dragSplit.isSidebarOpen && dragSplit.dividerDragEnabled, "the toolbar reopens a sidebar closed by a drag")
        verifyWidth(dragSplit, 250, "reopening restores the width from before the drag")
        dragWindow.close()
        fputs("[check] sidebar drag-to-collapse passed\n", stderr)

        // Exercise the actual preference writer against a disposable simulated iPod. Close and
        // flush immediately (before the debounce), then create a fresh chrome from the saved JSON.
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("sidebar-preferences-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try! FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("iPod_Control", isDirectory: true), withIntermediateDirectories: true)
        let store = PortableLibraryStore(root: tempRoot, hostID: "sidebar-check")
        var initial = PortableSettings()
        initial.sidebarWidth = 319
        initial.sidebarOpen = true
        try! store.data.write(initial, to: "settings.json")
        let prior = makeSplit()
        let priorWindow = window(prior)
        let priorChrome = MacChrome.sidebarCheckChrome(window: priorWindow)

        priorChrome.onSidebarChange = { open in PortablePreferences.shared.change(in: store) { $0.sidebarOpen = open } }
        priorChrome.setSidebarAvailable(false)
        priorChrome.restoreSidebar(open: true, width: 319) { width in PortablePreferences.shared.change(in: store) { $0.sidebarWidth = width } }
        priorChrome.setSidebarAvailable(true)
        priorChrome.toggleSidebar()
        try! await PortablePreferences.shared.flush()
        let saved = try! store.data.readChecked(PortableSettings.self, from: "settings.json")!
        precondition(!saved.sidebarOpen && saved.sidebarWidth == 319, "toolbar choice must be on disk before quit")
        priorWindow.close()

        let next = makeSplit()
        let nextWindow = window(next)
        let nextChrome = MacChrome.sidebarCheckChrome(window: nextWindow)

        nextChrome.setSidebarAvailable(false)
        nextChrome.restoreSidebar(open: saved.sidebarOpen, width: saved.sidebarWidth) { _ in preconditionFailure("restore must not save a new width") }
        nextChrome.setSidebarAvailable(true)
        precondition(!next.isSidebarOpen, "relaunch through iPod must retain saved closed choice")
        nextChrome.toggleSidebar()
        await reopened(next, at: 319)
        verifyWidth(next, 319, "button reopens the reloaded sidebar at its saved width")
        nextWindow.close()
        log("PASS: toolbar close persists before debounce and restores through iPod on relaunch")
    }
    log("PASS: sidebar first layout, iPod-to-Music restoration and resize retain saved width")
}
/// The target must remain reachable outside the one-point representable wrappers.
@MainActor
private func checkColumnResizeTarget() {
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
    let wrapper = NSView(frame: NSRect(x: 250, y: 0, width: 1, height: 500))
    let line = ColumnResizeLine(frame: wrapper.bounds)
    wrapper.addSubview(line)
    host.addSubview(wrapper)
    let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    line.layoutSubtreeIfNeeded()
    func verify(_ x: CGFloat) {
        for offset: CGFloat in [-3, 0, 3] {
            precondition(host.hitTest(NSPoint(x: x + offset, y: 200)) === line.grabber,
                         "list edge must receive input across the same 9 pt target as the sidebar")
        }
    }
    verify(250.5)
    wrapper.setFrameOrigin(NSPoint(x: 320, y: 0))
    verify(320.5)
    wrapper.isHidden = true
    precondition(host.hitTest(NSPoint(x: 320.5, y: 200)) !== line.grabber, "hidden lists must not retain a floating target")
    wrapper.isHidden = false
    verify(320.5)
    var resized = 0.0, saved = 0.0
    line.grabber.width = 250
    line.grabber.onResize = { resized = $0 }
    line.grabber.onResizeEnd = { saved = $0 }
    func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: host.convert(NSPoint(x: x, y: 200), to: nil),
                          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    line.grabber.mouseDown(with: event(.leftMouseDown, 323))
    line.grabber.mouseDragged(with: event(.leftMouseDragged, 363))
    line.grabber.mouseUp(with: event(.leftMouseUp, 363))
    precondition(resized == 290 && saved == 290, "wide edge must preserve live resize and saved width")
    // An unlaid-out detail pane must not cause the overlay to become a third split pane.
    let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
    split.isVertical = true
    let left = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 500))
    let detail = NSView(frame: NSRect(x: 201, y: 0, width: 699, height: 500))
    split.addSubview(left); split.addSubview(detail)
    let delayedWindow = NSWindow(contentRect: split.bounds, styleMask: [.titled], backing: .buffered, defer: false)
    delayedWindow.isReleasedWhenClosed = false
    delayedWindow.contentView = split
    defer { delayedWindow.close() }
    detail.setFrameSize(NSSize(width: 0, height: 500))
    let row = NSView(frame: NSRect(x: 0, y: 0, width: 0, height: 500))
    let narrow = NSView(frame: NSRect(x: 250, y: 0, width: 1, height: 500))
    let delayedLine = ColumnResizeLine(frame: narrow.bounds)
    detail.addSubview(row); row.addSubview(narrow); narrow.addSubview(delayedLine)
    precondition(split.subviews.count == 2 && delayedLine.grabber.superview == nil,
                 "an unlaid-out list must never insert a target among the native split panes")
    row.setFrameSize(NSSize(width: 699, height: 500))
    precondition(split.subviews.count == 2 && delayedLine.grabber.superview === row,
                 "target must attach inside the detail row when the first layout arrives")
    log("PASS: secondary-list edge is reachable through narrow wrappers, follows geometry/hiding and saves drags")
}
/// Frame illumination must use the exact panel cut, including when AppKit flips coordinates.
@MainActor
private final class GlassGeometryCheckView: NSView {
    var usesFlippedCoordinates = false
    override var isFlipped: Bool { usesFlippedCoordinates }
}

@MainActor
private func checkGlassFrameAlignment() {
    for flipped in [false, true] {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 650))
        let frame = GlassFrameRelief(frame: root.bounds)
        root.addSubview(frame)
        let split = GlassGeometryCheckView(frame: NSRect(x: CGFloat(mediaRailWidth), y: 0,
                                                        width: 1000 - CGFloat(mediaRailWidth), height: 650))
        split.usesFlippedCoordinates = flipped
        split.autoresizingMask = [.width, .height]
        root.addSubview(split)
        let window = NSWindow(contentRect: root.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        let mask = ContainerMask(split, frameRelief: frame)
        func verify() {
            guard let panel = frame.panelRect else { preconditionFailure("frame must share the native panel geometry") }
            precondition(abs(panel.minX - CGFloat(mediaRailWidth)) < 0.01)
            precondition(abs(panel.minY - CGFloat(titleBarHeight)) < 0.01)
            precondition(abs(frame.bounds.width - panel.maxX - CGFloat(floatingPanelMargin)) < 0.01)
            precondition(abs(frame.bounds.height - panel.maxY - CGFloat(floatingPanelMargin)) < 0.01,
                         "bottom return must be exactly the panel margin, not a flipped top band")
            precondition(frame.layer?.borderWidth == 0 && frame.layer?.mask == nil,
                         "only AppKit may draw the native outer outline")
        }
        verify()
        window.setContentSize(NSSize(width: 1200, height: 750))
        window.layoutIfNeeded()
        verify()
        withExtendedLifetime(mask) {}
        window.close()
    }
    log("PASS: frame and panel share exact top/right/bottom geometry in both coordinate orientations and after resize")
}
#endif
#endif
