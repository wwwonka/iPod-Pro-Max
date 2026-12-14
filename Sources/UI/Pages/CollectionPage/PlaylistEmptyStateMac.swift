#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// Centered symbol, title, and message shown beneath the header when a playlist has no songs.
@MainActor final class PlaylistEmptyStateView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")

    var content: EmptyStateContent = PlaylistKind.standard.emptyState {
        didSet {
            guard content != oldValue else { return }
            applyContent()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.contentTintColor = .secondaryLabelColor
        title.font = .systemFont(ofSize: AlbumPageStyle.emptyTitleSize, weight: .bold)
        title.alignment = .center
        message.font = .systemFont(ofSize: AlbumPageStyle.emptyTextSize)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        for view in [icon, title, message] as [NSView] { addSubview(view) }
        applyContent()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func applyContent() {
        icon.image = systemSymbol(content.icon, pointSize: AlbumPageStyle.emptySymbolSize)
        icon.image?.isTemplate = true
        title.stringValue = content.title
        message.stringValue = content.message
        needsLayout = true
    }

    func place(width: CGFloat, topMin: CGFloat, availableHeight: CGFloat) {
        // The title and message are centred in the space under the header; the symbol sits
        // above them, never closer to the header than a symbol's height.
        let textWidth = min(AlbumPageStyle.emptyMaxTextWidth, width - AlbumPageStyle.emptySideMargins)
        let titleH = ceil(title.intrinsicContentSize.height)
        let textH = ceil(message.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let words = titleH + AlbumPageStyle.emptyGap + textH
        let total = AlbumPageStyle.emptyIconSize + AlbumPageStyle.emptyGap + words
        let y = topMin + max(AlbumPageStyle.emptyMinimumTop, ((availableHeight - words) / 2).rounded() - AlbumPageStyle.emptyBottomInset)
        frame = NSRect(x: 0, y: y, width: width, height: total)
        icon.frame = NSRect(x: (width - AlbumPageStyle.emptyIconSize) / 2, y: total - AlbumPageStyle.emptyIconSize, width: AlbumPageStyle.emptyIconSize, height: AlbumPageStyle.emptyIconSize)
        title.frame = NSRect(x: 0, y: textH + AlbumPageStyle.emptyGap, width: width, height: titleH)
        message.frame = NSRect(x: (width - textWidth) / 2, y: 0, width: textWidth, height: textH)
    }
}
#endif
