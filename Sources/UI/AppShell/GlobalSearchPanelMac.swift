#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic

@MainActor
final class GlobalSearchPanelMac: NSVisualEffectView, NSTableViewDataSource, NSTableViewDelegate {
    enum State {
        case loading
        case empty
        case results([GlobalSearchResult])
    }

    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let loading = NSTextField(labelWithString: "Searching…")
    private let empty = NSTextField(labelWithString: "No Results")
    private var results: [GlobalSearchResult] = []
    private var onOpen: (GlobalSearchResult) -> Void
    private var onThumbnail: (GlobalSearchResult) -> URL?

    init(onOpen: @escaping (GlobalSearchResult) -> Void,
         onThumbnail: @escaping (GlobalSearchResult) -> URL?) {
        self.onOpen = onOpen
        self.onThumbnail = onThumbnail
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.65).cgColor
        layer?.masksToBounds = true
        shadow = NSShadow()
        shadow?.shadowOffset = NSSize(width: 0, height: -3)
        shadow?.shadowBlurRadius = 12
        shadow?.shadowColor = NSColor.black.withAlphaComponent(0.22)

        table.dataSource = self
        table.delegate = self
        table.headerView = nil
        table.rowHeight = 48
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.target = self
        table.doubleAction = #selector(openClickedRow(_:))
        table.action = #selector(openClickedRow(_:))
        table.setAccessibilityLabel("Search results")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.focusRingType = .none

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        loading.font = .systemFont(ofSize: 12, weight: .medium)
        loading.textColor = .secondaryLabelColor
        loading.alignment = .center
        loading.isHidden = true
        loading.translatesAutoresizingMaskIntoConstraints = false
        addSubview(loading)

        empty.font = .systemFont(ofSize: 12, weight: .medium)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.isHidden = true
        empty.translatesAutoresizingMaskIntoConstraints = false
        addSubview(empty)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            loading.centerXAnchor.constraint(equalTo: centerXAnchor),
            loading.centerYAnchor.constraint(equalTo: centerYAnchor),
            empty.centerXAnchor.constraint(equalTo: centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ state: State) {
        switch state {
        case .loading:
            results = []
            table.reloadData()
            scroll.isHidden = true
            loading.isHidden = false
            empty.isHidden = true
            frame.size.height = 64
        case .empty:
            results = []
            table.reloadData()
            scroll.isHidden = true
            loading.isHidden = true
            empty.isHidden = false
            frame.size.height = 64
        case .results(let results):
            self.results = results
            table.reloadData()
            scroll.isHidden = false
            loading.isHidden = true
            empty.isHidden = true
            frame.size.height = CGFloat(min(360, max(48, results.count * 48)))
            if !results.isEmpty {
                table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                table.scrollRowToVisible(0)
            }
        }
        needsLayout = true
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        let current = table.selectedRow
        let next = max(0, min(results.count - 1, current < 0 ? 0 : current + offset))
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    var selectedResult: GlobalSearchResult? {
        let row = table.selectedRow
        guard row >= 0, row < results.count else { return nil }
        return results[row]
    }

    func openSelected() {
        guard let result = selectedResult else { return }
        onOpen(result)
    }

    @objc private func openClickedRow(_ sender: Any?) {
        openSelected()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let result = results[row]
        let view = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("globalSearchRow"), owner: nil)
            as? GlobalSearchRowView ?? GlobalSearchRowView()
        view.identifier = NSUserInterfaceItemIdentifier("globalSearchRow")
        view.configure(result: result, thumbnail: onThumbnail(result))
        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { true }

    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }
}

@MainActor
private final class GlobalSearchRowView: NSTableCellView {
    private let thumb = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let kind = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        thumb.frame = NSRect(x: 8, y: 6, width: 36, height: 36)
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 5
        thumb.layer?.masksToBounds = true
        thumb.imageScaling = .scaleProportionallyUpOrDown
        addSubview(thumb)

        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 52, y: 25, width: 220, height: 17)
        title.autoresizingMask = [.width]
        addSubview(title)

        subtitle.font = .systemFont(ofSize: 10.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.frame = NSRect(x: 52, y: 7, width: 220, height: 15)
        subtitle.autoresizingMask = [.width]
        addSubview(subtitle)

        kind.font = .systemFont(ofSize: 9.5, weight: .medium)
        kind.textColor = .secondaryLabelColor
        kind.alignment = .right
        kind.frame = NSRect(x: 274, y: 17, width: 78, height: 14)
        kind.autoresizingMask = [.minXMargin]
        addSubview(kind)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(result: GlobalSearchResult, thumbnail: URL?) {
        title.stringValue = result.title
        subtitle.stringValue = result.subtitle ?? ""
        kind.stringValue = Self.typeLabel(result.type)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel([result.title, Self.typeLabel(result.type), result.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))

        let image = thumbnail.flatMap(NSImage.init(contentsOf:))
        thumb.image = image
        if image == nil {
            let symbol = Self.symbolName(result.type)
            if #available(macOS 11.0, *) {
                thumb.image = NSImage(systemSymbolName: symbol, accessibilityDescription: Self.typeLabel(result.type))
            } else {
                thumb.image = systemSymbol(symbol, description: Self.typeLabel(result.type), pointSize: 16)
            }
            thumb.contentTintColor = .secondaryLabelColor
        } else {
            thumb.contentTintColor = nil
        }
    }

    private static func typeLabel(_ type: GlobalSearchResultType) -> String {
        switch type {
        case .song: return "Song"
        case .artist: return "Artist"
        case .album: return "Album"
        case .playlist: return "Playlist"
        case .podcastShow: return "Podcast"
        case .podcastEpisode: return "Episode"
        case .audiobook: return "Audiobook"
        case .audiobookChapter: return "Chapter"
        case .video: return "Video"
        }
    }

    private static func symbolName(_ type: GlobalSearchResultType) -> String {
        switch type {
        case .song: return "music.note"
        case .artist: return "person"
        case .album: return "square.stack"
        case .playlist: return "music.note.list"
        case .podcastShow, .podcastEpisode: return "podcasts"
        case .audiobook, .audiobookChapter: return "book"
        case .video: return "film"
        }
    }
}
#endif
