import Foundation
import iPodKit

/// A page described once, as data, and drawn by each platform with its own native controls
/// (AppKit on the Mac; WinUI and GTK renderers come with the port).
///
/// Adding, removing or rewording a row, or changing a rule that greys one out, is a change to
/// the description only, so it reaches every platform at once. Only a new *kind* of element
/// needs code in each renderer. Renderers keep each element by its `id` and update it in
/// place: a change of state touches the controls that changed and nothing is rebuilt.
///
/// See Docs/Décisions/0014-Pages décrites une fois, rendues en natif.md.
public struct PageSpec: Equatable {
    public var blocks: [PageBlock]
}

/// The colours a page may use, mapped by each renderer to its system palette.
public enum PageTone: Equatable {
    case accent, purple, orange, pink, green, gray, red, free
}

public enum PageBlock: Equatable {
    /// The page's title area: an icon, an optionally renamable name, a subtitle and small details.
    case header(PageHeader)
    /// A tinted notice across the page.
    case banner(id: String, tone: PageTone, icon: String, title: String, text: String)
    /// A storage bar with its legend.
    case storage(PageStorage)
    /// A status line in a box, with one button at its end.
    case status(id: String, title: String, text: String, button: PageButton)
    /// A titled group of rows.
    case card(id: String, title: String?, rows: [PageRow], enabled: Bool)
    /// A row of buttons, some at the start and some at the end.
    case buttons(id: String, leading: [PageButton], trailing: [PageButton])

    public var id: String {
        switch self {
        case .header: return "header"
        case .storage: return "storage"
        case let .banner(id, _, _, _, _), let .status(id, _, _, _), let .card(id, _, _, _), let .buttons(id, _, _):
            return id
        }
    }
}

public struct PageHeader: Equatable {
    /// Where the icon comes from: a volume whose own icon is shown (a symbol stands in meanwhile).
    public var volumePath: String
    public var name: String
    /// Whether the name can be edited in place; the new name arrives as `PageEvent.renamed`.
    public var renamable: Bool
    public var subtitle: String
    public var details: [PageDetail]
    /// The iPod shown, for its model's own picture when the volume has no custom icon.
    public var device: IPodDevice? = nil
    /// What the name accepts (a FAT32 volume label is stricter than an iTunes name).
    public var nameRules: DeviceNameInputRules = .general
}

public struct PageDetail: Equatable {
    public var icon: String?
    public var text: String
}

public struct PageStorage: Equatable {
    public struct Segment: Equatable { public var tone: PageTone; public var bytes: Int64 }
    public struct Legend: Equatable { public var tone: PageTone; public var name: String; public var value: String; public var detail: String? }
    public var total: Int64
    public var segments: [Segment]
    public var legend: [Legend]
    /// Shown after the legend, e.g. "2 TB total".
    public var totalLabel: String?
    /// A warning under the legend, e.g. why some contents couldn't be read.
    public var warning: String?
}

public struct PageButton: Equatable {
    public var id: String
    public var title: String
    public var icon: String? = nil
    public var enabled = true
    /// The page's main action, drawn with the accent colour.
    public var prominent = false
    public var help: String? = nil

    public init(id: String, title: String, icon: String? = nil, enabled: Bool = true, prominent: Bool = false, help: String? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.enabled = enabled
        self.prominent = prominent
        self.help = help
    }
}

public enum PageRow: Equatable {
    case toggle(id: String, title: String, isOn: Bool, enabled: Bool = true, indent: Bool = false)
    /// One choice among options, shown as radio buttons or as a pop-up menu.
    case choice(id: String, label: String, options: [String], selected: Int, style: ChoiceStyle)
    case caption(id: String, text: String, indent: Bool = false)
    case divider(id: String)

    public enum ChoiceStyle: Equatable { case radio, menu }

    public var id: String {
        switch self {
        case let .toggle(id, _, _, _, _), let .choice(id, _, _, _, _), let .caption(id, _, _), let .divider(id):
            return id
        }
    }
}

/// What the user did on a page, by element id.
public enum PageEvent: Equatable {
    case toggled(String, Bool)
    case chose(String, Int)
    case pressed(String)
    case renamed(String)
}
