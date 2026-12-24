import UIKit

/// Single source of truth for cross-page layout geometry on iOS / iPadOS.
///
/// The same UI element occupies the same position and spec across pages so switching
/// tabs or pushing subpages never causes layout jumps.
enum PixAPLayoutTokens {
    // MARK: - Page Grid

    static let pageSideInsetPhone: CGFloat = 12
    static let pageSideInsetPad: CGFloat = 16
    static let gridSpacingPhone: CGFloat = 10
    static let gridSpacingPad: CGFloat = 14

    static func pageSideInset(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? pageSideInsetPad : pageSideInsetPhone
    }

    static func gridSpacing(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? gridSpacingPad : gridSpacingPhone
    }

    /// Grid spacing follows container width (>= 600) uniformly across pages while page side inset follows device class.
    static func gridSpacing(containerWidth: CGFloat) -> CGFloat {
        gridSpacing(isPadLayout: containerWidth >= 600)
    }

    // MARK: - Infuse Horizontal Shelf

    static let shelfPlainHeaderHeight: CGFloat = 34
    static let shelfAvatarHeaderHeight: CGFloat = 54
    static let shelfAvatarSize: CGFloat = 46
    static let shelfHeaderToCardsSpacing: CGFloat = 6
    static let shelfTileSpacing: CGFloat = 12
    static let shelfRowTopInset: CGFloat = 4
    static let shelfRowBottomInset: CGFloat = 8
    static let shelfHostTopPadding: CGFloat = 8
    static let shelfHostBottomPadding: CGFloat = 10

    /// Identical for manga and novel continue-reading shelves so switching home tabs never jumps.
    static let continueReadingTileSize = CGSize(width: 152, height: 224)
    static let shelfTileSizePhone = CGSize(width: 168, height: 244)
    static let shelfTileSizeWide = CGSize(width: 196, height: 282)

    static var continueReadingShelfCellHeight: CGFloat {
        shelfHostTopPadding + shelfPlainHeaderHeight + shelfHeaderToCardsSpacing
            + shelfRowTopInset + continueReadingTileSize.height + shelfRowBottomInset
            + shelfHostBottomPadding
    }

    static func homeModeSwitcherRestingOffsetY(hasContinueReading: Bool, rowSpacing: CGFloat) -> CGFloat {
        let sectionTop: CGFloat = 8
        guard hasContinueReading else { return sectionTop }
        return sectionTop + continueReadingShelfCellHeight + rowSpacing
    }

    // MARK: - Media Card Chrome

    static func cardCornerRadius(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 18 : 14
    }

    static let cardShadowRadius: CGFloat = 10
    static let cardShadowYOffset: CGFloat = 4
    static let cardShadowOpacityLight: Float = 0.09
    static let cardBorderWidth: CGFloat = 0.5
    static let cardFooterTextLeadingInset: CGFloat = 9
    static let cardFooterHeightSingleLineWithAuthor: CGFloat = 54
    static let cardFooterHeightTwoLineWithAuthor: CGFloat = 72
    static let cardFooterHeightSingleLineWithoutAuthor: CGFloat = 40
    static let cardFooterHeightTwoLineWithoutAuthor: CGFloat = 48

    // MARK: - Media Badge Pill & Progress Bar

    static let badgeTopInset: CGFloat = 8
    static let badgeTrailingInset: CGFloat = 8
    static let badgeHorizontalPadding: CGFloat = 7
    static let badgeVerticalPadding: CGFloat = 4
    static let badgeFontSize: CGFloat = 11
    static let progressBarHeight: CGFloat = 3

    // MARK: - Spotlight Article Card

    static func spotlightCardCornerRadius(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 18 : 16
    }
    static let spotlightCardTextInset: CGFloat = 12
    static let spotlightCardBadgeInset: CGFloat = 10

    // MARK: - Follow Capsule & Circular Glass Buttons

    static let followCapsuleFontSize: CGFloat = 14
    static let followCapsuleContentInsets = NSDirectionalEdgeInsets(
        top: 7, leading: 16, bottom: 7, trailing: 16
    )

    static let circleGlassButtonSizeDetail: CGFloat = 44
    static let circleGlassButtonSizeList: CGFloat = 40
    static let circleGlassButtonSizeAccessory: CGFloat = 36
    static let circleGlassButtonIconPointSize: CGFloat = 16

    // MARK: - Segmented Controls, Settings & Search

    static let segmentHeightPage: CGFloat = 36
    static let segmentHeightStandalone: CGFloat = 38
    static let settingsSectionSpacing: CGFloat = 12

    static func searchCapsuleHeight(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 48 : 44
    }

    // MARK: - Home Loading Indicator & Mode Switcher Slot

    static let homeLoadingIndicatorTopOffset: CGFloat = 24
    static let homeModeSwitcherSlotHeight: CGFloat = 40
    static let homeLoadingIndicatorBelowSwitcherGap: CGFloat = 48
    static let homeContentGapBelowSwitcher: CGFloat = 16

    static func homeLoadingIndicatorTopOffset(switcherRestingOffsetY: CGFloat) -> CGFloat {
        switcherRestingOffsetY + homeModeSwitcherSlotHeight + homeLoadingIndicatorBelowSwitcherGap
    }
}
