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
struct PageSpec: Equatable {
    var blocks: [PageBlock]
}

/// The colours a page may use, mapped by each renderer to its system palette.
enum PageTone: Equatable {
    case accent, purple, orange, pink, green, gray, red, free
}

enum PageBlock: Equatable {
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

    var id: String {
        switch self {
        case .header: return "header"
        case .storage: return "storage"
        case let .banner(id, _, _, _, _), let .status(id, _, _, _), let .card(id, _, _, _), let .buttons(id, _, _):
            return id
        }
    }
}

struct PageHeader: Equatable {
    /// Where the icon comes from: a volume whose own icon is shown (a symbol stands in meanwhile).
    var volumePath: String
    var name: String
    /// Whether the name can be edited in place; the new name arrives as `PageEvent.renamed`.
    var renamable: Bool
    var subtitle: String
    var details: [PageDetail]
    /// The iPod shown, for its model's own picture when the volume has no custom icon.
    var device: IPodDevice? = nil
    /// What the name accepts (a FAT32 volume label is stricter than an iTunes name).
    var nameRules: DeviceNameInputRules = .general
}

struct PageDetail: Equatable {
    var icon: String?
    var text: String
}

struct PageStorage: Equatable {
    struct Segment: Equatable { var tone: PageTone; var bytes: Int64 }
    struct Legend: Equatable { var tone: PageTone; var name: String; var value: String; var detail: String? }
    var total: Int64
    var segments: [Segment]
    var legend: [Legend]
    /// Shown after the legend, e.g. "2 TB total".
    var totalLabel: String?
    /// A warning under the legend, e.g. why some contents couldn't be read.
    var warning: String?
}

struct PageButton: Equatable {
    var id: String
    var title: String
    var icon: String? = nil
    var enabled = true
    /// The page's main action, drawn with the accent colour.
    var prominent = false
    var help: String? = nil
}

enum PageRow: Equatable {
    case toggle(id: String, title: String, isOn: Bool, enabled: Bool = true, indent: Bool = false)
    /// One choice among options, shown as radio buttons or as a pop-up menu.
    case choice(id: String, label: String, options: [String], selected: Int, style: ChoiceStyle)
    case caption(id: String, text: String, indent: Bool = false)
    case divider(id: String)

    enum ChoiceStyle: Equatable { case radio, menu }

    var id: String {
        switch self {
        case let .toggle(id, _, _, _, _), let .choice(id, _, _, _, _), let .caption(id, _, _), let .divider(id):
            return id
        }
    }
}

/// What the user did on a page, by element id.
enum PageEvent: Equatable {
    case toggled(String, Bool)
    case chose(String, Int)
    case pressed(String)
    case renamed(String)
}
