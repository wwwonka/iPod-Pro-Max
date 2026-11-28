#if canImport(AppKitBackend)
import AppKit

// Path data from Resources/Symbols/soundtrack.svg, supplied by the owner.
private let soundtrackPaths: [CustomSymbol] = [
    CustomSymbol(svgPath: "M 0 33.154 L 0 3.728 C 0 1.484 1.431 0.061 3.717 0.061 L 43.613 0.061 C 45.917 0.061 47.33 1.484 47.33 3.728 L 47.33 33.154 C 47.33 35.407 45.917 36.821 43.613 36.821 L 3.717 36.821 C 1.431 36.821 0 35.407 0 33.154 Z M 6.566 34.053 C 7.141 34.053 7.545 33.641 7.545 33.049 L 7.545 30.386 C 7.545 29.812 7.141 29.4 6.566 29.4 L 3.62 29.4 C 3.019 29.4 2.616 29.812 2.616 30.386 L 2.616 32.934 C 2.616 33.589 3.046 34.053 3.752 34.053 L 6.566 34.053 Z M 6.566 27.316 C 7.141 27.316 7.545 26.869 7.545 26.346 L 7.545 23.745 C 7.545 23.136 7.141 22.741 6.566 22.741 L 3.62 22.741 C 3.002 22.741 2.616 23.136 2.616 23.745 L 2.616 26.346 C 2.616 26.869 3.019 27.316 3.62 27.316 L 6.566 27.316 Z M 6.566 20.724 C 7.141 20.724 7.545 20.295 7.545 19.771 L 7.545 17.162 C 7.545 16.553 7.141 16.158 6.566 16.158 L 3.62 16.158 C 3.002 16.158 2.616 16.553 2.616 17.162 L 2.616 19.771 C 2.616 20.295 3.019 20.724 3.62 20.724 L 6.566 20.724 Z M 6.566 14.184 C 7.141 14.184 7.545 13.728 7.545 13.222 L 7.545 10.605 C 7.545 10.012 7.141 9.6 6.566 9.6 L 3.62 9.6 C 3.002 9.6 2.616 10.012 2.616 10.605 L 2.616 13.222 C 2.616 13.728 3.019 14.184 3.62 14.184 L 6.566 14.184 Z M 6.566 7.482 C 7.141 7.482 7.545 7.053 7.545 6.529 L 7.545 3.85 C 7.545 3.257 7.141 2.846 6.566 2.846 L 3.752 2.846 C 3.046 2.846 2.616 3.293 2.616 3.965 L 2.616 6.529 C 2.616 7.053 3.019 7.482 3.62 7.482 L 6.566 7.482 Z M 36.386 34.053 C 36.987 34.053 37.338 33.702 37.338 33.101 L 37.338 20.811 C 37.338 20.383 37.338 16.55 37.338 16.122 L 37.338 3.781 C 37.338 3.18 36.987 2.846 36.386 2.846 L 10.944 2.846 C 10.343 2.846 9.992 3.18 9.992 3.781 L 9.992 33.101 C 9.992 33.702 10.343 34.053 10.944 34.053 L 36.386 34.053 Z M 43.595 34.053 C 44.284 34.053 44.731 33.589 44.731 32.934 L 44.731 30.387 C 44.731 29.812 44.328 29.4 43.727 29.4 L 40.764 29.4 C 40.189 29.4 39.785 29.812 39.785 30.387 L 39.785 33.049 C 39.785 33.641 40.189 34.053 40.764 34.053 L 43.595 34.053 Z M 43.727 27.316 C 44.328 27.316 44.731 26.869 44.731 26.346 L 44.731 23.745 C 44.731 23.136 44.345 22.741 43.727 22.741 L 40.764 22.741 C 40.189 22.741 39.785 23.136 39.785 23.745 L 39.785 26.346 C 39.785 26.869 40.189 27.316 40.764 27.316 L 43.727 27.316 Z M 43.727 20.724 C 44.328 20.724 44.731 20.295 44.731 19.771 L 44.731 17.162 C 44.731 16.553 44.345 16.158 43.727 16.158 L 40.764 16.158 C 40.189 16.158 39.785 16.553 39.785 17.162 L 39.785 19.771 C 39.785 20.295 40.189 20.724 40.764 20.724 L 43.727 20.724 Z M 43.727 14.184 C 44.328 14.184 44.731 13.728 44.731 13.222 L 44.731 10.605 C 44.731 10.012 44.345 9.6 43.727 9.6 L 40.764 9.6 C 40.189 9.6 39.785 10.012 39.785 10.605 L 39.785 13.222 C 39.785 13.728 40.189 14.184 40.764 14.184 L 43.727 14.184 Z M 43.727 7.482 C 44.328 7.482 44.731 7.053 44.731 6.529 L 44.731 3.965 C 44.731 3.293 44.284 2.846 43.595 2.846 L 40.764 2.846 C 40.189 2.846 39.785 3.257 39.785 3.85 L 39.785 6.529 C 39.785 7.053 40.189 7.482 40.764 7.482 L 43.727 7.482 Z"),
    CustomSymbol(svgPath: "M 16.833 30.572 C 18.308 30.376 20.604 28.92 20.604 26.005 L 20.604 16.612 C 20.604 16.139 20.657 16.069 21.061 15.932 L 29.102 13.15 C 29.575 13.012 29.74 13.09 29.74 13.461 L 29.792 19.766 C 29.792 20.213 29.559 20.549 29.112 20.704 L 27.619 21.243 C 25.587 21.962 24.568 23.084 24.568 24.619 C 24.568 26.187 25.81 27.13 27.525 26.891 C 28.999 26.686 31.245 25.342 31.245 22.384 L 31.245 8.41 C 31.245 7.417 30.757 7.152 29.601 7.562 L 20.11 10.832 C 19.416 11.072 19.031 11.517 19.031 12.116 L 19.083 23.439 C 19.083 23.903 18.902 24.179 18.514 24.316 L 16.945 24.83 C 14.939 25.506 13.936 26.68 13.936 28.291 C 13.936 29.851 15.144 30.794 16.833 30.572 Z")
]
private let soundtrackImages = NSCache<NSString, NSImage>()

