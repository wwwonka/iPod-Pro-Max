#if canImport(AppKitBackend)
import AppKit
import AppLogic
import MacTheme

/// The frosted header under the toolbar once the page's own header has scrolled away: back
/// (albums), title, subtitle, Play, Shuffle and "…", with a playlist's columns under them.
@MainActor final class CompactPageHeaderView: NSView {
    var onBack: () -> Void = {}
    var onPlay: () -> Void = {}
    var onShuffle: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }

    private var chrome: FrostedHeaderChrome!
    private weak var scroll: NSScrollView?
    let backButton = ToolbarPlaybackButton()
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    let play = CircleButton(symbolName: "play.fill", size: 11)
    let shuffle = CircleButton(symbolName: "shuffle", size: 11)
    let more = CircleButton(symbolName: "ellipsis")
    private let rule = NSBox()
    private(set) var columns: PlaylistColumnHeader?

    private var controlsWidth: CGFloat = 0
    func controlsFrame(preferred: CGFloat) -> CGRect {
        if preferred != controlsWidth { controlsWidth = preferred; needsLayout = true }
        let count = [more, shuffle, play].filter { !$0.isHidden }.count
        return CompactHeaderStyle.controlsFrame(width: bounds.width, buttonCount: count, preferred: preferred)
    }

    var barHeight: CGFloat { CompactHeaderStyle.height + (columns == nil ? 0 : AlbumPageStyle.headerHeight) }

    init(scrollView: NSScrollView) {
        scroll = scrollView
        super.init(frame: .zero)
        chrome = FrostedHeaderChrome(installingIn: self)
        title.font = .systemFont(ofSize: CompactHeaderStyle.titleSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: CompactHeaderStyle.subtitleSize)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        backButton.isBordered = false
        backButton.imageScaling = .scaleNone
        backButton.setSymbol("chevron.left", size: 13, animated: false)
        for (button, label, action) in [(backButton as NSButton, AlbumPageText.back, #selector(backClicked)),
                                        (play, AlbumPageText.play, #selector(playClicked)),
                                        (shuffle, AlbumPageText.shuffle, #selector(shuffleClicked)),
                                        (more, AlbumPageText.more, #selector(moreClicked))] {
            button.target = self; button.action = action
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        rule.boxType = .custom
        rule.borderWidth = 0
        rule.fillColor = NSColor.labelColor.withAlphaComponent(CompactHeaderStyle.ruleOpacity)
        for view in [backButton, title, subtitle, play, shuffle, more, rule] as [NSView] { addSubview(view) }
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func configure(title: String, subtitle: String, tint: NSColor, showsBack: Bool, showsTransport: Bool) {
        self.title.stringValue = title
        self.subtitle.stringValue = subtitle
        play.fill = tint; shuffle.fill = tint
        // A playlist's "…" is filled like its header's.
        more.fill = showsBack ? nil : tint
        backButton.isHidden = !showsBack
        play.isHidden = !showsTransport; shuffle.isHidden = !showsTransport
        needsLayout = true
    }

    func showColumns() {
        guard columns == nil else { return }
        let header = PlaylistColumnHeader()
        columns = header
        addSubview(header)
        needsLayout = true
    }

    /// The plate comes at once (the pinned columns must not blink); what is on it fades in.
    func setShown(_ shown: Bool) {
        guard isHidden == shown else { return }
        isHidden = !shown
        guard shown else { return }
        for view in [backButton, title, subtitle, play, shuffle, more] as [NSView] where !view.isHidden {
            view.wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            fade.duration = ViewTransitionTiming.reducedFade
            view.layer?.add(fade, forKey: "compactFade")
        }
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        chrome.placeContactShadow(for: self, in: scroll)
    }
    override func viewDidHide() { super.viewDidHide(); chrome.hideShadow() }
    override func viewDidUnhide() { super.viewDidUnhide(); chrome.placeContactShadow(for: self, in: scroll) }

    override func layout() {
        super.layout()
        chrome.layout(in: self, scrollView: scroll, drawHairlines: false)
        if isHidden { chrome.hideShadow() }
        let buttons = [more, shuffle, play].filter { !$0.isHidden }
        for (button, frame) in zip(buttons, CompactHeaderStyle.buttonFrames(width: bounds.width, count: buttons.count)) {
            button.frame = frame
        }
        let text = CompactHeaderStyle.textFrames(width: bounds.width, buttonCount: buttons.count, controlsWidth: controlsWidth)
        title.frame = text.title
        subtitle.frame = text.subtitle
        backButton.frame = NSRect(x: AlbumPageStyle.backInset, y: (CompactHeaderStyle.height - AlbumPageStyle.backSize) / 2,
                                  width: AlbumPageStyle.backSize, height: AlbumPageStyle.backSize)
        rule.frame = NSRect(x: CompactHeaderStyle.margin, y: CompactHeaderStyle.height - CompactHeaderStyle.ruleHeight,
                            width: max(0, bounds.width - 2 * CompactHeaderStyle.margin), height: CompactHeaderStyle.ruleHeight)
        columns?.frame = NSRect(x: 0, y: CompactHeaderStyle.height, width: bounds.width, height: AlbumPageStyle.headerHeight)
    }

    @objc private func backClicked() { onBack() }
    @objc private func playClicked() { onPlay() }
    @objc private func shuffleClicked() { onShuffle() }
    @objc private func moreClicked() { onMore(more) }
}
#endif
