import Foundation

/// Single source of truth for cross-page layout geometry on native macOS.
enum MacLayoutTokens {
    static let pageSideInset: CGFloat = 16
    static let homeHeaderTopPadding: CGFloat = 12
    static let homeHeaderBottomPadding: CGFloat = 8
    static let homeHeaderBlockSpacing: CGFloat = 14
    static let shelfTitleToCardsSpacing: CGFloat = 8
    static let shelfTileSpacing: CGFloat = 12
    static let gridSpacing: CGFloat = 12
    static let gridTopInset: CGFloat = 12
    static let pageHeaderVerticalPadding: CGFloat = 10

    static let segmentFontSize: CGFloat = 13
    static let segmentItemHorizontalPadding: CGFloat = 14
    static let segmentItemVerticalPadding: CGFloat = 5.5
    static let segmentItemSpacing: CGFloat = 2
    static let segmentTrackPadding: CGFloat = 3

    static let statusEmptyIconSize: CGFloat = 32
    static let statusEmptySpacing: CGFloat = 10
    static let statusErrorIconSize: CGFloat = 30
    static let statusErrorSpacing: CGFloat = 12
    static let statusErrorPadding: CGFloat = 24
    static let statusErrorMessageMaxWidth: CGFloat = 420
    static let detailStatusSpacing: CGFloat = 12
    static let detailStatusErrorIconSize: CGFloat = 32
    static let detailStatusErrorPadding: CGFloat = 24
    static let detailStatusMessageMaxWidth: CGFloat = 400
    static let loadMoreSpinnerVerticalPadding: CGFloat = 12

    static let badgeInset: CGFloat = 8
    static let badgeSpacing: CGFloat = 4
    static let badgeFontSize: CGFloat = 10.5
    static let badgeHorizontalPadding: CGFloat = 6
    static let badgeVerticalPadding: CGFloat = 2.5
    static let badgeCornerRadius: CGFloat = 6

    static let cardCornerRadius: CGFloat = 12
    static let cardShadowRadius: CGFloat = 6
    static let cardShadowYOffset: CGFloat = 2
    static let cardShadowOpacityDark: Double = 0.22
    static let cardShadowOpacityLight: Double = 0.08
    static let cardHoverShadowRadius: CGFloat = 12
    static let cardHoverShadowYOffset: CGFloat = 4
    static let cardHoverShadowOpacityDark: Double = 0.36
    static let cardHoverShadowOpacityLight: Double = 0.18

    static let followIconSize: CGFloat = 10
    static let followHorizontalPadding: CGFloat = 12
    static let followVerticalPadding: CGFloat = 5.5
    static let followSplitTrailingPadding: CGFloat = 8
    static let followSplitChevronHorizontalPadding: CGFloat = 8
    static let followSplitChevronIconSize: CGFloat = 9.5
    static let followSplitDividerHeight: CGFloat = 14

    static let circleGlassButtonSize: CGFloat = 32

    static let searchFieldHorizontalPadding: CGFloat = 12
    static let searchFieldVerticalPadding: CGFloat = 7
    static let searchFieldCornerRadius: CGFloat = 10

    /// Identical continue-reading card height for manga & novel shelves on macOS.
    static let continueReadingCardHeight: CGFloat = 218
    static let continueReadingNovelCardWidth: CGFloat = 316
    static let continueReadingMangaCardWidth: CGFloat = 144

    static let artworkShelfRowHeight: CGFloat = 268
    static let watchlistNovelCardHeight: CGFloat = 138
}
