import Foundation
import LibraryKit
import MediaKit

/// Keeps the Music folders filed by artist and album (ADR 0013): the choice made in Settings, the
/// moves the user accepts, their undo, and the library that follows its files. `LibraryOrganizer`
/// decides where each file goes; nothing moves before the user has seen it.
@MainActor
public final class MusicFolderOrganization {
    public typealias Moves = [LibraryOrganizer.PlannedMove]
    public enum Choice: Sendable { case cancel, enableOnly, enableAndMove }

    /// What the user is asked. Set once at launch; the defaults refuse, so nothing moves unseen.
    public struct Prompts {
        /// Every move to come, before the choice is turned on.
        public var review: (Moves) async -> Choice = { _ in .cancel }
        public var confirm: (Question) -> Bool = { _ in false }
        public init() {}
    }
    public var prompts = Prompts()

    struct Rules {
        var enabled = false
        var roots: [URL] = []
    }

    private let session: LibrarySession
    private let settings: SettingsController
    private let activity: PlayerActivityController

    public init(session: LibrarySession, settings: SettingsController, activity: PlayerActivityController) {
        self.session = session
        self.settings = settings
        self.activity = activity
    }

    /// The choice and the Music folders of this computer, as saved.
    var rules: Rules {
        guard let store = session.loaded?.store,
              let host = store.data.read(KnownHosts.self, from: "known_hosts.json")?.hosts.first(where: { $0.id == store.hostID })
        else { return Rules() }
        return Rules(enabled: host.isMusicFolderOrganized,
                     roots: host.sources.filter { $0.kind == .music }.map { URL(fileURLWithPath: $0.path) })
    }

    /// Turning it on first shows the files it would move; the user may move them, leave them where
    /// they are, or give up.
    public func setEnabled(_ enabled: Bool) async {
        guard let loaded = session.loaded else { return }
        let store = loaded.store
        guard enabled else {
            await save(false, store: store)
            activity.notice("Folder organization turned off.")
            return
        }
        let roots = rules.roots
        guard !roots.isEmpty else { return }
        let tracks = loaded.cache.tracks
        let moves = await Task.detached(priority: .utility) {
            LibraryOrganizer.planMoves(for: tracks, musicRoots: roots)
        }.value
        if moves.isEmpty {
            await save(true, store: store)
            activity.notice("Music folders are already organized.")
            return
        }
        switch await prompts.review(moves) {
        case .cancel:
            refreshSettings(enabled: false, store: store)
        case .enableOnly:
            await save(true, store: store)
            activity.notice("Folder organization enabled.")
        case .enableAndMove:
            await save(true, store: store)
            let id = "organize-folders-\(UUID().uuidString)"
            activity.begin(id, kind: .importing, title: "Organizing Music Folders")
            let result = await move(moves, label: "organize-enable", store: store)
            refreshSettings(enabled: true, store: store)
            activity.progress(id, detail: "Moved \(files(result.movedCount))", fraction: 1)
            activity.finish(id, error: result.failed.isEmpty ? nil : result.failed.joined(separator: " · "))
        }
    }

    public func undoLastMoves() async {
        guard let store = session.loaded?.store else { return }
        let rules = rules
        guard prompts.confirm(Question(
            title: "Undo the last folder organization moves?",
            detail: "Files moved in the most recent batch will be returned to their previous paths.",
            action: "Undo Moves")) else { return }
        let result = await Task.detached(priority: .utility) {
            LibraryOrganizer.undoLastBatch(hostFolder: store.hostFolder.url, musicRoots: rules.roots)
        }.value
        if !result.restored.isEmpty {
            session.write("organize-undo") { cache in
                for index in cache.tracks.indices {
                    if let path = result.restored[cache.tracks[index].path] { cache.tracks[index].path = path }
                }
            }
        }
        refreshSettings(enabled: rules.enabled, store: store)
        activity.notice(result.failed.isEmpty
            ? "Restored \(files(result.restored.count))."
            : "Undo incomplete: " + result.failed.joined(separator: "; "))
    }

    /// The files whose edited tags now belong elsewhere; none when the choice is off.
    func moves(for edited: [LibraryTrack]) -> Moves {
        let rules = rules
        return rules.enabled ? LibraryOrganizer.planMoves(for: edited, musicRoots: rules.roots) : []
    }

    /// Asks to move files after their tags changed, then moves them in the background.
    func offer(_ moves: Moves) {
        guard !moves.isEmpty, let store = session.loaded?.store else { return }
        let sample = moves.prefix(5).map {
            "• \($0.fromURL.lastPathComponent) → \($0.toURL.deletingLastPathComponent().lastPathComponent)/\($0.toURL.lastPathComponent)"
        }.joined(separator: "\n")
        guard prompts.confirm(Question(
            title: "Move \(files(moves.count)) to match updated tags?",
            detail: sample + (moves.count > 5 ? "\n…and \(moves.count - 5) more" : ""),
            action: "Move Files", cancel: "Keep Current Locations")) else { return }
        Task {
            let result = await move(moves, label: "organize-moves", store: store) { [activity] count in
                activity.notice("Moved \(count).")
            }
            if result.movedTrackPaths.isEmpty, !result.failed.isEmpty {
                activity.notice("Move failed: " + result.failed.joined(separator: "; "))
            }
        }
    }

    // MARK: Private

    /// Moves the files, then points the library at them. `saved` runs once the library is written.
    private func move(_ moves: Moves, label: String, store: PortableLibraryStore,
                      saved: ((String) -> Void)? = nil) async -> LibraryOrganizer.ExecutionResult {
        let result = await Task.detached(priority: .utility) {
            LibraryOrganizer.applyMoves(moves, hostFolder: store.hostFolder.url)
        }.value
        guard !result.movedTrackPaths.isEmpty else { return result }
        let count = files(result.movedCount)
        session.write(label, completion: { _ in saved?(count) }) { cache, _ in
            for index in cache.tracks.indices {
                if let path = result.movedTrackPaths[cache.tracks[index].id] { cache.tracks[index].path = path }
            }
        }
        return result
    }

    private func save(_ enabled: Bool, store: PortableLibraryStore) async {
        await Task.detached(priority: .utility) {
            guard var registry = try? store.data.readChecked(KnownHosts.self, from: "known_hosts.json"),
                  let index = registry.hosts.firstIndex(where: { $0.id == store.hostID }) else { return }
            registry.hosts[index].keepMusicFoldersOrganized = enabled
            try? store.data.write(registry, to: "known_hosts.json")
        }.value
        refreshSettings(enabled: enabled, store: store)
    }

    private func refreshSettings(enabled: Bool, store: PortableLibraryStore) {
        settings.updateOrganizationState(
            enabled: enabled, canUndo: !LibraryOrganizer.loadMoveLog(hostFolder: store.hostFolder.url).entries.isEmpty)
    }

    private func files(_ count: Int) -> String { "\(count) file\(count == 1 ? "" : "s")" }
}
