import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import MacTheme

@Suite struct ViewTransitionTimingTests {
    @Test func longFlightsGetBoundedBreathingRoom() {
        let near = ViewTransitionTiming.flightDuration(distance: 100, opening: true)
        let far = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(far > near)
        #expect(ViewTransitionTiming.flightDuration(distance: 100_000, opening: true) <= 0.8)
        #expect(ViewTransitionTiming.flightDuration(distance: 1000, opening: false) < far)
    }
    @Test func transportControlsArriveWithTheFirstSongs() {
        #expect(ViewTransitionTiming.rowTextLead > 0)
        #expect(ViewTransitionTiming.rowTextLead < ViewTransitionTiming.rowFade)
        let duration = ViewTransitionTiming.flightDuration(distance: 1000, opening: true)
        #expect(ViewTransitionTiming.rowDelay(0, flightDuration: duration) < duration)
        for distance in [0.0, 500, 2000] {
            let flight = ViewTransitionTiming.flightDuration(distance: distance, opening: true)
            let firstSong = ViewTransitionTiming.rowDelay(0, flightDuration: flight)
            let transport = ViewTransitionTiming.transportDelay(flightDuration: flight)
            #expect(transport >= firstSong && transport < firstSong + ViewTransitionTiming.rowFade)
            #expect(ViewTransitionTiming.overflowDelay(flightDuration: flight) > ViewTransitionTiming.transportDelay(flightDuration: flight))
        }
    }
    @Test func visibleRowsArriveTogether() {
        #expect(ViewTransitionTiming.rowDelay(0) == ViewTransitionTiming.firstRowDelay)
        #expect(ViewTransitionTiming.rowDelay(1) == ViewTransitionTiming.rowDelay(0))
        #expect(ViewTransitionTiming.rowDelay(100) == ViewTransitionTiming.rowDelay(ViewTransitionTiming.maxStaggeredRows))
    }
}

@Suite struct ArtworkGeometryTests {
    @Test func wholeThumbnailIsCenteredInItsSlot() {
        let slot = CGRect(x: 5, y: 7, width: 160, height: 160)
        #expect(ArtworkGeometry.fittedRect(image: CGSize(width: 16, height: 9), in: slot)
                == CGRect(x: 5, y: 42, width: 160, height: 90))
        #expect(ArtworkGeometry.fittedRect(image: CGSize(width: 900, height: 1600), in: slot)
                == CGRect(x: 40, y: 7, width: 90, height: 160))
        #expect(ArtworkGeometry.fittedRect(image: CGSize(width: 80, height: 80), in: slot) == slot)
    }

    @Test func portraitAndLandscapeKeepTheirAspect() {
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 100, imageHeight: 200) == 0.5)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 200, imageHeight: 100) == 1)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 200, imageHeight: 200) == 1)
        #expect(ArtworkGeometry.fittedWidthFraction(imageWidth: 0, imageHeight: 0) == 1)
    }
}

