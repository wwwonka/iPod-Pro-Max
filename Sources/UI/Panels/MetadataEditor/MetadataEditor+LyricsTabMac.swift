#if canImport(AppKitBackend)
import AppKit
import AppLogic

extension MetadataEditorWindowController {
    func buildLyricsTab() -> NSView {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        lyricsScrollView = scroll

        lyricsTextView.font = .systemFont(ofSize: 13)
        lyricsTextView.isRichText = false
        lyricsTextView.isVerticallyResizable = true
        lyricsTextView.drawsBackground = false
        lyricsTextView.textContainerInset = NSSize(width: 20, height: 6)
        lyricsTextView.autoresizingMask = [.width]
        lyricsTextView.textContainer?.widthTracksTextView = true
        scroll.documentView = lyricsTextView

        let emptyTitle = NSTextField(labelWithString: "No Lyrics Available")
        emptyTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        emptyTitle.textColor = .secondaryLabelColor
        emptyTitle.alignment = .center

        let emptySubtitle = NSTextField(labelWithString: "There aren’t any lyrics available for this song.")
        emptySubtitle.font = .systemFont(ofSize: 12)
        emptySubtitle.textColor = .tertiaryLabelColor
        emptySubtitle.alignment = .center

        lyricsEmptyStateView.setViews([emptyTitle, emptySubtitle], in: .center)
        lyricsEmptyStateView.orientation = .vertical
        lyricsEmptyStateView.alignment = .centerX
        lyricsEmptyStateView.spacing = 4
        lyricsEmptyStateView.translatesAutoresizingMaskIntoConstraints = false
        lyricsEmptyStateView.isHidden = true

        host.addSubview(scroll)
        host.addSubview(lyricsEmptyStateView)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: host.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),

            lyricsEmptyStateView.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            lyricsEmptyStateView.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -10),
        ])
        return host
    }
}
#endif
