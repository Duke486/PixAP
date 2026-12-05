import Foundation
import ImageIO
import PixAPCore
import UIKit

/// Strongly-typed navigation routes dispatched over `PixAPNavigationBus`.
enum AppRoute: Sendable {
    case userProfile(id: Int, name: String? = nil, avatarPath: String? = nil, avatarUrl: String? = nil, isFollowed: Bool? = nil)
    case artwork(id: Int, title: String? = nil, authorName: String? = nil, authorId: Int? = nil)
    case searchResult(word: String)
    case spotlight(SpotlightItem)
    case mangaFeed
    case jobs
    case login
    case oobe
    case webView(url: String)
    case imageSearch(imagePath: String?)
    case novel(url: String?)
}

/// Notification-based pure-Swift navigation bus for shell-level routing and appearance/account refreshes.
enum PixAPNavigationBus {
    static let routeRequested = Notification.Name("pixap.nav.routeRequested")
    static let routeUserInfoKey = "route"
    static let refreshShellAppearance = Notification.Name("pixap.nav.refreshShellAppearance")

    static func navigate(_ route: AppRoute) {
        postOnMain(routeRequested, userInfo: [routeUserInfoKey: route])
    }

    static func postRefreshShellAppearance() {
        postOnMain(refreshShellAppearance)
    }

    static func postAccountChanged() {
        postOnMain(.pixapAccountDidChange)
    }

    private static func postOnMain(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
            }
        }
    }
}

/// Single source of truth for loading accounts and resolving/persisting their local avatar files.
// 用户决策：已登录账号头像按 userId 独立持久化缓存（不随图片缓存被清理），支持个人主页反向同步最新头像及弱网/离线兜底展示。
@MainActor
enum AccountAvatarLoader {
    private static func sanitizedUserId(_ userId: String) -> String {
        let allowed = userId.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return allowed.isEmpty ? "unknown" : allowed
    }

    private static func shortStableHash(_ raw: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    private static func avatarsDirectory() -> URL {
        let dir = PixAPRuntime.shared.locations.accountAvatarsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func persistentAvatarURL(userId: String, imageURL: String) -> URL {
        let uid = sanitizedUserId(userId)
        let digest = shortStableHash(imageURL)
        return avatarsDirectory().appendingPathComponent("avatar_\(uid)_\(digest).img")
    }

    private static func latestExistingPersistentAvatarPath(forUserId userId: String) -> String? {
        let uid = sanitizedUserId(userId)
        let prefix = "avatar_\(uid)_"
        let dir = avatarsDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let matching = files
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .filter { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return size > 0
            }
            .sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
        return matching.first?.path
    }

    @discardableResult
    private static func persistAvatarFile(from sourceURL: URL, userId: String, imageURL: String) -> String? {
        guard !userId.isEmpty, !imageURL.isEmpty else { return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path),
              let attrs = try? fm.attributesOfItem(atPath: sourceURL.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 0 else {
            return nil
        }
        let dest = persistentAvatarURL(userId: userId, imageURL: imageURL)
        if sourceURL.standardizedFileURL == dest.standardizedFileURL {
            return dest.path
        }
        let dir = avatarsDirectory()
        let temp = dir.appendingPathComponent(".tmp_\(UUID().uuidString).img")
        do {
            try fm.copyItem(at: sourceURL, to: temp)
            if fm.fileExists(atPath: dest.path) {
                try? fm.removeItem(at: dest)
            }
            try fm.moveItem(at: temp, to: dest)
        } catch {
            try? fm.removeItem(at: temp)
            if fm.fileExists(atPath: dest.path) {
                return dest.path
            }
            return nil
        }

        // Prune older avatar versions for the same userId so disk stays tidy.
        let uid = sanitizedUserId(userId)
        let prefix = "avatar_\(uid)_"
        if let siblings = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sibling in siblings where sibling.lastPathComponent.hasPrefix(prefix) && sibling.lastPathComponent != dest.lastPathComponent {
                try? fm.removeItem(at: sibling)
            }
        }
        return dest.path
    }

    static func removePersistentAvatar(forUserId userId: String) {
        guard !userId.isEmpty else { return }
        let fm = FileManager.default
        let dir = avatarsDirectory()
        let prefix = "avatar_\(sanitizedUserId(userId))_"
        if let siblings = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sibling in siblings where sibling.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: sibling)
            }
        }
    }

    /// Synchronous best-effort cached path lookup (demo asset -> exact persistent avatar ->
    /// imagePipeline disk cache promoted to persistent storage -> any prior persistent avatar for this user).
    static func cachedAvatarPathSync(for account: AccountRecord) -> String? {
        let img = account.userImage
        if !img.isEmpty, let demoPath = DemoAssetBundle.filePath(for: img) {
            return demoPath
        }
        let fm = FileManager.default
        if !account.userId.isEmpty && !img.isEmpty {
            let exact = persistentAvatarURL(userId: account.userId, imageURL: img)
            if fm.fileExists(atPath: exact.path),
               let size = (try? fm.attributesOfItem(atPath: exact.path)[.size] as? NSNumber)?.intValue,
               size > 0 {
                return exact.path
            }
            if let cached = PixAPRuntime.shared.imagePipeline.cachedFileURLIfPresent(for: img) {
                return persistAvatarFile(from: cached, userId: account.userId, imageURL: img) ?? cached.path
            }
        }
        if !account.userId.isEmpty, let fallback = latestExistingPersistentAvatarPath(forUserId: account.userId) {
            return fallback
        }
        return nil
    }

    static func resolveAvatarPath(for account: AccountRecord, allowProfileRefresh: Bool = true) async -> String? {
        let runtime = PixAPRuntime.shared
        let img = account.userImage
        if !img.isEmpty, let demoPath = DemoAssetBundle.filePath(for: img) {
            return demoPath
        }
        let fm = FileManager.default
        if !account.userId.isEmpty && !img.isEmpty {
            let exact = persistentAvatarURL(userId: account.userId, imageURL: img)
            if fm.fileExists(atPath: exact.path),
               let size = (try? fm.attributesOfItem(atPath: exact.path)[.size] as? NSNumber)?.intValue,
               size > 0 {
                return exact.path
            }
            if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: img) {
                return persistAvatarFile(from: cached, userId: account.userId, imageURL: img) ?? cached.path
            }
            if let downloaded = try? await runtime.imagePipeline.fetchImageFileURL(for: img) {
                if DemoGalleryCatalog.item(forRemoteURL: img) != nil,
                   !downloaded.path.hasPrefix(runtime.locations.demoGalleryCacheDirectory.path) {
                    return downloaded.path
                }
                return persistAvatarFile(from: downloaded, userId: account.userId, imageURL: img) ?? downloaded.path
            }
        }

        // If the stored OAuth `userImage` URL failed (e.g. stale/404 after avatar change) or was empty,
        // heal it from `/v1/user/detail` for the active account.
        if allowProfileRefresh, !runtime.isDemoMode, let uid = account.userIdInt, uid > 0 {
            if let detail = try? await runtime.api.getUserDetail(userId: uid) {
                let freshURL = detail.user.profileImageUrls.medium
                if !freshURL.isEmpty {
                    await runtime.auth.updateAccountProfileMetadata(
                        userId: account.userId,
                        userImage: freshURL,
                        name: detail.user.name,
                        account: detail.user.account
                    )
                    if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: freshURL) {
                        return persistAvatarFile(from: cached, userId: account.userId, imageURL: freshURL) ?? cached.path
                    }
                    if let downloaded = try? await runtime.imagePipeline.fetchImageFileURL(for: freshURL) {
                        return persistAvatarFile(from: downloaded, userId: account.userId, imageURL: freshURL) ?? downloaded.path
                    }
                }
            }
        }

        if !account.userId.isEmpty, let fallback = latestExistingPersistentAvatarPath(forUserId: account.userId) {
            return fallback
        }
        return nil
    }

    /// Persists an avatar discovered while loading a logged-in account's own profile page and notifies UI if updated.
    static func syncAvatarFromProfile(userId: String, imageURL: String) async {
        guard !userId.isEmpty, !imageURL.isEmpty else { return }
        if DemoAssetBundle.filePath(for: imageURL) != nil { return }
        let runtime = PixAPRuntime.shared
        let exact = persistentAvatarURL(userId: userId, imageURL: imageURL)
        let alreadyPersisted = FileManager.default.fileExists(atPath: exact.path)
        if alreadyPersisted { return }

        let sourceURL: URL?
        if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: imageURL) {
            sourceURL = cached
        } else {
            sourceURL = try? await runtime.imagePipeline.fetchImageFileURL(for: imageURL)
        }
        if let sourceURL,
           persistAvatarFile(from: sourceURL, userId: userId, imageURL: imageURL) != nil {
            PixAPNavigationBus.postAccountChanged()
        }
    }

    static func loadActiveAccountAndAvatarPath() async -> (account: AccountRecord?, avatarPath: String?) {
        let runtime = PixAPRuntime.shared
        guard let account = await runtime.auth.activeAccount() else {
            return (nil, nil)
        }
        let avatarLocalPath = await resolveAvatarPath(for: account, allowProfileRefresh: true)
        return (account, avatarLocalPath)
    }
}