@Suite struct AlbumArtworkStyleTests {
    @Test func cornerRadiusSurvivesEveryZoomScale() {
        for width in [110.0, 146, 160, 230, 270, 280] {
            let scale = width / 270
            #expect(abs(AlbumArtworkStyle.cornerRadius(width: 270) * scale - AlbumArtworkStyle.cornerRadius(width: width)) < 0.00001)
        }
    }
    @Test func albumsFillWidthWithSymmetricMarginsAndConstantGutter() {
        let gap = AlbumArtworkStyle.gridGap
        let minMargin = AlbumArtworkStyle.gridMargin
        for width in 400...2000 {
            let w = Double(width)
            let grid = AlbumGridLayout(width: w, artworkSize: 160)
            let occupied = Double(grid.columns) * grid.tileWidth + Double(grid.columns - 1) * grid.columnGap
            #expect(grid.tileWidth == 160)
            #expect(abs(2 * grid.margin + occupied - w) < 1e-6)
            #expect(grid.margin >= minMargin - 1e-9)
            #expect(grid.margin <= minMargin + 178.0 / Double(grid.columns + 1) + 1e-6)
            if grid.columns > 1 {
                #expect(grid.columnGap >= gap - 1e-9)
                #expect(abs((grid.columnGap - gap) - (grid.margin - minMargin)) < 1e-6)
            } else {
                #expect(grid.columnGap == 0)
            }
        }
    }
    @Test func albumsResizeContinuouslyAcrossWidths() {
        var prevWidth = AlbumGridLayout(width: 400, artworkSize: 160)
        for width in 401...2000 {
            let grid = AlbumGridLayout(width: Double(width), artworkSize: 160)
            #expect(grid.columns >= prevWidth.columns)
            #expect(grid.tileWidth == 160)
            prevWidth = grid
        }
        var prevZoom = AlbumGridLayout(width: 1200, artworkSize: 96)
        var s = 96.5
        while s <= 280.0 + 1e-9 {
            let grid = AlbumGridLayout(width: 1200, artworkSize: s)
            #expect(abs(grid.tileWidth - prevZoom.tileWidth) <= 0.5 + 1e-9)
            #expect(grid.tileWidth == s)
            prevZoom = grid
            s += 0.5
        }
    }
    @Test func aHeldSpreadKeepsTheColumnThresholdsAndOnlyTightens() {
        #expect(AlbumGridLayout(width: 742, artworkSize: 160).columns == 4)
        #expect(AlbumGridLayout(width: 741, artworkSize: 160).columns == 3)
        for widths in [Array(stride(from: 1200.0, through: 400, by: -1)), Array(stride(from: 400.0, through: 1200, by: 1))] {
            var held = AlbumGridLayout(width: widths[0], artworkSize: 160)
            for width in widths {
                let free = AlbumGridLayout(width: width, artworkSize: 160)
                let next = AlbumGridLayout(width: width, artworkSize: 160, maxSpread: held.spread)
                #expect(next.columns == free.columns && next.tileWidth == free.tileWidth)
                #expect(next.spread <= held.spread && next.margin <= held.margin)
                #expect(next.frame(of: next.columns - 1).maxX <= width - 24 + 0.001, "everything stays in")
                held = next
            }
        }
    }

    @Test func gridFindsTheItemsOfARangeAndKeepsDecodingWithinTheCache() {
        let grid = AlbumGridLayout(width: 1700, artworkSize: 96)
        for (top, bottom) in [(-80.0, 900.0), (5000, 6000), (24, 25)] {
            let expected = (0..<3000).filter { grid.frame(of: $0).maxY > top && grid.frame(of: $0).minY < bottom }
            #expect(Array(grid.items(from: top, to: bottom, count: 3000)) == expected)
        }
        #expect(grid.items(from: -500, to: 0, count: 3000).isEmpty)
        #expect(grid.items(from: 90_000_000, to: 90_001_000, count: 3000).isEmpty)
        #expect(grid.items(from: 0, to: 900, count: 0).isEmpty)
        let dense = grid.items(from: 5000, to: 6000, count: 3000)
        let decoded = grid.decoded(around: dense, count: 3000, room: 180)
        #expect(decoded.count <= 180 && decoded.lowerBound < dense.lowerBound && decoded.upperBound > dense.upperBound)
        let large = AlbumGridLayout(width: 1000, artworkSize: 280)
        #expect(large.decoded(around: 9..<18, count: 3000, room: 180) == 0..<30)
    }

    @Test func aNarrowGridFillsItsOnlyColumn() {
        let grid = AlbumGridLayout(width: 148, artworkSize: 160)
        #expect(grid.columns == 1 && grid.tileWidth == 100 && grid.columnGap == 0)
        #expect(grid.margin == AlbumArtworkStyle.gridMargin)
        #expect(grid.tileHeight == 100 + AlbumArtworkStyle.gridCaption)
    }
    @Test func gamesShareTheGeometryWithTheirOwnShapeAndCaption() {
        for width in [400.0, 800, 1000, 1400] {
            let albums = AlbumGridLayout(width: width, artworkSize: 160)
            let games = AlbumGridLayout(width: width, artworkSize: 160, tall: 0.75,
                                        caption: AlbumArtworkStyle.looseGridCaption)
            #expect(games.columns == albums.columns && games.tileWidth == albums.tileWidth)
            #expect(games.margin == albums.margin && games.columnGap == albums.columnGap)
            #expect(games.tileHeight == 120 + AlbumArtworkStyle.looseGridCaption)
        }
    }
}

