import Foundation
import LibraryKit
import MediaKit

/// The folders this computer gives the library: opens the library they make, adds and removes
/// folders, and reads them again. One at a time, each after the edits waiting to be saved.
@MainActor
public final class LibrarySources {
    public let didChange = ChangeSignal()
    /// True while folders are being read.
    public private(set) var scanning = false { didSet { didChange.send() } }
    /// The audiobooks found, and their chapters.
    public private(set) var audiobooks: [AudiobookEntry] = []
    public private(set) var audiobookRows: [TrackRow] = []

    /// The library just read is shown; what depends on it follows before the scan ends.
    var onOpened: (LoadedPortableLibrary, Library) async -> Void = { _, _ in }
    /// What went wrong or is missing, for the player.
    var say: (String) -> Void = { _ in }

    private let session: LibrarySession, settings: SettingsController
    private let root: URL?

    /// `root`: the iPod that keeps the library, or nil for the one the app runs from.
    init(session: LibrarySession, settings: SettingsController, root: URL? = nil) {
        self.session = session
        self.settings = settings
        self.root = root
    }

    /// Opens the library. `refresh` reads its folders again; without it, what was saved shows at once.
    /// A folder given here becomes the library's first one of its kind.
    public func open(musicFolder: URL? = nil, audiobooksFolder: URL? = nil, refresh: Bool) async {
        do {
            try await session.exclusive { try await load(musicFolder: musicFolder, audiobooksFolder: audiobooksFolder, refresh: refresh) }
        } catch { say("Couldn't load library: \(error.localizedDescription)") }
    }

    @discardableResult
    public func add(_ kind: String, folder: URL) async -> Bool {
        guard let kind = SourceKind(rawValue: kind) else { return false }
        return await add(kind, folder: folder)
    }

    @discardableResult
    public func add(_ kind: SourceKind, folder: URL) async -> Bool {
        do {
            try await session.exclusive {
                let store = try store()
                try await Task.detached(priority: .utility) { _ = try store.addSource(kind: kind, path: folder.path) }.value
                try await reread(kind, store: store)
            }
            return true
        } catch {
            say("Couldn't add folder: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    public func remove(_ id: UUID) async -> Bool {
        do {
            return try await session.exclusive {
                let store = try store()
                let source = try await Task.detached(priority: .utility) { () throws -> KnownSource? in
                    let host = try store.data.readChecked(KnownHosts.self, from: "known_hosts.json")?.hosts.first { $0.id == store.hostID }
                    guard let source = host?.sources.first(where: { $0.id == id }) else { return nil }
                    try store.removeSource(id: id)
                    return source
                }.value
                guard let source else { return false }
                try await reread(source.kind, store: store, removedPath: source.path)
                return true
            }
        } catch {
            say("Couldn't remove folder: \(error.localizedDescription)")
            return false
        }
    }

    private func store() throws -> PortableLibraryStore {
        guard let store = session.loaded?.store else { throw PortableLoading.LoadingError.noRoot }
        return store
    }

    /// Reads again what a folder of this kind feeds. Call from inside `exclusive`.
    private func reread(_ kind: SourceKind, store: PortableLibraryStore, removedPath: String? = nil) async throws {
        switch kind {
        case .music, .audiobooks: try await load(refresh: true, removed: removedPath.map { (kind, $0) })
        case .photos: _ = await PhotoInventory.shared.load(store, refresh: true)
        case .games: _ = await GameCatalog.shared.load(store, refresh: true)
        default: break
        }
        settings.attach(store)
    }

    private func load(musicFolder: URL? = nil, audiobooksFolder: URL? = nil, refresh: Bool, removed: (kind: SourceKind, path: String)? = nil) async throws {
        scanning = true
        defer { scanning = false }
        do {
            let loaded = try await PortableLoading.load(folder: musicFolder ?? Self.folderFromArguments, audiobooksFolder: audiobooksFolder, refresh: refresh,
                                                        removedKind: removed?.kind, removedSourcePath: removed?.path, root: root)
            let (indexed, books) = await Task.detached(priority: .userInitiated) {
                (Library.portable(loaded.cache, source: loaded.store.hostFolder.url.path, artworkFolder: loaded.store.artwork),
                 AudiobookEntry.books(from: loaded.cache.tracks.filter(\.isAudiobook)))
            }.value
            audiobooks = books
            audiobookRows = AudiobookEntry.rows(books)
            session.install(loaded, indexed: indexed)
            await onOpened(loaded, indexed)
            if !loaded.configured { say("Choose your music folder with +.") }
        } catch {
            // The window still opens, on an empty library.
            if session.library == nil { session.library = Library.portable(PortableLibraryCache(), source: "") }
            throw error
        }
    }

    /// `--music-folder <path>`: the library's music folder, given at launch.
    private static let folderFromArguments: URL? = {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--music-folder"), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }()
}
