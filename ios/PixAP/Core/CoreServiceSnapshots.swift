import Foundation
import PixAPCore

// MARK: - Strongly-Typed Core Service View Models & Snapshots

typealias UgoiraFrameEntry = ArtworkDetailPayload.UgoiraFrame

struct RelatedArtworksPage: Sendable {
    let items: [ArtworkCardItem]
    let nextUrl: String?
    let error: String?

    init(items: [ArtworkCardItem], nextUrl: String?, error: String? = nil) {
        self.items = items
        self.nextUrl = nextUrl
        self.error = error
    }
}

struct CommentDisplayItem: Hashable, Sendable {
    let id: Int
    let userName: String
    let userId: Int
    let avatarPath: String?
    let avatarUrl: String?
    let date: String
    let comment: String
    let stampUrl: String?
    let hasReplies: Bool
}

struct CommentPageSnapshot: Sendable {
    let items: [CommentDisplayItem]
    let nextUrl: String?
    let totalComments: Int?
    let error: String?
}

struct CommentCountResult: Sendable, Equatable {
    let count: Int
    let isLowerBound: Bool
}

struct UserProfileSnapshot: Sendable {
    let id: Int
    let name: String
    let account: String
    let avatarPath: String?
    let avatarUrl: String
    let bannerPath: String?
    let bannerUrl: String?
    let isFollowed: Bool
    let isMe: Bool
    let comment: String
    let webpage: String?
    let twitterUrl: String?
    let region: String?
    let totalFollowUsers: Int
    let totalIllusts: Int
    let totalManga: Int
    let totalNovels: Int
    let config: FeedDisplayConfig
    let works: [ArtworkCardItem]
    let worksNextUrl: String?
    let bookmarks: [ArtworkCardItem]?
    let bookmarksNextUrl: String?

    init(
        id: Int,
        name: String,
        account: String,
        avatarPath: String?,
        avatarUrl: String,
        bannerPath: String?,
        bannerUrl: String?,
        isFollowed: Bool,
        isMe: Bool,
        comment: String,
        webpage: String?,
        twitterUrl: String?,
        region: String?,
        totalFollowUsers: Int,
        totalIllusts: Int,
        totalManga: Int,
        totalNovels: Int = 0,
        config: FeedDisplayConfig,
        works: [ArtworkCardItem],
        worksNextUrl: String? = nil,
        bookmarks: [ArtworkCardItem]?,
        bookmarksNextUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.account = account
        self.avatarPath = avatarPath
        self.avatarUrl = avatarUrl
        self.bannerPath = bannerPath
        self.bannerUrl = bannerUrl
        self.isFollowed = isFollowed
        self.isMe = isMe
        self.comment = comment
        self.webpage = webpage
        self.twitterUrl = twitterUrl
        self.region = region
        self.totalFollowUsers = totalFollowUsers
        self.totalIllusts = totalIllusts
        self.totalManga = totalManga
        self.totalNovels = totalNovels
        self.config = config
        self.works = works
        self.worksNextUrl = worksNextUrl
        self.bookmarks = bookmarks
        self.bookmarksNextUrl = bookmarksNextUrl
    }
}

struct SpotlightListSnapshot: Sendable {
    let articles: [SpotlightItem]
    let nextUrl: String?
}

struct HistoryEntry: Hashable, Sendable {
    let id: Int
    let title: String
    let authorName: String
    let authorId: Int
    let imagePath: String?
    let imageUrl: String
    let visitedAtMs: Int
    let xRestrict: Int
    let illustAIType: Int
    let sanityLevel: Int
    /// Authoritative bookmark state when known (`true`/`false`), or `nil` for legacy history records
    /// whose server state has not been observed yet.
    let bookmarkState: Bool?
    /// True only when `bookmarkState` has been verified against live session state (DemoMode,
    /// live API cache, or a confirmed bookmark mutation in this session) rather than only a cold-start disk snapshot.
    let isBookmarkVerifiedInSession: Bool

    var isBookmarked: Bool { bookmarkState ?? false }

    init(
        id: Int,
        title: String,
        authorName: String,
        authorId: Int,
        imagePath: String?,
        imageUrl: String,
        visitedAtMs: Int,
        xRestrict: Int = 0,
        illustAIType: Int = 0,
        sanityLevel: Int = 0,
        bookmarkState: Bool? = nil,
        isBookmarkVerifiedInSession: Bool = false
    ) {
        self.id = id
        self.title = title
        self.authorName = authorName
        self.authorId = authorId
        self.imagePath = imagePath
        self.imageUrl = imageUrl
        self.visitedAtMs = visitedAtMs
        self.xRestrict = xRestrict
        self.illustAIType = illustAIType
        self.sanityLevel = sanityLevel
        self.bookmarkState = bookmarkState
        self.isBookmarkVerifiedInSession = isBookmarkVerifiedInSession
    }

    func withBookmarked(_ bookmarked: Bool) -> HistoryEntry {
        HistoryEntry(
            id: id,
            title: title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl,
            visitedAtMs: visitedAtMs,
            xRestrict: xRestrict,
            illustAIType: illustAIType,
            sanityLevel: sanityLevel,
            bookmarkState: bookmarked,
            isBookmarkVerifiedInSession: true
        )
    }
}

