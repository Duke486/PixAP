import UIKit

/// Single source of truth for cross-page layout geometry (UI detail alignment).
///
/// Rule: the same element must occupy the same position with the same design on
/// every page, so switching tabs / pushing a subpage never makes it jump.
/// Page code should reference these tokens instead of re-declaring magic numbers;
/// when a spec changes, change it here once and every page follows.
enum PixAPLayoutTokens {
    // MARK: - Page grid (waterfall / novel list / shelf edges)

    /// Horizontal page margin on iPhone (home, ranking, feed, bookmarks, search, profile).
    static let pageSideInsetPhone: CGFloat = 12
    /// Horizontal page margin on iPad / Mac Catalyst / unfolded inner screen.
    static let pageSideInsetPad: CGFloat = 16
    /// Waterfall column & row spacing on iPhone.
    static let gridSpacingPhone: CGFloat = 10
    /// Waterfall column & row spacing on iPad / Mac Catalyst.
    static let gridSpacingPad: CGFloat = 14

    static func pageSideInset(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? pageSideInsetPad : pageSideInsetPhone
    }

    static func gridSpacing(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? gridSpacingPad : gridSpacingPhone
    }

    // MARK: - Infuse horizontal shelf

    /// Header height for plain title shelves (e.g. 「继续阅读」).
    static let shelfPlainHeaderHeight: CGFloat = 34
    /// Header height for avatar shelves (recommended artists, watchlist series).
    static let shelfAvatarHeaderHeight: CGFloat = 54
    /// Avatar diameter inside avatar shelf headers.
    static let shelfAvatarSize: CGFloat = 46
    /// Gap between shelf header and the horizontal card row.
    static let shelfHeaderToCardsSpacing: CGFloat = 6
    /// Card-to-card spacing inside a shelf row.
    static let shelfTileSpacing: CGFloat = 12
    /// Shelf row section insets (shadow breathing room above / below cards).
    static let shelfRowTopInset: CGFloat = 4
    static let shelfRowBottomInset: CGFloat = 8
    /// Outer host-cell padding around a shelf embedded in a vertical feed.
    static let shelfHostTopPadding: CGFloat = 8
    static let shelfHostBottomPadding: CGFloat = 10

    /// 「继续阅读」 tile size — identical for manga and novel, phone and pad,
    /// so the shelf block and the mode switcher below it never jump on tab switch.
    static let continueReadingTileSize = CGSize(width: 152, height: 224)
    /// Artist / watchlist shelf tile size on iPhone (manga and novel rows alike).
    static let shelfTileSizePhone = CGSize(width: 168, height: 244)
    /// Artist / watchlist shelf tile size on wide (iPad) layouts.
    static let shelfTileSizeWide = CGSize(width: 196, height: 282)

    /// Total height of the embedded continue-reading shelf cell
    /// (host padding + plain header + gap + row insets + tile).
    static var continueReadingShelfCellHeight: CGFloat {
        shelfHostTopPadding + shelfPlainHeaderHeight + shelfHeaderToCardsSpacing
            + shelfRowTopInset + continueReadingTileSize.height + shelfRowBottomInset
            + shelfHostBottomPadding
    }

    /// Resting Y (from content top, below the top safe area) of the floating
    /// `推荐 | 最新` switcher on home manga / novel tabs. Identical on both tabs
    /// whether or not the continue-reading shelf is present.
    static func homeModeSwitcherRestingOffsetY(hasContinueReading: Bool, rowSpacing: CGFloat) -> CGFloat {
        let sectionTop: CGFloat = 8
        guard hasContinueReading else { return sectionTop }
        return sectionTop + continueReadingShelfCellHeight + rowSpacing
    }

    // MARK: - Media card chrome (artwork grid cell & novel shelf tile)

    static func cardCornerRadius(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 18 : 14
    }

    static let cardShadowRadius: CGFloat = 10
    static let cardShadowYOffset: CGFloat = 4
    static let cardShadowOpacityLight: Float = 0.09
    static let cardBorderWidth: CGFloat = 0.5
    /// Card footer text leading inset (title / author column).
    static let cardFooterTextLeadingInset: CGFloat = 9
    /// Footer height with a two-line title + author line (fixed shelf tiles).
    static let cardFooterHeightTwoLineWithAuthor: CGFloat = 72
    /// Footer height with a two-line title and no author line (fixed shelf tiles).
    static let cardFooterHeightTwoLineWithoutAuthor: CGFloat = 48

    // MARK: - Media badge pill (page count / GIF / AI / progress %)

    static let badgeTopInset: CGFloat = 8
    static let badgeTrailingInset: CGFloat = 8
    static let badgeHorizontalPadding: CGFloat = 7
    static let badgeVerticalPadding: CGFloat = 4
    static let badgeFontSize: CGFloat = 11

    /// Continue-reading progress bar height (manga artwork card & novel card).
    static let progressBarHeight: CGFloat = 3

    // MARK: - Segmented controls

    /// In-flow page switchers (home 推荐|最新, ranking, feed, bookmarks, history).
    static let segmentHeightPage: CGFloat = 36
    /// Standalone / sheet / profile segmented controls.
    static let segmentHeightStandalone: CGFloat = 38

    // MARK: - Settings lists

    /// Section spacing shared by the settings root list and every subpage list.
    static let settingsSectionSpacing: CGFloat = 12

    // MARK: - Search capsule

    /// Search capsule height, shared by the search page and history search.
    static func searchCapsuleHeight(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 48 : 44
    }

    // MARK: - Home loading indicator

    /// Top offset (below safe area) of the home-tab loading indicator.
    static let homeLoadingIndicatorTopOffset: CGFloat = 24
}