@Suite struct TransportSymbolStyleTests {
    @Test func waveStepsAndWipeBoundsStayPositive() {
        #expect(TransportSymbolStyle.waveStep > 0 && TransportSymbolStyle.waveFade > TransportSymbolStyle.waveStep)
        #expect(TransportSymbolStyle.slashDuration > 0 && TransportSymbolStyle.unmuteWaveDelay < 1)
        #expect(TransportSymbolStyle.firstWaveX < TransportSymbolStyle.secondWaveX)
        #expect(TransportSymbolStyle.secondWaveX < TransportSymbolStyle.thirdWaveX)
        #expect(TransportSymbolStyle.maskHalfExtent > TransportSymbolStyle.wipeSpan)
    }
}

@Suite struct PlayerLCDLayoutTests {
    private func layout(width: CGFloat = 400, rate: Double = 1, stop: Bool = false,
                        cover: Bool = true, idle: Bool = false, expanded: Bool = false,
                        activity: Bool = false) -> PlayerLCDLayout {
        PlayerLCDLayout(width: width, height: 42, hasCover: cover, naturalTitleWidth: 120,
                        baseline: 3, xHeight: 6, canStop: stop, rate: rate, idle: idle,
                        expanded: expanded, hasActivity: activity)
    }

    @Test func textClearsBothClocksAcrossWidthsAndRates() {
        for width: CGFloat in [240, 400, 600] {
            for rate in [1.0, 1.25, 2] {
                let frames = layout(width: width, rate: rate)
                #expect(frames.subtitle.origin.x >= frames.elapsed.origin.x + frames.elapsed.size.width)
                #expect(frames.subtitle.origin.x + frames.subtitle.size.width <= frames.remaining.origin.x || frames.subtitle.size.width == 0)
                #expect(frames.cover.size.width == 42 && frames.cover.size.height == 42)
                #expect(frames.progressOverlay.origin.x == frames.cover.origin.x + frames.cover.size.width)
                #expect(frames.progressOverlay.origin.x + frames.progressOverlay.size.width == width)
            }
        }
    }

    @Test func inlineCancelCentersWithTitleAndActivityKeepsMiniTimeline() {
        let ordinary = layout(), cancellable = layout(stop: true)
        #expect(cancellable.title.origin.x == ordinary.title.origin.x - 7)
        #expect(cancellable.stopSync.origin.x == cancellable.title.origin.x + cancellable.title.size.width)
        #expect(layout(expanded: true).plot.size.height == 39)
        #expect(layout(expanded: true, activity: true).plot.size.height == 7)
        #expect(layout(cover: false, idle: true).title.origin.y == 14)
        #expect(layout(cover: false).progressOverlay.origin.x == 0)
    }

    @Test func tooltipCentersOverHandleAndClampsWidth() {
        let handle = CGRect(origin: CGPoint(x: 98, y: 2), size: CGSize(width: 4, height: 4))
        let handleMidX = handle.origin.x + handle.size.width / 2
        let handleMaxY = handle.origin.y + handle.size.height
        let narrow = PlayerLCDLayout.tooltip(handle: handle, textWidth: 10)
        #expect(narrow.size.width == PlayerLCDStyle.tooltipMinWidth)
        #expect(abs((narrow.origin.x + narrow.size.width / 2) - handleMidX) < 0.001)
        #expect(narrow.origin.y == handleMaxY + PlayerLCDStyle.tooltipGap)
        let wide = PlayerLCDLayout.tooltip(handle: handle, textWidth: 400)
        #expect(wide.size.width == PlayerLCDStyle.tooltipMaxWidth)
        #expect(abs((wide.origin.x + wide.size.width / 2) - handleMidX) < 0.001)
    }
}

@Suite struct PlayerQueueStyleTests {
    @Test func rowFramesFitInsidePopoverWithoutNegativeSizes() {
        #expect(PlayerQueueStyle.scrollFrame.size.height < PlayerQueueStyle.size.height)
        let narrow = PlayerQueueStyle.titleFrame(width: 40)
        #expect(narrow.size.width == 0 && PlayerQueueStyle.artistFrame(width: 40).size.width == 0)
        for width: CGFloat in [200, 390] {
            let title = PlayerQueueStyle.titleFrame(width: width)
            let artist = PlayerQueueStyle.artistFrame(width: width)
            let duration = PlayerQueueStyle.durationFrame(width: width)
            #expect(title.size.width > 0 && artist.size.width > 0)
            #expect(title.origin.x + title.size.width <= duration.origin.x)
            #expect(title.origin.y >= artist.origin.y + artist.size.height)
        }
    }
}

