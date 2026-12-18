import Foundation
import LibraryKit

/// The game folders, their contents, and the result of the user's last action.
@MainActor public final class GameBrowser {
    public let didChange = ChangeSignal()
    public private(set) var catalog = GameCatalog.Snapshot()
    public private(set) var loaded = false
    public private(set) var message = ""
    private let load: (PortableLibraryStore, Bool) async -> GameCatalog.Snapshot
    private let instructions: (URL) async -> URL?

    public init(load: @escaping (PortableLibraryStore, Bool) async -> GameCatalog.Snapshot,
                instructions: @escaping (URL) async -> URL?) {
        self.load = load
        self.instructions = instructions
    }

    private var arrangedSource: [AlbumInfo] = []
    private var arrangedOptions: AlbumBrowserOptions?
    private var arranged: [AlbumInfo] = []

    /// The games in the grid's order; the same array until the folders or the sort change.
    public func games(arranged options: AlbumBrowserOptions) -> [AlbumInfo] {
        if arrangedOptions == options, arrangedSource.sameStorage(as: catalog.games) { return arranged }
        arrangedSource = catalog.games
        arrangedOptions = options
        arranged = options.arranging(catalog.games)
        return arranged
    }

    private var titleFilter = IncrementalSearch<AlbumInfo>(words: { FastSearch.fold($0.title) })
    private var search = IncrementalSearch.albums

    /// The grid's games: those the section filter keeps by title, then those of the window's search.
    public func grid(arranged options: AlbumBrowserOptions, filter: String, search query: String)
        -> (items: [AlbumInfo], counter: String?, cover: EmptyStateContent?) {
        let filter = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = games(arranged: options)
        let filtered = titleFilter.filter(source, query: filter)
        let items = search.filter(filtered, query: query)
        let counter = SectionCounter.shown(items.count, .games, query: filter)
        let cover = items.isEmpty && !source.isEmpty ? EmptyStateContent.noResults("games", filtered.isEmpty ? filter : query) : nil
        return (items, counter, cover)
    }

    public var summary: String {
        let count = catalog.games.count
        return count == 0 ? "No games" : "\(count) game\(count == 1 ? "" : "s")"
    }
    public var emptyTitle: String { loaded ? "No Games Yet" : "Loading…" }
    public static let emptyMessage = "Add a folder of iPod games (.ipg), such as iTunes Media/iPod Games. Each game shows its cover and publisher, like an album."
    public static let addFolder = "Add Folder…"
    public static let folderPrompt = "Choose a Folder of iPod Games"
    public static let folderButton = "Add Folder"
    public static func removeFolder(_ path: String) -> String { "Remove \(URL(fileURLWithPath: path).lastPathComponent)" }

    public func refresh(_ store: PortableLibraryStore?, force: Bool = false) async {
        guard let store else { return }
        let snapshot = await load(store, force)
        guard !Task.isCancelled else { return }
        catalog = snapshot
        loaded = true
        didChange.send()
    }

    public func add(_ folder: URL, store: PortableLibraryStore?, using add: (URL) async -> Bool) async {
        setMessage("")
        guard await add(folder) else { setMessage("Couldn't add the folder."); return }
        await refresh(store, force: true)
    }

    public func remove(_ id: UUID, store: PortableLibraryStore?, using remove: (UUID) async -> Bool) async {
        guard await remove(id) else { setMessage("Couldn't remove the folder."); return }
        await refresh(store, force: true)
    }

    public func open(_ id: String) async -> URL? {
        guard let page = await instructions(URL(fileURLWithPath: id)) else {
            setMessage("This game has no instructions."); return nil
        }
        setMessage("")
        return page
    }

    public func refuseDrop(count: Int, device: String) -> Bool {
        // Copying alone cannot supply the authorization that iTunes writes for click-wheel games.
        setMessage("\(count) game\(count == 1 ? "" : "s") for \(device): installing games on an iPod isn't possible yet.")
        return false
    }

    private func setMessage(_ text: String) { message = text; didChange.send() }
}
