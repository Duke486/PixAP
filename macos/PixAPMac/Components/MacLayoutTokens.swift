import Foundation

/// Single source of truth for cross-page layout geometry on macOS
/// (UI detail alignment; mirrors the iOS `PixAPLayoutTokens` rule).
///
/// Rule: the same element must occupy the same position with the same design on
/// every page, so switching home tabs / sidebar sections never makes it jump.
enum MacLayoutTokens {
    /// Horizontal page margin for home / feed / ranking / library content.
    static let pageSideInset: CGFloat = 16
    /// Top padding of home tab headers (illust / manga / novel alike).
    static let homeHeaderTopPadding: CGFloat = 12
    /// Bottom padding of home tab headers, above the content grid.
    static let homeHeaderBottomPadding: CGFloat = 8
    /// Vertical spacing between header blocks (shelf → mode toggle).
    static let homeHeaderBlockSpacing: CGFloat = 14
    /// Gap between a shelf title and its card row.
    static let shelfTitleToCardsSpacing: CGFloat = 8
    /// Card-to-card spacing inside a horizontal shelf row.
    static let shelfTileSpacing: CGFloat = 12
    /// Waterfall / novel-grid spacing — one value for artwork and novel
    /// grids so switching tabs never changes the gutter.
    static let gridSpacing: CGFloat = 12
    /// Top section inset of the waterfall grid below a home header; the
    /// novel grid applies the same top padding under its header.
    static let gridTopInset: CGFloat = 12
    /// Vertical padding of page filter headers (library / ranking / feed),
    /// so the header block height matches when switching sidebar sections.
    static let pageHeaderVerticalPadding: CGFloat = 10

    /// Page-level segmented capsule (home mode toggle, library filters,
    /// ranking mode chips, feed pills) — one font / padding spec everywhere
    /// so the capsule height never changes between pages. Profile primary
    /// tabs stay larger and secondary visibility capsules smaller (hierarchy).
    static let segmentFontSize: CGFloat = 13
    static let segmentItemHorizontalPadding: CGFloat = 14
    static let segmentItemVerticalPadding: CGFloat = 5.5
    /// Glass track around a page-level segmented capsule (home mode toggle,
    /// library filters): item spacing inside the track and the track's own
    /// padding, so the whole bar height matches on every page.
    static let segmentItemSpacing: CGFloat = 2
    static let segmentTrackPadding: CGFloat = 3

    /// Page status placeholders (loading / empty / error) — one spec on
    /// every sidebar page so switching sections never restyles the state.
    /// Loading is spinner-only; empty is a light 32pt icon over subheadline
    /// text; error is a 30pt triangle, subheadline message capped at 420,
    /// glass retry button, 24pt outer padding.
    static let statusEmptyIconSize: CGFloat = 32
    static let statusEmptySpacing: CGFloat = 10
    static let statusErrorIconSize: CGFloat = 30
    static let statusErrorSpacing: CGFloat = 12
    static let statusErrorPadding: CGFloat = 24
    static let statusErrorMessageMaxWidth: CGFloat = 420
    /// Detail-window status placeholders (artwork workspace / novel detail /
    /// novel reader / series / spotlight article) sit one tier above page
    /// placeholders: large spinner + title while loading, 32pt medium error
    /// icon, same spacing / padding / message cap on every detail window.
    static let detailStatusSpacing: CGFloat = 12
    static let detailStatusErrorIconSize: CGFloat = 32
    static let detailStatusErrorPadding: CGFloat = 24
    static let detailStatusMessageMaxWidth: CGFloat = 400
    /// Vertical padding around the small load-more spinner at a list's end.
    static let loadMoreSpinnerVerticalPadding: CGFloat = 12

    /// Media badge pill (page count / GIF / AI) on artwork cards — identical
    /// in the waterfall and the horizontal shelf.
    static let badgeInset: CGFloat = 8
    static let badgeSpacing: CGFloat = 4
    static let badgeFontSize: CGFloat = 10.5
    static let badgeHorizontalPadding: CGFloat = 6
    static let badgeVerticalPadding: CGFloat = 2.5
    static let badgeCornerRadius: CGFloat = 6

    /// Media card chrome (waterfall item / shelf tile / novel grid card):
    /// one corner radius and one resting/hover shadow everywhere.
    static let cardCornerRadius: CGFloat = 12
    static let cardShadowRadius: CGFloat = 6
    static let cardShadowYOffset: CGFloat = 2
    static let cardShadowOpacityDark: Double = 0.22
    static let cardShadowOpacityLight: Double = 0.08
    static let cardHoverShadowRadius: CGFloat = 12
    static let cardHoverShadowYOffset: CGFloat = 4
    static let cardHoverShadowOpacityDark: Double = 0.36
    static let cardHoverShadowOpacityLight: Double = 0.18

    /// Follow capsule (artist cards, shelf headers, split follow controls):
    /// caption semibold text, 10pt icon, one padding spec. The profile-page
    /// follow button stays larger (hierarchy).
    static let followIconSize: CGFloat = 10
    static let followHorizontalPadding: CGFloat = 12
    static let followVerticalPadding: CGFloat = 5.5
    /// Split follow control: main segment trailing / chevron segment padding
    /// and the divider height between them.
    static let followSplitTrailingPadding: CGFloat = 8
    static let followSplitChevronHorizontalPadding: CGFloat = 8
    static let followSplitChevronIconSize: CGFloat = 9.5
    static let followSplitDividerHeight: CGFloat = 14

    /// Circular glass icon button (page headers, shelf scroll arrows).
    /// Overlay chrome on the artwork stage stays larger (36).
    static let circleGlassButtonSize: CGFloat = 32

    /// Secondary search field (history bar, bookmark-tag popover): one
    /// padding / corner spec; the main search capsule stays larger.
    static let searchFieldHorizontalPadding: CGFloat = 12
    static let searchFieldVerticalPadding: CGFloat = 7
    static let searchFieldCornerRadius: CGFloat = 10

    /// 「继续阅读」 shelf card height — identical for manga and novel so the
    /// mode toggle below the shelf never jumps when switching home tabs.
    /// Matches the manga card (196 cover + 6 gap + caption line).
    static let continueReadingCardHeight: CGFloat = 218
    /// 「继续阅读」 novel wide-card width (manga card stays portrait 144 wide).
    static let continueReadingNovelCardWidth: CGFloat = 316
    /// 「继续阅读」 manga portrait-card width.
    static let continueReadingMangaCardWidth: CGFloat = 144

    /// Artist / watchlist artwork shelf row height.
    static let artworkShelfRowHeight: CGFloat = 268
    /// Watchlist novel card height (118 cover + 10pt padding top/bottom);
    /// its skeleton row uses the same height.
    static let watchlistNovelCardHeight: CGFloat = 138
}
