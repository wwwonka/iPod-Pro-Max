import CoreGraphics
import Foundation

/// Adaptive vertical stack layout for the album and playlist page header.
public struct AlbumPageHeaderLayout: Equatable {
    public static func controlsFrame(width: CGFloat, preferred: CGFloat) -> CGRect {
        let inset = AlbumGridStyle.headerTrailingInset
        let right = width - inset
        let available = max(0, right - AlbumPageStyle.margin)
        let size = min(preferred, available)
        return CGRect(x: right - size, y: SectionControlsStyle.inset, width: size, height: SectionControlsStyle.height)
    }

    public let cover: CGRect
    public let title: CGRect
    public let artist: CGRect
    public let details: CGRect
    public let notes: CGRect
    public let play: CGRect
    public let shuffle: CGRect
    /// Frames for visible circle buttons ordered right-to-left starting from the overflow ("…") button.
    public let circles: [CGRect]
    public let headerHeight: CGFloat
    public let textWidth: CGFloat

    public init(
        width: CGFloat,
        titleHeight: CGFloat,
        artistHeight: CGFloat,
        detailsHeight: CGFloat,
        notesHeight: CGFloat,
        playWidth: CGFloat,
        shuffleWidth: CGFloat,
        playVisible: Bool = true,
        circleCount: Int = 1
    ) {
        let cover = AlbumPageStyle.coverFrame(width: width)
        self.cover = cover

        let textX = cover.maxX + AlbumPageStyle.textGap
        let maxRight = max(textX, width - AlbumPageStyle.rightMargin)
        let textWidth = max(0, maxRight - textX)
        self.textWidth = textWidth
        let fieldX = textX - AlbumPageStyle.textInset

        let buttonHeight = AlbumPageStyle.buttonHeight
        let buttonGap = AlbumPageStyle.buttonGap
        let circleSize = AlbumPageStyle.circleSize
        let count = max(0, circleCount)
        let circlesWidth = count > 0 ? CGFloat(count) * circleSize + CGFloat(count - 1) * buttonGap : 0

        let playW = playVisible ? min(textWidth, max(0, playWidth)) : 0
        let shuffleW = playVisible ? min(textWidth, max(0, shuffleWidth)) : 0
        let shuffleWraps = playVisible && (textX + playW + buttonGap + shuffleW > maxRight)
        let lastPillRowEnd = playVisible
            ? (shuffleWraps ? textX + shuffleW : textX + playW + buttonGap + shuffleW)
            : textX
        let circlesWrap = count > 0 && playVisible && (lastPillRowEnd + buttonGap + circlesWidth > maxRight)

        let pillRows = playVisible ? (shuffleWraps ? 2 : 1) : 0
        let totalButtonRows = max(pillRows + (circlesWrap ? 1 : 0), count > 0 ? 1 : 0)
        let buttonsBlockHeight: CGFloat = totalButtonRows > 0
            ? CGFloat(totalButtonRows) * buttonHeight + CGFloat(totalButtonRows - 1) * buttonGap
            : 0

        var cursorY: CGFloat = 0
        var hasText = false

        let titleH = max(0, titleHeight)
        let titleRelY = cursorY
        if titleH > 0 {
            cursorY += titleH
            hasText = true
        }

        let artistH = max(0, artistHeight)
        if artistH > 0, hasText { cursorY += AlbumPageStyle.titleToArtistGap }
        let artistRelY = cursorY
        if artistH > 0 {
            cursorY += artistH
            hasText = true
        }

        let detailsH = max(0, detailsHeight)
        if detailsH > 0, hasText { cursorY += AlbumPageStyle.artistToDetailsGap }
        let detailsRelY = cursorY
        if detailsH > 0 {
            cursorY += detailsH
            hasText = true
        }

        let notesH = max(0, notesHeight)
        if notesH > 0, hasText { cursorY += AlbumPageStyle.notesGap }
        let notesRelY = cursorY
        if notesH > 0 {
            cursorY += notesH
            hasText = true
        }

        let textStackHeight = cursorY
        let textGap = hasText ? AlbumPageStyle.textToButtonsGap : 0
        let anchoredButtonsY = cover.maxY - buttonsBlockHeight
        let availableAboveButtons = anchoredButtonsY - textGap - cover.minY

        let textTop: CGFloat
        let buttonsY: CGFloat
        if textStackHeight <= availableAboveButtons {
            textTop = cover.minY + ((availableAboveButtons - textStackHeight) / 2).rounded()
            buttonsY = anchoredButtonsY
        } else {
            textTop = cover.minY
            buttonsY = textTop + textStackHeight + textGap
        }

        self.title = CGRect(x: fieldX, y: textTop + titleRelY, width: textWidth, height: titleH)
        self.artist = CGRect(x: fieldX, y: textTop + artistRelY, width: textWidth, height: artistH)
        self.details = CGRect(x: fieldX, y: textTop + detailsRelY, width: textWidth, height: detailsH)
        self.notes = CGRect(x: fieldX, y: textTop + notesRelY, width: textWidth, height: notesH)

        if playVisible {
            let playRect = CGRect(x: textX, y: buttonsY, width: playW, height: buttonHeight)
            let shuffleY = shuffleWraps ? playRect.maxY + buttonGap : buttonsY
            let shuffleX = shuffleWraps ? textX : playRect.maxX + buttonGap
            self.play = playRect
            self.shuffle = CGRect(x: shuffleX, y: shuffleY, width: shuffleW, height: buttonHeight)
        } else {
            self.play = .zero
            self.shuffle = .zero
        }

        let circlesRowIndex = max(0, totalButtonRows - 1)
        let circlesY = buttonsY + CGFloat(circlesRowIndex) * (buttonHeight + buttonGap)
        var circleFrames: [CGRect] = []
        circleFrames.reserveCapacity(count)
        var nextRight = maxRight
        for _ in 0..<count {
            let minX = max(textX, nextRight - circleSize)
            circleFrames.append(CGRect(x: minX, y: circlesY, width: circleSize, height: circleSize))
            nextRight = minX - buttonGap
        }
        self.circles = circleFrames

        let stackBottom = buttonsY + buttonsBlockHeight
        self.headerHeight = max(cover.maxY, stackBottom)
    }
}
