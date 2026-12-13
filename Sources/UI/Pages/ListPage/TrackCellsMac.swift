#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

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
/// Auxiliary views (`cover`, `lyrics`) are created lazily so text-only columns carry only `label`.
final class CenteredTrackCell: NSTableCellView {
    private static let lyricsImage = systemSymbol("quote.bubble", pointSize: 12)
    let label = NSTextField(labelWithString: "")
    private var lyrics: NSImageView?
    private var cover: NSImageView?
    private var url: URL?
    private var task: Task<Void, Never>?
    private var reservesSpace = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }
    func showArtwork(_ newURL: URL?, reservesSpace: Bool) {
        if self.reservesSpace != reservesSpace {
            self.reservesSpace = reservesSpace
            needsLayout = true
        }
        if reservesSpace && cover == nil {
            let imageView = NSImageView()
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.wantsLayer = true
            imageView.layer?.cornerRadius = 5
            imageView.layer?.masksToBounds = true
            addSubview(imageView)
            cover = imageView
            needsLayout = true
        }
        if let cover, cover.isHidden == reservesSpace {
            cover.isHidden = !reservesSpace
        }
        guard url != newURL || (reservesSpace && cover?.image == nil) else { return }
        url = newURL; task?.cancel()
        guard let newURL else {
            cover?.image = reservesSpace ? cover.map { AlbumArtwork.placeholder(for: $0) } : nil
            return
        }
        if let cached = ThumbnailStore.shared.cached(newURL, pixels: 64) {
            cover?.image = cached
            return
        }
        cover?.image = reservesSpace ? cover.map { AlbumArtwork.placeholder(for: $0) } : nil
        task = Task { [weak self] in
            let image = await ThumbnailStore.shared.image(newURL, pixels: 64)
            guard !Task.isCancelled, self?.url == newURL, let image else { return }
            self?.cover?.image = image
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if reservesSpace, url == nil, let cover {
            cover.image = AlbumArtwork.placeholder(for: cover)
        }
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
        let start: CGFloat = reservesSpace ? 42 : 0
        cover?.frame = NSRect(x: 2, y: (bounds.height - 32) / 2, width: 32, height: 32)
        label.frame = NSRect(x: start, y: (bounds.height - 18) / 2, width: max(0, bounds.width - start - (reservesSpace ? 20 : 2)), height: 18)
        lyrics?.frame = NSRect(x: max(0, bounds.width - 16), y: (bounds.height - 14) / 2, width: 14, height: 14)
    }
    required init?(coder: NSCoder) { fatalError() }
}
#endif
