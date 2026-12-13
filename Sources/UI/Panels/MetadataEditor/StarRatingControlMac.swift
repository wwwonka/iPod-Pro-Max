#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

/// Interactive 5-star rating control: smaller filled stars with subtle opacity when unset, full opacity when set,
/// supporting both single-click toggling and continuous click-and-drag across stars.
final class StarRatingControl: NSView {
    var rating: Int = 0 {
        didSet {
            let clamped = max(0, min(5, rating))
            if rating != clamped { rating = clamped; return }
            updateStars()
        }
    }
    /// Called once when the interaction completes (`mouseUp`) with `(newRating, initialRatingBeforeDrag)`.
    var onChange: ((Int, Int) -> Void)?

    private var starViews: [NSImageView] = []
    private let starWidth: CGFloat = 14
    private let starSpacing: CGFloat = 2
    private var dragInitialRating: Int = 0
    private var dragChangedDuringMove = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = starSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        let filledImg: NSImage?
        if #available(macOS 11, *) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            filledImg = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Star")?.withSymbolConfiguration(cfg)
        } else {
            filledImg = nil
        }

        for _ in 1...5 {
            let iv = NSImageView()
            iv.image = filledImg
            iv.imageAlignment = .alignCenter
            iv.imageScaling = .scaleNone
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iv.widthAnchor.constraint(equalToConstant: starWidth),
                iv.heightAnchor.constraint(equalToConstant: 16),
            ])
            starViews.append(iv)
            stack.addArrangedSubview(iv)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: starWidth * 5 + starSpacing * 4 + 4),
            heightAnchor.constraint(equalToConstant: 18),
        ])
        updateStars()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func updateStars() {
        for (idx, iv) in starViews.enumerated() {
            let active = (idx + 1) <= rating
            iv.contentTintColor = .labelColor
            iv.alphaValue = active ? 1.0 : 0.22
        }
    }

    private func ratingAt(pointInWindow: NSPoint) -> Int {
        let local = convert(pointInWindow, from: nil)
        if local.x <= 2 { return 0 }
        let stride = starWidth + starSpacing
        let idx = Int((local.x / stride).rounded(.down)) + 1
        return max(0, min(5, idx))
    }

    override func mouseDown(with event: NSEvent) {
        dragInitialRating = rating
        dragChangedDuringMove = false
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if hit != rating {
            rating = hit
            dragChangedDuringMove = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if hit != rating {
            rating = hit
            dragChangedDuringMove = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let hit = ratingAt(pointInWindow: event.locationInWindow)
        if !dragChangedDuringMove && hit > 0 && hit == dragInitialRating {
            rating = 0
        }
        onChange?(rating, dragInitialRating)
    }
}
#endif
