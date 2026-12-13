#if canImport(AppKitBackend)
import AppKit
import AppKitBackend
import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

/// Discreet SF-symbol sync toggle (`checkmark.circle.fill`, `checkmark.circle`, `minus.circle`).
/// Always visible when an iPod is connected with neutral monochrome tint and no hover effect.
@MainActor final class SyncSelectionSymbolButton: NSButton {
    private static var cachedImages: [String: NSImage] = [:]
    var onToggle: () -> Void = {}
    var isContextHovered = false
    var isContextSelected = false { didSet { if isContextSelected != oldValue { updateAppearance() } } }
    var isEmphasizedContext = false { didSet { if isEmphasizedContext != oldValue { updateAppearance() } } }
    var showsIncludedAtRest = true
    private var symbolSize: CGFloat = 14
    private var currentSymbolName = ""

    override var state: NSControl.StateValue {
        didSet { updateAppearance() }
    }

    init(symbolSize: CGFloat = 14, toolTip: String = "Sync to iPod") {
        self.symbolSize = symbolSize
        super.init(frame: .zero)
        allowsMixedState = false
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        setButtonType(.momentaryChange)
        focusRingType = .none
        refusesFirstResponder = true
        self.toolTip = toolTip
        target = self
        action = #selector(clicked)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }

    func applySyncState(_ syncState: SyncSelectionState) {
        switch syncState {
        case .all:
            state = .on
            toolTip = "Included in iPod Sync"
        case .partial:
            state = .mixed
            toolTip = "Partially Included in iPod Sync"
        case .none:
            state = .off
            toolTip = "Excluded from iPod Sync"
        }
    }

    func applyIncluded(_ included: Bool) {
        applySyncState(included ? .all : .none)
    }

    @objc private func clicked() { onToggle() }

    private func updateAppearance() {
        let name: String
        switch state {
        case .mixed: name = "minus.circle"
        case .off: name = "checkmark.circle"
        default: name = "checkmark.circle.fill"
        }
        let cacheKey = "\(name):\(Int(symbolSize))"
        if currentSymbolName != cacheKey {
            currentSymbolName = cacheKey
            if Self.cachedImages[cacheKey] == nil {
                if #available(macOS 11, *) {
                    let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
                    Self.cachedImages[cacheKey] = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
                        .withSymbolConfiguration(cfg)
                }
            }
            image = Self.cachedImages[cacheKey]
        }

        alphaValue = 1.0
        if isEmphasizedContext && isContextSelected {
            contentTintColor = .alternateSelectedControlTextColor
        } else if state == .on {
            contentTintColor = .secondaryLabelColor
        } else {
            contentTintColor = .tertiaryLabelColor
        }
    }
}
#endif