// MARK: - Strongly-Typed Core Service View Models & Snapshots

struct RelatedArtworksPage: Sendable {
    let items: [ArtworkCardItem]
    let nextUrl: String?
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
}

struct HistorySnapshot: Sendable {
    let config: FeedDisplayConfig
    let items: [HistoryEntry]
}

struct SauceNaoEntry: Sendable {
    let card: ArtworkCardItem
    let similarity: String?
}

struct SauceNaoSnapshot: Sendable {
    let results: [SauceNaoEntry]
    let error: String?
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
    let illusts: [ArtworkCardItem]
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

struct OOBEStateSnapshot: Sendable {
    let languageNum: Int
    let networkMode: NetworkMode
    let oauthNetworkMode: NetworkMode
    let guideCompleted: Bool
    let loggedIn: Bool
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

/// Pure-Swift strongly-typed data and action service backed directly by `PixAPRuntime.shared`.
final class NativeCoreService: Sendable {
    static let shared = NativeCoreService()

    private var runtime: PixAPRuntime { PixAPRuntime.shared }

    // MARK: - Feed Display Config & Model Mapping Helpers

    @MainActor
    func currentDisplayConfig(containerSize: CGSize? = nil) -> FeedDisplayConfig {
        let s = runtime.settings
        let resolvedSize: CGSize
        if let containerSize, containerSize.width > 1, containerSize.height > 1 {
            resolvedSize = containerSize
        } else {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let activeWindowBounds = scene?.windows.first(where: { $0.isKeyWindow && $0.bounds.width > 1 && $0.bounds.height > 1 })?.bounds
                ?? scene?.windows.first(where: { $0.bounds.width > 1 && $0.bounds.height > 1 })?.bounds
            let effectiveBounds = scene?.effectiveGeometry.coordinateSpace.bounds
            let bounds = activeWindowBounds
                ?? ((effectiveBounds?.width ?? 0) > 1 ? effectiveBounds : nil)
                ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
            resolvedSize = bounds.size
        }
        let isLandscape = resolvedSize.width > resolvedSize.height
        let cols = s.effectiveColumns(isLandscape: isLandscape, containerWidth: Double(resolvedSize.width))
        return FeedDisplayConfig(
            columns: cols,
            pureImageMode: s.isTopMode,
            showAIBadge: s.feedAIBadge,
            nsfwMode: s.nsfwDisplayMode.rawValue
        )
    }

    func resolveLocalOrRemote(_ ref: String?) -> (path: String?, url: String?) {
        guard let ref, !ref.isEmpty else { return (nil, nil) }
        if DemoAssetBundle.extractIndex(from: ref) != nil || ref.hasPrefix("assets/") {
            return (ref, nil)
        }
        if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: ref) {
            return (cached.path, nil)
        }
        return (nil, ref)
    }

    func cardItem(from ill: PixivIllust, allowAI: Bool = false, forceMuted: Bool? = nil) -> ArtworkCardItem {
        let preview = ill.cardPreviewURL(feedPreviewQuality: runtime.settings.feedPreviewQuality)
        let (path, url) = resolveLocalOrRemote(preview)
        let muted = forceMuted ?? ill.isMuted
        let decision = runtime.evaluateContentFilter(for: ill, allowAI: allowAI)
        let maskMode: String
        switch decision {
        case .mask: maskMode = "mask"
        case .replace, .hide: maskMode = "replace"
        case .show: maskMode = "show"
        }
        return ArtworkCardItem(
            id: ill.id,
            title: ill.title,
            authorName: ill.user.name,
            authorId: ill.user.id,
            imagePath: path,
            imageUrl: url,
            width: max(1, ill.width),
            height: max(1, ill.height),
            pageCount: ill.pageCountNormalized(),
            isBookmarked: ill.isBookmarked,
            isAI: ill.isAI,
            isUgoira: ill.isUgoira,
            isMuted: muted,
            isNsfw: ill.isNsfw,
            tags: ill.tags.map(\.name),
            maskMode: maskMode,
            totalBookmarks: ill.totalBookmarks
        )
    }

    func spotlightItem(from art: PixivSpotlightArticle) -> SpotlightItem {
        let (path, url) = resolveLocalOrRemote(art.thumbnail)
        return SpotlightItem(
            id: art.id,
            title: art.title,
            pureTitle: art.pureTitle,
            publishDate: art.shortPublishDate,
            category: art.category,
            subcategoryLabel: art.subcategoryLabel,
            thumbnailPath: path,
            thumbnailUrl: url,
            articleUrl: art.articleUrl
        )
    }

    func userPreviewItem(from preview: PixivUserPreview) -> UserPreviewItem {
        let (avPath, avUrl) = resolveLocalOrRemote(preview.user.profileImageUrls.medium)
        return UserPreviewItem(
            id: preview.user.id,
            name: preview.user.name,
            account: preview.user.account,
            avatarPath: avPath,
            avatarUrl: avUrl,
            isFollowed: preview.user.isFollowed ?? false,
            illusts: preview.illusts.prefix(3).map { cardItem(from: $0) }
        )
    }

    func filterMuted(_ illusts: [PixivIllust], allowAI: Bool = false) async -> [PixivIllust] {
        var result: [PixivIllust] = []
        result.reserveCapacity(illusts.count)
        for ill in illusts {
            if await !runtime.isIllustMuted(ill, allowAI: allowAI) {
                result.append(ill)
            }
        }
        return result
    }

    // MARK: - Home / Ranking / Search Landing Direct Typed Fetchers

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

