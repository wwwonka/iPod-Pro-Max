import Foundation

public struct PlayerActivity: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case importing, sync, transcoding, download, notice }
    public enum State: Equatable, Sendable { case running, completed, failed }
    public var id: String
    public var kind: Kind
    public var title: String
    public var detail: String
    public var fraction: Double?
    public var state: State = .running
    public var started: Date
    public var cancellable: Bool
    public init(id: String, kind: Kind, title: String, detail: String = "", fraction: Double? = nil, started: Date = Date(), cancellable: Bool = true) {
        self.id = id; self.kind = kind; self.title = title; self.detail = detail
        self.fraction = fraction; self.started = started; self.cancellable = cancellable
    }
}

/// Selection policy independent of rendering, clocks or tasks. Failed activities remain until dismissed.
public struct PlayerActivityList: Sendable {
    public private(set) var items: [PlayerActivity] = []
    public private(set) var selectedID: String?
    public init() {}
    public var selected: PlayerActivity? { items.first { $0.id == selectedID } }
    public mutating func select(_ id: String?) {
        selectedID = id.flatMap { candidate in items.contains(where: { $0.id == candidate }) ? candidate : nil }
    }
    public mutating func update(_ activity: PlayerActivity) {
        if let index = items.firstIndex(where: { $0.id == activity.id }) { items[index] = activity }
        else { items.append(activity); selectedID = activity.id }
    }
    public mutating func remove(_ id: String) { items.removeAll { $0.id == id }; if selectedID == id { selectedID = nil } }
    public mutating func cycle(_ direction: Int) {
        let ids: [String?] = [nil] + items.map { Optional($0.id) }
        let index = ids.firstIndex(of: selectedID) ?? 0
        selectedID = ids[(index + direction + ids.count) % ids.count]
    }
}

