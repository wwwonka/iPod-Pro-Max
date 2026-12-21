#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import AppLogic

extension MacChrome {
    /// AppKit lazily creates the window's focus-ring surface on first focus, which skips the
    /// initial zoom-in animation; priming once behind an invisible 1x1 view wakes it before ⌘F.
    func installFocusRingPrimer(on window: NSWindow) {
        guard !hasPrimedFocusRing, focusRingPrimeObserver == nil,
              ProcessInfo.processInfo.environment["IPPM_CHECK_PLAYER"] == nil,
              ProcessInfo.processInfo.environment["IPPM_PLAYER_PREVIEW"] == nil else { return }
        if window.isKeyWindow {
            primeFocusRing(in: window)
            return
        }
        focusRingPrimeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.primeFocusRing(in: window)
            }
        }
    }

    private func primeFocusRing(in window: NSWindow) {
        guard !hasPrimedFocusRing, window.isKeyWindow else { return }
        hasPrimedFocusRing = true
        if let observer = focusRingPrimeObserver {
            NotificationCenter.default.removeObserver(observer)
            focusRingPrimeObserver = nil
        }
        guard window.firstResponder === window || window.firstResponder == nil,
              let content = window.contentView else { return }
        let primer = FocusRingPrimerView(frame: NSRect(x: 10, y: 10, width: 1, height: 1))
        primer.alphaValue = 0.001
        content.addSubview(primer)
        _ = window.makeFirstResponder(primer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak window, weak primer] in
            MainActor.assumeIsolated {
                guard let primer else { return }
                if let window, window.firstResponder === primer {
                    window.makeFirstResponder(nil)
                }
                primer.removeFromSuperview()
            }
        }
    }

    func isCurrentSearchOwner(_ owner: AnyObject) -> Bool {
        search.isOwner(ObjectIdentifier(owner))
    }

    func updateSearchCallback(owner: AnyObject, onChange: @escaping (String) -> Void) {
        guard search.isOwner(ObjectIdentifier(owner)) else { return }
        onSearchChange = onChange
    }

    func deliverSearchChange(_ value: String) {
        search.delivered(value)
        onSearchChange(value)
    }

    func updateGlobalSearchPanelLayout() {
        guard let window, let content = window.contentView else { return }
        if globalSearchPanel.superview == nil { content.addSubview(globalSearchPanel, positioned: .above, relativeTo: nil) }
        let fieldRect = searchField.convert(searchField.bounds, to: content)
        let width: CGFloat = 360
        let height = globalSearchPanel.frame.height
        let x = min(max(8, fieldRect.minX), max(8, content.bounds.width - width - 8))
        let y = max(8, fieldRect.minY - height - 6)
        globalSearchPanel.frame = NSRect(x: x, y: y, width: width, height: height)
    }

    func scheduleGlobalSearch(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let editor = searchField.currentEditor() as? NSTextView
        if editor?.hasMarkedText() == true {
            dismissGlobalSearch(restoreFocus: false)
            return
        }
        guard !trimmed.isEmpty else {
            dismissGlobalSearch(restoreFocus: false)
            return
        }

        globalSearchGeneration &+= 1
        let generation = globalSearchGeneration
        globalSearchTask?.cancel()
        updateGlobalSearchPanelLayout()
        globalSearchPanel.isHidden = false
        globalSearchPanel.set(.loading)
        updateGlobalSearchPanelLayout()

        let model = AppModel.shared
        globalSearchTask = Task { @MainActor [weak self, weak model] in
            guard let self, let model else { return }
            let results = await model.globalSearch.search(trimmed, limit: 20)
            guard !Task.isCancelled, generation == self.globalSearchGeneration,
                  self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            if results.isEmpty { self.globalSearchPanel.set(.empty) }
            else { self.globalSearchPanel.set(.results(results)) }
            self.updateGlobalSearchPanelLayout()
        }
    }

    func dismissGlobalSearch(restoreFocus: Bool) {
        globalSearchGeneration &+= 1
        globalSearchTask?.cancel()
        globalSearchTask = nil
        globalSearchPanel.isHidden = true
        if restoreFocus, let window {
            window.makeFirstResponder(searchField)
            searchField.revealCaret()
        }
    }

    func openGlobalSearchResult(_ result: GlobalSearchResult) {
        AppModel.shared.navigation.open(result.destination)
        dismissGlobalSearch(restoreFocus: false)
        window?.makeFirstResponder(nil)
    }

    static func globalSearchThumbnail(_ result: GlobalSearchResult) -> URL? {
        let model = AppModel.shared
        switch result.destination {
        case .podcastShow(let id), .podcastEpisode(let id, _):
            if let showID = UUID(uuidString: id),
               let show = model.podcasts.show(id: showID) {
                return model.podcasts.artworkURL(for: show)
            }
            return nil
        case .musicTrack, .musicArtist, .musicAlbum, .playlist, .audiobook, .audiobookChapter, .video, .page:
            guard let key = result.artworkKey,
                  let store = model.session.loaded?.store else { return nil }
            return store.artwork.appendingPathComponent("\(key).jpg")
        }
    }

    /// A page's marker asks for the search, or gives it up.
    func setSearch(owner: AnyObject, visible: Bool, prompt: String, text: String, onChange: @escaping (String) -> Void) {
        installFindMenuItem()
        // Pages own the query and whether the native field is shown.
        if visible {
            let ownerChanged = search.claim(ObjectIdentifier(owner))
            onSearchChange = onChange
            let field = searchField
            let promptChanged = field.placeholderString != prompt
            if promptChanged { field.setPrompt(prompt) }
            if let shown = search.pageText(text, editing: field.currentEditor() != nil, ownerChanged: ownerChanged),
               field.stringValue != shown {
                field.stringValue = shown
            }
            if ownerChanged || promptChanged || field.isHidden == hasSearchHiddenState {
                updateSearchVisibility()
            }
        } else if search.release(ObjectIdentifier(owner)) {
            updateSearchVisibility()
        }
    }

    private var hasSearchHiddenState: Bool {
        search.hasOwner && !searchCollapsed
    }

    private var searchCollapsed: Bool {
        guard let window else { return false }
        return search.collapsed(windowWidth: window.frame.width)
    }

    /// Shows the field, the magnifier, or neither, for the page and the window's width.
    func updateSearchVisibility(relayoutSynchronously: Bool = false) {
        let display = window.map { search.display(windowWidth: $0.frame.width) } ?? (search.hasOwner ? .field : .hidden)
        let nextFieldHidden = display != .field
        let nextButtonHidden = display != .button
        guard nextFieldHidden != searchField.isHidden || nextButtonHidden != searchButton.isHidden else { return }
        searchField.isHidden = nextFieldHidden
        searchButton.isHidden = nextButtonHidden
        if relayoutSynchronously {
            layoutPlayerHeader()
        } else {
            scheduleTitleAreaRelayout()
        }
    }

    func observeWindowWidthForSearch(_ window: NSWindow) {
        guard searchResizeObserver == nil else { return }
        searchResizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSearchVisibility(); self?.layoutPlayerHeader(); self?.updateGlobalSearchPanelLayout() }
        }
    }

    @objc func expandSearch(_ sender: Any?) {
        search.expand()
        updateSearchVisibility(relayoutSynchronously: true)
        // The field has to be on screen before it can take the focus.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let editor = self.searchField.currentEditor(),
                   self.window?.firstResponder === editor || self.window?.firstResponder === self.searchField {
                    editor.selectAll(nil)
                } else {
                    self.window?.makeFirstResponder(self.searchField)
                }
                self.searchField.revealCaret()
            }
        }
    }

    /// ⌘F: puts the cursor in the search field (shown only on the pages that search).
    @available(macOS 11.0, *)
    @objc func findInPage(_ sender: Any?) {
        if searchCollapsed { expandSearch(nil); return }
        if let editor = searchField.currentEditor(),
           window?.firstResponder === editor || window?.firstResponder === searchField {
            editor.selectAll(nil)
            return
        }
        window?.makeFirstResponder(searchField)
    }

    /// ⌘F works whatever the menus hold (the Edit menu can be rebuilt after we add to it): the key
    /// is caught here while a page with a search field is shown, and selects the integrated search field.
    func installFindShortcut(_ window: NSWindow) {
        guard findMonitor == nil else { return }
        findMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let self, let window, event.window === window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "f", self.search.canFind else { return event }
            if #available(macOS 11.0, *) { MainActor.assumeIsolated { self.findInPage(nil) } }
            return nil
        }
    }

    /// ⌘[ / ⌘← go back like the Back chevron; Tab / Shift-Tab move between the sidebar and the content.
    func installNavigationKeys(_ window: NSWindow) {
        guard navigationKeyMonitor == nil else { return }
        navigationKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, window.attachedSheet == nil else { return event }
            return MainActor.assumeIsolated { Self.handleNavigationKey(event, in: window) ? nil : event }
        }
    }

    static func handleNavigationKey(_ event: NSEvent, in window: NSWindow) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let responder = window.firstResponder
        let editing = responder is NSText || responder is NSTextView || responder is NSTextField
        guard let action = KeyboardNavigation.action(keyCode: event.keyCode, command: flags.contains(.command),
                                                     shift: flags.contains(.shift), option: flags.contains(.option),
                                                     control: flags.contains(.control), editingText: editing) else { return false }
        switch action {
        case .back:
            let navigation = AppModel.shared.navigation
            guard navigation.canGoBack else { return false }
            navigation.closeDetail()
        case .switchFocus:
            if responder is MusicDropOutlineView { PageFocusMemory.shared.restoreContent() }
            else { PageFocusMemory.focusSidebar(in: window) }
        }
        return true
    }

    /// Adds "Find…" ⌘F to the Edit menu, once the app's menus exist.
    func installFindMenuItem(attempt: Int = 0) {
        guard #available(macOS 11.0, *) else { return }
        guard let edit = NSApp.mainMenu?.items.first(where: { $0.title == "Edit" })?.submenu else {
            if attempt < 10 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in MainActor.assumeIsolated { self?.installFindMenuItem(attempt: attempt + 1) } } }
            return
        }
        guard !edit.items.contains(where: { $0.action == #selector(findInPage(_:)) }) else { return }
        let find = NSMenuItem(title: "Find…", action: #selector(findInPage(_:)), keyEquivalent: "f")
        find.target = self
        edit.addItem(.separator())
        edit.addItem(find)
    }

    @objc func searchFieldAction(_ sender: Any?) {
        let event = NSApp.currentEvent
        let typed = event?.type == .keyDown
        if (searchField.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        if typed,
           event?.keyCode == 36 || event?.keyCode == 76,
           !globalSearchPanel.isHidden,
           let _ = globalSearchPanel.selectedResult {
            globalSearchPanel.openSelected()
            return
        }
        if !PlayerHeaderRules.Search.submits(returnKey: typed && (event?.keyCode == 36 || event?.keyCode == 76),
                                             typed: typed, text: searchField.stringValue) {
            searchField.revealCaret()
            return
        }
        searchFilterWork?.cancel()
        deliverSearchChange(searchField.stringValue)
        searchField.revealCaret()
    }

    // MARK: Integrated player header

    private func isPointInToolbar(_ locationInWindow: NSPoint) -> Bool {
        guard let header = playerHeader else { return false }
        let local = header.convert(locationInWindow, from: nil)
        return header.bounds.contains(local)
    }

    func suspendSearchEditingForDeactivation() {
        let editor = searchField.currentEditor() as? NSTextView
        let isFocused = searchField.editing || editor != nil || window?.firstResponder === searchField || (editor != nil && window?.firstResponder === editor)
        if isFocused {
            search.suspend(selection: editor.map { let r = $0.selectedRange(); return .init(location: r.location, length: r.length) })
            endSearchEditing(flushDisplay: true, collapsingExpanded: false, preserveForReactivation: true)
        }
    }

    func restoreSearchFocusOnActivationIfNeeded() {
        lastWindowActivationAt = ProcessInfo.processInfo.systemUptime
        lastWindowActivationAt = ProcessInfo.processInfo.systemUptime
        guard search.isSuspended, let window,
              MacWindowLifecycle.shared.isWindowVisuallyActive(window) else { return }
        let event = NSApp.currentEvent
        let clickedOutside = event.map { $0.type == .leftMouseDown && $0.window === window && !isPointInToolbar($0.locationInWindow) } ?? false
        let reactivation = search.reactivate(clickedOutsideHeader: clickedOutside, windowWidth: window.frame.width,
                                             textLength: (searchField.stringValue as NSString).length)
        guard reactivation != .none else { return }
        reactivatedSearchFromToolbarAt = ProcessInfo.processInfo.systemUptime
        guard case .focus(let selection) = reactivation else { expandSearch(nil); return }
        searchField.prepareForReactivationFocus()
        window.makeFirstResponder(searchField)
        if let selection, let editor = searchField.currentEditor() as? NSTextView {
            let length = (editor.string as NSString).length
            let location = min(selection.location, length)
            editor.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        }
        searchField.revealCaret()
    }

    func endSearchEditing(flushDisplay: Bool, collapsingExpanded: Bool = true, preserveForReactivation: Bool = false) {
        if !preserveForReactivation { search.forgetSuspension() }
        let editor = searchField.currentEditor()
        let active = searchField.editing || editor != nil || window?.firstResponder === searchField || (editor != nil && window?.firstResponder === editor)
        guard active else { return }
        if editor != nil {
            window?.endEditing(for: nil)
        }
        if let window, window.firstResponder === searchField || (editor != nil && window.firstResponder === editor) {
            window.makeFirstResponder(nil)
        }
        searchField.setEditing(false)
        if collapsingExpanded && search.endEditing(text: searchField.stringValue) {
            updateSearchVisibility(relayoutSynchronously: true)
        }
        if flushDisplay {
            searchField.displayIfNeeded()
            playerHeader?.displayIfNeeded()
            CATransaction.flush()
        }
    }

    func handleSearchPointerDown(_ event: NSEvent) -> NSEvent {
        dismissGlobalSearch(restoreFocus: false)
        if event.window === window && isPointInToolbar(event.locationInWindow),
           (ProcessInfo.processInfo.systemUptime - reactivatedSearchFromToolbarAt) < 0.15 {
            // Consume the single waking click that brought the app forward via the toolbar.
            reactivatedSearchFromToolbarAt = 0
            return event
        }
        reactivatedSearchFromToolbarAt = 0
        search.forgetSuspension()
        let editor = searchField.currentEditor()
        let active = searchField.editing || editor != nil || window?.firstResponder === searchField || (editor != nil && window?.firstResponder === editor)
        guard active else { return event }
        if event.window === window, !searchField.isHidden {
            let fieldRect = searchField.convert(searchField.bounds, to: nil)
            if fieldRect.contains(event.locationInWindow) {
                return event
            }
        }
        endSearchEditing(flushDisplay: true)
        return event
    }
}
#endif
