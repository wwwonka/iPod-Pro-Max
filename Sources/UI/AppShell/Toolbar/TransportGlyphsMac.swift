#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// Raster measurements and split speaker layers stay cached so symbol changes do no repeated pixel scans.
@MainActor enum TransportGlyphs {
    struct Glyph { let image: NSImage; let anchor: NSPoint }
    private static var glyphs: [String: Glyph] = [:]

    struct SpeakerParts {
        let body: NSImage
        let bodySlashed: NSImage
        let waves: [NSImage]
        let anchor: NSPoint
        let slashStart: CGPoint
        let slashEnd: CGPoint
    }
    private static var speakerPartsCache: [String: SpeakerParts] = [:]

    private static func rasterize(_ image: NSImage, canvas: NSSize, scale: CGFloat, drawOrigin: NSPoint = .zero) -> NSBitmapImageRep? {
        let pw = Int(ceil(canvas.width * scale))
        let ph = Int(ceil(canvas.height * scale))
        guard pw > 0, ph > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              ),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.clear(CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.cgContext.scaleBy(x: scale, y: scale)
        image.draw(in: NSRect(origin: drawOrigin, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    static func speakerParts(pointSize: Double, canvas: NSSize) -> SpeakerParts? {
        let key = "\(pointSize)|\(canvas.width)x\(canvas.height)"
        if let cached = speakerPartsCache[key] { return cached }
        guard let img0 = systemSymbol("speaker.fill", pointSize: pointSize),
              let img1 = systemSymbol("speaker.wave.1.fill", pointSize: pointSize),
              let img2 = systemSymbol("speaker.wave.2.fill", pointSize: pointSize),
              let img3 = systemSymbol("speaker.wave.3.fill", pointSize: pointSize) else { return nil }

        let targetX = (canvas.width - TransportSymbolStyle.speakerCanvasWidth) / 2
        let targetY = canvas.height / 2
        let scale = TransportSymbolStyle.speakerRasterScale
        let pw = Int(ceil(canvas.width * scale))
        let ph = Int(ceil(canvas.height * scale))
        guard pw > 0, ph > 0 else { return nil }

        // Measure `speaker.fill` cone exact horizontal bar X and vertical ink midpoint so
        // the speaker stays pixel-locked and centered vertically with Play (`targetY`).
        guard let probe = rasterize(img0, canvas: canvas, scale: scale) else { return nil }
        var barX: Int?
        var coneMinY = ph, coneMaxY = -1
        for x in 0..<pw {
            var hasInk = false
            for y in 0..<ph where (probe.colorAt(x: x, y: y)?.alphaComponent ?? 0) > TransportSymbolStyle.inkThreshold {
                hasInk = true
                coneMinY = min(coneMinY, y)
                coneMaxY = max(coneMaxY, y)
            }
            if hasInk && barX == nil { barX = x }
        }
        let anchorX = CGFloat(barX ?? 0) / scale
        let bodyCenterYFromBottom = coneMaxY >= coneMinY
            ? canvas.height - CGFloat(coneMinY + coneMaxY + 1) / (2 * scale)
            : img0.size.height / 2
        let baseOrigin = NSPoint(x: targetX - anchorX, y: targetY - bodyCenterYFromBottom)

        // Snap `wave3` cone vertically to the exact same `speaker.fill` cone Y (`coneMinY..coneMaxY` on canvas).
        guard let probe3 = rasterize(img3, canvas: canvas, scale: scale) else { return nil }
        var w3MinY = ph, w3MaxY = -1
        let coneCheckLimitX = Int(ceil((anchorX + TransportSymbolStyle.coneProbeWidth) * scale))
        for x in 0..<min(pw, coneCheckLimitX) {
            for y in 0..<ph where (probe3.colorAt(x: x, y: y)?.alphaComponent ?? 0) > TransportSymbolStyle.inkThreshold {
                w3MinY = min(w3MinY, y); w3MaxY = max(w3MaxY, y)
            }
        }
        let w3CenterYFromBottom = w3MaxY >= w3MinY
            ? canvas.height - CGFloat(w3MinY + w3MaxY + 1) / (2 * scale)
            : img3.size.height / 2
        let w3Origin = NSPoint(x: targetX - anchorX, y: targetY - w3CenterYFromBottom)

        guard let rep0 = rasterize(img0, canvas: canvas, scale: scale, drawOrigin: baseOrigin),
              let rep1 = rasterize(img1, canvas: canvas, scale: scale, drawOrigin: baseOrigin),
              let rep2 = rasterize(img2, canvas: canvas, scale: scale, drawOrigin: baseOrigin),
              let rep3 = rasterize(img3, canvas: canvas, scale: scale, drawOrigin: w3Origin) else { return nil }

        func makeTemplateFromBitmap(_ rep: NSBitmapImageRep) -> NSImage {
            rep.size = canvas
            let out = NSImage(size: canvas)
            out.addRepresentation(rep)
            out.isTemplate = true
            return out
        }

        func makeDiffWave(from src: NSBitmapImageRep, subtracting sub: NSBitmapImageRep, minXPt: CGFloat) -> NSImage {
            let outRep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )!
            let minPx = Int(floor(minXPt * scale))
            let zero = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0)
            for y in 0..<ph {
                for x in 0..<pw {
                    guard x >= minPx else {
                        outRep.setColor(zero, atX: x, y: y)
                        continue
                    }
                    let aSrc = src.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    let aSub = sub.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    let diff = max(0, aSrc - aSub)
                    if diff > TransportSymbolStyle.waveThreshold {
                        outRep.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: diff), atX: x, y: y)
                    } else {
                        outRep.setColor(zero, atX: x, y: y)
                    }
                }
            }
            return makeTemplateFromBitmap(outRep)
        }

