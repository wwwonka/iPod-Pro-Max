import AppLogic
#if canImport(AppKitBackend)
    import AppKit
    import AppLogic

    /// Each page keeps the list the user last worked in, like an app of its own: back on a page (from
    /// another section, a swipe or the sidebar), that list gets the keyboard focus again, so its
    /// selection shows in the accent color instead of the gray of an inactive list.
    @MainActor
    final class PageFocusMemory {
        static let shared = PageFocusMemory()

        /// A list, found again by its kind and its place among the lists of that kind in the window.
        private struct ListRef { let kind: String; let index: Int }
        private var lists: [SidebarItem: ListRef] = [:]
        private var page: SidebarItem?
        private weak var window: NSWindow?
        private var observation: NSKeyValueObservation?

        static func keyCode(_ event: NSEvent, is code: UInt16) -> Bool {
            let modifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.numericPad, .capsLock])
            return modifiers.isEmpty && event.keyCode == code
        }

        static func sidebar(in window: NSWindow) -> MusicDropOutlineView? {
            var found: MusicDropOutlineView?
            func walk(_ view: NSView) {
                if let outline = view as? MusicDropOutlineView { found = outline; return }
                view.subviews.forEach(walk)
            }
            walk(window.contentView ?? NSView())
            return found
        }

        static func rail(in window: NSWindow) -> MediaRailView? {
            var found: MediaRailView?
            func walk(_ view: NSView) {
                if let rail = view as? MediaRailView { found = rail; return }
                view.subviews.forEach(walk)
            }
            walk(window.contentView ?? NSView())
            return found
        }

        /// Called by a content view only for its own left-edge key. Fields and menus never call this.
        static func leaveContentLeft(_ event: NSEvent, in window: NSWindow?, atLeftEdge: Bool) {
            guard atLeftEdge, let window, keyCode(event, is: 123) else { return }
            focusSidebar(in: window)
        }

        static func focusSidebar(in window: NSWindow) {
            guard let outline = sidebar(in: window) else { return }
            window.makeFirstResponder(outline)
        }

        static func focusRail(in window: NSWindow) {
            rail(in: window)?.focusCurrentSection()
        }

        func restoreContent() {
            guard let page else { return }
            restoreFocus(for: page, allowSidebarTransition: true)
        }

        /// Called with every sidebar update; acts when the page changes.
        func show(_ page: SidebarItem, in window: NSWindow?) {
            guard let window else { return }
            if window !== self.window {
                self.window = window
                observation = window.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
                    MainActor.assumeIsolated { self?.responderChanged(in: window) }
                }
            }
            guard page != self.page else { return }
            self.page = page
            // The new page's lists are built in this same update; focus once they're in the window.
            DispatchQueue.main.async { [weak self] in self?.restoreFocus(for: page) }
        }

        private func contentLists(in window: NSWindow) -> [NSTableView] {
            var found: [NSTableView] = []
            func walk(_ view: NSView) {
                if let table = view as? NSTableView {
                    // Not the sidebar (nor a swipe's peek of it).
                    if !(table is MusicDropOutlineView), !table.isHiddenOrHasHiddenAncestor, table.window != nil { found.append(table) }
                    return
                }
                view.subviews.forEach(walk)
            }
            if let content = window.contentView { walk(content) }
            return found
        }

        private func responderChanged(in window: NSWindow) {
            guard let page, let view = window.firstResponder as? NSView else { return }
            var table: NSView? = view
            while let candidate = table, !(candidate is NSTableView) { table = candidate.superview }
            guard let table = table as? NSTableView, !(table is MusicDropOutlineView) else { return }
            let kind = NSStringFromClass(type(of: table))
            let index = contentLists(in: window).filter { NSStringFromClass(type(of: $0)) == kind }.firstIndex { $0 === table } ?? 0
            lists[page] = ListRef(kind: kind, index: index)
        }

        private func restoreFocus(for page: SidebarItem, allowSidebarTransition: Bool = false) {
            guard page == self.page, let window else { return }
            // Never take the focus from a field being typed in (search, rename…).
            if window.firstResponder is NSTextView || window.firstResponder is NSTextField { return }
            // A person navigating from the sidebar or rail stays there until they explicitly
            // enter the content with Right Arrow.
            if !allowSidebarTransition {
                if window.firstResponder is MusicDropOutlineView { return }
                if window.firstResponder is RailButton { return }
                if let responder = window.firstResponder as? NSView, responder.superview is MediaRailView { return }
            }
            let all = contentLists(in: window)
            var target: NSTableView?
            if let ref = lists[page] {
                let sameKind = all.filter { NSStringFromClass(type(of: $0)) == ref.kind }
                target = sameKind.indices.contains(ref.index) ? sameKind[ref.index] : sameKind.first
            }
            // Never visited: the list that shows a selection, else none.
            if target == nil { target = all.first { $0.selectedRow >= 0 } }
            guard let target, window.firstResponder !== target else { return }
            window.makeFirstResponder(target)
        }
    }
#endif
