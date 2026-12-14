import LibraryKit

extension LibraryTrack {
    /// Songs in non-iPod formats are converted to AAC; every video is converted to iPod H.264.
    public var needsTranscode: Bool {
        if isVideo { return true }
        return !IPodFileType.nativeExtensions.contains(fileExtension.lowercased())
    }
}