struct HistorySnapshot: Sendable {
    let config: FeedDisplayConfig
    let items: [HistoryEntry]
    let scope: AuthSessionManager.ActiveAccountScopeSnapshot
    let capturedBookmarkSeq: UInt64
}

struct ReverseSearchEntry: Sendable {
    let engine: ReverseSearchEngine
    let title: String
    let subtitle: String
    let similarity: String?
    let thumbnailPath: String?
    let thumbnailUrl: String?
    let externalUrl: String?
    let card: ArtworkCardItem?
}

struct ReverseSearchSnapshot: Sendable {
    let engine: ReverseSearchEngine
    let results: [ReverseSearchEntry]
    let error: String?
}

struct SearchFilterInitSnapshot: Sendable {
    let isPremium: Bool
    let rememberSelection: Bool
    let sort: String
    let searchTarget: String
    let ugoiraFilter: Int
    let searchAIType: Int
}

struct IllustSearchRequest: Sendable {
    let word: String
    let sort: String
    let searchTarget: String
    let ugoiraFilter: Int
    let starValue: Int
    let minBookmarks: Int
    let contentTypeFilter: String? // nil = all, "illust" = illust/ugoira, "manga" = manga only
    let searchAIType: Int
    let popularPreview: Bool
    let force: Bool
    let nextUrl: String?
    let sessionKey: String
    let persistPreferences: Bool
    let rememberSelection: Bool
    let startDate: Date?
    let endDate: Date?

    init(
        word: String,
        sort: String = "date_desc",
        searchTarget: String = "partial_match_for_tags",
        ugoiraFilter: Int = 0,
        starValue: Int = 0,
        minBookmarks: Int = 0,
        contentTypeFilter: String? = nil,
        searchAIType: Int = 0,
        popularPreview: Bool = false,
        force: Bool = false,
        nextUrl: String? = nil,
        sessionKey: String? = nil,
        persistPreferences: Bool = false,
        rememberSelection: Bool = false,
        startDate: Date? = nil,
        endDate: Date? = nil
    ) {
        self.word = word
        self.sort = sort
        self.searchTarget = searchTarget
        self.ugoiraFilter = ugoiraFilter
        self.starValue = starValue
        self.minBookmarks = max(0, minBookmarks)
        self.contentTypeFilter = contentTypeFilter
        self.searchAIType = searchAIType
        self.popularPreview = popularPreview
        self.force = force
        self.nextUrl = nextUrl
        self.sessionKey = sessionKey ?? word
        self.persistPreferences = persistPreferences
        self.rememberSelection = rememberSelection
        self.startDate = startDate
        self.endDate = endDate
    }
}

struct IllustSearchSnapshot: Sendable {
    let artworks: [ArtworkCardItem]
    let nextUrl: String?
    let config: FeedDisplayConfig
    let isPremium: Bool
    let error: String?
}

struct UserPreviewItem: Hashable, Sendable {
    let id: Int
    let name: String
    let account: String
    let avatarPath: String?
    let avatarUrl: String?
    var isFollowed: Bool
    var illusts: [ArtworkCardItem]
}

struct UserSearchSnapshot: Sendable {
    let users: [UserPreviewItem]
    let nextUrl: String?
    let config: FeedDisplayConfig
    let error: String?
}

struct WatchlistSeriesItem: Hashable, Sendable {
    let id: Int
    let title: String
    let latestContentId: Int
    let count: Int
    let updatedAt: String
    let userId: Int
    let authorName: String
    let coverPath: String?
    let coverUrl: String?
    let avatarPath: String?
    let avatarUrl: String?
}

enum QuickViewTab: String, Sendable {
    case bookmark
    case activity
    case watchlist
    case following
}

struct QuickViewSnapshot: Sendable {
    let loggedIn: Bool
    let artworks: [ArtworkCardItem]
    let users: [UserPreviewItem]
    let series: [WatchlistSeriesItem]
    let nextUrl: String?
    let config: FeedDisplayConfig
    let error: String?
}

struct SeriesIllustsSnapshot: Sendable {
    let title: String
    let caption: String
    let watchlistAdded: Bool
    let authorId: Int
    let authorName: String
    let artworks: [ArtworkCardItem]
    let nextUrl: String?
    let config: FeedDisplayConfig
    let error: String?
}

struct AuthOutcome: Sendable {
    let ok: Bool
    let userId: String?
    let name: String?
    let error: String?
}

struct RecommendedMangaSnapshot: Sendable {
    let artworks: [ArtworkCardItem]
    let nextUrl: String?
    let config: FeedDisplayConfig
    let error: String?
}

extension NativeCoreService {
    struct HomeFeedSnapshot: Sendable {
        let spotlights: [SpotlightItem]
        let users: [RecommendedUserItem]
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig
        let spotlightTitle: String
        let moreTitle: String
        let recommendTitle: String
    }

    struct RankingPageSnapshot: Sendable {
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig
    }
}
