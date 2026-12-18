import Foundation

/// The outline shared by the toolbar's Search and a section's open Filter. The focus ring around it is the system's.
public enum SearchFieldStyle {
    public static let radius = 5.5
    public static let border = 1.0
    public static func tone(dark: Bool) -> (white: Double, alpha: Double) { dark ? (1, 0.08) : (0, 0.043) }
    /// Focused, or in an inactive window, the outline gives way to a fill of the same tone.
    public static func isFilled(focused: Bool, active: Bool) -> Bool { focused || !active }
}
