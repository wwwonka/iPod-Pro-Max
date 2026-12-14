// Times how fast the app reads a music folder into a new, throwaway library. The songs are only read.
//
//   swift run -c release ImportBench <music folder> <new scratch folder>

import AppLogic
import Foundation
import iPodKit

guard CommandLine.arguments.count == 3 else {
    print("ImportBench <music folder> <new scratch folder>")
    exit(2)
}
let music = URL(fileURLWithPath: CommandLine.arguments[1]), scratch = URL(fileURLWithPath: CommandLine.arguments[2])
guard !FileManager.default.fileExists(atPath: scratch.path) else {
    print("\(scratch.path) already exists: give a new folder.")
    exit(2)
}
try IPodDevice.createSimulatedIPod(at: scratch)

func measure(_ name: String, folder: URL? = nil, refresh: Bool = false) async throws {
    let start = Date()
    let loaded = try await PortableLoading.load(folder: folder, refresh: refresh, root: scratch,
                                                legacyLibraryURL: scratch.appendingPathComponent("none.json"))
    print("\(name): \(loaded.cache.tracks.count) songs, \(String(format: "%.3f", Date().timeIntervalSince(start))) s")
}

try await measure("First import", folder: music, refresh: true)
try await measure("Opening the saved library")
try await measure("Reading the folders again", refresh: true)
