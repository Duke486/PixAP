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
}
