#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MediaKit

/// Full move-preview window shown before enabling "Keep Music folders organized" (ADR 0013).
@MainActor
final class OrganizePreviewController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = OrganizePreviewController()

    typealias Choice = MusicFolderOrganization.Choice

    private var moves: [LibraryOrganizer.PlannedMove] = []
    private var completion: ((Choice) -> Void)?

    private let summaryLabel = NSTextField(labelWithString: "")
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let enableOnlyButton = NSButton(title: "Enable Without Moving", target: nil, action: nil)
    private let enableAndMoveButton = NSButton(title: "Enable & Move Files", target: nil, action: nil)

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Keep Music Folders Organized"
        win.minSize = NSSize(width: 600, height: 340)
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func choice(for moves: [LibraryOrganizer.PlannedMove]) async -> Choice {
        await withCheckedContinuation { continuation in show(moves: moves) { continuation.resume(returning: $0) } }
    }

    private func show(moves: [LibraryOrganizer.PlannedMove], completion: @escaping (Choice) -> Void) {
        self.completion?(.cancel)
        self.moves = moves
        self.completion = completion
        summaryLabel.stringValue = "\(moves.count) file\(moves.count == 1 ? "" : "s") will be moved into Music/, Soundtracks/, and Classical/ subfolders. Review every move below before confirming:"
        enableAndMoveButton.title = "Enable & Move \(moves.count) File\(moves.count == 1 ? "" : "s")"
        tableView.reloadData()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        summaryLabel.font = .systemFont(ofSize: 12, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.maximumNumberOfLines = 2
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        for (id, title, width) in [
            ("song", "Song", 160.0),
            ("from", "Current Location", 280.0),
            ("to", "New Organized Path", 300.0),
        ] {
            let col = NSTableColumn(identifier: .init(id))
            col.title = title
            col.width = width
            col.resizingMask = .autoresizingMask
            tableView.addTableColumn(col)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 22

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.target = self; cancelButton.action = #selector(cancelClicked)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        enableOnlyButton.target = self; enableOnlyButton.action = #selector(enableOnlyClicked)
        enableOnlyButton.translatesAutoresizingMaskIntoConstraints = false
        enableAndMoveButton.target = self; enableAndMoveButton.action = #selector(enableAndMoveClicked)
        enableAndMoveButton.keyEquivalent = "\r"
        enableAndMoveButton.translatesAutoresizingMaskIntoConstraints = false

        for v: NSView in [summaryLabel, scrollView, cancelButton, enableOnlyButton, enableAndMoveButton] {
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            summaryLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            summaryLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: enableAndMoveButton.topAnchor, constant: -12),

            enableOnlyButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            enableOnlyButton.centerYAnchor.constraint(equalTo: enableAndMoveButton.centerYAnchor),

            enableAndMoveButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            enableAndMoveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),

            cancelButton.trailingAnchor.constraint(equalTo: enableAndMoveButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: enableAndMoveButton.centerYAnchor),
        ])
    }

    @objc private func cancelClicked() { finish(.cancel) }
    @objc private func enableOnlyClicked() { finish(.enableOnly) }
    @objc private func enableAndMoveClicked() { finish(.enableAndMove) }

    /// Closing the window is giving up.
    func windowWillClose(_ notification: Notification) { finish(.cancel) }

    private func finish(_ choice: Choice) {
        guard completion != nil else { return }
        let cb = completion
        completion = nil
        window?.close()
        cb?(choice)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { moves.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue, moves.indices.contains(row) else { return nil }
        let move = moves[row]
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingMiddle
        tf.font = .systemFont(ofSize: 11.5)
        switch colID {
        case "song": tf.stringValue = move.trackTitle
        case "from":
            tf.stringValue = relative(move.fromURL, under: move.rootURL)
            tf.textColor = .secondaryLabelColor
        case "to":
            tf.stringValue = relative(move.toURL, under: move.rootURL)
        default: break
        }
        return tf
    }

    private func relative(_ url: URL, under root: URL) -> String {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if url.path.hasPrefix(prefix) { return String(url.path.dropFirst(prefix.count)) }
        return url.lastPathComponent
    }
}
#endif