/// Match Film's canvas, alignment and visible ink, rather than fitting a square icon slot.
@available(macOS 11, *)
func filmWithNote(description: String?, pointSize: Double) -> NSImage? {
    let key = "\(pointSize)|\(description ?? "")" as NSString
    if let cached = soundtrackImages.object(forKey: key) { return cached }
    guard let film = NSImage(systemSymbolName: "film", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular)) else { return nil }
    var ink = NSRect(origin: .zero, size: film.size)
    if let cg = film.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        let bitmap = NSBitmapImageRep(cgImage: cg)
        var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        if maxX >= minX, maxY >= minY {
            ink = NSRect(x: Double(minX) * film.size.width / Double(bitmap.pixelsWide),
                         y: Double(minY) * film.size.height / Double(bitmap.pixelsHigh),
                         width: Double(maxX - minX + 1) * film.size.width / Double(bitmap.pixelsWide),
                         height: Double(maxY - minY + 1) * film.size.height / Double(bitmap.pixelsHigh))
        }
    }
    let path = NSBezierPath()
    path.windingRule = .evenOdd
    for symbol in soundtrackPaths {
        for step in symbol.steps {
            switch step {
            case .move(let x, let y): path.move(to: NSPoint(x: x, y: y))
            case .line(let x, let y): path.line(to: NSPoint(x: x, y: y))
            case .curve(let a, let b, let c, let d, let x, let y):
                path.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: a, y: b), controlPoint2: NSPoint(x: c, y: d))
            case .close: path.close()
            }
        }
    }
    let scale = min(ink.width / 47.3302, ink.height / 36.8207)
    var transform = AffineTransform(translationByX: ink.midX - 47.3302 * scale / 2,
                                   byY: ink.midY - 36.8207 * scale / 2)
    transform.scale(scale)
    path.transform(using: transform)
    let image = NSImage(size: film.size, flipped: true) { _ in
        NSColor.black.withAlphaComponent(0.85).setFill()
        path.fill()
        return true
    }
    image.isTemplate = true
    image.alignmentRect = film.alignmentRect
    image.accessibilityDescription = description
    soundtrackImages.setObject(image, forKey: key)
    return image
}
#endif
