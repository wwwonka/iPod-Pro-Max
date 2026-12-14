#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import AppLogic
import Foundation

/// Leading favorite column cell: holds only the centered `FavoriteButton`.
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
    override func layout() {
        super.layout()
        favorite.frame = NSRect(x: ((bounds.width - 16) / 2).rounded(), y: ((bounds.height - 16) / 2).rounded(), width: 16, height: 16)
    }
}

/// Sync selection symbol cell, visible when an iPod is connected.
final class SyncTrackCell: NSTableCellView {
    let checkbox = SyncSelectionSymbolButton(symbolSize: 13, toolTip: "Sync to iPod")
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(checkbox)
    }
    required init?(coder: NSCoder) { fatalError() }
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
        let w: CGFloat = 16
        let h: CGFloat = 16
        checkbox.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }
}

/// Keep the text centered in the native row, regardless of the row-height preference.
/// Auxiliary views (`lead`, `lyrics`) are created lazily so text-only columns carry only `label`.
final class CenteredTrackCell: NSTableCellView {
    private static let lyricsImage = systemSymbol("quote.bubble", pointSize: 12)
    let label = NSTextField(labelWithString: "")
    private var lyrics: NSImageView?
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
        let start: CGFloat = reservesSpace ? 42 : 0
        lead?.frame = NSRect(x: 2, y: (bounds.height - 32) / 2, width: 32, height: 32)
        label.frame = NSRect(x: start, y: (bounds.height - 18) / 2, width: max(0, bounds.width - start - (reservesSpace ? 20 : 2)), height: 18)
        lyrics?.frame = NSRect(x: max(0, bounds.width - 16), y: (bounds.height - 14) / 2, width: 14, height: 14)
    }
    required init?(coder: NSCoder) { fatalError() }
}
#endif
