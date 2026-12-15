import Foundation
import iPodKit
import LibraryKit

public enum TagWriter {
    public static func writeTags(
        for track: LibraryTrack,
        customArtworkData: Data? = nil,
        additionalArtworkData: [Data]? = nil,
        isrc: String? = nil,
        stripExistingNonTechnical: Bool = false
    ) async throws {
        let url = URL(fileURLWithPath: track.path)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw IPodDBError.io("File not found: \(url.lastPathComponent)")
        }
        guard fm.isWritableFile(atPath: url.path) else {
            throw IPodDBError.io("File is read-only: \(url.lastPathComponent)")
        }

        let ext = url.pathExtension.lowercased()
        if ext == "mp3" {
            try MP3Writer.write(
                url: url,
                track: track,
                customArtworkData: customArtworkData,
                additionalArtworkData: additionalArtworkData,
                isrc: isrc ?? track.isrc
            )
            return
        }
        if ext == "aiff" || ext == "aif" || ext == "aifc" {
            try AIFFWriter.write(
                url: url,
                track: track,
                customArtworkData: customArtworkData,
                additionalArtworkData: additionalArtworkData,
                isrc: isrc ?? track.isrc
            )
            return
        }
        if ext == "flac" {
            try FLACWriter.write(
                url: url,
                track: track,
                customArtworkData: customArtworkData,
                additionalArtworkData: additionalArtworkData,
                isrc: isrc ?? track.isrc,
                stripExistingNonTechnical: stripExistingNonTechnical
            )
            return
        }

        // The bundled ffmpeg only writes MPEG-4 containers (Tools/Vendor/FFmpeg/build.sh, MUXERS).
        guard ["m4a", "m4b", "m4v", "mp4", "mov"].contains(ext) else {
            throw IPodDBError.io("Tags can’t be written to .\(ext) files yet.")
        }
        try await MP4Writer.write(
            url: url,
            ext: ext,
            track: track,
            customArtworkData: customArtworkData,
            additionalArtworkData: additionalArtworkData,
            isrc: isrc ?? track.isrc,
            stripExistingNonTechnical: stripExistingNonTechnical
        )
    }

    static func replaceFile(at destination: URL, with tempOutput: URL) throws {
        let fm = FileManager.default
        #if os(Windows)
        let backupURL = destination.deletingLastPathComponent().appendingPathComponent(".ippm-backup-\(UUID().uuidString).\(destination.pathExtension)")
        try fm.moveItem(at: destination, to: backupURL)
        do {
            try fm.moveItem(at: tempOutput, to: destination)
            try? fm.removeItem(at: backupURL)
        } catch {
            try? fm.moveItem(at: backupURL, to: destination)
            throw error
        }
        #else
        if Foundation.rename(tempOutput.path, destination.path) != 0 {
            throw IPodDBError.io("Couldn't replace \(destination.lastPathComponent): \(String(cString: strerror(errno)))")
        }
        #endif
    }
}
