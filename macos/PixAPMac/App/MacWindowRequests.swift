import Foundation
import PixAPCore
import SwiftUI

enum MacSidebarGroup: String, CaseIterable, Identifiable, Hashable {
    case explore
    case library
    case tools

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .explore:
            return PixAPL10n.text("mac_sidebar_explore", language: language, fallback: "探索")
        case .library:
            return PixAPL10n.text("tab_me", language: language, fallback: "我的")
        case .tools:
            return PixAPL10n.text("mac_sidebar_tools", language: language, fallback: "工具")
        }
    }
}

enum MacSidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case ranking
    case feed
    case search
    case bookmarks
    case following
    case history
    case downloads
    case stats
    case reverseSearch

    var id: String { rawValue }

    var group: MacSidebarGroup {
        switch self {
        case .home, .ranking, .feed, .search:
            return .explore
        case .bookmarks, .following, .history, .downloads, .stats:
            return .library
        case .reverseSearch:
            return .tools
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .ranking: return "chart.bar"
        case .feed: return "safari"
        case .search: return "magnifyingglass"
        case .bookmarks: return "heart"
        case .following: return "person.2"
        case .history: return "clock"
        case .downloads: return "arrow.down.circle"
        case .stats: return "chart.xyaxis.line"
        case .reverseSearch: return "photo.badge.magnifyingglass"
        }
    }

    var shortcutKey: KeyEquivalent? {
        switch self {
        case .home: return "1"
        case .ranking: return "2"
        case .feed: return "3"
        case .search: return "4"
        case .bookmarks: return "5"
        case .following: return "6"
        case .history: return "7"
        case .downloads: return "8"
        case .stats: return "9"
        case .reverseSearch: return nil
        }
    }

    var title: String {
        title(language: PixAPRuntime.shared.settings.language)
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .home:
            return PixAPL10n.text("home", language: language, fallback: "首页")
        case .ranking:
            return PixAPL10n.text("tab_ranking", language: language, fallback: "榜单")
        case .feed:
            return PixAPL10n.text("tab_feed", language: language, fallback: "动态")
        case .search:
            return PixAPL10n.text("search", language: language, fallback: "搜索")
        case .bookmarks:
            return PixAPL10n.text("bookmark", language: language, fallback: "收藏")
        case .following:
            return PixAPL10n.text("quick_view_following", language: language, fallback: "关注")
        case .history:
            return PixAPL10n.text("history", language: language, fallback: "历史")
        case .downloads:
            return PixAPL10n.text("me_tile_downloads", language: language, fallback: "下载")
        case .stats:
            return PixAPL10n.text("me_tile_stats", language: language, fallback: "统计")
        case .reverseSearch:
            return PixAPL10n.text("reverse_image_search", language: language, fallback: "以图搜图")
        }
    }

    static func sections(in group: MacSidebarGroup) -> [MacSidebarSection] {
        allCases.filter { $0.group == group }
    }
}

// MARK: - Media Sub-Tab Enums

enum MacHomeTab: String, CaseIterable, Identifiable, Hashable {
    case illust
    case manga
    case novel
    case artist

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust:
            return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga:
            return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .artist:
            return PixAPL10n.text("home_tab_artists", language: language, fallback: "画师")
        }
    }
}

enum MacRankingTab: String, CaseIterable, Identifiable, Hashable {
    case illust
    case manga
    case novel

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust:
            return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga:
            return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        }
    }
}

enum MacFeedTab: String, CaseIterable, Identifiable, Hashable {
    case illustManga
    case novel
    case watchlist

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illustManga:
            return PixAPL10n.text("tab_illust_manga", language: language, fallback: "插画·漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .watchlist:
            return PixAPL10n.text("tab_watchlist", language: language, fallback: "追更")
        }
    }
}

enum MacBookmarksTab: String, CaseIterable, Identifiable, Hashable {
    case illustManga
    case novel
    case watchlist

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illustManga:
            return PixAPL10n.text("tab_illust_manga", language: language, fallback: "插画·漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .watchlist:
            return PixAPL10n.text("tab_watchlist", language: language, fallback: "追更")
        }
    }
}

// MARK: - Secondary Window Requests & Toast

struct MacArtworkWindowRequest: Codable, Hashable, Sendable {
    let illustId: Int
    let title: String?
    let initialPageIndex: Int

    init(illustId: Int, title: String? = nil, initialPageIndex: Int = 0) {
        self.illustId = illustId
        self.title = title
        self.initialPageIndex = max(0, initialPageIndex)
    }
}

struct MacNovelWindowRequest: Codable, Hashable, Sendable {
    let novelId: Int
    let title: String?

    init(novelId: Int, title: String? = nil) {
        self.novelId = novelId
        self.title = title
    }
}

struct MacToastItem: Identifiable, Equatable {
    let id: UUID
    let message: String
    let isError: Bool

    init(id: UUID = UUID(), message: String, isError: Bool = false) {
        self.id = id
        self.message = message
        self.isError = isError
    }
}
