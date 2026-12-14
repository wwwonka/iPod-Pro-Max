import Foundation
import iPodKit
import LibraryKit
import XCTest
@testable import AppLogic

/// A throwaway library saved on a folder that looks like an iPod, with real files in its Music folder.
@MainActor
final class TestLibrary {
    let base: URL
    let appearance: ListAppearance
    let session: LibrarySession
    let store: PortableLibraryStore
    var music: URL { base.appendingPathComponent("Music Source") }
    var plugins: URL { base.appendingPathComponent("iPod/iPod Pro Max/Plug-ins") }

    /// `model`: the library is opened in this app instead of alone.
    init(in model: AppModel? = nil) throws {
        appearance = model?.appearance ?? ListAppearance()
        session = model?.session ?? LibrarySession(appearance: appearance)
        base = FileManager.default.temporaryDirectory.appendingPathComponent("test-library-" + UUID().uuidString)
        store = PortableLibraryStore(root: base.appendingPathComponent("iPod"), hostID: "test")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("iPod/iPod_Control"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
    }

    /// Opens a library of these songs. Their `.txt` files exist but carry no tags; `playable` ones are real sounds.
    @discardableResult
    func open(_ titles: [String], playable: Bool = false) throws -> [LibraryTrack] {
        try store.register(name: "Test")
        _ = try store.addSource(kind: .music, path: music.path)
        let tracks = try titles.enumerated().map { index, title -> LibraryTrack in
            let type = playable ? "wav" : "txt"
            let file = music.appendingPathComponent(title + "." + type)
            if playable { try Self.wav(at: file, level: UInt8(index)) } else { try Data(title.utf8).write(to: file) }
            return LibraryTrack(path: file.path, title: title, artist: "Björk", album: "Album", genre: " Pop ", fileExtension: type)
        }
        let cache = PortableLibraryCache(tracks: tracks)
        try store.save(cache)
        session.install(LoadedPortableLibrary(store: store, cache: cache, configured: true),
                        indexed: Library.portable(cache, source: "", artworkFolder: store.artwork))
        return tracks
    }

    /// What the disk holds now, once every edit is written.
    func saved() async throws -> PortableLibraryCache {
        try await session.flush()
        return try store.cacheChecked()
    }

    /// One second of silence, or of a steady `level`: two songs of the same sound are the same song for an iPod.
    static func wav(at url: URL, level: UInt8 = 0) throws {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(repeating: level, count: 8000 * 2)
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        try (data + Data("data".utf8) + bytes(UInt32(samples.count)) + samples).write(to: url)
    }

    /// What follows the iPods of this library, with nothing saved outside of it.
    func devices(navigation: AppNavigation? = nil, activity: PlayerActivityController, launchRoot: URL? = nil) -> ConnectedDevices {
        ConnectedDevices(session: session, navigation: navigation ?? AppNavigation(session: session, preferences: PortablePreferences()),
                         settings: SettingsController(), activity: activity, podcasts: PodcastController(activity: activity),
                         photos: PhotoChoices(), launchRoot: launchRoot)
    }

    /// An empty iPod video, as a folder beside the library.
    func iPod(_ name: String) throws -> IPodDevice {
        let volume = base.appendingPathComponent(name)
        try IPodDevice.createSimulatedIPod(at: volume, modelNumber: "xA002", name: name)
        return try XCTUnwrap(IPodDevice.detect(volume: volume, simulated: true))
    }

    func remove() { try? FileManager.default.removeItem(at: base) }
}
