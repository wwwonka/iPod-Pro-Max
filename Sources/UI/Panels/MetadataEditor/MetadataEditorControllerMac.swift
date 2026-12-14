#if canImport(AppKitBackend)
import AppKit
import AppLogic
import Foundation
import LibraryKit

/// Coordinates opening and saving from the macOS Metadata Editor window (`MUS-21` → `MUS-32`).
@MainActor
final class MetadataEditorController {
    static let shared = MetadataEditorController()

    /// What the editor reads and saves; set once at launch.
    var edits: MetadataEdits?
    private var windowController: MetadataEditorWindowController?

    private init() {}

    /// Saves a new cover on these songs without opening the editor (a picture dropped on an album).
    func setArtwork(_ data: Data, for rows: [TrackRow]) {
        guard let edits else { return }
        let tracks = rows.compactMap { UUID(uuidString: $0.id).flatMap(edits.track(id:)) }
        guard !tracks.isEmpty else { return }
        Task {
            do { try await edits.save(tracks, artwork: MetadataArtwork(cover: data)) }
            catch { NSLog("[imagedrop] cover not saved: %@", String(describing: error)) }
        }
    }

    func open(rows: [TrackRow], index: Int) {
        open(rows: rows, indices: [index])
    }

    func open(rows: [TrackRow], indices: [Int]) {
        let valid = indices.filter { rows.indices.contains($0) }
        guard !valid.isEmpty else { return }
        if windowController == nil {
            windowController = MetadataEditorWindowController()
        }
        windowController?.configure(rows: rows, indices: valid, edits: edits)
        windowController?.presentWindow()
    }
}
#endif
