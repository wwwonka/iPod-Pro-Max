import Foundation
import iPodKit
import LibraryKit

/// The app's preferences, kept on the iPod in settings.json. A control says what it changes; the
/// changes made within half a second are written together, off the main actor, and `flush` writes
/// them now (eject, exit). Settings changed by another copy of the app in between are kept.
@MainActor
public final class PortablePreferences {
    public typealias Change = @Sendable (inout PortableSettings) -> Void
    public static let shared = PortablePreferences()

    private var store: PortableLibraryStore?
    private var pending: [Change] = []
    private var saveTask: Task<Void, Never>?
    private let writer = Writer()

    init() {}

    public func change(in store: PortableLibraryStore, _ change: @escaping Change) {
        // Another library was opened: what waited for the previous one is gone with it.
        if self.store?.data.url != store.data.url { pending = [] }
        self.store = store
        pending.append(change)
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            do { try await flush() }
            catch { ApplicationLifecycle.shared.report(error) }
        }
    }

    /// Writes what is waiting. After a failure it still waits, for the next change or flush.
    public func flush() async throws {
        while let store, !pending.isEmpty {
            let changes = pending
            try await writer.write(changes, to: store)
            if self.store?.data.url == store.data.url { pending.removeFirst(min(changes.count, pending.count)) }
        }
    }

    private actor Writer {
        func write(_ changes: [Change], to store: PortableLibraryStore) throws {
            try store.data.requireAvailableStorage()
            let saved = try store.data.readChecked(PortableSettings.self, from: "settings.json") ?? PortableSettings()
            guard saved.version == 1 else { throw IPodDBError.unsupported("Unsupported settings.json version") }
            var settings = saved
            for change in changes { change(&settings) }
            if settings != saved { try store.data.write(settings, to: "settings.json") }
        }
    }
}

/// Platform close hooks await this operation instead of discarding pending preferences or writes.
@MainActor
public final class ApplicationLifecycle {
    public static let shared = ApplicationLifecycle()
    public var savePreferences: () async throws -> Void = {}
    public var beforeExit: () async throws -> Void = {}
    public var onError: (String) -> Void = { _ in }
    private var exitTask: Task<Void, Error>?
    public func prepareForExit() async throws {
        if let exitTask { try await exitTask.value; return }
        let task = Task { try await beforeExit() }
        exitTask = task
        defer { exitTask = nil }
        try await task.value
    }
    public func report(_ error: Error) {
        onError("Couldn't save preferences: \(error.localizedDescription)")
    }
}
