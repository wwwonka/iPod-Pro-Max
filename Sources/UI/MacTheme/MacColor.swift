import Foundation
import iPodKit
import MediaKit
import SwiftCrossUI

// MARK: Pieces of the page

/// The Mac's system colors, which the app's page uses, for every platform.
enum MacColor {
    static let accentTint = SystemColor(light: 0x007AFF, dark: 0x0A84FF)
    static let purpleTint = SystemColor(light: 0xAF52DE, dark: 0xBF5AF2)
    static let orangeTint = SystemColor(light: 0xFF9500, dark: 0xFF9F0A)
    static let pinkTint = SystemColor(light: 0xFF2D55, dark: 0xFF375F)
    static let greenTint = SystemColor(light: 0x28CD41, dark: 0x32D74B)
    static let redTint = SystemColor(light: 0xFF3B30, dark: 0xFF453A)
    static let whiteTint = SystemColor(0xFFFFFF)

    static let accent = accentTint.color
    static let blue = accentTint.color
    static let purple = purpleTint.color
    static let orange = orangeTint.color
    static let pink = pinkTint.color
    static let green = greenTint.color
    static let red = redTint.color
    static let gray = SystemColor(0x8E8E93).color
    /// `secondaryLabelColor` and `tertiaryLabelColor`.
    static let secondaryText = Color.adaptive(light: Color(white: 0, opacity: 0.5), dark: Color(white: 1, opacity: 0.55))
    static let tertiaryText = Color.adaptive(light: Color(white: 0, opacity: 0.26), dark: Color(white: 1, opacity: 0.25))
    /// A GroupBox's fill and border.
    static let groupFill = Color.adaptive(light: Color(white: 0, opacity: 0.03), dark: Color(white: 1, opacity: 0.04))
    static let groupBorder = Color.adaptive(light: Color(white: 0, opacity: 0.08), dark: Color(white: 1, opacity: 0.08))
}
