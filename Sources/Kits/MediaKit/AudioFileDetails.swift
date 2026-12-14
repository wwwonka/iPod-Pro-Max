import Foundation
#if canImport(AVFoundation)
import AudioToolbox
import AVFoundation
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// What an audio file says about itself, beyond its tags.
public struct AudioFileDetails: Sendable {
    public var channels: Int?
    /// The sound's format, as the OS names it.
    public var format: String?
    /// 3 for ID3v2.3.
    public var id3Version: Int?
    public var encoder: String?
    public var modified: Date?
    public var size: Int64?

    /// The channels, format and encoder are only known on the Mac.
    public static func read(_ file: URL) async -> AudioFileDetails {
        var details = AudioFileDetails()
        if let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) {
            details.modified = attributes[.modificationDate] as? Date
            details.size = (attributes[.size] as? NSNumber)?.int64Value
        }
        if let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            let start = [UInt8](handle.readData(ofLength: 4))
            if start.count == 4, start[0...2] == [0x49, 0x44, 0x33] { details.id3Version = Int(start[3]) }
        }
        #if canImport(AVFoundation)
        if #available(macOS 12, *) { await details.readSound(AVURLAsset(url: file)) }
        #endif
        return details
    }

    #if canImport(AVFoundation)
    @available(macOS 12, *)
    private mutating func readSound(_ asset: AVURLAsset) async {
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let description = try? await track.load(.formatDescriptions).first,
           var sound = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            channels = Int(sound.mChannelsPerFrame)
            var name: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<CFString?>.size)
            if AudioFormatGetProperty(kAudioFormatProperty_FormatName, UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                                      &sound, &size, &name) == noErr {
                format = name?.takeRetainedValue() as String?
            }
        }
        for item in (try? await asset.load(.metadata)) ?? [] {
            let key = (item.commonKey?.rawValue ?? "") + " " + (item.identifier?.rawValue ?? "")
            guard key.localizedCaseInsensitiveContains("encoder") || key.contains("TSSE") || key.contains("too") else { continue }
            if let value = try? await item.load(.stringValue), !value.isEmpty { encoder = value; return }
        }
    }
    #endif

    /// "FLAC audio file", from the file's extension.
    public static func kind(of fileExtension: String) -> String {
        let type = fileExtension.lowercased()
        switch type {
        case "": return "Audio file"
        case "mp3": return "MPEG audio file"
        case "m4a", "aac": return "Apple MPEG-4 audio"
        case "flac": return "FLAC audio file"
        case "wav": return "Waveform audio"
        case "aiff", "aif": return "AIFF audio"
        case "alac": return "Apple Lossless audio"
        default:
            #if canImport(UniformTypeIdentifiers)
            if #available(macOS 11, *), let name = UTType(filenameExtension: type)?.localizedDescription { return name }
            #endif
            return "\(type.uppercased()) audio file"
        }
    }
}
