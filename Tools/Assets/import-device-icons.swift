// Run from the repository root: swift Tools/Assets/import-device-icons.swift
// Developer import only. The app never consults AMPDevices at runtime.
import Foundation
import ImageIO
import CryptoKit

let source = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/AMPDevices.framework/Versions/A/Resources")
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Sources/Kits/iPodKit/Resources/DeviceIcons")
for folder in ["Originals", "PNG"] {
    try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
}
let urls = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "icns" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
var entries: [[String: Any]] = []
for url in urls {
    let original = try Data(contentsOf: url)
    let out = root.appendingPathComponent("Originals").appendingPathComponent(url.lastPathComponent)
    if (try? Data(contentsOf: out)) != original { try original.write(to: out, options: .atomic) }
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { fatalError(url.path) }
    var selected = 0, best = Int.max, largest = 0
    for index in 0..<CGImageSourceGetCount(src) {
        let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any]
        let pixels = min(props?[kCGImagePropertyPixelWidth] as? Int ?? 0, props?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        if pixels >= 256, pixels < best { selected = index; best = pixels }
        else if best == Int.max, pixels > largest { selected = index; largest = pixels }
    }
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(src, selected, options) else { fatalError(url.path) }
    let filename = url.deletingPathExtension().lastPathComponent + ".png"
    let destination = root.appendingPathComponent("PNG").appendingPathComponent(filename)
    let writer = CGImageDestinationCreateWithURL(destination as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, image, nil)
    precondition(CGImageDestinationFinalize(writer))
    entries.append(["original": url.lastPathComponent, "png": filename,
                    "originalSHA256": SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined(),
                    "width": image.width, "height": image.height])
}
let manifest: [String: Any] = ["source": source.path, "osVersion": ProcessInfo.processInfo.operatingSystemVersionString, "icons": entries]
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    .write(to: root.appendingPathComponent("Manifest.json"), options: .atomic)
print("Imported \(urls.count) original ICNS icons and PNG derivatives (at most 256 px).")
