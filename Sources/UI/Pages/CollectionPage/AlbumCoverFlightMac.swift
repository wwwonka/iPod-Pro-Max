#if canImport(AppKitBackend)
import AppKit
import MacTheme

/// Cover-flight geometry retained for the native animation checks.
@MainActor enum AlbumCoverFlight {
    private static var flight: CAMediaTimingFunction {
        let c = ViewTransitionTiming.flightCurve
        return CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
    }

    /// A layer showing `image` at `rect` (host coordinates), drawn above everything in `host`.
    static func makeLayer(_ image: NSImage?, at rect: NSRect, in host: NSView) -> CALayer {
        host.wantsLayer = true
        let layer = CALayer()
        layer.name = "albumFlyingCover"
        layer.bounds = CGRect(origin: .zero, size: rect.size)
        layer.position = CGPoint(x: rect.midX, y: rect.midY)
        let artwork = CALayer()
        artwork.contents = image
        artwork.contentsGravity = .resizeAspect
        artwork.contentsScale = host.window?.backingScaleFactor ?? 2
        artwork.frame = layer.bounds
        artwork.cornerRadius = AlbumArtworkStyle.cornerRadius(width: rect.width)
        artwork.cornerCurve = .circular
        artwork.masksToBounds = true
        layer.addSublayer(artwork)
        AlbumArtwork.styleShadow(layer, expanded: true, isPlaceholder: AlbumArtwork.isPlaceholder(image))
        layer.zPosition = 1000
        host.layer?.addSublayer(layer)
        return layer
    }

    /// The text is revealed only to the right of the flying cover. The mask follows the
    /// same right-edge interpolation as position + scale, entirely on the render server.
    static func maskText(_ views: [NSView], from: NSRect, to: NSRect, in host: NSView, duration: Double, imageSize: NSSize? = nil) {
        let fraction = imageSize.map { ArtworkGeometry.fittedWidthFraction(imageWidth: $0.width, imageHeight: $0.height) } ?? 1
        let sourceEdge = from.maxX - from.width * (1 - fraction) / 2
        let targetEdge = to.maxX - to.width * (1 - fraction) / 2
        let feather: CGFloat = 28
        let width = max(host.bounds.width * 3, 1)
        for view in views {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let start = view.convert(NSPoint(x: sourceEdge, y: from.midY), from: host).x
            let end = view.convert(NSPoint(x: targetEdge, y: to.midY), from: host).x
            let mask = CAGradientLayer()
            mask.name = "albumFlightTextMask"
            mask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor]
            mask.locations = [0, NSNumber(value: Double(feather / width)), 1]
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.bounds = CGRect(x: 0, y: 0, width: width, height: view.bounds.height + 12)
            mask.position = CGPoint(x: end + width / 2, y: view.bounds.midY)
            layer.mask = mask
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = start + width / 2
            move.toValue = mask.position.x
            move.duration = duration
            move.beginTime = AlbumTransitionClock.animationTime(for: view)
            move.timingFunction = flight
            mask.add(move, forKey: "flightReveal")
        }
    }

    /// Moves the layer's centre to `to`'s centre while scaling it to `to`'s size, as one movement.
    static func fly(_ layer: CALayer, to: NSRect, duration: Double, expanding: Bool, completion: @escaping @MainActor () -> Void) {
        let size = layer.bounds.size
        let scale = size.width > 0 ? to.width / size.width : 1
        let fromPosition = layer.position, fromTransform = layer.transform
        let toPosition = CGPoint(x: to.midX, y: to.midY), toTransform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = toPosition
        layer.transform = toTransform
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: fromPosition)
        position.toValue = NSValue(point: toPosition)
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: toTransform)
        let group = CAAnimationGroup()
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = layer.shadowOpacity
        shadow.toValue = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        let blur = CABasicAnimation(keyPath: "shadowRadius")
        blur.fromValue = layer.shadowRadius
        let endRadius = (expanding ? AlbumArtworkStyle.detailShadowRadius : AlbumArtworkStyle.gridShadowRadius) / max(scale, 0.001)
        blur.toValue = endRadius
        let offset = CABasicAnimation(keyPath: "shadowOffset")
        offset.fromValue = NSValue(size: layer.shadowOffset)
        let endOffset = CGSize(width: 0, height: (expanding ? AlbumArtworkStyle.detailShadowOffset : AlbumArtworkStyle.gridShadowOffset) / max(scale, 0.001))
        offset.toValue = NSValue(size: endOffset)
        layer.shadowOpacity = expanding ? AlbumArtworkStyle.detailShadowOpacity : AlbumArtworkStyle.gridShadowOpacity
        layer.shadowRadius = endRadius
        layer.shadowOffset = endOffset
        group.animations = [position, transform, shadow, blur, offset]
        group.duration = duration
        group.animations?.forEach { $0.duration = duration }
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.timingFunction = flight
        group.delegate = AlbumAnimationCompletion(completion)
        layer.add(group, forKey: "flight")
        if let placeholderShadow = layer.sublayers?.first(where: { $0.name == "albumPlaceholderShadow" && !$0.isHidden }) {
            let subGroup = CAAnimationGroup()
            let subShadow = CABasicAnimation(keyPath: "shadowOpacity")
            subShadow.fromValue = placeholderShadow.shadowOpacity
            subShadow.toValue = layer.shadowOpacity
            let subBlur = CABasicAnimation(keyPath: "shadowRadius")
            subBlur.fromValue = placeholderShadow.shadowRadius
            subBlur.toValue = endRadius
            let subOffset = CABasicAnimation(keyPath: "shadowOffset")
            subOffset.fromValue = NSValue(size: placeholderShadow.shadowOffset)
            subOffset.toValue = NSValue(size: endOffset)
            placeholderShadow.shadowOpacity = layer.shadowOpacity
            placeholderShadow.shadowRadius = endRadius
            placeholderShadow.shadowOffset = endOffset
            subGroup.animations = [subShadow, subBlur, subOffset]
            subGroup.duration = duration
            subGroup.animations?.forEach { $0.duration = duration }
            subGroup.beginTime = group.beginTime
            subGroup.timingFunction = flight
            placeholderShadow.add(subGroup, forKey: "flightShadow")
        }
        CATransaction.commit()
    }
}
#endif
