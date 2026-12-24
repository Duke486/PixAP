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

    /// Grid spacing follows the *container width* on every page (wide canvas
    /// >= 600), while the page side inset follows the device class. Keeping
    /// the two predicates distinct — and identical across pages — is what
    /// stops split-view / landscape windows from spacing grids differently
    /// per tab.
    static func gridSpacing(containerWidth: CGFloat) -> CGFloat {
        gridSpacing(isPadLayout: containerWidth >= 600)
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
    /// Footer height with a single-line title + author line. Card footers are
    /// compact/dynamic (single vs two lines by measured title width) on every
    /// card type — artwork, manga continue-reading, novel shelf tile, home
    /// novel card — so the cover/footer boundary follows one rule everywhere.
    static let cardFooterHeightSingleLineWithAuthor: CGFloat = 54
    /// Footer height with a two-line title + author line.
    static let cardFooterHeightTwoLineWithAuthor: CGFloat = 72
    /// Footer height with a single-line title and no author line (hidden-author shelves).
    static let cardFooterHeightSingleLineWithoutAuthor: CGFloat = 40
    /// Footer height with a two-line title and no author line (hidden-author shelves).
    static let cardFooterHeightTwoLineWithoutAuthor: CGFloat = 48

    // MARK: - Media badge pill (page count / GIF / AI / progress %)

    static let badgeTopInset: CGFloat = 8
    static let badgeTrailingInset: CGFloat = 8
    static let badgeHorizontalPadding: CGFloat = 7
    static let badgeVerticalPadding: CGFloat = 4
    static let badgeFontSize: CGFloat = 11

    /// Continue-reading progress bar height (manga artwork card & novel card).
    static let progressBarHeight: CGFloat = 3

    // MARK: - Spotlight article card (home carousel / list / article related)

    /// Article-card corner radius, identical in the home carousel, the
    /// spotlight list and the article page's related collection.
    static func spotlightCardCornerRadius(isPadLayout: Bool) -> CGFloat {
        isPadLayout ? 18 : 16
    }
    /// Article-card text leading/trailing inset and category-badge inset.
    static let spotlightCardTextInset: CGFloat = 12
    static let spotlightCardBadgeInset: CGFloat = 10

    // MARK: - Follow capsule & circular glass button

    /// Follow capsule on artist cards / profile header / artwork detail:
    /// one font size and content insets everywhere (surface style still
    /// follows context — filled on cards, glass on the profile header,
    /// palette colors in artwork detail). The shelf-header mini follow
    /// button stays smaller (inline hierarchy).
    static let followCapsuleFontSize: CGFloat = 14
    static let followCapsuleContentInsets = NSDirectionalEdgeInsets(
        top: 7, leading: 16, bottom: 7, trailing: 16
    )

    /// Circular glass icon button tiers: detail-page floating chrome,
    /// list-page top bars, and the tab-bar leading accessory. Icon point
    /// size is shared via `configurePixAPCircleGlass`.
    static let circleGlassButtonSizeDetail: CGFloat = 44
    static let circleGlassButtonSizeList: CGFloat = 40
    static let circleGlassButtonSizeAccessory: CGFloat = 36
    static let circleGlassButtonIconPointSize: CGFloat = 16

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

    /// Top offset (below safe area) of the home-tab loading indicator on tabs
    /// without a mode-switcher slot (illust / artists).
    static let homeLoadingIndicatorTopOffset: CGFloat = 24
    /// Height of the floating mode-switcher resting slot on home manga / novel.
    static let homeModeSwitcherSlotHeight: CGFloat = 40
    /// Gap between the mode-switcher slot and the in-flow loading indicator
    /// (novel tab); the manga overlay spinner uses the same landing spot.
    static let homeLoadingIndicatorBelowSwitcherGap: CGFloat = 48
    /// Gap between the mode-switcher slot and the first content row below it.
    /// On the manga tab this is the waterfall's section bottom (8) + section
    /// top (8); the novel tab's in-flow list uses the same 16 so the first
    /// row lands identically on both tabs.
    static let homeContentGapBelowSwitcher: CGFloat = 16

    /// Top offset (below safe area) of the loading indicator on home tabs with
    /// a mode switcher: directly below the switcher slot, identical on the
    /// manga (overlay) and novel (in-flow) tabs, never over the shelf above.
    static func homeLoadingIndicatorTopOffset(switcherRestingOffsetY: CGFloat) -> CGFloat {
        switcherRestingOffsetY + homeModeSwitcherSlotHeight + homeLoadingIndicatorBelowSwitcherGap
    }
}