    func fetchHomeFeed(nextURL: String? = nil) async throws -> HomeFeedSnapshot {
        let lang = runtime.settings.language
        let cfg = await MainActor.run { self.currentDisplayConfig() }

        if let nextURL, !nextURL.isEmpty {
            let recResp = try await runtime.api.getRecommend(nextURL: nextURL)
            let visible = await filterMuted(recResp.illusts)
            return HomeFeedSnapshot(
                spotlights: [],
                users: [],
                artworks: visible.map { cardItem(from: $0) },
                nextUrl: recResp.nextUrl,
                config: cfg,
                spotlightTitle: PixAPL10n.text("spotlight", language: lang),
                moreTitle: PixAPL10n.text("more", language: lang),
                recommendTitle: PixAPL10n.text("recommend_for_you", language: lang)
            )
        }

        async let recTask = runtime.api.getRecommend(nextURL: nil)
        async let spotTask = try? runtime.api.getSpotlightArticles(nextURL: nil)
        async let userTask = try? runtime.api.getUserRecommended()

        let recResp = try await recTask
        let spotResp = await spotTask
        let userResp = await userTask

        let visible = await filterMuted(recResp.illusts)
        let spotlights = (spotResp?.spotlightArticles ?? []).map { spotlightItem(from: $0) }
        let users: [RecommendedUserItem] = (userResp?.userPreviews ?? []).compactMap { p in
            if runtime.muteStore.isUserMuted(userId: p.user.id) { return nil }
            let (avP, avU) = resolveLocalOrRemote(p.user.profileImageUrls.medium)
            return RecommendedUserItem(id: p.user.id, name: p.user.name, avatarPath: avP, avatarUrl: avU)
        }

        // Publish to Tinker Widget asynchronously
        if !visible.isEmpty {
            Task.detached(priority: .utility) { [runtime] in
                await runtime.widgetPublisher.publish(sourceType: "recom", illusts: visible)
            }
        }

        return HomeFeedSnapshot(
            spotlights: spotlights,
            users: users,
            artworks: visible.map { cardItem(from: $0) },
            nextUrl: recResp.nextUrl,
            config: cfg,
            spotlightTitle: PixAPL10n.text("spotlight", language: lang),
            moreTitle: PixAPL10n.text("more", language: lang),
            recommendTitle: PixAPL10n.text("recommend_for_you", language: lang)
        )
    }

    struct RankingPageSnapshot: Sendable {
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig
    }

    func fetchRankingFeed(mode: String, date: String?, nextURL: String? = nil) async throws -> RankingPageSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        let allowAI = mode.contains("ai")
        let resp = try await runtime.api.getIllustRanking(mode: mode, date: date, nextURL: nextURL)
        let visible = await filterMuted(resp.illusts, allowAI: allowAI)
        if nextURL == nil && mode == "day" && !visible.isEmpty {
            Task.detached(priority: .utility) { [runtime] in
                await runtime.widgetPublisher.publish(sourceType: "rank", illusts: visible)
            }
        }
        return RankingPageSnapshot(
            artworks: visible.map { cardItem(from: $0) },
            nextUrl: resp.nextUrl,
            config: cfg
        )
    }

    struct SearchLandingSnapshot: Sendable {
        let title: String
        let placeholder: String
        let trendTags: [TrendTagItem]
        let history: [String]
        let historyTitle: String
        let clearHistoryTitle: String
        let idArtworkLabel: String
        let idArtistLabel: String
        let idPixivisionLabel: String
        let photosTitle: String
        let filesTitle: String
    }

    func fetchSearchLanding() async -> SearchLandingSnapshot {
        let lang = runtime.settings.language
        let rawTags = (try? await runtime.api.getIllustTrendTags()) ?? []
        let trends: [TrendTagItem] = rawTags.map { t in
            let preview = t.illust?.cardPreviewURL(feedPreviewQuality: runtime.settings.feedPreviewQuality)
            let (p, u) = resolveLocalOrRemote(preview)
            return TrendTagItem(tag: t.tag, translatedName: t.translatedName, imagePath: p, imageUrl: u)
        }
        let history = ((try? runtime.tagHistoryStore.all(type: 0)) ?? []).map(\.name)
        return SearchLandingSnapshot(
            title: PixAPL10n.text("search", language: lang),
            placeholder: PixAPL10n.text("search_word_or_paste_link", language: lang),
            trendTags: trends,
            history: history,
            historyTitle: PixAPL10n.text("history", language: lang),
            clearHistoryTitle: PixAPL10n.text("clear_search_tag_history", language: lang),
            idArtworkLabel: PixAPL10n.text("illust_id", language: lang),
            idArtistLabel: PixAPL10n.text("painter_id", language: lang),
            idPixivisionLabel: PixAPL10n.text("pixivision", language: lang),
            photosTitle: PixAPL10n.text("photos", language: lang),
            filesTitle: PixAPL10n.text("files", language: lang)
        )
    }

