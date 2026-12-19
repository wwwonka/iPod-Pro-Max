#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation
import MacTheme

/// Trailing favorite column cell: holds only the centered `FavoriteButton`.
final class FavoriteTrackCell: NSTableCellView {
    let favorite = FavoriteButton()
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { favorite.emphasized = backgroundStyle == .emphasized }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(favorite)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() {
        super.prepareForReuse()
        RevealMac.stop(layer)
    }
    override func layout() {
        super.layout()
        let size = TrackTableGeometry.controlSize
        // As far inside the card as the sync symbol on the other side.
        let shift = TrackTableGeometry.cardTrailing - TrackTableGeometry.cardLeading
        favorite.frame = NSRect(x: (bounds.width - size) / 2 - shift, y: (bounds.height - size) / 2, width: size, height: size)
    }
}

/// Sync selection symbol cell, also available offline.
final class SyncTrackCell: NSTableCellView {
    let checkbox = SyncSelectionSymbolButton(symbolSize: 11, toolTip: "Sync to iPod")
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(checkbox)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() {
        super.prepareForReuse()
        RevealMac.stop(layer)
    }
    func show(_ included: Bool, onToggle: @escaping () -> Void) {
        checkbox.applyIncluded(included)
        checkbox.onToggle = onToggle
    }
    func updateContext(hovered: Bool, selected: Bool, emphasized: Bool) {
        checkbox.isContextHovered = hovered
        checkbox.isContextSelected = selected
        checkbox.isEmphasizedContext = emphasized
    }
    override func layout() {
        super.layout()
        checkbox.frame = bounds
    }
}

/// Keep the text centered in the native row, regardless of the row-height preference.
/// Auxiliary views (`lead`, `lyrics`) are created lazily so text-only columns carry only `label`.
final class CenteredTrackCell: NSTableCellView {
    private static let lyricsImage = systemSymbol("quote.bubble", pointSize: 12)
    let label = NSTextField(labelWithString: "")
    private var lyrics: NSImageView?
    weak var table: NSTableView?
    // Both layout and auto-sizing use the actual inset of this column, including after a move.
    static func labelInsets(in table: NSTableView?, column: Int, artwork: Bool) -> (cover: CGFloat, left: CGFloat, right: CGFloat) {
        guard artwork else { return (0, 0, 2) }
        var inset: CGFloat = 0
        if let table, column >= 0, table.numberOfRows > 0, let header = table.headerView {
            let origin = table.frameOfCell(atColumn: column, row: 0).minX
            inset = max(0, header.headerRect(ofColumn: column).minX + TrackTableGeometry.headerPadding - origin)
        }
        return (inset, inset + 40, 20)
    }

    /// The cover, with ▶ and the bars as on every page of songs.
    private(set) var lead: SongLead?
    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }
    func showCover(_ url: URL?, of song: TrackRow, isShown: Bool) {
        if isShown, lead == nil {
            let view = SongLead(.cover(radius: PageMetrics.thumbRadius))
            addSubview(view)
            lead = view
            needsLayout = true
        }
        guard let lead else { return }
        if lead.isHidden == isShown { lead.isHidden = !isShown; needsLayout = true }
        if isShown { lead.showCover(url, songID: song.id) }
    }
    func setLyrics(_ available: Bool) {
        if available && lyrics == nil {
            let view = NSImageView()
            view.image = Self.lyricsImage
            view.contentTintColor = .secondaryLabelColor
            view.toolTip = "Lyrics available"
            addSubview(view)
            lyrics = view
            needsLayout = true
        }
        if let lyrics, lyrics.isHidden == available {
            lyrics.isHidden = !available
        }
    }
    override func layout() {
        super.layout()
        let reservesSpace = lead?.isHidden == false
        let index = reservesSpace ? (table?.column(for: self) ?? -1) : -1
        let insets = Self.labelInsets(in: table, column: index, artwork: reservesSpace)
        let start = insets.left
        lead?.frame = NSRect(x: insets.cover, y: (bounds.height - 32) / 2, width: 32, height: 32)
        label.frame = NSRect(x: start, y: (bounds.height - 18) / 2, width: max(0, bounds.width - start - insets.right), height: 18)
        lyrics?.frame = NSRect(x: max(0, bounds.width - 16), y: (bounds.height - 14) / 2, width: 14, height: 14)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() {
        super.prepareForReuse()
        RevealMac.stop(layer)
    }
}
#endif
