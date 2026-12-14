#if canImport(AppKit)
import AppKit
import AppLogic
import MediaKit
import MetadataKit

/// Interactive "Review matches" window for album-grouped batch metadata and lyrics lookups.
/// Empty fields are pre-checked; conflicting non-empty fields show side-by-side values and default
/// to unchecked until approved by the user.
@MainActor
final class ReviewMatchesController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = ReviewMatchesController()

    private enum RowItem {
        case album(BatchMetadataCoordinator.AlbumProposal)
        case trackHeader(albumIndex: Int, trackIndex: Int, track: BatchMetadataCoordinator.TrackProposal)
        case fieldChange(albumIndex: Int, trackIndex: Int, changeIndex: Int, change: BatchMetadataCoordinator.FieldChange)
        case artwork(albumIndex: Int, trackIndex: Int, proposal: BatchMetadataCoordinator.TrackProposal)
        case lyrics(albumIndex: Int, trackIndex: Int, proposal: BatchMetadataCoordinator.TrackProposal)
    }

    private var proposals: [BatchMetadataCoordinator.AlbumProposal] = []
    private var rows: [RowItem] = []
    private var onApply: (([BatchMetadataCoordinator.AlbumProposal]) -> Void)?

    private let summaryLabel = NSTextField(labelWithString: "")
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let acceptConflictsButton = NSButton(title: "Accept Conflicts", target: nil, action: nil)
    private let emptyOnlyButton = NSButton(title: "Empty Fields Only", target: nil, action: nil)
    private let applyButton = NSButton(title: "Apply Changes", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Review Matches"
        win.minSize = NSSize(width: 620, height: 400)
        win.isReleasedWhenClosed = false
        super.init(window: win)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(proposals: [BatchMetadataCoordinator.AlbumProposal], onApply: @escaping ([BatchMetadataCoordinator.AlbumProposal]) -> Void) {
        self.proposals = proposals
        self.onApply = onApply
        rebuildRows()
        refreshSummary()
        tableView.reloadData()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        summaryLabel.font = .systemFont(ofSize: 12, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let cols: [(String, String, CGFloat)] = [
            ("apply", "", 28),
            ("item", "Track / Field", 230),
            ("current", "Current", 210),
            ("proposed", "Found", 240),
        ]
        for (id, title, width) in cols {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.resizingMask = id == "apply" ? [] : .autoresizingMask
            tableView.addTableColumn(c)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 24

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyOnlyButton.target = self; emptyOnlyButton.action = #selector(selectEmptyOnly)
        emptyOnlyButton.translatesAutoresizingMaskIntoConstraints = false
        acceptConflictsButton.target = self; acceptConflictsButton.action = #selector(acceptAllConflicts)
        acceptConflictsButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.target = self; cancelButton.action = #selector(cancelPressed)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        applyButton.target = self; applyButton.action = #selector(applyPressed)
        applyButton.keyEquivalent = "\r"
        if #available(macOS 11, *) { applyButton.bezelStyle = .rounded }
        applyButton.translatesAutoresizingMaskIntoConstraints = false

        for v: NSView in [summaryLabel, scrollView, emptyOnlyButton, acceptConflictsButton, cancelButton, applyButton] {
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            summaryLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            summaryLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: applyButton.topAnchor, constant: -12),

            emptyOnlyButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            emptyOnlyButton.centerYAnchor.constraint(equalTo: applyButton.centerYAnchor),

            acceptConflictsButton.leadingAnchor.constraint(equalTo: emptyOnlyButton.trailingAnchor, constant: 8),
            acceptConflictsButton.centerYAnchor.constraint(equalTo: applyButton.centerYAnchor),

            applyButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            applyButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),

            cancelButton.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: applyButton.centerYAnchor),
        ])
    }

    private func rebuildRows() {
        var next: [RowItem] = []
        for (aIdx, album) in proposals.enumerated() {
            next.append(.album(album))
            for (tIdx, trackProp) in album.trackProposals.enumerated() {
                next.append(.trackHeader(albumIndex: aIdx, trackIndex: tIdx, track: trackProp))
                for (cIdx, change) in trackProp.changes.enumerated() {
                    next.append(.fieldChange(albumIndex: aIdx, trackIndex: tIdx, changeIndex: cIdx, change: change))
                }
                if trackProp.artworkURL != nil {
                    next.append(.artwork(albumIndex: aIdx, trackIndex: tIdx, proposal: trackProp))
                }
                switch trackProp.lyricsOutcome {
                case .matched, .instrumental, .notFound, .cachedSkip:
                    next.append(.lyrics(albumIndex: aIdx, trackIndex: tIdx, proposal: trackProp))
                case .alreadyHasLyrics:
                    break
                }
            }
        }
        rows = next
    }

    private func refreshSummary() {
        let emptyReady = proposals.reduce(0) { $0 + $1.emptyFieldCount }
        let conflicts = proposals.reduce(0) { $0 + $1.conflictCount }
        let lyricsFound = proposals.reduce(0) { $0 + $1.lyricsMatchCount }
        let actionable = proposals.flatMap(\.trackProposals).filter(\.hasAnyPendingWork).count
        summaryLabel.stringValue = "\(proposals.count) album\(proposals.count == 1 ? "" : "s") · \(emptyReady) empty field\(emptyReady == 1 ? "" : "s") pre-selected · \(conflicts) conflict\(conflicts == 1 ? "" : "s") · \(lyricsFound) lyrics matched · \(actionable) track\(actionable == 1 ? "" : "s") queued"
        applyButton.isEnabled = actionable > 0
    }

    @objc private func selectEmptyOnly() {
        for aIdx in proposals.indices {
            for tIdx in proposals[aIdx].trackProposals.indices {
                for cIdx in proposals[aIdx].trackProposals[tIdx].changes.indices {
                    let conflict = proposals[aIdx].trackProposals[tIdx].changes[cIdx].isConflict
                    proposals[aIdx].trackProposals[tIdx].changes[cIdx].isAccepted = !conflict
                }
            }
        }
        rebuildRows()
        refreshSummary()
        tableView.reloadData()
    }

    @objc private func acceptAllConflicts() {
        for aIdx in proposals.indices {
            for tIdx in proposals[aIdx].trackProposals.indices {
                for cIdx in proposals[aIdx].trackProposals[tIdx].changes.indices {
                    proposals[aIdx].trackProposals[tIdx].changes[cIdx].isAccepted = true
                }
            }
        }
        rebuildRows()
        refreshSummary()
        tableView.reloadData()
    }

    @objc private func cancelPressed() {
        window?.close()
    }

    @objc private func applyPressed() {
        let final = proposals
        window?.close()
        onApply?(final)
    }

    @objc private func toggleCheckbox(_ sender: NSButton) {
        let row = sender.tag
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .fieldChange(let aIdx, let tIdx, let cIdx, _):
            proposals[aIdx].trackProposals[tIdx].changes[cIdx].isAccepted = sender.state == .on
        case .artwork(let aIdx, let tIdx, _):
            proposals[aIdx].trackProposals[tIdx].applyArtwork = sender.state == .on
        case .lyrics(let aIdx, let tIdx, _):
            proposals[aIdx].trackProposals[tIdx].applyLyrics = sender.state == .on
        default:
            break
        }
        rebuildRows()
        refreshSummary()
        tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(0..<tableView.numberOfColumns))
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue, rows.indices.contains(row) else { return nil }
        let item = rows[row]

        if colID == "apply" {
            switch item {
            case .fieldChange(_, _, _, let ch):
                return checkboxCell(checked: ch.isAccepted, enabled: true, row: row)
            case .artwork(_, _, let prop):
                return checkboxCell(checked: prop.applyArtwork, enabled: true, row: row)
            case .lyrics(_, _, let prop) where prop.isActionableLyrics:
                return checkboxCell(checked: prop.applyLyrics, enabled: true, row: row)
            default:
                return NSView()
            }
        }

        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.font = .systemFont(ofSize: 12)

        switch (item, colID) {
        case (.album(let alb), "item"):
            tf.stringValue = "\(alb.albumTitle) — \(alb.artistName)"
            tf.font = .systemFont(ofSize: 12, weight: .bold)
        case (.album(let alb), "proposed"):
            tf.stringValue = alb.matchSource ?? ""
            tf.textColor = .secondaryLabelColor
        case (.trackHeader(_, _, let prop), "item"):
            tf.stringValue = "  \(prop.track.title)"
            tf.font = .systemFont(ofSize: 12, weight: .semibold)
        case (.trackHeader(_, _, let prop), "proposed"):
            tf.stringValue = prop.matchSource ?? "No metadata match"
            tf.textColor = .secondaryLabelColor
        case (.fieldChange(_, _, _, let ch), "item"):
            tf.stringValue = "    \(ch.field.rawValue)"
            tf.textColor = ch.isConflict ? .systemOrange : .labelColor
        case (.fieldChange(_, _, _, let ch), "current"):
            tf.stringValue = ch.currentValue ?? "(empty)"
            tf.textColor = ch.currentValue == nil ? .tertiaryLabelColor : .secondaryLabelColor
        case (.fieldChange(_, _, _, let ch), "proposed"):
            tf.stringValue = ch.proposedValue
            tf.textColor = ch.isConflict ? .systemOrange : .labelColor
        case (.artwork, "item"):
            tf.stringValue = "    Album Artwork"
        case (.artwork, "current"):
            tf.stringValue = "(missing)"
            tf.textColor = .tertiaryLabelColor
        case (.artwork, "proposed"):
            tf.stringValue = "Download cover art"
        case (.lyrics, "item"):
            tf.stringValue = "    Lyrics"
        case (.lyrics(_, _, let prop), "proposed"):
            switch prop.lyricsOutcome {
            case .matched(_, let synced, let source):
                tf.stringValue = synced != nil ? "Synced LRC + plain text (\(source))" : "Plain text (\(source))"
            case .instrumental(let source):
                tf.stringValue = "Instrumental (\(source)) — no tag written"
                tf.textColor = .secondaryLabelColor
            case .cachedSkip(let status):
                tf.stringValue = status == .instrumental ? "Instrumental (cached)" : "Not found (cached)"
                tf.textColor = .tertiaryLabelColor
            case .notFound:
                tf.stringValue = "Not found"
                tf.textColor = .tertiaryLabelColor
            case .alreadyHasLyrics:
                tf.stringValue = "Already present"
                tf.textColor = .tertiaryLabelColor
            }
        default:
            break
        }
        return tf
    }

    private func checkboxCell(checked: Bool, enabled: Bool, row: Int) -> NSView {
        let btn = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleCheckbox(_:)))
        btn.state = checked ? .on : .off
        btn.isEnabled = enabled
        btn.tag = row
        return btn
    }
}
#endif