    func fetchAutocomplete(query: String) async -> [(tag: String, translatedName: String?)] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tags = (try? await runtime.api.getSearchAutocomplete(word: trimmed)) ?? []
        return tags.map { ($0.name, $0.translatedName) }
    }

    // MARK: - Artwork Detail & Comments

    func fetchArtworkDetail(id: Int) async -> ArtworkDetailPayload? {
        guard id > 0,
              let ill = try? await runtime.api.getIllustDetail(id: id, preferCache: true) else {
            return nil
        }
        runtime.recordHistory(illust: ill)

        let selectedQuality = ill.isManga ? runtime.settings.mangaQuality : runtime.settings.pictureQuality
        let pageCount = ill.pageCountNormalized()
        let w = max(1, ill.width)
        let h = max(1, ill.height)

        var pages: [ArtworkDetailPayload.PageImage] = []
        pages.reserveCapacity(pageCount)
        for idx in 0..<pageCount {
            let previewUrlStr = ill.detailURL(pageIndex: idx, quality: selectedQuality)
            let originalUrlStr = ill.originalImageURL(at: idx) ?? previewUrlStr
            let lowUrlStr = ill.lowerTierDetailURL(pageIndex: idx, selectedQuality: selectedQuality)

            let (prevP, prevU) = resolveLocalOrRemote(previewUrlStr)
            let (origP, origU) = resolveLocalOrRemote(originalUrlStr)
            let (lowP, lowU) = resolveLocalOrRemote(lowUrlStr)

            pages.append(ArtworkDetailPayload.PageImage(
                lowPreviewPath: lowP,
                lowPreviewUrl: lowU,
                previewPath: prevP,
                previewUrl: prevU,
                originalPath: origP,
                originalUrl: origU,
                width: w,
                height: h
            ))
        }

        let (avPath, avUrl) = resolveLocalOrRemote(ill.user.profileImageUrls.medium)
        var ugoiraFrames: [ArtworkDetailPayload.UgoiraFrame]?
        if ill.isUgoira, let frames = try? await runtime.ugoira.loadFrames(illustId: ill.id), !frames.isEmpty {
            ugoiraFrames = frames.map {
                ArtworkDetailPayload.UgoiraFrame(path: $0.path, url: nil, delayMs: $0.delayMs)
            }
        }

        return ArtworkDetailPayload(
            id: ill.id,
            title: ill.title,
            caption: ill.caption,
            authorId: ill.user.id,
            authorName: ill.user.name,
            authorAvatarPath: avPath,
            authorAvatarUrl: avUrl,
            isFollowed: ill.user.isFollowed ?? false,
            isBookmarked: ill.isBookmarked,
            totalBookmarks: ill.totalBookmarks,
            totalView: ill.totalView,
            totalComments: ill.totalComments,
            createDate: ill.shortCreateDate,
            width: w,
            height: h,
            expectedPageCount: pageCount,
            isAI: ill.isAI,
            isUgoira: ill.isUgoira,
            isNsfw: ill.isNsfw,
            nsfwMode: runtime.settings.nsfwDisplayMode.rawValue,
            zoomIsOriginal: runtime.settings.zoomQuality == 1,
            pages: pages,
            tags: ill.tags.map { ArtworkDetailPayload.TagItem(name: $0.name, translatedName: $0.translatedName) },
            tools: ill.tools.isEmpty ? nil : ill.tools,
            seriesId: ill.series?.id,
            seriesTitle: ill.series?.title,
            ugoiraFrames: ugoiraFrames,
            related: nil
        )
    }

    func fetchRelatedArtworks(id: Int, nextUrl: String? = nil, isAI: Bool = false) async -> RelatedArtworksPage {
        guard id > 0 else { return RelatedArtworksPage(items: [], nextUrl: nil) }
        var cursor = nextUrl
        var attempts = 0
        while attempts < 3 {
            attempts += 1
            guard let resp = try? await runtime.api.getIllustRelated(id: id, nextURL: cursor) else {
                return RelatedArtworksPage(items: [], nextUrl: nil)
            }
            let visible = await filterMuted(resp.illusts, allowAI: isAI)
            cursor = resp.nextUrl
            if !visible.isEmpty || cursor == nil {
                return RelatedArtworksPage(items: visible.map { cardItem(from: $0, allowAI: isAI) }, nextUrl: cursor)
            }
        }
        return RelatedArtworksPage(items: [], nextUrl: nil)
    }

    private func mapComments(_ raw: [PixivComment]) -> [CommentDisplayItem] {
        raw.compactMap { c in
            if runtime.muteStore.isCommentMuted(commentId: c.id) { return nil }
            let (avP, avU) = resolveLocalOrRemote(c.user.profileImageUrls.medium)
            return CommentDisplayItem(
                id: c.id,
                userName: c.user.name,
                userId: c.user.id,
                avatarPath: avP,
                avatarUrl: avU,
                date: c.shortDate,
                comment: c.comment,
                stampUrl: c.stamp?.stampUrl,
                hasReplies: c.hasReplies
            )
        }
    }

    func fetchCommentsPage(illustId: Int, isNovel: Bool = false, nextUrl: String? = nil) async -> CommentPageSnapshot {
        guard illustId > 0 else {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: 0, error: nil)
        }
        do {
            let resp = isNovel
                ? try await runtime.api.getNovelComments(novelId: illustId, nextURL: nextUrl)
                : try await runtime.api.getIllustComments(illustId: illustId, nextURL: nextUrl)
            return CommentPageSnapshot(
                items: mapComments(resp.comments),
                nextUrl: resp.nextUrl,
                totalComments: resp.totalComments,
                error: nil
            )
        } catch {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: nil, error: error.localizedDescription)
        }
    }

    func fetchComments(illustId: Int) async -> [CommentDisplayItem] {
        await fetchCommentsPage(illustId: illustId, isNovel: false, nextUrl: nil).items
    }

    func fetchCommentReplies(commentId: Int, isNovel: Bool = false, nextUrl: String? = nil) async -> CommentPageSnapshot {
        guard commentId > 0 else {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: 0, error: nil)
        }
        do {
            let resp = isNovel
                ? try await runtime.api.getNovelCommentReplies(commentId: commentId, nextURL: nextUrl)
                : try await runtime.api.getIllustCommentReplies(commentId: commentId, nextURL: nextUrl)
            return CommentPageSnapshot(
                items: mapComments(resp.comments),
                nextUrl: resp.nextUrl,
                totalComments: resp.totalComments,
                error: nil
            )
        } catch {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: nil, error: error.localizedDescription)
        }
    }

    func fetchCommentCount(illustId: Int) async -> CommentCountResult? {
        guard illustId > 0 else { return nil }
        // Feed list endpoints omit `total_comments`, so a cached `PixivIllust` may lack it.
        // Request fresh `/v1/illust/detail` first to retrieve Pixiv's exact `total_comments`
        // (and hydrate the cache) instead of capping at `/v3/illust/comments`'s 30-item page size.
        if let freshDetail = try? await runtime.api.getIllustDetail(id: illustId, preferCache: false),
           let exactTotal = freshDetail.totalComments {
            return CommentCountResult(count: exactTotal, isLowerBound: false)
        }
        guard let resp = try? await runtime.api.getIllustComments(illustId: illustId) else {
            return nil
        }
        if let total = resp.totalComments {
            return CommentCountResult(count: total, isLowerBound: false)
        }
        let hasMore = resp.nextUrl.map { !$0.isEmpty } ?? false
        return CommentCountResult(count: resp.comments.count, isLowerBound: hasMore)
    }

    @discardableResult
    func postComment(
        illustId: Int,
        isNovel: Bool = false,
        comment: String,
        parentCommentId: Int? = nil,
        stampId: Int? = nil
    ) async -> Bool {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard illustId > 0, (!trimmed.isEmpty || stampId != nil) else {
            return false
        }
        do {
            if isNovel {
                try await runtime.api.addNovelComment(
                    novelId: illustId,
                    comment: trimmed,
                    parentCommentId: parentCommentId,
                    stampId: stampId
                )
            } else {
                try await runtime.api.postIllustComment(
                    illustId: illustId,
                    comment: trimmed,
                    parentCommentId: parentCommentId,
                    stampId: stampId
                )
            }
            return true
        } catch {
            return false
        }
    }

    func muteComment(commentId: Int, summary: String) {
        runtime.muteComment(commentId: commentId, summary: summary)
    }

    // MARK: - Bookmark Detail & Tag Editor

    func fetchIllustBookmarkDetail(id: Int) async -> PixivBookmarkDetail? {
        guard id > 0 else { return nil }
        return try? await runtime.api.getIllustBookmarkDetail(id: id)
    }

    @discardableResult
    func saveIllustBookmark(id: Int, restrict: String, tags: [String]) async -> Bool {
        guard id > 0 else { return false }
        do {
            try await runtime.api.postLikeIllust(id: id, restrict: restrict, tags: tags.isEmpty ? nil : tags)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func removeIllustBookmark(id: Int) async -> Bool {
        guard id > 0 else { return false }
        do {
            try await runtime.api.postUnlikeIllust(id: id)
            return true
        } catch {
            return false
        }
    }

    // MARK: - User Profile & Bookmarks

    func fetchUserProfile(
        id: Int,
        workType: String = "illust",
        restrict: String = "public",
        bookmarkTag: String? = nil,
        includeBookmarks: Bool = false
    ) async -> UserProfileSnapshot? {
        guard id > 0 else { return nil }

        async let detailTask = try? runtime.api.getUserDetail(userId: id)
        async let worksTask = try? runtime.api.getUserIllusts(userId: id, type: workType)
        async let bmTask: PixivIllustsResponse? = includeBookmarks
            ? (try? await runtime.api.getUserBookmarks(userId: id, restrict: restrict, tag: bookmarkTag))
            : nil

        guard let detail = await detailTask else { return nil }
        let worksResp = await worksTask
        let bmResp = await bmTask

        let myId = await runtime.auth.activeAccount()?.userIdInt
        let storedAccounts = await runtime.auth.allAccounts()
        let profileUserIdStr = String(detail.user.id)
        let freshAvatarURL = detail.user.profileImageUrls.medium
        if storedAccounts.contains(where: { $0.userId == profileUserIdStr }), !freshAvatarURL.isEmpty {
            await runtime.auth.updateAccountProfileMetadata(
                userId: profileUserIdStr,
                userImage: freshAvatarURL,
                name: detail.user.name,
                account: detail.user.account
            )
            Task { @MainActor in
                await AccountAvatarLoader.syncAvatarFromProfile(
                    userId: profileUserIdStr,
                    imageURL: freshAvatarURL
                )
            }
        }
        let (avP, avU) = resolveLocalOrRemote(freshAvatarURL)
        let (bgP, bgU) = resolveLocalOrRemote(detail.profile.backgroundImageUrl)
        let visibleWorks = await filterMuted(worksResp?.illusts ?? [])
        let bookmarks: [ArtworkCardItem]?
        if includeBookmarks {
            let visibleBm = await filterMuted(bmResp?.illusts ?? [])
            bookmarks = visibleBm.map { cardItem(from: $0) }
        } else {
            bookmarks = nil
        }

        let cfg = await MainActor.run { self.currentDisplayConfig() }
        return UserProfileSnapshot(
            id: detail.user.id,
            name: detail.user.name,
            account: detail.user.account,
            avatarPath: avP,
            avatarUrl: avU ?? "",
            bannerPath: bgP,
            bannerUrl: bgU,
            isFollowed: detail.user.isFollowed ?? false,
            isMe: myId == detail.user.id,
            comment: detail.user.comment ?? "",
            webpage: detail.profile.webpage.flatMap { $0.isEmpty ? nil : $0 },
            twitterUrl: detail.profile.twitterUrl.flatMap { $0.isEmpty ? nil : $0 },
            region: detail.profile.region.flatMap { $0.isEmpty ? nil : $0 },
            totalFollowUsers: detail.profile.totalFollowUsers,
            totalIllusts: detail.profile.totalIllusts,
            totalManga: detail.profile.totalManga,
            totalNovels: detail.profile.totalNovels,
            config: cfg,
            works: visibleWorks.map { cardItem(from: $0) },
            worksNextUrl: worksResp?.nextUrl,
            bookmarks: bookmarks,
            bookmarksNextUrl: bmResp?.nextUrl
        )
    }

    func fetchUserWorksPage(userId: Int, workType: String = "illust", nextUrl: String? = nil) async -> RelatedArtworksPage {
        guard userId > 0,
              let resp = try? await runtime.api.getUserIllusts(userId: userId, type: workType, nextURL: nextUrl) else {
            return RelatedArtworksPage(items: [], nextUrl: nil)
        }
        let visible = await filterMuted(resp.illusts)
        return RelatedArtworksPage(items: visible.map { cardItem(from: $0) }, nextUrl: resp.nextUrl)
    }

    func fetchUserBookmarksPage(
        userId: Int,
        restrict: String = "public",
        tag: String? = nil,
        nextUrl: String? = nil
    ) async -> RelatedArtworksPage {
        guard userId > 0,
              let resp = try? await runtime.api.getUserBookmarks(userId: userId, restrict: restrict, tag: tag, nextURL: nextUrl) else {
            return RelatedArtworksPage(items: [], nextUrl: nil)
        }
        let visible = await filterMuted(resp.illusts)
        return RelatedArtworksPage(items: visible.map { cardItem(from: $0) }, nextUrl: resp.nextUrl)
    }

    func fetchUserBookmarks(userId: Int, restrict: String = "public", tag: String? = nil) async -> [ArtworkCardItem] {
        await fetchUserBookmarksPage(userId: userId, restrict: restrict, tag: tag, nextUrl: nil).items
    }

    func fetchUserBookmarkTags(userId: Int, restrict: String = "public") async -> [PixivBookmarkTag] {
        guard userId > 0 else { return [] }
        return (try? await runtime.api.getUserBookmarkTags(userId: userId, restrict: restrict)) ?? []
    }

    func fetchUserFollowingPage(userId: Int, restrict: String = "public", nextUrl: String? = nil) async -> UserSearchSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        guard userId > 0 else {
            return UserSearchSnapshot(users: [], nextUrl: nil, config: cfg, error: nil)
        }
        do {
            let resp = try await runtime.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: nextUrl)
            let visible = resp.userPreviews.filter { !runtime.muteStore.isUserMuted(userId: $0.user.id) }
            return UserSearchSnapshot(
                users: visible.map { userPreviewItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return UserSearchSnapshot(users: [], nextUrl: nil, config: cfg, error: error.localizedDescription)
        }
    }

    // MARK: - Spotlight (Pixivision)

    func fetchSpotlightArticle(url: String) async -> PixivisionArticleDetail {
        await PixivisionClient.fetchArticle(urlString: url, settings: runtime.settings, demo: runtime.demo)
    }

    func fetchSpotlightList(nextUrl: String? = nil) async -> SpotlightListSnapshot? {
        guard let resp = try? await runtime.api.getSpotlightArticles(nextURL: nextUrl) else { return nil }
        return SpotlightListSnapshot(
            articles: resp.spotlightArticles.map { spotlightItem(from: $0) },
            nextUrl: resp.nextUrl
        )
    }

    // MARK: - History

    func fetchHistory(query: String = "") async -> HistorySnapshot {
        let records = (try? runtime.historyStore.search(query, newestFirst: true)) ?? []
        let items: [HistoryEntry] = records.map { rec in
            let (p, u) = resolveLocalOrRemote(rec.pictureUrl)
            return HistoryEntry(
                id: rec.illustId,
                title: rec.title ?? "#\(rec.illustId)",
                authorName: rec.userName ?? "",
                authorId: rec.userId,
                imagePath: p,
                imageUrl: u ?? "",
                visitedAtMs: Int(rec.time)
            )
        }
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        return HistorySnapshot(config: cfg, items: items)
    }

    @discardableResult
    func deleteHistoryItem(illustId: Int) -> Bool {
        do {
            try runtime.historyStore.delete(illustId: illustId)
            return true
        } catch {
            return false
        }
    }

    func clearHistory() {
        try? runtime.historyStore.deleteAll()
    }

    // MARK: - Reverse Image Search (SauceNAO / Ascii2D / Trace.moe)

    func searchSauceNao(imagePath: String) async -> SauceNaoSnapshot {
        guard !imagePath.isEmpty else {
            return SauceNaoSnapshot(results: [], error: "无效的图片路径")
        }
        let fileURL = URL(fileURLWithPath: imagePath)
        guard let jpegData = Self.prepareNormalizedJPEG(at: fileURL, maxPixelSize: 1280, compressionQuality: 0.88)
            ?? (try? Data(contentsOf: fileURL)) else {
            return SauceNaoSnapshot(results: [], error: "无法读取图片文件")
        }

        do {
            let apiKey = runtime.settings.sauceNaoApiKey
            let matches = try await SauceNaoClient.search(
                jpegData: jpegData,
                apiKey: apiKey.isEmpty ? nil : apiKey,
                apiClient: runtime.api,
                isDemoMode: runtime.isDemoMode
            )
            let results = matches.map { item in
                SauceNaoEntry(card: cardItem(from: item.illust), similarity: item.similarity)
            }
            return SauceNaoSnapshot(results: results, error: nil)
        } catch {
            return SauceNaoSnapshot(results: [], error: error.localizedDescription)
        }
    }

    func searchReverseImage(imagePath: String, engine: ReverseSearchEngine) async -> ReverseSearchSnapshot {
        guard !imagePath.isEmpty else {
            return ReverseSearchSnapshot(engine: engine, results: [], error: "无效的图片路径")
        }
        let fileURL = URL(fileURLWithPath: imagePath)
        guard let jpegData = Self.prepareNormalizedJPEG(at: fileURL, maxPixelSize: 1280, compressionQuality: 0.88)
            ?? (try? Data(contentsOf: fileURL)) else {
            return ReverseSearchSnapshot(engine: engine, results: [], error: "无法读取图片文件")
        }

        do {
            let apiKey = runtime.settings.sauceNaoApiKey
            let matches = try await SauceNaoClient.searchReverseImage(
                jpegData: jpegData,
                engine: engine,
                apiKey: apiKey.isEmpty ? nil : apiKey,
                apiClient: runtime.api,
                isDemoMode: runtime.isDemoMode
            )
            let results: [ReverseSearchEntry] = matches.map { item in
                if let ill = item.illust {
                    let card = cardItem(from: ill)
                    let resolvedThumb: (path: String?, url: String?)
                    if card.imagePath != nil || (card.imageUrl?.isEmpty == false) {
                        resolvedThumb = (card.imagePath, card.imageUrl)
                    } else {
                        resolvedThumb = resolveLocalOrRemote(item.thumbnailURL)
                    }
                    let title = card.title.isEmpty ? item.title : card.title
                    let subtitle: String
                    if !card.authorName.isEmpty {
                        subtitle = "\(card.authorName) · #\(card.id)"
                    } else if let sub = item.subtitle, !sub.isEmpty {
                        subtitle = sub
                    } else {
                        subtitle = "#\(card.id)"
                    }
                    return ReverseSearchEntry(
                        engine: item.engine,
                        title: title,
                        subtitle: subtitle,
                        similarity: item.similarity,
                        thumbnailPath: resolvedThumb.path,
                        thumbnailUrl: resolvedThumb.url,
                        externalUrl: item.externalURL ?? "https://www.pixiv.net/artworks/\(card.id)",
                        card: card
                    )
                }

                let (thumbPath, thumbUrl) = resolveLocalOrRemote(item.thumbnailURL)
                let fallbackSubtitle: String
                switch item.engine {
                case .traceMoe:
                    fallbackSubtitle = item.subtitle ?? "番剧场景"
                case .ascii2d:
                    fallbackSubtitle = item.subtitle ?? "Ascii2D 站外来源"
                case .sauceNao:
                    fallbackSubtitle = item.subtitle ?? "SauceNAO 站外来源"
                }
                return ReverseSearchEntry(
                    engine: item.engine,
                    title: item.title,
                    subtitle: fallbackSubtitle,
                    similarity: item.similarity,
                    thumbnailPath: thumbPath,
                    thumbnailUrl: thumbUrl,
                    externalUrl: item.externalURL,
                    card: nil
                )
            }
            return ReverseSearchSnapshot(engine: engine, results: results, error: nil)
        } catch {
            return ReverseSearchSnapshot(engine: engine, results: [], error: error.localizedDescription)
        }
    }

    // MARK: - Artwork & Author Actions

    func bookmarkArtwork(id: Int, isPrivate: Bool = false) async {
        _ = try? await runtime.toggleBookmark(
            illustId: id,
            currentlyBookmarked: nil,
            forcePrivate: isPrivate ? true : nil
        )
    }

    func saveArtwork(id: Int, page: Int = 0) async {
        let lang = runtime.settings.language
        do {
            let outcome = try await runtime.saveArtwork(illustId: id, pageIndex: page, forceRetry: false)
            await MainActor.run {
                switch outcome {
                case .enqueued, .demoSimulated:
                    NativeHUD.showSuccess(PixAPL10n.text("download_added_to_queue", language: lang))
                case .alreadyInQueue:
                    self.presentAlreadyInQueueAlert(illustId: id, page: page)
                }
            }
        } catch {
            await MainActor.run {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func saveAllPages(id: Int) async {
        let lang = runtime.settings.language
        do {
            let count = try await runtime.saveAllPages(illustId: id)
            await MainActor.run {
                if count > 0 {
                    NativeHUD.showSuccess(PixAPL10n.format("download_added_count_format", language: lang, "\(count)"))
                } else {
                    NativeHUD.showInfo(PixAPL10n.text("download_all_pages_in_queue", language: lang))
                }
            }
        } catch {
            await MainActor.run { NativeHUD.showError(error.localizedDescription) }
        }
    }

    @discardableResult
    func exportUgoiraGIF(id: Int) async -> Bool {
        let lang = runtime.settings.language
        await MainActor.run { NativeHUD.showInfo(PixAPL10n.text("ugoira_encoding_gif", language: lang)) }
        do {
            let useFinder = await MainActor.run { MacFinderSaveManager.shared.hasConfiguredFolder }
            if useFinder {
                let gifURL = try await runtime.ugoira.renderGIFFile(illustId: id)
                if !runtime.isDemoMode {
                    let data = try Data(contentsOf: gifURL)
                    try MacFinderSaveManager.writeToBookmarkedFolder(data: data, relativeFileName: "\(id).gif")
                }
                await MainActor.run { NativeHUD.showSuccess(PixAPL10n.text("ugoira_gif_saved_finder", language: lang)) }
            } else {
                _ = try await runtime.ugoira.exportGIFToPhotos(illustId: id)
                await MainActor.run { NativeHUD.showSuccess(PixAPL10n.text("ugoira_gif_saved_photos", language: lang)) }
            }
            return true
        } catch {
            await MainActor.run {
                NativeHUD.showError(PixAPL10n.format("ugoira_gif_export_failed_format", language: lang, error.localizedDescription))
            }
            return false
        }
    }

    func followAuthor(userId: Int, follow: Bool, isPrivate: Bool = false) async {
        if follow {
            try? await runtime.api.postFollowUser(userId: userId, restrict: isPrivate ? "private" : "public")
        } else {
            try? await runtime.api.postUnfollowUser(userId: userId)
        }
    }

    func openTag(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? runtime.tagHistoryStore.insert(name: trimmed, translatedName: trimmed, type: 0)
        PixAPNavigationBus.navigate(.searchResult(word: trimmed))
    }

    func muteTag(name: String, translatedName: String? = nil) {
        runtime.muteTag(name: name, translatedName: translatedName ?? name)
    }

    func muteWork(id: Int) async {
        await runtime.muteWork(illustId: id)
    }

    func muteAuthor(id: Int) async {
        await runtime.muteAuthor(userId: id)
    }

    // MARK: - Search

    func fetchSearchFilterInit() async -> SearchFilterInitSnapshot {
        let prefs = runtime.settings.searchFilterPreferences
        let isPremium = await runtime.auth.activeAccount()?.isPremiumBool ?? false
        return SearchFilterInitSnapshot(
            isPremium: isPremium,
            rememberSelection: prefs.rememberSelection,
            sort: prefs.sort,
            searchTarget: prefs.searchTarget,
            ugoiraFilter: prefs.ugoiraFilter,
            searchAIType: prefs.searchAIType
        )
    }

    func persistSearchFilterPreferences(
        rememberSelection: Bool,
        sort: String,
        searchTarget: String,
        ugoiraFilter: Int,
        searchAIType: Int
    ) {
        if rememberSelection {
            runtime.settings.searchFilterPreferences = SearchFilterPreferences(
                rememberSelection: true,
                sort: sort,
                searchTarget: searchTarget,
                ugoiraFilter: ugoiraFilter,
                searchAIType: searchAIType
            )
        } else {
            runtime.settings.searchFilterPreferences = SearchFilterPreferences(rememberSelection: false)
        }
    }

    func searchIllusts(_ request: IllustSearchRequest) async -> IllustSearchSnapshot {
        if request.persistPreferences {
            persistSearchFilterPreferences(
                rememberSelection: request.rememberSelection,
                sort: request.sort,
                searchTarget: request.searchTarget,
                ugoiraFilter: request.ugoiraFilter,
                searchAIType: request.searchAIType
            )
        }

        let isPremium = await runtime.auth.activeAccount()?.isPremiumBool ?? false
        let cfg = await MainActor.run { self.currentDisplayConfig() }

        do {
            var cursor = request.nextUrl
            var collected: [PixivIllust] = []
            // 用户决策：搜索页支持三态 AI 作品筛选（0 = 全部（AI+手绘），1 = 仅手绘，2 = 仅 AI）；
            // 此处透传 allowAI: true 跳过全局 aiFilterRule（避免全局「仅看 AI」与搜索「只看手绘」冲突清空全部结果），由下方按 searchAIType 精确执行。
            let needsClientFiltering = request.minBookmarks > 0
                || request.contentTypeFilter != nil
                || request.ugoiraFilter != 0
                || request.searchAIType != 0
            let maxPages: Int
            if request.searchAIType == 2 {
                // On general keywords AI works may be sparse; scan more pages while still respecting Pixiv rate limits.
                maxPages = request.sort == "estimated" ? 3 : 7
            } else {
                maxPages = needsClientFiltering ? 4 : 1
            }
            var attempts = 0
            var seen = Set<Int>()

            while attempts < maxPages {
                attempts += 1
                let resp: PixivIllustsResponse
                do {
                    resp = try await runtime.api.searchIllusts(SearchIllustQuery(
                        word: request.word,
                        sort: request.sort,
                        searchTarget: request.searchTarget,
                        ugoiraFilter: request.ugoiraFilter,
                        starValue: request.starValue,
                        searchAIType: request.searchAIType,
                        popularPreview: request.popularPreview,
                        startDate: request.startDate,
                        endDate: request.endDate,
                        nextUrl: cursor,
                        sessionKey: request.sessionKey,
                        force: attempts == 1 ? request.force : false
                    ))
                } catch {
                    if attempts == 1 {
                        throw error
                    }
                    break
                }
                var list = await filterMuted(resp.illusts, allowAI: true)
                if request.searchAIType == 1 {
                    list = list.filter { !$0.isAI }
                } else if request.searchAIType == 2 {
                    list = list.filter(\.isAI)
                }
                if request.ugoiraFilter == 1 {
                    list = list.filter(\.isUgoira)
                } else if request.ugoiraFilter == 2 {
                    list = list.filter { !$0.isUgoira }
                }
                if let typeFilter = request.contentTypeFilter {
                    if typeFilter == "manga" {
                        list = list.filter(\.isManga)
                    } else if typeFilter == "illust" {
                        list = list.filter { !$0.isManga }
                    }
                }
                if request.minBookmarks > 0 {
                    list = list.filter { $0.totalBookmarks >= request.minBookmarks }
                }
                for ill in list where seen.insert(ill.id).inserted {
                    collected.append(ill)
                }
                cursor = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                if collected.count >= 12 || cursor == nil {
                    break
                }
            }
            return IllustSearchSnapshot(
                artworks: collected.map { cardItem(from: $0, allowAI: true) },
                nextUrl: cursor,
                config: cfg,
                isPremium: isPremium,
                error: nil
            )
        } catch {
            return IllustSearchSnapshot(
                artworks: [],
                nextUrl: nil,
                config: cfg,
                isPremium: isPremium,
                error: error.localizedDescription
            )
        }
    }

    func searchUsers(word: String, nextUrl: String? = nil) async -> UserSearchSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.searchUsers(word: word, nextURL: nextUrl)
            let visible = resp.userPreviews.filter { !runtime.muteStore.isUserMuted(userId: $0.user.id) }
            return UserSearchSnapshot(
                users: visible.map { userPreviewItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return UserSearchSnapshot(
                users: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    // MARK: - QuickView & Manga Series

    func fetchQuickView(
        tab: QuickViewTab,
        restrict: String = "public",
        tag: String? = nil,
        nextUrl: String? = nil
    ) async -> QuickViewSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        guard let account = await runtime.auth.activeAccount(), let userId = account.userIdInt else {
            return QuickViewSnapshot(
                loggedIn: false,
                artworks: [],
                users: [],
                series: [],
                nextUrl: nil,
                config: cfg,
                error: nil
            )
        }

        do {
            switch tab {
            case .bookmark:
                let resp = try await runtime.api.getUserBookmarks(userId: userId, restrict: restrict, tag: tag, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts)
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: visible.map { cardItem(from: $0) },
                    users: [],
                    series: [],
                    nextUrl: resp.nextUrl,
                    config: cfg,
                    error: nil
                )

            case .activity:
                let resp = try await runtime.api.getFollowIllusts(restrict: restrict, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts)
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: visible.map { cardItem(from: $0) },
                    users: [],
                    series: [],
                    nextUrl: resp.nextUrl,
                    config: cfg,
                    error: nil
                )

            case .watchlist:
                let resp = try await runtime.api.getWatchlistManga(nextURL: nextUrl)
                let seriesList: [WatchlistSeriesItem] = resp.series.map { s in
                    let (covP, covU) = resolveLocalOrRemote(s.url)
                    let (avP, avU) = resolveLocalOrRemote(s.user.profileImageUrls.medium)
                    return WatchlistSeriesItem(
                        id: s.id,
                        title: s.title,
                        latestContentId: s.latestContentId,
                        count: s.publishedContentCount,
                        updatedAt: s.lastPublishedContentTimestamp,
                        userId: s.user.id,
                        authorName: s.user.name,
                        coverPath: covP,
                        coverUrl: covU,
                        avatarPath: avP,
                        avatarUrl: avU
                    )
                }
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: [],
                    users: [],
                    series: seriesList,
                    nextUrl: resp.nextUrl,
                    config: cfg,
                    error: nil
                )

            case .following:
                let resp = try await runtime.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: nextUrl)
                let visible = resp.userPreviews.filter { !runtime.muteStore.isUserMuted(userId: $0.user.id) }
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: [],
                    users: visible.map { userPreviewItem(from: $0) },
                    series: [],
                    nextUrl: resp.nextUrl,
                    config: cfg,
                    error: nil
                )
            }
        } catch {
            return QuickViewSnapshot(
                loggedIn: true,
                artworks: [],
                users: [],
                series: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    func fetchQuickViewBookmarkTags(restrict: String = "public") async -> [PixivBookmarkTag] {
        guard let uid = await runtime.auth.activeAccount()?.userIdInt else {
            return []
        }
        return (try? await runtime.api.getUserBookmarkTags(userId: uid, restrict: restrict)) ?? []
    }

    func fetchSeriesIllusts(seriesId: Int, nextUrl: String? = nil) async -> SeriesIllustsSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.getIllustSeries(seriesId: seriesId, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts)
            return SeriesIllustsSnapshot(
                title: resp.illustSeriesDetail.title,
                caption: resp.illustSeriesDetail.caption,
                watchlistAdded: resp.illustSeriesDetail.watchlistAdded,
                authorId: resp.illustSeriesDetail.user.id,
                authorName: resp.illustSeriesDetail.user.name,
                artworks: visible.map { cardItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return SeriesIllustsSnapshot(
                title: "",
                caption: "",
                watchlistAdded: false,
                authorId: 0,
                authorName: "",
                artworks: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    @discardableResult
    func toggleWatchlist(seriesId: Int, add: Bool) async -> Bool {
        do {
            try await runtime.api.toggleWatchlistManga(seriesId: seriesId, add: add)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Auth & OOBE

    func fetchOOBEState() async -> OOBEStateSnapshot {
        let loggedIn = await runtime.auth.isLoggedIn()
        return OOBEStateSnapshot(
            languageNum: runtime.settings.languageNum,
            networkMode: runtime.settings.networkMode,
            oauthNetworkMode: runtime.settings.oauthNetworkMode,
            guideCompleted: runtime.settings.guideCompleted,
            loggedIn: loggedIn
        )
    }

    func setLanguage(index: Int) {
        runtime.settings.languageNum = index
        PixAPNavigationBus.postRefreshShellAppearance()
    }

    func setNetworkMode(_ mode: NetworkMode) async {
        runtime.settings.networkMode = mode
        runtime.settings.oauthNetworkMode = mode
        await runtime.network.invalidateConnections()
    }

    func setBrowsingStatsEnabled(_ enabled: Bool) {
        runtime.settings.browsingStatsEnabled = enabled
    }

    func completeOOBESteps(_ steps: [OOBEStep]) {
        runtime.settings.markOOBEStepsCompleted(steps)
    }

    func completeOOBE() {
        runtime.settings.markOOBEStepsCompleted(OOBEStep.allCases)
    }

    func generateLoginURL(create: Bool) async -> (url: String, usesCompatibleConnection: Bool) {
        await runtime.auth.generateLoginURL(create: create)
    }

    func completeOAuth(callbackURL: String) async -> AuthOutcome {
        do {
            let rec = try await runtime.auth.completeOAuth(callbackURLString: callbackURL)
            PixAPNavigationBus.postAccountChanged()
            return AuthOutcome(ok: true, userId: rec.userId, name: rec.name, error: nil)
        } catch {
            return AuthOutcome(ok: false, userId: nil, name: nil, error: error.localizedDescription)
        }
    }

    func loginWithRefreshToken(_ token: String) async -> AuthOutcome {
        do {
            let rec = try await runtime.auth.loginWithRefreshToken(token)
            PixAPNavigationBus.postAccountChanged()
            return AuthOutcome(ok: true, userId: rec.userId, name: rec.name, error: nil)
        } catch {
            return AuthOutcome(ok: false, userId: nil, name: nil, error: error.localizedDescription)
        }
    }

    // MARK: - Download Jobs, Board & Recommended Manga

    func fetchDownloadJobs(
        status: Int = DownloadTaskStatus.allFilter.rawValue,
        asc: Bool = false
    ) async -> [DownloadJobSnapshot] {
        await runtime.downloads.jobs(status: status, asc: asc)
    }

    @discardableResult
    func retryDownloadJob(id: Int?, url: String?) async -> Bool {
        await runtime.downloads.retry(id: id, url: url)
    }

    func retryFailedDownloadJobs() async {
        await runtime.downloads.retryAllFailed()
    }

    @discardableResult
    func deleteDownloadJob(id: Int) async -> Bool {
        await runtime.downloads.delete(id: id)
    }

    func clearDownloadJobs(onlyCompleted: Bool) async {
        await runtime.downloads.clear(onlyCompleted: onlyCompleted)
    }

    func fetchBoardNotices(refresh: Bool = false) async -> (failed: Bool, items: [BoardNotice]) {
        await runtime.board.fetchNotices(forceRefresh: refresh)
    }

    func fetchRecommendedManga(nextUrl: String? = nil) async -> RecommendedMangaSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.getMangaRecommend(nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return RecommendedMangaSnapshot(
                artworks: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    func fetchNewIllusts(contentType: String = "illust", nextUrl: String? = nil) async -> RecommendedMangaSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.getNewIllusts(contentType: contentType, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return RecommendedMangaSnapshot(
                artworks: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    func fetchMyPixivIllusts(nextUrl: String? = nil) async -> RecommendedMangaSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.getMyPixivIllusts(nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return RecommendedMangaSnapshot(
                artworks: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    func fetchMangaRanking(mode: String = "day_manga", date: String? = nil, nextUrl: String? = nil) async -> RecommendedMangaSnapshot {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await runtime.api.getIllustRanking(mode: mode, date: date, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, allowAI: mode.contains("ai"))
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0, allowAI: mode.contains("ai")) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return RecommendedMangaSnapshot(
                artworks: [],
                nextUrl: nil,
                config: cfg,
                error: error.localizedDescription
            )
        }
    }

    // MARK: - Internal UI & Image Helpers

    @MainActor
    private func presentAlreadyInQueueAlert(illustId: Int, page: Int) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let lang = runtime.settings.language
        let alert = UIAlertController(
            title: PixAPL10n.text("save", language: lang),
            message: PixAPL10n.text("download_already_in_queue", language: lang),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: PixAPL10n.text("task_progress", language: lang), style: .default) { _ in
            PixAPNavigationBus.navigate(.jobs)
        })
        alert.addAction(UIAlertAction(title: PixAPL10n.text("retry", language: lang), style: .default) { _ in
            Task {
                _ = try? await PixAPRuntime.shared.saveArtwork(illustId: illustId, pageIndex: page, forceRetry: true)
                await MainActor.run { NativeHUD.showSuccess(PixAPL10n.text("download_readded_to_queue", language: lang)) }
            }
        })
        alert.addAction(UIAlertAction(title: PixAPL10n.text("cancel", language: lang), style: .cancel))
        presenter.present(alert, animated: true)
    }

    static func prepareNormalizedJPEG(at url: URL, maxPixelSize: Int = 1280, compressionQuality: CGFloat = 0.88) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        // If the input file is already an upright JPEG within size/dimension bounds,
        // send it directly to avoid destructive double JPEG re-compression.
        if let uti = CGImageSourceGetType(source) as String?,
           uti == "public.jpeg",
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let orient = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            if w > 0, h > 0, max(w, h) <= maxPixelSize + 32, orient == 1,
               let raw = try? Data(contentsOf: url), raw.count <= 2_000_000 {
                return raw
            }
        }
        return prepareThumbnailJPEG(at: url, maxPixelSize: maxPixelSize, compressionQuality: compressionQuality)
    }

    static func prepareThumbnailJPEG(at url: URL, maxPixelSize: Int, compressionQuality: CGFloat) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let size = CGSize(width: cgImage.width, height: cgImage.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: compressionQuality)
    }
}