@Suite struct MediaRailLayoutTests {
    @Test func slotYLeavesRoomForDeviceAndExtrasSeparator() {
        let withDevice = MediaRailLayout.slotY(
            slot: 0, containerHeight: 600, titleBarHeight: 44, topGap: 8,
            buttonSize: 36, pitch: 44, separatorExtra: 12, libraryCount: 5, hasDevices: true
        )
        let withoutDevice = MediaRailLayout.slotY(
            slot: 0, containerHeight: 600, titleBarHeight: 44, topGap: 8,
            buttonSize: 36, pitch: 44, separatorExtra: 12, libraryCount: 5, hasDevices: false
        )
        #expect(withoutDevice - withDevice == 44 + 12)

        let lastMain = MediaRailLayout.slotY(
            slot: 4, containerHeight: 600, titleBarHeight: 44, topGap: 8,
            buttonSize: 36, pitch: 44, separatorExtra: 12, libraryCount: 5, hasDevices: false
        )
        let firstExtra = MediaRailLayout.slotY(
            slot: 5, containerHeight: 600, titleBarHeight: 44, topGap: 8,
            buttonSize: 36, pitch: 44, separatorExtra: 12, libraryCount: 5, hasDevices: false
        )
        #expect(lastMain - firstExtra == 44 + 12)
        #expect(MediaRailLayout.extrasDividerY(lastMainY: lastMain, firstExtraY: firstExtra, buttonSize: 36) == (lastMain + firstExtra + 36) / 2)
    }
}

@Suite struct PageDotsLayoutTests {
    @Test func dotHitTestingAndBlending() {
        #expect(PageDotsLayout.dotIndex(atX: 0, count: 4) == 0)
        #expect(PageDotsLayout.dotIndex(atX: 999, count: 4) == 3)
        #expect(PageDotsLayout.dotIndex(atX: PageDotsLayout.dotOriginX(index: 2) + 2, count: 4) == 2)

        #expect(PageDotsLayout.litAmount(index: 1, current: 1, blendTarget: 2, blendProgress: 0.4) == 0.6)
        #expect(PageDotsLayout.litAmount(index: 2, current: 1, blendTarget: 2, blendProgress: 0.4) == 0.4)
        #expect(PageDotsLayout.litAmount(index: 0, current: 1, blendTarget: 2, blendProgress: 0.4) == 0)
        #expect(PageDotsLayout.dotAlpha(lit: 0, hovered: true) == SidebarSwipeStyle.hoveredDotAlpha)
        #expect(PageDotsLayout.dotAlpha(lit: 1, hovered: false) == 1.0)
    }
}

@Suite struct AlbumGridStyleTests {
    @Test func theSectionControlsEndJustInsideTheToolbarSearch() {
        #expect(AlbumGridStyle.headerTrailingInset == 16)
        #expect(SectionControlsStyle.trailingInset + SectionControlsStyle.pageRightGap == 18)
        #expect(WindowChromeMetrics.searchFieldRightGap == 12)
        #expect(SectionControlsStyle.inset == 4)
        #expect(SectionControlsStyle.height == 20)
    }

    @Test(arguments: [(CGFloat(13), CGFloat(8)), (23, 18)])
    func onlyTheCornerInThePanelCornerFollowsIt(panel: CGFloat, large: CGFloat) {
        let attached = SectionControlsStyle.corners(inTopRightPanelCorner: true, panelRadius: panel)
        #expect(attached == .init(topLeft: 3, topRight: large, bottomRight: 3, bottomLeft: 3))
        let free = SectionControlsStyle.corners(inTopRightPanelCorner: false, panelRadius: panel)
        #expect(free == .init(topLeft: 3, topRight: 3, bottomRight: 3, bottomLeft: 3))
    }

