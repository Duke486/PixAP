import Foundation

// MARK: - 3.0 Semantic Launch Destination (Shared across iOS, iPadOS & macOS)

public enum WelcomeHomeSection: String, CaseIterable, Codable, Hashable, Sendable {
    case illust = "illust"
    case manga = "manga"
    case novel = "novel"
    case artist = "artist"
}

public enum WelcomeFeedSection: String, CaseIterable, Codable, Hashable, Sendable {
    case illustManga = "illust_manga"
    case novel = "novel"
    case watchlist = "watchlist"
    case friends = "friends"
}

/// Semantic 3.0 launch destination replacing fragile 2.x tab-index / QuickView mappings.
/// Shared across iPhone, iPad, and native macOS so backups, live preferences, and Catalyst
/// migrations resolve identically on every platform.
// 用户决策：3.0「启动时打开」使用跨端统一语义化目的地，完整覆盖首页四分类、榜单、动态三子页、我的（含收藏/关注）与搜索，并无损兼容迁移 2.x 旧配置。
public enum WelcomeLaunchDestination: Equatable, Hashable, Sendable {
    case home(WelcomeHomeSection)
    case ranking
    case feed(WelcomeFeedSection)
    case me
    case bookmarks
    case following
    case search

    public var rawCode: String {
        switch self {
        case .home(let section): return "home.\(section.rawValue)"
        case .ranking: return "ranking"
        case .feed(let section): return "feed.\(section.rawValue)"
        case .me: return "me"
        case .bookmarks: return "bookmarks"
        case .following: return "following"
        case .search: return "search"
        }
    }

    public init?(rawCode: String) {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "home.illust": self = .home(.illust)
        case "home.manga": self = .home(.manga)
        case "home.novel": self = .home(.novel)
        case "home.artist": self = .home(.artist)
        case "ranking": self = .ranking
        case "feed.illust_manga": self = .feed(.illustManga)
        case "feed.novel": self = .feed(.novel)
        case "feed.watchlist": self = .feed(.watchlist)
        case "feed.friends": self = .feed(.friends)
        case "me": self = .me
        case "bookmarks": self = .bookmarks
        case "following": self = .following
        case "search": self = .search
        default: return nil
        }
    }

    /// Logical index inside `PhoneTabShellController.destinations`:
    /// `0: Home`, `1: Ranking`, `2: Feed`, `3: Search`, `4: Me`.
    public var phoneTabIndex: Int {
        switch self {
        case .home: return 0
        case .ranking: return 1
        case .feed: return 2
        case .search: return 3
        case .me, .bookmarks, .following: return 4
        }
    }

    /// Losslessly resolves legacy 2.x (`welcome_page_type`, `welcome_quick_view_tab`,
    /// `welcome_home_feed_mode`) values into 3.0 semantic destinations without mutating storage.
    public static func resolveFromLegacy(
        pageType: String?,
        quickViewTab: String?,
        homeFeedMode: String?
    ) -> WelcomeLaunchDestination {
        let normalizedPage = pageType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "home"
        switch normalizedPage {
        case "rank":
            return .ranking
        case "search":
            return .search
        case "me":
            return .me
        case "quick_view", "news", "bookmark", "followed":
            let tab: String
            if let qv = quickViewTab?.trimmingCharacters(in: .whitespacesAndNewlines), !qv.isEmpty {
                tab = qv
            } else {
                switch normalizedPage {
                case "news": tab = "activity"
                case "followed": tab = "following"
                default: tab = "bookmark"
                }
            }
            switch tab {
            case "activity": return .feed(.illustManga)
            case "watchlist": return .feed(.watchlist)
            case "following": return .following
            default: return .bookmarks
            }
        default:
            switch homeFeedMode?.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "newest_manga": return .home(.manga)
            case "mypixiv": return .feed(.friends)
            default: return .home(.illust)
            }
        }
    }

    /// Equivalent legacy keys kept in sync on write so downgrading or importing into older
    /// backup readers stays graceful.
    var legacySyncValues: (pageType: String, quickViewTab: String?, homeFeedMode: String?) {
        switch self {
        case .home(.illust): return ("home", nil, "recommended")
        case .home(.manga): return ("home", nil, "newest_manga")
        case .home(.novel), .home(.artist): return ("home", nil, "recommended")
        case .ranking: return ("rank", nil, nil)
        case .feed(.illustManga), .feed(.novel): return ("quick_view", "activity", nil)
        case .feed(.watchlist): return ("quick_view", "watchlist", nil)
        case .feed(.friends): return ("quick_view", "activity", nil)
        case .bookmarks: return ("quick_view", "bookmark", nil)
        case .following: return ("quick_view", "following", nil)
        case .me: return ("me", nil, nil)
        case .search: return ("search", nil, nil)
        }
    }
}

extension AppSettingsStore {
    /// Semantic 3.0 launch destination with lossless fallback from 2.x `welcome_page_type` /
    /// `welcome_quick_view_tab` / `welcome_home_feed_mode` (old keys are never erased on read).
    public var welcomeLaunchDestination: WelcomeLaunchDestination {
        get {
            if let raw = defaults.string(forKey: k("welcome_launch_destination")),
               let parsed = WelcomeLaunchDestination(rawCode: raw) {
                return parsed
            }
            return WelcomeLaunchDestination.resolveFromLegacy(
                pageType: defaults.string(forKey: k("welcome_page_type")),
                quickViewTab: defaults.string(forKey: k("welcome_quick_view_tab")),
                homeFeedMode: defaults.string(forKey: k("welcome_home_feed_mode"))
            )
        }
        set {
            let previous = welcomeLaunchDestination
            defaults.set(newValue.rawCode, forKey: k("welcome_launch_destination"))
            let legacy = newValue.legacySyncValues
            defaults.set(legacy.pageType, forKey: k("welcome_page_type"))
            if let qv = legacy.quickViewTab {
                defaults.set(qv, forKey: k("welcome_quick_view_tab"))
            }
            if let hm = legacy.homeFeedMode {
                defaults.set(hm, forKey: k("welcome_home_feed_mode"))
            }
            if newValue != previous {
                notifyChange(.other)
            }
        }
    }
}
