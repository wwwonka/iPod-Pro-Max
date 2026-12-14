import iPodKit
import MediaKit
import XCTest
@testable import AppLogic

@MainActor
final class DeviceSongImportTests: XCTestCase {
    private var library: TestLibrary!
    private let settings = SettingsController()
    private let activity = PlayerActivityController()
    private lazy var imports = DeviceSongImport(session: library.session, settings: settings, activity: activity)

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library.remove() }

    private var message: String? { activity.list.items.last?.title }

    private func device() throws -> IPodDevice {
        let volume = library.base.appendingPathComponent("Jukebox")
        try IPodDevice.createSimulatedIPod(at: volume, modelNumber: "xA002", name: "Jukebox")
        return try XCTUnwrap(IPodDevice.detect(volume: volume, simulated: true))
    }

    private func song(_ title: String, file: URL) -> DeviceSongImport.Song {
        .init(id: title, dbid: 1, title: title, artist: "Björk", album: "Album", albumArtist: "", genre: "", composer: "",
              section: nil, trackNumber: 1, discNumber: 1, year: 0, durationMs: 1000, compilation: false, dateAdded: nil,
              ipodPath: ":iPod_Control:Music:F00:A.wav", filePath: file.path, artworkKey: nil, inLibrary: false)
    }

    /// One second of silence.
    private func wav(at url: URL) throws {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(count: 8000 * 2)
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        try (data + Data("data".utf8) + bytes(UInt32(samples.count)) + samples).write(to: url)
    }

    func testSaysWhatIsMissingBeforeStarting() throws {
        let device = try device(), song = song("Jóga", file: library.base)
        imports.start([], from: device)
        XCTAssertEqual(message, "Select songs on this iPod to import.")
        imports.start([song], from: device)
        XCTAssertEqual(message, "Open a music library before importing songs.")
        try library.open(["Bachelorette"])
        imports.start([song], from: device)
        XCTAssertEqual(message, "Add a Music folder in Settings before importing songs from an iPod.")
        XCTAssertTrue(imports.running.isEmpty)
    }

    func testImportedSongsJoinTheLibrary() async throws {
        try library.open(["Bachelorette"])
        settings.sources = [.init(id: UUID(), kind: "music", path: library.music.path)]
        let device = try device(), file = device.mountPoint.appendingPathComponent("A.wav")
        try wav(at: file)
        let done = expectation(description: "imported")
        imports.onImported = { _, _ in done.fulfill() }
        imports.start([song("Jóga", file: file)], from: device)
        XCTAssertEqual(imports.running, [device.id])
        imports.start([song("Jóga", file: file)], from: device)
        XCTAssertTrue(message?.hasSuffix("is already in progress.") == true)
        await fulfillment(of: [done], timeout: 10)
        XCTAssertTrue(imports.running.isEmpty)
        let saved = try await library.saved()
        XCTAssertEqual(saved.tracks.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "The iPod is only read")
        XCTAssertEqual(message, "Imported 1 song from \(device.displayName)")
    }
}
