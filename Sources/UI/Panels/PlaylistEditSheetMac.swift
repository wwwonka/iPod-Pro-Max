#if canImport(AppKitBackend)
import AppKit
import AppLogic

/// "Edit Playlist", as Apple Music shows it: a sheet with the cover, the name (selected, ready to
/// type over) and Cancel / Done. The cover can be replaced only where the service stores it.
@MainActor final class PlaylistEditSheet: NSWindow {
    private static let baseSize = NSSize(width: 380, height: 452)
    private static let descriptionHeight: CGFloat = 28
    private static let checkboxHeight: CGFloat = 18
    private static let coverSide: CGFloat = 220
    private let heading = NSTextField(labelWithString: "Edit Playlist")
    private let cover = NSImageView()
    private let chooseImage = NSButton(title: "Choose Image…", target: nil, action: nil)
    private let name = NSTextField()
    /// Only for a service playlist with a description (Spotify, YouTube Music).
    private let details = NSTextField()
    /// Only for a subscription that can keep unofficial songs out of the library.
    private let unofficial = NSButton(checkboxWithTitle: SubscriptionController.keepUnofficialOutTitle, target: nil, action: nil)
    private let rule = NSBox()
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private var pickedImage: URL?
    private var onDone: (String, URL?, String?, Bool?) -> Void = { _, _, _, _ in }
    private var editsDescription = false
    private var editsUnofficial = false
    private weak var host: NSWindow?

    /// `onDone` receives the trimmed name, the newly chosen image, if any, the description
    /// when one is edited (`description` non-nil, even empty, shows its field) and the state of the
    /// unofficial songs option when offered (`keepsUnofficialOut` non-nil shows its checkbox).
    static func present(on window: NSWindow, name: String, cover: NSImage?, canChangeCover: Bool,
                        description: String? = nil, keepsUnofficialOut: Bool? = nil,
                        onDone: @escaping (String, URL?, String?, Bool?) -> Void) {
        let sheet = PlaylistEditSheet(name: name, cover: cover, canChangeCover: canChangeCover, description: description,
                                      keepsUnofficialOut: keepsUnofficialOut)
        sheet.onDone = onDone
        sheet.host = window
        window.beginSheet(sheet)
        sheet.makeFirstResponder(sheet.name)
        sheet.name.currentEditor()?.selectAll(nil)
    }

    private init(name text: String, cover image: NSImage?, canChangeCover: Bool, description: String?,
                 keepsUnofficialOut: Bool?) {
        editsDescription = description != nil
        editsUnofficial = keepsUnofficialOut != nil
        let extra = (description != nil ? Self.descriptionHeight + 10 : 0)
            + (keepsUnofficialOut != nil ? Self.checkboxHeight + 10 : 0)
        let size = NSSize(width: Self.baseSize.width, height: Self.baseSize.height + extra)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        contentView = root

        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.alignment = .center
        cover.image = image.map(Self.centreSquare) ?? AlbumArtwork.placeholder(for: root)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 10
        cover.layer?.cornerCurve = .continuous
        cover.layer?.masksToBounds = true
        chooseImage.bezelStyle = .inline
        chooseImage.controlSize = .small
        chooseImage.target = self; chooseImage.action = #selector(pickImage)
        chooseImage.isHidden = !canChangeCover
        name.stringValue = text
        name.placeholderString = "Playlist Name"
        name.font = .systemFont(ofSize: 13)
        name.bezelStyle = .roundedBezel
        name.lineBreakMode = .byTruncatingTail
        name.target = self; name.action = #selector(finish)
        // Styled as the name above it; Return saves both, like Done.
        details.stringValue = description ?? ""
        details.placeholderString = "Description (Optional)"
        details.font = .systemFont(ofSize: 13)
        details.bezelStyle = .roundedBezel
        details.lineBreakMode = .byTruncatingTail
        details.target = self; details.action = #selector(finish)
        details.isHidden = description == nil
        unofficial.state = keepsUnofficialOut == true ? .on : .off
        unofficial.isHidden = keepsUnofficialOut == nil
        rule.boxType = .separator
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        cancel.target = self; cancel.action = #selector(dismiss)
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.target = self; done.action = #selector(finish)
        for view in [heading, cover, chooseImage, name, details, unofficial, rule, cancel, done] as [NSView] { root.addSubview(view) }

        let w = size.width, side = Self.coverSide, inset: CGFloat = 28
        heading.frame = NSRect(x: 0, y: 18, width: w, height: 20)
        cover.frame = NSRect(x: (w - side) / 2, y: 54, width: side, height: side)
        chooseImage.sizeToFit()
        chooseImage.frame.origin = NSPoint(x: ((w - chooseImage.frame.width) / 2).rounded(), y: cover.frame.maxY + 12)
        name.frame = NSRect(x: inset, y: cover.frame.maxY + 48, width: w - inset * 2, height: 28)
        details.frame = NSRect(x: inset, y: name.frame.maxY + 10, width: w - inset * 2, height: Self.descriptionHeight)
        unofficial.frame = NSRect(x: inset, y: (description != nil ? details : name).frame.maxY + 10,
                                  width: w - inset * 2, height: Self.checkboxHeight)
        rule.frame = NSRect(x: 0, y: size.height - 60, width: w, height: 1)
        for button in [cancel, done] { button.sizeToFit(); button.frame.size.width = max(button.frame.width, 80) }
        cancel.frame.origin = NSPoint(x: inset - 6, y: size.height - 46)
        done.frame.origin = NSPoint(x: w - inset + 6 - done.frame.width, y: size.height - 46)
    }

    override var canBecomeKey: Bool { true }

    @objc private func pickImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if #available(macOS 11.0, *) { panel.allowedContentTypes = [.image] }
        else { panel.allowedFileTypes = ["jpg", "jpeg", "png", "heic", "tiff", "webp", "bmp", "gif"] }
        panel.prompt = "Choose Cover"
        panel.beginSheetModal(for: self) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let self, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
                self.pickedImage = url
                // As it will be saved: the centre square, the way Spotify crops a cover too.
                self.cover.image = Self.centreSquare(image)
            }
        }
    }

    @objc private func finish() {
        let trimmed = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { NSSound.beep(); return }
        let result = (trimmed, pickedImage, editsDescription ? details.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
                      editsUnofficial ? unofficial.state == .on : nil)
        close(sheet: true)
        onDone(result.0, result.1, result.2, result.3)
    }

    @objc private func dismiss() { close(sheet: false) }

    private func close(sheet confirmed: Bool) {
        host?.endSheet(self, returnCode: confirmed ? .OK : .cancel)
        orderOut(nil)
    }

    private static func centreSquare(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let side = min(cg.width, cg.height)
        guard let square = cg.cropping(to: CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)) else { return image }
        return NSImage(cgImage: square, size: NSSize(width: side, height: side))
    }

    private final class FlippedView: NSView { override var isFlipped: Bool { true } }
}
#endif
