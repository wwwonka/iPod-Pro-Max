import AppAssets
import Foundation

/// Portable asset selection. The UI's custom volume icon always takes precedence over this catalog.
public enum DeviceIconCatalog {
    public static func name(for generation: IPodGeneration, color: String? = nil) -> String {
        let color = color?.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "") ?? ""
        func colored(_ prefix: String, fallback: String, available: [String]) -> String {
            let aliases = ["grey":"DarkGray", "gray":"DarkGray", "spacegray":"SpaceGray", "spacegrey":"SpaceGray", "u2":"BlackRed", "productred":"Red", "(product)red":"Red"]
            let desired = color == "black" && available.contains("DarkGray") ? "DarkGray"
                : aliases[color] ?? available.first(where: { $0.lowercased() == color }) ?? fallback
            return prefix + "-" + (available.contains(desired) ? desired : fallback)
        }
        switch generation {
        case .first, .second: return "iPod1"
        case .third: return "iPod2"
        case .fourth: return colored("iPod4", fallback: "White", available: ["White","BlackRed"])
        case .photo: return colored("iPod5", fallback: "White", available: ["White","BlackRed"])
        case .mini1: return colored("iPod3", fallback: "Silver", available: ["Silver","Blue","Gold","Green","Pink"])
        case .mini2: return ["blue","green","pink"].contains(color) ? colored("iPod3B", fallback: "Blue", available: ["Blue","Green","Pink"]) : "iPod3-Silver"
        case .video1, .video2: return colored("iPod6", fallback: "White", available: ["White","Black","BlackRed"])
        case .classic1, .classic2, .classic3: return colored("iPod11", fallback: "Silver", available: ["Silver","Black"])
        case .nano1: return colored("iPod7", fallback: "White", available: ["White","Black"])
        case .nano2: return colored("iPod9", fallback: "Silver", available: ["Silver","Black","Blue","Green","Pink","Red"])
        case .nano3: return colored("iPod12", fallback: "Silver", available: ["Silver","Black","Blue","Green","Pink","Red"])
        case .nano4, .nano5:
            return colored(generation == .nano4 ? "iPod15" : "iPod16", fallback: "Silver", available: ["Silver","Black","Blue","Green","Orange","Pink","Purple","Red","Yellow"])
        case .nano6: return colored("iPod17", fallback: "Silver", available: ["Silver","Blue","DarkGray","Green","Orange","Pink","Red"])
        case .nano7:
            if ["green","purple","yellow","darkgray","black","gray","grey"].contains(color) {
                return colored("iPod18", fallback: "DarkGray", available: ["Green","Purple","Yellow","DarkGray"])
            }
            return colored("iPod18A", fallback: "Silver", available: ["Silver","Blue","Gold","Pink","Red","SpaceGray"])
        case .shuffle1: return "iPod128"
        case .shuffle2:
            if ["purple","red"].contains(color) { return colored("iPod130C", fallback: "Red", available: ["Purple","Red"]) }
            return colored("iPod130", fallback: "Silver", available: ["Silver","Blue","Green","Orange","Pink"])
        case .shuffle3: return colored("iPod132", fallback: "Silver", available: ["Silver","Blue","DarkGray","Green","Pink"])
        case .shuffle4:
            if color == "orange" { return "iPod133-Orange" }
            if ["green","purple","yellow","darkgray","black","gray","grey"].contains(color) {
                return colored("iPod133B", fallback: "DarkGray", available: ["Green","Purple","Yellow","DarkGray"])
            }
            return colored("iPod133D", fallback: "Silver", available: ["Silver","Blue","Gold","Pink","Red","SpaceGray"])
        case .touch: return "SidebariPodTouch1"
        case .iphone: return "SidebariPhone1"
        case .ipad: return "SidebariPad1"
        case .unknown: return "iPodGeneric"
        }
    }
    public static func url(for device: IPodDevice) -> URL? {
        url(named: name(for: device.generation, color: device.modelInfo?.color))
    }
    public static func url(named name: String) -> URL? {
        guard !name.contains("/"), !name.contains("..") else { return nil }
        // The manually assembled Mac app carries these in Contents/Resources. SwiftPM tests/runs
        // use the module resource bundle. The PNG catalog can be consumed by future GTK/WinUI views.
        if let resources = Bundle.main.resourceURL {
            let url = resources.appendingPathComponent("DeviceIcons/PNG/" + name + ".png")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return AppAssets.bundle.url(forResource: name, withExtension: "png", subdirectory: "DeviceIcons/PNG")
    }
}
