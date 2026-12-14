import Foundation

/// Native PageSpec controls, kept in points and system-colour opacities.
public enum PageControlStyle {
    public static let blockGap: CGFloat = 20
    public static let pageSideInset: CGFloat = 48
    public static let pageBottomInset: CGFloat = 24
    public static let maximumWidth: CGFloat = 760
    public static let defaultHeight: Double = 500
    public static let grayOpacity: Double = 0.6
    public static let freeOpacity: Double = 0.3
    public static let boxRadius: CGFloat = 8
    public static let boxBorder: CGFloat = 1
    public static let boxFill: Double = 0.04
    public static let boxStroke: Double = 0.08
    public static let titleSize: CGFloat = 13
    public static let bodySize: CGFloat = 12
    public static let captionSize: CGFloat = 11
    public static let detailSize: CGFloat = 10
    public static let nameSize: CGFloat = 26
    public static let initialNameWidth: CGFloat = 100
    public static let nameHeight: CGFloat = 34
    public static let minimumNameWidth: CGFloat = 72
    public static let maximumNameWidth: CGFloat = 520
    public static let nameTextPadding: CGFloat = 4
    public static let nameFieldWidth: CGFloat = 320
    public static let nameControlsWidth: CGFloat = 59
    public static let detailGap: CGFloat = 12
    public static let labelGap: CGFloat = 4
    public static let headerGap: CGFloat = 10
    public static let noticeLabelGap: CGFloat = 3
    public static let noticeGap: CGFloat = 12
    public static let bannerInset: CGFloat = 14
    public static let bannerSymbolSize: CGFloat = 15
    public static let legendGap: CGFloat = 18
    public static let legendLineGap: CGFloat = 6
    public static let storageGap: CGFloat = 8
    public static let storageHeight: CGFloat = 18
    public static let legendItemGap: CGFloat = 5
    public static let dotSide: CGFloat = 8
    public static let statusSideInset: CGFloat = 12
    public static let statusVerticalInset: CGFloat = 10
    public static let cardRowGap: CGFloat = 10
    public static let cardTitleGap: CGFloat = 6
    public static let cardInset: CGFloat = 12
    public static let rowIndent: CGFloat = 20
    public static let choiceGap: CGFloat = 8
    public static let radioGap: CGFloat = 6
    public static let buttonGap: CGFloat = 12

    public static func nameWidths(measured: CGFloat) -> (text: CGFloat, editor: CGFloat) {
        let text = max(minimumNameWidth, min(maximumNameWidth, ceil(measured) + nameTextPadding))
        return (text, max(nameFieldWidth, text) + nameControlsWidth)
    }
}