    @Test(arguments: [CGFloat(13), 23])
    func theOutlineNeverTurnsBackOnItself(panel: CGFloat) {
        let corners = SectionControlsStyle.corners(inTopRightPanelCorner: true, panelRadius: panel)
        #expect(corners.topRight == panel - 5)
        let border = SectionControlsStyle.fieldBorder / 2
        // The loupe, the menu button, and the open field's stroked outline with its reduced radii.
        var inset = corners
        inset.topLeft -= border; inset.topRight -= border; inset.bottomRight -= border; inset.bottomLeft -= border
        let shapes = [(CGRect(x: 0, y: 0, width: SectionControlsStyle.loupeWidth, height: 18), corners),
                      (CGRect(x: 0, y: 0, width: SectionControlsStyle.menuWidth, height: 18), corners),
                      (CGRect(x: 0, y: 0, width: SectionControlsStyle.fieldWidth, height: 18).insetBy(dx: border, dy: border), inset)]
        for (rect, corners) in shapes {
            let path = SectionControlsStyle.path(in: rect, corners: corners)
            expectConvexOutline(path, in: rect)
            // All four corners are still rounded, even where the two right arcs are taller than the control.
            for point in [CGPoint(x: rect.minX + 0.3, y: rect.minY + 0.3), CGPoint(x: rect.maxX - 0.3, y: rect.minY + 0.3),
                          CGPoint(x: rect.maxX - 0.3, y: rect.maxY - 0.3), CGPoint(x: rect.minX + 0.3, y: rect.maxY - 0.3)] {
                #expect(!path.contains(point), "sharp corner at \(point)")
            }
        }
    }

    /// 18 pt and 3 pt on an 18 pt height: the arc stays concentric until the tangent that runs down to the
    /// small one, whose normal is (12/13, -5/13).
    @Test func theTwentyThreePointPanelKeepsAnEighteenPointArcAndATangent() {
        let rect = CGRect(x: 0, y: 0, width: 22, height: 18)
        let path = SectionControlsStyle.path(in: rect, corners: SectionControlsStyle.corners(inTopRightPanelCorner: true, panelRadius: 23))
        // Panel corner: centre 23 pt in from the top and right edges, 5 pt out from the control.
        let centre = CGPoint(x: rect.maxX - 18, y: rect.minY + 18)
        func point(_ centre: CGPoint, _ radius: Double, _ nx: Double, _ ny: Double) -> CGPoint {
            CGPoint(x: centre.x + radius * nx, y: centre.y + radius * ny)
        }
        let limit = atan2(12.0, 5.0)  // from straight up to the tangent point, 67.4°
        for step in 1..<10 {
            let angle = limit * Double(step) / 10
            #expect(path.contains(point(centre, 17.9, sin(angle), -cos(angle))))
            #expect(!path.contains(point(centre, 18.1, sin(angle), -cos(angle))))
        }
        // The straight run: from the large circle's point to the small one's, along the same normal.
        let small = CGPoint(x: rect.maxX - 3, y: rect.maxY - 3)
        let start = point(centre, 18, 12.0 / 13, -5.0 / 13), end = point(small, 3, 12.0 / 13, -5.0 / 13)
        #expect(abs((end.x - start.x) * 12 - (end.y - start.y) * 5) < 0.000_1, "tangent to both")
        for fraction in [0.25, 0.5, 0.75] {
            let on = CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
            #expect(path.contains(point(on, 0.05, -12.0 / 13, 5.0 / 13)))
            #expect(!path.contains(point(on, 0.05, 12.0 / 13, -5.0 / 13)))
        }
        // Then the small arc: it touches the right edge and ends on the bottom one.
        #expect(abs(path.boundingBoxOfPath.maxX - rect.maxX) < 0.001 && abs(path.boundingBoxOfPath.maxY - rect.maxY) < 0.001)
        #expect(path.contains(CGPoint(x: rect.maxX - 0.05, y: rect.maxY - 3)))
        #expect(!path.contains(point(small, 3.1, 0.6, 0.8)) && path.contains(point(small, 2.9, 0.6, 0.8)))
    }

    /// Radii larger than the control, or two that don't fit along its top, still give a sound outline.
    @Test(arguments: [(CGFloat(18), CGFloat(19)), (18, 22), (40, 22), (18, 150)])
    func oversizedRadiiStayInsideTheRect(radius: CGFloat, width: CGFloat) {
        let rect = CGRect(x: 0, y: 0, width: width, height: 18)
        var corners = SectionControlsStyle.corners(inTopRightPanelCorner: false, panelRadius: 0)
        corners.topRight = radius
        expectConvexOutline(SectionControlsStyle.path(in: rect, corners: corners), in: rect)
    }