        let slashStart = CGPoint(x: targetX - TransportSymbolStyle.slashLeft, y: targetY + TransportSymbolStyle.slashHeight)
        let slashEnd = CGPoint(x: targetX + TransportSymbolStyle.slashRight, y: targetY - TransportSymbolStyle.slashHeight)

        let bodyImage = makeTemplateFromBitmap(rep0)
        let bodySlashedImage = NSImage(size: canvas, flipped: false) { _ in
            bodyImage.draw(in: NSRect(origin: .zero, size: canvas), from: .zero, operation: .sourceOver, fraction: 1)
            if let cg = NSGraphicsContext.current?.cgContext {
                cg.setBlendMode(.clear)
                cg.setLineCap(.round)
                cg.setLineWidth(TransportSymbolStyle.slashCutoutWidth)
                cg.move(to: slashStart)
                cg.addLine(to: slashEnd)
                cg.strokePath()
            }
            return true
        }
        bodySlashedImage.isTemplate = true

        let w1 = makeDiffWave(from: rep1, subtracting: rep0, minXPt: targetX + TransportSymbolStyle.firstWaveX)
        let w2 = makeDiffWave(from: rep2, subtracting: rep1, minXPt: targetX + TransportSymbolStyle.secondWaveX)
        let w3 = makeDiffWave(from: rep3, subtracting: rep2, minXPt: targetX + TransportSymbolStyle.thirdWaveX)

        let parts = SpeakerParts(
            body: bodyImage,
            bodySlashed: bodySlashedImage,
            waves: [w1, w2, w3],
            anchor: NSPoint(x: targetX, y: targetY),
            slashStart: slashStart,
            slashEnd: slashEnd
        )
        speakerPartsCache[key] = parts
        return parts
    }

    /// Register the glyph's ink rather than its padded image box: play.fill and pause.fill
    /// otherwise sit 0.9 pt apart when AppKit centres their different image widths.
    static func glyph(_ name: String, image: NSImage) -> Glyph {
        let cacheKey = "\(name)|\(image.size.width)|\(image.size.height)"
        if let cached = glyphs[cacheKey] { return cached }
        let scale = TransportSymbolStyle.inkRasterScale
        var anchor = NSPoint(x: image.alignmentRect.midX, y: image.alignmentRect.midY)
        if let bitmap = rasterize(image, canvas: image.size, scale: scale) {
            var minX = bitmap.pixelsWide, maxX = -1, minY = bitmap.pixelsHigh, maxY = -1
            for x in 0..<bitmap.pixelsWide {
                for y in 0..<bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > TransportSymbolStyle.opticalThreshold {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            if maxX >= minX, maxY >= minY {
                anchor = NSPoint(x: CGFloat(minX + maxX + 1) / (2 * scale),
                                 y: image.size.height - CGFloat(minY + maxY + 1) / (2 * scale))
            }
        }
        let copy = image.copy() as! NSImage
        copy.alignmentRect = NSRect(origin: .zero, size: image.size)
        let glyph = Glyph(image: copy, anchor: anchor)
        glyphs[cacheKey] = glyph
        return glyph
    }
}
#endif
