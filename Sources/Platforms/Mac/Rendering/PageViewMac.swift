#if canImport(AppKitBackend)
    import AppKit
    import AppKitBackend
    import MacTheme
    import AppLogic
    import SwiftCrossUI

    /// Draws a `PageSpec` with AppKit controls in a native scroll view.
    ///
    /// SwiftCrossUI only places this one view; AppKit lays out and scrolls the page. Each element is
    /// kept by its id and updated in place, so a toggle changes one checkbox and a resize is
    /// AppKit's own (the page is flipped: its top stays put).
    struct NativePage: NSViewRepresentable {
        var spec: PageSpec
        /// Where the content starts below the top of the window (it scrolls under the toolbar).
        var topInset: Double
        /// Extra height under the toolbar where the scrolled content is reflected (e.g. a tab strip).
        var reflectionBand: Double = 0
        var onEvent: (PageEvent) -> Void

        func makeNSView(context: Context) -> PageScrollView {
            PageScrollView(topInset: CGFloat(topInset), reflectionBand: CGFloat(reflectionBand))
        }
        func updateNSView(_ view: PageScrollView, context: Context) {
            view.send = onEvent
            view.apply(spec)
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: PageScrollView, context: Context) -> ViewSize {
            ViewSize(proposal.width ?? Double(PageControlStyle.maximumWidth), proposal.height ?? PageControlStyle.defaultHeight)
        }
    }

    // MARK: Scroll view and document

    @MainActor
    final class PageScrollView: NSScrollView {
        var send: (PageEvent) -> Void = { _ in }
        private let document = PageFlippedView()
        private let stack = NSStackView()
        private var blocks: [String: PageBlockView] = [:]
        private var current: PageSpec?
        private let reflectionBand: CGFloat

        init(topInset: CGFloat, reflectionBand: CGFloat) {
            self.reflectionBand = reflectionBand
            super.init(frame: .zero)
            drawsBackground = false
            hasVerticalScroller = true
            autohidesScrollers = true
            // The content's own inset clears the toolbar; the scroller starts under it.
            automaticallyAdjustsContentInsets = false
            contentInsets = NSEdgeInsets()
            scrollerInsets = NSEdgeInsets(top: CGFloat(titleBarHeight), left: 0, bottom: 0, right: 0)

            document.translatesAutoresizingMaskIntoConstraints = false
            documentView = document
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = PageControlStyle.blockGap
            stack.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(stack)
            let clip = contentView
            let fill = stack.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -PageControlStyle.pageSideInset)
            fill.priority = .defaultHigh
            NSLayoutConstraint.activate([
                document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
                document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
                document.topAnchor.constraint(equalTo: clip.topAnchor),
                document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
                stack.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -PageControlStyle.pageBottomInset),
                stack.centerXAnchor.constraint(equalTo: document.centerXAnchor),
                stack.widthAnchor.constraint(lessThanOrEqualToConstant: PageControlStyle.maximumWidth),
                stack.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -PageControlStyle.pageSideInset),
                fill,
            ])
            // The document is as tall as its content (or the window, whichever is taller).
            let hug = document.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: topInset + PageControlStyle.pageBottomInset)
            hug.priority = .defaultLow
            hug.isActive = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The scroller runs to the bottom: the panel's corners stay square while this page shows.
            MacChrome.shared.setSquarePanelCorners(window != nil)
            guard window != nil else { return }
            // Every arrival shows the page's top.
            contentView.scroll(to: .zero)
            ContentReflectionView.register(self, includesToolbar: true, extraBand: reflectionBand)
            ContentReflectionView.refreshToolbarMask()
        }

        /// The toolbar reflection clips this view to the part below the bar, measured in the
        /// window: it's measured again whenever the page takes a new size (it arrives at 0×0).
        private var measuredSize: NSSize = .zero
        override func layout() {
            super.layout()
            guard bounds.size != measuredSize, window != nil else { return }
            measuredSize = bounds.size
            ContentReflectionView.refreshToolbarMask()
        }

        func apply(_ spec: PageSpec) {
            guard spec != current else { return }
            current = spec
            var views: [PageBlockView] = []
            var kept: [String: PageBlockView] = [:]
            for block in spec.blocks {
                let view = blocks[block.id].flatMap { $0.accepts(block) ? $0 : nil } ?? Self.make(block)
                view.send = { [weak self] in self?.send($0) }
                view.update(block)
                kept[block.id] = view
                views.append(view)
            }
            blocks = kept
            if stack.arrangedSubviews != views as [NSView] {
                stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for view in views {
                    stack.addArrangedSubview(view)
                    if view.fillsWidth { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
                }
            }
            ContentReflectionView.refreshToolbarMask()
        }

        private static func make(_ block: PageBlock) -> PageBlockView {
            switch block {
            case .header: return PageHeaderView()
            case .banner: return PageBannerView()
            case .storage: return PageStorageView()
            case .status: return PageStatusView()
            case .card: return PageCardView()
            case .buttons: return PageButtonsView()
            }
        }
    }

    final class PageFlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    /// One element of a page, updated in place.
    @MainActor
    class PageBlockView: NSView {
        var send: (PageEvent) -> Void = { _ in }
        var fillsWidth: Bool { true }
        init() {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { fatalError() }
        func accepts(_ block: PageBlock) -> Bool { false }
        func update(_ block: PageBlock) {}
    }
#endif