    /// Walks the outline: it stays in `rect`, always turns the same way, and turns exactly once.
    private func expectConvexOutline(_ path: CGPath, in rect: CGRect) {
        var points: [CGPoint] = [], current = CGPoint.zero, start = CGPoint.zero
        func add(_ point: CGPoint) {
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 0.001 { return }
            points.append(point)
        }
        path.applyWithBlock { pointer in
            let element = pointer.pointee, p = element.points
            switch element.type {
            case .moveToPoint: current = p[0]; start = p[0]; add(current)
            case .addLineToPoint: current = p[0]; add(current)
            case .addQuadCurveToPoint, .addCurveToPoint:
                let cubic = element.type == .addCurveToPoint
                let c1 = cubic ? p[0] : CGPoint(x: current.x + 2 / 3 * (p[0].x - current.x), y: current.y + 2 / 3 * (p[0].y - current.y))
                let end = cubic ? p[2] : p[1]
                let c2 = cubic ? p[1] : CGPoint(x: end.x + 2 / 3 * (p[0].x - end.x), y: end.y + 2 / 3 * (p[0].y - end.y))
                for step in 1...16 {
                    let t = CGFloat(step) / 16, u = 1 - t
                    let w0: CGFloat = u * u * u, w1: CGFloat = 3 * u * u * t
                    let w2: CGFloat = 3 * u * t * t, w3: CGFloat = t * t * t
                    let x: CGFloat = w0 * current.x + w1 * c1.x + w2 * c2.x + w3 * end.x
                    let y: CGFloat = w0 * current.y + w1 * c1.y + w2 * c2.y + w3 * end.y
                    add(CGPoint(x: x, y: y))
                }
                current = end
            case .closeSubpath: current = start; add(current)
            @unknown default: break
            }
        }
        if let first = points.first, let last = points.last, hypot(first.x - last.x, first.y - last.y) < 0.001 { points.removeLast() }
        #expect(points.count > 8)
        var turned = 0.0
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count], c = points[(index + 2) % points.count]
            let ux = Double(b.x - a.x), uy = Double(b.y - a.y), vx = Double(c.x - b.x), vy = Double(c.y - b.y)
            let cross: Double = ux * vy - uy * vx
            let dot: Double = ux * vx + uy * vy
            let turn: Double = atan2(cross, dot)
            #expect(turn > -0.01, "the outline turns back at \(b)")
            turned += turn
            #expect(rect.insetBy(dx: -0.001, dy: -0.001).contains(a))
        }
        #expect(abs(turned - 2 * .pi) < 0.01)
    }

    @Test func theHighlightTopRightCornerIsConcentricWithThePanel() {
        let rect = CGRect(x: 0, y: 0, width: 22, height: 18)
        let path = SectionControlsStyle.path(in: rect, corners: SectionControlsStyle.corners(inTopRightPanelCorner: true, panelRadius: 13))
        // Panel corner: centre 13 pt in from the top and right edges. The highlight sits 5 pt in,
        // so its 8 pt arc shares that centre and the gap stays 5 pt along the whole curve.
        let centre = CGPoint(x: rect.maxX - 8, y: rect.minY + 8)
        for degrees in stride(from: 5.0, through: 85, by: 10) {
            let angle = degrees * .pi / 180
            func point(_ radius: Double) -> CGPoint { CGPoint(x: centre.x + radius * cos(angle), y: centre.y - radius * sin(angle)) }
            #expect(path.contains(point(7.9)))
            #expect(!path.contains(point(8.1)))
        }
        // The three other corners keep the small radius.
        for corner in [CGPoint(x: 1.5, y: 1.5), CGPoint(x: 1.5, y: 16.5), CGPoint(x: 20.5, y: 16.5)] { #expect(path.contains(corner)) }
        #expect(!path.contains(CGPoint(x: 0.3, y: 0.3)))
        #expect(abs(path.boundingBoxOfPath.width - rect.width) < 0.001 && abs(path.boundingBoxOfPath.height - rect.height) < 0.001)
    }
}
