import Foundation

public enum PixivAPIError: Error, LocalizedError, Sendable {
    case notLoggedIn
    case apiError(statusCode: Int, message: String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Not logged in"
        case .apiError(let code, let msg): return "Pixiv API (\(code)): \(msg)"
        case .decodingError(let msg): return "Decode failed: \(msg)"
        }
    }
}

public struct SearchIllustQuery: Sendable {
    public var word: String
    public var sort: String
    public var searchTarget: String
    public var ugoiraFilter: Int
    public var starValue: Int
    public var searchAIType: Int
    public var popularPreview: Bool
    public var startDate: Date?
    public var endDate: Date?
    public var nextUrl: String?
    public var sessionKey: String?
    public var force: Bool

    public init(
        word: String,
        sort: String = "date_desc",
        searchTarget: String = "partial_match_for_tags",
        ugoiraFilter: Int = 0,
        starValue: Int = 0,
        searchAIType: Int = 0,
        popularPreview: Bool = false,
        startDate: Date? = nil,
        endDate: Date? = nil,
        nextUrl: String? = nil,
        sessionKey: String? = nil,
        force: Bool = false
    ) {
        self.word = word
        self.sort = sort
        self.searchTarget = searchTarget
        self.ugoiraFilter = ugoiraFilter
        self.starValue = starValue
        self.searchAIType = searchAIType
        self.popularPreview = popularPreview
        self.startDate = startDate
        self.endDate = endDate
        self.nextUrl = nextUrl
        self.sessionKey = sessionKey
        self.force = force
    }
}

/// Pure Swift Pixiv App API client backed by `PixivNetworkEngine` + `AuthSessionManager`
/// (with automatic single-flight 400/401 OAuth token refresh, transient retry, in-memory
/// illust cache, client-side 3-page estimated popularity ranking, and `DemoCatalog` routing).
public actor PixivAPIClient {
    static let baseURL = "https://\(PixivHosts.appApi)"
    static let maxIllustCache = 600
    private static let estimatedPagesPerBatch = 3

    private struct EstimatedSession {
        var seenIllustIds: Set<Int> = []
        var visitedCursors: Set<String> = []
        var lastUsed: Date = Date()
    }

    private final class NotificationToken: @unchecked Sendable {
        private let token: NSObjectProtocol

        init(name: Notification.Name, handler: @escaping @Sendable () -> Void) {
            self.token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: nil
            ) { _ in
                handler()
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(token)
        }
    }

    public let network: PixivNetworkEngine
    public let auth: AuthSessionManager
    public let settings: AppSettingsStore
    public let demo: DemoCatalog
    let historyStore: IllustHistoryStore?

    var illustCache: [Int: PixivIllust] = [:]
    var illustCacheOrder: [Int] = []
    var illustCacheScope: AuthSessionManager.ActiveAccountScopeSnapshot?
    var localBookmarkMutationSeq: UInt64 = 0
    var localExplicitBookmarks: [String: [Int: (isBookmarked: Bool, seq: UInt64)]] = [:]
    var lastHistorySyncTask: Task<Void, Never>?
    var bookmarkWriteQueues: [String: Task<Void, Never>] = [:]
    var requestOverride: (@Sendable (PixAPHTTPRequest) async throws -> PixAPHTTPResponse)?
    private var estimatedSessions: [String: EstimatedSession] = [:]
    private var inFlightGETs: [String: InFlightGET] = [:]
    var coalescedGETJoinCountForTesting: Int = 0
    private var rateLimitedUntil: Date?
    private var lastObservedAccountKey: String?
    private var accountChangeToken: NotificationToken?

    private let decoder = JSONDecoder()

    public init(
        network: PixivNetworkEngine,
        auth: AuthSessionManager,
        settings: AppSettingsStore,
        demo: DemoCatalog,
        historyStore: IllustHistoryStore? = nil
    ) {
        self.network = network
        self.auth = auth
        self.settings = settings
        self.demo = demo
        self.historyStore = historyStore
    }

    // MARK: - In-Memory Illust Cache (for instant Detail / Save / Bookmark lookups)

    public func clearAccountScopedCaches() {
        illustCache.removeAll()
        illustCacheOrder.removeAll()
        illustCacheScope = nil
        estimatedSessions.removeAll()
    }

    func ensureAccountObserverRegistered() {
        guard accountChangeToken == nil else { return }
        accountChangeToken = NotificationToken(name: .pixapAccountDidChange) { [weak self] in
            Task { [weak self] in
                await self?.handleAccountDidChangeNotification()
            }
        }
    }

    private func currentAccountKey() async -> String {
        if settings.isDemoMode {
            return "demo:\(await auth.activeAccount()?.userId ?? "guest")"
        }
        if let userId = await auth.activeAccount()?.userId, !userId.isEmpty {
            return userId
        }
        return "guest"
    }

    @discardableResult
    private func syncAccountContext() async -> String {
        ensureAccountObserverRegistered()
        let key = await currentAccountKey()
        let liveScope = auth.activeScopeSnapshot
        if (lastObservedAccountKey != nil && lastObservedAccountKey != key)
            || (illustCacheScope != nil && illustCacheScope?.matchesActiveSession(liveScope) == false) {
            clearAccountScopedCaches()
        }
        lastObservedAccountKey = key
        return key
    }

    private func handleAccountDidChangeNotification() async {
        let key = await currentAccountKey()
        let liveScope = auth.activeScopeSnapshot
        if lastObservedAccountKey == nil
            || lastObservedAccountKey != key
            || (illustCacheScope != nil && illustCacheScope?.matchesActiveSession(liveScope) == false) {
            clearAccountScopedCaches()
        }
        lastObservedAccountKey = key
    }

    public func updateCachedFollow(userId: Int, followed: Bool) {
        for (id, var item) in illustCache where item.user.id == userId {
            item.user.isFollowed = followed
            illustCache[id] = item
        }
    }

    // MARK: - Feeds & Rankings

    public func getRecommend(nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.recommendIllusts(offset: offset), context: ctx)
        }
        let loggedIn = await auth.isLoggedIn()
        if let nextURL, !nextURL.isEmpty {
            let (resp, ctx): (PixivIllustsResponse, IllustFetchContext) = try await getNextWithContext(nextURL, requiresAuth: loggedIn)
            return cacheFetchedResponse(resp, context: ctx)
        } else if !loggedIn {
            return try await getWalkthroughIllusts()
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext) = try await getJSONWithContext(
            path: "/v1/illust/recommended",
            query: ["filter": "for_ios", "include_ranking_label": "true"]
        )
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getWalkthroughIllusts() async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            return cacheFetchedResponse(await demo.recommendIllusts(offset: 0), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext) = try await getJSONWithContext(
            path: "/v1/walkthrough/illusts",
            query: [:],
            requiresAuth: false
        )
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getMangaRecommend(nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.mangaRecommend(offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/manga/recommended",
                query: ["filter": "for_ios", "include_ranking_label": "true"]
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    /// Everyone's newest artworks (`/v1/illust/new`, `content_type`: `"illust"` or `"manga"`).
    public func getNewIllusts(contentType: String = "illust", nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.newIllusts(contentType: contentType, offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/illust/new",
                query: ["filter": "for_ios", "content_type": contentType]
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    /// MyPixiv (好 P 友) feed (`/v2/illust/mypixiv`).
    public func getMyPixivIllusts(nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.myPixivIllusts(offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(path: "/v2/illust/mypixiv", query: ["filter": "for_ios"])
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getIllustRanking(mode: String, date: String? = nil, nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            let resp = await demo.rankingIllusts(mode: mode, date: date, offset: offset)
            return mode.contains("r18") ? resp : cacheFetchedResponse(resp, context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            var q: [String: String] = ["filter": "for_android", "mode": mode]
            if let date, !date.isEmpty { q["date"] = date }
            (resp, ctx) = try await getJSONWithContext(path: "/v1/illust/ranking", query: q)
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    // MARK: - Detail, Related, Ugoira & Comments

    public func getIllustDetail(
        id: Int,
        preferCache: Bool = false,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> PixivIllust {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        _ = await syncAccountContext()
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if preferCache, let cached = cachedIllust(id: id, expectedScope: expectedScope) {
            return cached
        }
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let ill = await demo.illustDetail(id: id)
            try verifyExpectedWriteScopeIfNeeded(expectedScope)
            return cacheFetchedIllusts([ill], context: ctx).first ?? ill
        }
        let (resp, ctx): (PixivIllustDetailResponse, IllustFetchContext) = try await getJSONWithContext(
            path: "/v1/illust/detail",
            query: ["filter": "for_android", "illust_id": String(id)],
            expectedScope: expectedScope
        )
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        return cacheFetchedIllusts([resp.illust], context: ctx).first ?? resp.illust
    }

    public func getIllustRelated(id: Int, nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.relatedIllusts(id: id, offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v2/illust/related",
                query: ["filter": "for_android", "illust_id": String(id)]
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getUgoiraMetadata(illustId: Int) async throws -> PixivUgoiraMetadata {
        let resp: PixivUgoiraMetadataResponse = try await getJSON(
            path: "/v1/ugoira/metadata",
            query: ["illust_id": String(illustId)]
        )
        return resp.ugoiraMetadata
    }

    public func getIllustComments(illustId: Int, nextURL: String? = nil) async throws -> PixivCommentsResponse {
        if settings.isDemoMode {
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return await demo.commentsPage(for: illustId, offset: offset)
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(path: "/v3/illust/comments", query: ["illust_id": String(illustId)])
    }

    public func getIllustCommentReplies(commentId: Int, nextURL: String? = nil) async throws -> PixivCommentsResponse {
        if settings.isDemoMode {
            return await demo.commentReplies(for: commentId)
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(path: "/v2/illust/comment/replies", query: ["comment_id": String(commentId)])
    }

    public func postIllustComment(
        illustId: Int,
        comment: String,
        parentCommentId: Int? = nil,
        stampId: Int? = nil
    ) async throws {
        if settings.isDemoMode {
            await demo.postComment(illustId: illustId, text: comment, parentCommentId: parentCommentId, stampId: stampId)
            return
        }
        var body: [String: String] = [
            "illust_id": String(illustId),
            "comment": comment,
        ]
        if let parentCommentId {
            body["parent_comment_id"] = String(parentCommentId)
        }
        if let stampId {
            body["stamp_id"] = String(stampId)
        }
        _ = try await postForm(path: "/v1/illust/comment/add", form: body)
    }

    // MARK: - Bookmarks & Follows

    public func getIllustBookmarkDetail(id: Int) async throws -> PixivBookmarkDetail {
        if settings.isDemoMode {
            return await demo.illustBookmarkDetail(id: id)
        }
        let resp: PixivBookmarkDetailResponse = try await getJSON(
            path: "/v2/illust/bookmark/detail",
            query: ["illust_id": String(id)]
        )
        return resp.bookmarkDetail
    }

    public func postLikeIllust(
        id: Int,
        restrict: String = "public",
        tags: [String]? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        let requestScope = expectedScope ?? auth.activeScopeSnapshot
        try await runSerializedBookmarkWrite(illustId: id, requestScope: requestScope) {
            try self.verifyExpectedWriteScopeIfNeeded(requestScope)
            if self.settings.isDemoMode {
                await self.demo.setBookmark(illustId: id, bookmarked: true, restrict: restrict, tags: tags)
                self.commitConfirmedBookmarkMutation(illustId: id, bookmarked: true, requestScope: requestScope)
                return
            }
            var form: [String: String] = [
                "illust_id": String(id),
                "restrict": restrict,
            ]
            if let tags, !tags.isEmpty {
                // Exact Pixiv protocol quirk: space-joined single `tags[]` form field
                form["tags[]"] = tags.joined(separator: " ")
            }
            _ = try await self.postForm(path: "/v2/illust/bookmark/add", form: form, expectedScope: requestScope)
            self.commitConfirmedBookmarkMutation(illustId: id, bookmarked: true, requestScope: requestScope)
        }
    }

    public func postUnlikeIllust(
        id: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        let requestScope = expectedScope ?? auth.activeScopeSnapshot
        try await runSerializedBookmarkWrite(illustId: id, requestScope: requestScope) {
            try self.verifyExpectedWriteScopeIfNeeded(requestScope)
            if self.settings.isDemoMode {
                await self.demo.setBookmark(illustId: id, bookmarked: false)
                self.commitConfirmedBookmarkMutation(illustId: id, bookmarked: false, requestScope: requestScope)
                return
            }
            _ = try await self.postForm(path: "/v1/illust/bookmark/delete", form: ["illust_id": String(id)], expectedScope: requestScope)
            self.commitConfirmedBookmarkMutation(illustId: id, bookmarked: false, requestScope: requestScope)
        }
    }

    public func getUserBookmarks(
        userId: Int,
        restrict: String = "public",
        tag: String? = nil,
        nextURL: String? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.userBookmarks(restrict: restrict, tag: tag, offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL, expectedScope: expectedScope)
        } else {
            var q: [String: String] = ["user_id": String(userId), "restrict": restrict]
            if let tag, !tag.isEmpty { q["tag"] = tag }
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/user/bookmarks/illust",
                query: q,
                expectedScope: expectedScope
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getUserBookmarkTags(userId: Int, restrict: String = "public") async throws -> [PixivBookmarkTag] {
        if settings.isDemoMode {
            return await demo.bookmarkTags()
        }
        let resp: PixivBookmarkTagsResponse = try await getJSON(
            path: "/v1/user/bookmark-tags/illust",
            query: ["user_id": String(userId), "restrict": restrict]
        )
        return resp.bookmarkTags
    }

    public func getFollowIllusts(restrict: String = "all", nextURL: String? = nil) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.followIllusts(restrict: restrict, offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(path: "/v2/illust/follow", query: ["restrict": restrict])
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    // MARK: - Users, Artists & Profiles

    public func getUserDetail(userId: Int) async throws -> PixivUserDetailResponse {
        if settings.isDemoMode {
            return await demo.userDetail(userId: userId)
        }
        return try await getJSON(
            path: "/v1/user/detail",
            query: ["filter": "for_android", "user_id": String(userId)]
        )
    }

    public func getUserIllusts(
        userId: Int,
        type: String = "illust",
        nextURL: String? = nil
    ) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let offset = Self.extractDemoIntParam(nextURL, name: "offset") ?? 0
            return cacheFetchedResponse(await demo.userIllusts(userId: userId, type: type, offset: offset), context: ctx)
        }
        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/user/illusts",
                query: ["filter": "for_android", "user_id": String(userId), "type": type]
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    public func getUserRecommended() async throws -> PixivUserPreviewsResponse {
        if settings.isDemoMode {
            return await demo.userPreviews(onlyFollowing: false)
        }
        let (resp, ctx): (PixivUserPreviewsResponse, IllustFetchContext) = try await getJSONWithContext(
            path: "/v1/user/recommended",
            query: ["filter": "for_android"]
        )
        return cacheFetchedUserPreviews(resp, context: ctx)
    }

    public func getUserFollowing(
        userId: Int,
        restrict: String = "public",
        nextURL: String? = nil
    ) async throws -> PixivUserPreviewsResponse {
        if settings.isDemoMode {
            return await demo.userPreviews(onlyFollowing: true)
        }
        let (resp, ctx): (PixivUserPreviewsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/user/following",
                query: ["filter": "for_android", "user_id": String(userId), "restrict": restrict]
            )
        }
        return cacheFetchedUserPreviews(resp, context: ctx)
    }

    public func getRelatedUsers(seedUserId: Int, nextURL: String? = nil) async throws -> PixivUserPreviewsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let resp: PixivUserPreviewsResponse
            if let nextURL, !nextURL.isEmpty {
                resp = PixivUserPreviewsResponse(userPreviews: [], nextUrl: nil)
            } else {
                resp = await demo.relatedUsers(seedUserId: seedUserId)
            }
            return cacheFetchedUserPreviews(resp, context: ctx)
        }
        let (resp, ctx): (PixivUserPreviewsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/user/related",
                query: ["filter": "for_ios", "seed_user_id": String(seedUserId)]
            )
        }
        return cacheFetchedUserPreviews(resp, context: ctx)
    }

    public func postFollowUser(userId: Int, restrict: String = "public") async throws {
        if settings.isDemoMode {
            await demo.setFollow(userId: userId, follow: true)
            updateCachedFollow(userId: userId, followed: true)
            await SubscriptionPickerCache.shared.invalidateAllFollowedCreators(isDemo: true)
            return
        }
        _ = try await postForm(path: "/v1/user/follow/add", form: ["user_id": String(userId), "restrict": restrict])
        updateCachedFollow(userId: userId, followed: true)
        await SubscriptionPickerCache.shared.invalidateAllFollowedCreators(isDemo: false)
    }

    public func postUnfollowUser(userId: Int) async throws {
        if settings.isDemoMode {
            await demo.setFollow(userId: userId, follow: false)
            updateCachedFollow(userId: userId, followed: false)
            await SubscriptionPickerCache.shared.invalidateAllFollowedCreators(isDemo: true)
            return
        }
        _ = try await postForm(path: "/v1/user/follow/delete", form: ["user_id": String(userId)])
        updateCachedFollow(userId: userId, followed: false)
        await SubscriptionPickerCache.shared.invalidateAllFollowedCreators(isDemo: false)
    }

    // MARK: - Search, Trends, Autocomplete & Estimated Popularity

    public func getIllustTrendTags() async throws -> [PixivTrendTag] {
        if settings.isDemoMode {
            return await demo.trendTags(language: settings.language)
        }
        let (resp, ctx): (PixivTrendTagsResponse, IllustFetchContext) = try await getJSONWithContext(
            path: "/v1/trending-tags/illust",
            query: ["filter": "for_android"]
        )
        _ = cacheFetchedIllusts(resp.trendTags.compactMap(\.illust), context: ctx)
        return resp.trendTags
    }

    public func getSearchAutocomplete(word: String) async throws -> [PixivTag] {
        if settings.isDemoMode {
            return await demo.autocomplete(word: word, language: settings.language)
        }
        let resp: PixivAutocompleteResponse = try await getJSON(
            path: "/v2/search/autocomplete",
            query: ["merge_plain_keyword_results": "true", "word": word]
        )
        return resp.tags
    }

    /// Maps PixAP's 3-state search AI filter to Pixiv App API's `search_ai_type` query parameter.
    ///
    /// Pixiv App API (`/v1/search/illust`, `/v1/search/novel`, `/v1/search/popular-preview/illust`):
    /// - `search_ai_type = 1`: include/show AI-generated works (returns AI + human works)
    /// - `search_ai_type = 0`: hide/exclude AI-generated works (server strips official `ai_type == 2`)
    ///
    /// PixAP 3-state filter (`searchAIType`):
    /// - `0` = 全部（含AI） -> API `1` (include AI)
    /// - `1` = 只看手绘     -> API `0` (hide AI server-side, plus client-side multi-signal exclusion)
    /// - `2` = 只看AI       -> API `1` (include AI server-side, plus client-side multi-signal AI-only filter)
    public static func apiSearchAITypeValue(for searchAIType: Int) -> Int {
        searchAIType == 1 ? 0 : 1
    }

    public static func searchIllustQueryParameters(
        for query: SearchIllustQuery,
        sortOverride: String? = nil
    ) -> [String: String] {
        let effectiveWord = query.starValue > 0 ? "\(query.word) \(query.starValue)users入り" : query.word
        let apiSearchAIType = apiSearchAITypeValue(for: query.searchAIType)
        if query.popularPreview && sortOverride == nil {
            return [
                "filter": "for_android",
                "include_translated_tag_results": "true",
                "merge_plain_keyword_results": "true",
                "word": effectiveWord,
                "search_target": query.searchTarget,
                "search_ai_type": String(apiSearchAIType),
            ]
        }
        var q: [String: String] = [
            "filter": "for_ios",
            "merge_plain_keyword_results": "true",
            "word": effectiveWord,
            "sort": sortOverride ?? query.sort,
            "search_target": query.searchTarget,
            "search_ai_type": String(apiSearchAIType),
        ]
        if let start = query.startDate {
            q["start_date"] = unpaddedDate(start)
        }
        if let end = query.endDate {
            q["end_date"] = unpaddedDate(end)
        }
        return q
    }

    public static func searchNovelQueryParameters(
        word: String,
        sort: String = "date_desc",
        searchTarget: String = "partial_match_for_tags",
        searchAIType: Int = 0,
        startDate: Date? = nil,
        endDate: Date? = nil
    ) -> [String: String] {
        let apiSearchAIType = apiSearchAITypeValue(for: searchAIType)
        var q: [String: String] = [
            "filter": "for_android",
            "merge_plain_keyword_results": "true",
            "word": word,
            "sort": sort,
            "search_target": searchTarget,
            "search_ai_type": String(apiSearchAIType),
        ]
        if let startDate { q["start_date"] = unpaddedDate(startDate) }
        if let endDate { q["end_date"] = unpaddedDate(endDate) }
        return q
    }

    public func searchIllusts(_ query: SearchIllustQuery) async throws -> PixivIllustsResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let resp = await demo.searchIllusts(
                word: query.word,
                sort: query.sort,
                ugoiraFilter: query.ugoiraFilter,
                searchAIType: query.searchAIType
            )
            return cacheFetchedResponse(resp, context: ctx)
        }

        let effectiveWord = query.starValue > 0 ? "\(query.word) \(query.starValue)users入り" : query.word

        // 1) Client-side Estimated Popularity (3-page batch ranked by `total_bookmarks` desc)
        if query.sort == "estimated" {
            return try await fetchEstimatedPopularityBatch(query: query, effectiveWord: effectiveWord)
        }

        let (resp, ctx): (PixivIllustsResponse, IllustFetchContext)
        if let nextUrl = query.nextUrl, !nextUrl.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextUrl)
        } else if query.popularPreview {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/search/popular-preview/illust",
                query: Self.searchIllustQueryParameters(for: query)
            )
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/search/illust",
                query: Self.searchIllustQueryParameters(for: query)
            )
        }
        return cacheFetchedResponse(resp, context: ctx)
    }

    private func fetchEstimatedPopularityBatch(
        query: SearchIllustQuery,
        effectiveWord: String
    ) async throws -> PixivIllustsResponse {
        let batchContext = captureIllustFetchContext()
        let sessionKey = query.sessionKey ?? effectiveWord
        if query.nextUrl == nil || query.force {
            estimatedSessions[sessionKey] = EstimatedSession()
            pruneEstimatedSessions()
        }
        var session = estimatedSessions[sessionKey] ?? EstimatedSession()
        session.lastUsed = Date()

        var cursor = query.nextUrl
        var collected: [PixivIllust] = []
        var pagesFetched = 0
        var earliestBookmarkSeq = batchContext.bookmarkSeq

        while pagesFetched < Self.estimatedPagesPerBatch {
            let page: PixivIllustsResponse
            let pageCtx: IllustFetchContext
            if let next = cursor, !next.isEmpty {
                if session.visitedCursors.contains(next) { break }
                session.visitedCursors.insert(next)
                (page, pageCtx) = try await getNextWithContext(next)
            } else if pagesFetched == 0 {
                (page, pageCtx) = try await getJSONWithContext(
                    path: "/v1/search/illust",
                    query: Self.searchIllustQueryParameters(for: query, sortOverride: "date_desc")
                )
            } else {
                break
            }
            earliestBookmarkSeq = min(earliestBookmarkSeq, pageCtx.bookmarkSeq)

            pagesFetched += 1
            for item in page.illusts where !session.seenIllustIds.contains(item.id) {
                session.seenIllustIds.insert(item.id)
                collected.append(item)
            }
            cursor = page.nextUrl
            if cursor == nil || cursor?.isEmpty == true { break }
        }

        estimatedSessions[sessionKey] = session
        collected.sort { lhs, rhs in
            if lhs.totalBookmarks != rhs.totalBookmarks {
                return lhs.totalBookmarks > rhs.totalBookmarks
            }
            return lhs.id > rhs.id
        }
        let reconciled = cacheFetchedIllusts(
            collected,
            context: IllustFetchContext(scope: batchContext.scope, bookmarkSeq: earliestBookmarkSeq)
        )
        return PixivIllustsResponse(illusts: reconciled, nextUrl: cursor)
    }

    private func pruneEstimatedSessions() {
        while estimatedSessions.count > 8 {
            if let oldest = estimatedSessions.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
                estimatedSessions.removeValue(forKey: oldest)
            } else {
                break
            }
        }
    }

    public func searchUsers(word: String, nextURL: String? = nil) async throws -> PixivUserPreviewsResponse {
        if settings.isDemoMode {
            return await demo.userPreviews(onlyFollowing: false, query: word)
        }
        let (resp, ctx): (PixivUserPreviewsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/search/user",
                query: ["filter": "for_android", "word": word]
            )
        }
        return cacheFetchedUserPreviews(resp, context: ctx)
    }

    // MARK: - Spotlights, Watchlist, Series & Account Preferences

    public func getSpotlightArticles(nextURL: String? = nil) async throws -> PixivSpotlightResponse {
        if settings.isDemoMode {
            return await demo.spotlightArticles(language: settings.language)
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(
            path: "/v1/spotlight/articles",
            query: ["filter": "for_android", "category": "all"]
        )
    }

    public func getWatchlistManga(nextURL: String? = nil, expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil) async throws -> PixivWatchlistMangaResponse {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode { return await demo.watchlistManga() }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL, expectedScope: expectedScope) }
        return try await getJSON(path: "/v1/watchlist/manga", query: [:], expectedScope: expectedScope)
    }

    public func toggleWatchlistManga(seriesId: Int, add: Bool) async throws {
        if settings.isDemoMode {
            await demo.setWatchlist(seriesId: seriesId, add: add)
            return
        }
        let path = add ? "/v1/watchlist/manga/add" : "/v1/watchlist/manga/delete"
        _ = try await postForm(path: path, form: ["series_id": String(seriesId)])
    }

    public func getIllustSeries(seriesId: Int, nextURL: String? = nil) async throws -> PixivIllustSeriesResponse {
        if settings.isDemoMode {
            let ctx = captureIllustFetchContext()
            let resp = await demo.illustSeries(seriesId: seriesId)
            let reconciled = cacheFetchedIllusts(resp.illusts, context: ctx)
            return PixivIllustSeriesResponse(illustSeriesDetail: resp.illustSeriesDetail, illusts: reconciled, nextUrl: resp.nextUrl)
        }
        let (resp, ctx): (PixivIllustSeriesResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(path: "/v1/illust/series", query: ["illust_series_id": String(seriesId)])
        }
        let reconciled = cacheFetchedIllusts(resp.illusts, context: ctx)
        return PixivIllustSeriesResponse(illustSeriesDetail: resp.illustSeriesDetail, illusts: reconciled, nextUrl: resp.nextUrl)
    }

    public func getUserAIShowSettings() async throws -> Bool {
        if settings.isDemoMode { return await demo.getShowAI() }
        struct ShowAI: Decodable { let show_ai: Bool }
        let resp: ShowAI = try await getJSON(path: "/v1/user/ai-show-settings", query: [:])
        return resp.show_ai
    }

    public func postUserAIShowSettings(showAI: Bool) async throws {
        if settings.isDemoMode { await demo.setShowAI(showAI); return }
        _ = try await postForm(path: "/v1/user/ai-show-settings/edit", form: ["show_ai": showAI ? "true" : "false"])
    }

    public func getUserRestrictedModeSettings() async throws -> Bool {
        if settings.isDemoMode { return await demo.getRestrictedMode() }
        struct Restricted: Decodable { let is_restricted_mode_enabled: Bool }
        let resp: Restricted = try await getJSON(path: "/v1/user/restricted-mode-settings", query: [:])
        return resp.is_restricted_mode_enabled
    }

    public func postUserRestrictedModeSettings(enabled: Bool) async throws {
        if settings.isDemoMode { await demo.setRestrictedMode(enabled); return }
        _ = try await postForm(
            path: "/v1/user/restricted-mode-settings",
            form: ["is_restricted_mode_enabled": enabled ? "true" : "false"]
        )
    }

    public func getOfficialMuteList() async throws -> PixivMuteListResponse {
        if settings.isDemoMode {
            return await demo.officialMuteList()
        }
        return try await getJSON(path: "/v1/mute/list", query: [:])
    }

    public func getNext<T: Decodable>(
        _ nextURLString: String,
        requiresAuth: Bool = true,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> T {
        guard let url = Self.validatedNextURL(nextURLString) else {
            throw PixAPTransportError.invalidURL(nextURLString)
        }
        let data = try await sendAuthorized(method: "GET", url: url, body: nil, contentType: nil, requiresAuth: requiresAuth, expectedScope: expectedScope)
        return try decode(T.self, from: data)
    }

    internal static func validatedNextURL(_ nextURLString: String) -> URL? {
        StrictHTTPSURLValidator.validate(nextURLString, requiredHost: PixivHosts.appApi)
    }

    // MARK: - Pixiv Novel APIs (Recommended, Ranking, Follow, Bookmarks, Search, WebView Text, Series, Watchlist, Comments)

    public func getNovelRecommended(nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode {
            return await demo.recommendedNovels()
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(
            path: "/v1/novel/recommended",
            query: [
                "include_privacy_policy": "true",
                "filter": "for_android",
                "include_ranking_novels": "true",
            ]
        )
    }

    public func getNovelRanking(mode: String, date: String? = nil, nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode {
            return await demo.rankingNovels(mode: mode)
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        var q: [String: String] = ["filter": "for_android", "mode": mode]
        if let date, !date.isEmpty { q["date"] = date }
        return try await getJSON(path: "/v1/novel/ranking", query: q)
    }

    public func getNovelFollow(restrict: String = "all", nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode {
            return await demo.followNovels()
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(path: "/v1/novel/follow", query: ["restrict": restrict])
    }

    public func getUserBookmarkNovels(
        userId: Int,
        restrict: String = "public",
        nextURL: String? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> PixivNovelListResponse {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode {
            return await demo.bookmarkedNovels()
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL, expectedScope: expectedScope)
        }
        return try await getJSON(
            path: "/v1/user/bookmarks/novel",
            query: ["user_id": String(userId), "restrict": restrict],
            expectedScope: expectedScope
        )
    }

    public func getUserNovels(userId: Int, nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode { return await demo.userNovels(userId: userId) }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL) }
        return try await getJSON(path: "/v1/user/novels", query: ["filter": "for_android", "user_id": String(userId)])
    }

    public func getNovelTrendTags() async throws -> [PixivNovelTrendTag] {
        if settings.isDemoMode { return await demo.novelTrendTags(language: settings.language) }
        let resp: PixivNovelTrendTagsResponse = try await getJSON(path: "/v1/trending-tags/novel", query: ["filter": "for_android"])
        return resp.trendTags
    }

    public func searchNovels(
        word: String, sort: String = "date_desc", searchTarget: String = "partial_match_for_tags",
        searchAIType: Int = 0, startDate: Date? = nil, endDate: Date? = nil, nextURL: String? = nil
    ) async throws -> PixivNovelListResponse {
        if settings.isDemoMode { return await demo.searchNovels(word: word, sort: sort, searchAIType: searchAIType) }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL) }
        let q = Self.searchNovelQueryParameters(word: word, sort: sort, searchTarget: searchTarget, searchAIType: searchAIType, startDate: startDate, endDate: endDate)
        return try await getJSON(path: "/v1/search/novel", query: q)
    }

    public func getNovelDetail(id: Int) async throws -> PixivNovel {
        if settings.isDemoMode { return await demo.buildNovel(id: id) }
        let envelope: PixivNovelDetailEnvelope = try await getJSON(path: "/v2/novel/detail", query: ["novel_id": String(id)])
        return envelope.novel
    }

    public func getNovelWebData(id: Int) async throws -> PixivNovelWebResponse {
        if settings.isDemoMode { return await demo.novelWebData(id: id) }
        // Primary: Pixiv webview v2 novel HTML containing full embedded `novel: { ... }` JSON
        // (includes uploaded inline images, embedded pixivimage metadata, and series navigation).
        if var comps = URLComponents(string: Self.baseURL + "/webview/v2/novel") {
            comps.queryItems = [URLQueryItem(name: "id", value: String(id))]
            if let url = comps.url {
                do {
                    let data = try await sendAuthorized(method: "GET", url: url, body: nil, contentType: nil, requiresAuth: true)
                    if let html = String(data: data, encoding: .utf8),
                       let jsonString = NovelMarkupParser.extractNovelWebJSON(fromHTML: html),
                       let jsonData = jsonString.data(using: .utf8),
                       let parsed = try? decode(PixivNovelWebResponse.self, from: jsonData) {
                        return parsed
                    }
                } catch let apiErr as PixivAPIError {
                    switch apiErr {
                    case .notLoggedIn: throw apiErr
                    case .apiError(let code, _) where code == 429 || code == 401 || code == 403: throw apiErr
                    default: break
                    }
                } catch {}
            }
        }
        let fallback: PixivNovelTextFallbackResponse = try await getJSON(path: "/v1/novel/text", query: ["novel_id": String(id)])
        let nav = PixivNovelSeriesNavigation(
            prevNovel: fallback.seriesPrev.flatMap { $0.id > 0 ? PixivNovelNavLink(id: $0.id, viewable: true, contentOrder: "", title: $0.title, coverUrl: $0.imageUrls.medium) : nil },
            nextNovel: fallback.seriesNext.flatMap { $0.id > 0 ? PixivNovelNavLink(id: $0.id, viewable: true, contentOrder: "", title: $0.title, coverUrl: $0.imageUrls.medium) : nil }
        )
        return PixivNovelWebResponse(id: String(id), title: "", text: fallback.novelText, seriesNavigation: nav)
    }

    public func getNovelSeries(seriesId: Int, nextURL: String? = nil) async throws -> PixivNovelSeriesResponse {
        if settings.isDemoMode { return await demo.novelSeries(seriesId: seriesId) }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL) }
        return try await getJSON(path: "/v2/novel/series", query: ["series_id": String(seriesId)])
    }

    public func getWatchlistNovel(
        nextURL: String? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> PixivNovelWatchlistResponse {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode { return await demo.novelWatchlist() }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL, expectedScope: expectedScope) }
        return try await getJSON(path: "/v1/watchlist/novel", query: [:], expectedScope: expectedScope)
    }

    private func verifyExpectedWriteScopeIfNeeded(_ expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot?) throws {
        guard let expectedScope else { return }
        let live = auth.activeScopeSnapshot
        guard live.matchesActiveSession(expectedScope), settings.isDemoMode == expectedScope.isDemoMode else {
            throw CancellationError()
        }
    }

    public func toggleWatchlistNovel(
        seriesId: Int,
        add: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode {
            await demo.setNovelWatchlist(seriesId: seriesId, add: add)
            return
        }
        let path = add ? "/v1/watchlist/novel/add" : "/v1/watchlist/novel/delete"
        _ = try await postForm(path: path, form: ["series_id": String(seriesId)], expectedScope: expectedScope)
    }

    public func setNovelBookmark(
        novelId: Int,
        bookmarked: Bool,
        restrict: String = "public",
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode {
            await demo.setNovelBookmark(novelId: novelId, bookmarked: bookmarked)
            return
        }
        if bookmarked {
            _ = try await postForm(
                path: "/v2/novel/bookmark/add",
                form: ["novel_id": String(novelId), "restrict": restrict],
                expectedScope: expectedScope
            )
        } else {
            _ = try await postForm(
                path: "/v1/novel/bookmark/delete",
                form: ["novel_id": String(novelId)],
                expectedScope: expectedScope
            )
        }
    }

    public func getNovelMarkers(nextURL: String? = nil, expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil) async throws -> PixivNovelMarkersResponse {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode { return await demo.novelMarkers() }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL, expectedScope: expectedScope) }
        return try await getJSON(path: "/v2/novel/markers", query: [:], expectedScope: expectedScope)
    }

    public func addNovelMarker(
        novelId: Int,
        page: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode {
            await demo.setNovelMarker(novelId: novelId, page: max(1, page))
            return
        }
        _ = try await postForm(
            path: "/v1/novel/marker/add",
            form: ["novel_id": String(novelId), "page": String(max(1, page))],
            expectedScope: expectedScope
        )
    }

    public func deleteNovelMarker(
        novelId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        if settings.isDemoMode {
            await demo.deleteNovelMarker(novelId: novelId)
            return
        }
        _ = try await postForm(
            path: "/v1/novel/marker/delete",
            form: ["novel_id": String(novelId)],
            expectedScope: expectedScope
        )
    }

    public func getNovelComments(novelId: Int, nextURL: String? = nil) async throws -> PixivCommentsResponse {
        if settings.isDemoMode { return PixivCommentsResponse(comments: await demo.novelComments(for: novelId), nextUrl: nil) }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL) }
        return try await getJSON(path: "/v3/novel/comments", query: ["novel_id": String(novelId)])
    }

    public func getNovelCommentReplies(commentId: Int, nextURL: String? = nil) async throws -> PixivCommentsResponse {
        if settings.isDemoMode { return await demo.commentReplies(for: commentId) }
        if let nextURL, !nextURL.isEmpty { return try await getNext(nextURL) }
        return try await getJSON(path: "/v2/novel/comment/replies", query: ["comment_id": String(commentId)])
    }

    public func addNovelComment(novelId: Int, comment: String, parentCommentId: Int? = nil, stampId: Int? = nil) async throws {
        if settings.isDemoMode { await demo.postNovelComment(novelId: novelId, text: comment, parentCommentId: parentCommentId, stampId: stampId); return }
        var form: [String: String] = ["novel_id": String(novelId), "comment": comment]
        if let parentCommentId { form["parent_comment_id"] = String(parentCommentId) }
        if let stampId { form["stamp_id"] = String(stampId) }
        _ = try await postForm(path: "/v1/novel/comment/add", form: form)
    }

    // MARK: - Core HTTP + Single-Flight Token Refresh Execution

    func getJSON<T: Decodable>(
        path: String,
        query: [String: String],
        requiresAuth: Bool = true,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> T {
        guard var comps = URLComponents(string: Self.baseURL + path) else { throw PixAPTransportError.invalidURL(path) }
        if !query.isEmpty {
            comps.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps.url else { throw PixAPTransportError.invalidURL(path) }
        let data = try await sendAuthorized(method: "GET", url: url, body: nil, contentType: nil, requiresAuth: requiresAuth, expectedScope: expectedScope)
        return try decode(T.self, from: data)
    }

    private func postForm(path: String, form: [String: String], expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil) async throws -> Data {
        guard let url = URL(string: Self.baseURL + path) else { throw PixAPTransportError.invalidURL(path) }
        let encoded = AuthSessionManager.formURLEncoded(form)
        return try await sendAuthorized(method: "POST", url: url, body: Data(encoded.utf8), contentType: "application/x-www-form-urlencoded", requiresAuth: true, expectedScope: expectedScope)
    }

    private func sendAuthorized(
        method: String,
        url: URL,
        body: Data?,
        contentType: String?,
        requiresAuth: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> Data {
        try await sendAuthorizedWithContext(
            method: method,
            url: url,
            body: body,
            contentType: contentType,
            requiresAuth: requiresAuth,
            expectedScope: expectedScope
        ).data
    }

    func sendAuthorizedWithContext(
        method: String,
        url: URL,
        body: Data?,
        contentType: String?,
        requiresAuth: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> (data: Data, context: IllustFetchContext) {
        try verifyExpectedWriteScopeIfNeeded(expectedScope)
        let requestScope = expectedScope ?? auth.activeScopeSnapshot
        let callBookmarkSeq = currentBookmarkMutationSequence()
        let accountKey = await syncAccountContext()
        try verifyExpectedWriteScopeIfNeeded(expectedScope)

        if let until = rateLimitedUntil {
            let remaining = until.timeIntervalSinceNow
            if remaining > 0 {
                let secs = max(1, Int(ceil(remaining)))
                throw PixivAPIError.apiError(
                    statusCode: 429,
                    message: "Rate limit exceeded. Cooling down (\(secs)s)."
                )
            }
            rateLimitedUntil = nil
        }

        // Single-flight deduplication for identical concurrent GET requests scoped by active account + epoch,
        // network mode, auth requirement, and Accept-Language so rapid UI events cannot stampede Pixiv
        // or cross-contaminate results across accounts (including A->B->A switches).
        if method == "GET", body == nil {
            let networkModeKey = settings.networkMode.rawValue
            let dedupKey = "\(accountKey)|e\(requestScope.epoch)|\(networkModeKey)|\(requiresAuth ? "1" : "0")|\(settings.language.acceptLanguage)|\(url.absoluteString)"
            if let existing = inFlightGETs[dedupKey] {
                coalescedGETJoinCountForTesting += 1
                let data = try await existing.task.value
                let effectiveSeq = min(callBookmarkSeq, existing.startedAtBookmarkSeq)
                return (data, IllustFetchContext(scope: existing.scope, bookmarkSeq: effectiveSeq))
            }
            let task = Task<Data, Error> {
                try await self.performAuthorizedRequest(
                    method: method,
                    url: url,
                    body: nil,
                    contentType: contentType,
                    requiresAuth: requiresAuth,
                    expectedScope: expectedScope
                )
            }
            let entry = InFlightGET(task: task, startedAtBookmarkSeq: callBookmarkSeq, scope: requestScope)
            inFlightGETs[dedupKey] = entry
            defer {
                if inFlightGETs[dedupKey]?.task == task {
                    inFlightGETs.removeValue(forKey: dedupKey)
                }
            }
            let data = try await task.value
            return (data, IllustFetchContext(scope: requestScope, bookmarkSeq: callBookmarkSeq))
        }

        let data = try await performAuthorizedRequest(
            method: method,
            url: url,
            body: body,
            contentType: contentType,
            requiresAuth: requiresAuth,
            expectedScope: expectedScope
        )
        return (data, IllustFetchContext(scope: requestScope, bookmarkSeq: callBookmarkSeq))
    }

    private func performAuthorizedRequest(
        method: String,
        url: URL,
        body: Data?,
        contentType: String?,
        requiresAuth: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> Data {
        var didRefreshToken = false
        var transientRetries = 0
        let isIdempotentGET = (method.uppercased() == "GET")
        var originUserId: String? = expectedScope?.userId

        while true {
            try Task.checkCancellation()
            try verifyExpectedWriteScopeIfNeeded(expectedScope)
            var headers = PixivProtocolConstants.baseAPIHeaders(acceptLanguage: settings.language.acceptLanguage)
            if let contentType {
                headers["Content-Type"] = contentType
            }
            var usedToken: String?
            if requiresAuth {
                guard let account = await auth.activeAccount(), !account.accessToken.isEmpty else {
                    throw PixivAPIError.notLoggedIn
                }
                if let expectedScope, account.userId != expectedScope.userId {
                    throw CancellationError()
                }
                if let originUserId, account.userId != originUserId {
                    throw CancellationError()
                }
                if originUserId == nil {
                    originUserId = account.userId
                }
                usedToken = account.accessToken
                headers["Authorization"] = "Bearer \(account.accessToken)"
            }

            let req = PixAPHTTPRequest(method: method, url: url, headers: headers, body: body, timeout: 25)
            let policy = await network.policyForPixivHost(url.host ?? PixivHosts.appApi, mode: settings.networkMode)
            try Task.checkCancellation()
            try verifyExpectedWriteScopeIfNeeded(expectedScope)

            let resp: PixAPHTTPResponse
            do {
                if let override = requestOverride {
                    resp = try await override(req)
                } else {
                    resp = try await network.send(req, policy: policy)
                }
            } catch {
                if Self.isCancellationError(error) || Task.isCancelled {
                    throw error
                }
                if isIdempotentGET && transientRetries < 2 {
                    transientRetries += 1
                    try await Task.sleep(nanoseconds: 150_000_000)
                    continue
                }
                throw error
            }

            if (200..<300).contains(resp.statusCode) {
                rateLimitedUntil = nil
                return resp.data
            }

            if resp.statusCode == 429 {
                let retryAfterHeader = resp.headers.first(where: { $0.key.caseInsensitiveCompare("Retry-After") == .orderedSame })?.value
                let parsedRetry = retryAfterHeader.flatMap(Double.init) ?? 5.0
                let cooldown = min(max(parsedRetry, 3.0), 15.0)
                rateLimitedUntil = Date().addingTimeInterval(cooldown)
                let msg = Self.extractPixivErrorMessage(
                    from: resp.data,
                    statusCode: resp.statusCode,
                    headers: resp.headers,
                    networkMode: settings.networkMode
                )
                throw PixivAPIError.apiError(statusCode: 429, message: msg)
            }

            // Handle Pixiv expired OAuth token (HTTP 400 with "OAuth" in raw error.message, or HTTP 401)
            if requiresAuth && !didRefreshToken && (resp.statusCode == 400 || resp.statusCode == 401) {
                if resp.statusCode == 401 || Self.isOAuthExpiredError(data: resp.data) {
                    let currentAccount = await auth.activeAccount()
                    guard let originUserId, let currentAccount, currentAccount.userId == originUserId else {
                        throw CancellationError()
                    }
                    didRefreshToken = true
                    _ = try await auth.refreshActiveAccountIfNeeded(failedAccessToken: usedToken)
                    let postRefreshAccount = await auth.activeAccount()
                    guard let postRefreshAccount, postRefreshAccount.userId == originUserId else {
                        throw CancellationError()
                    }
                    continue
                }
            }

            let msg = Self.extractPixivErrorMessage(
                from: resp.data,
                statusCode: resp.statusCode,
                headers: resp.headers,
                networkMode: settings.networkMode
            )
            throw PixivAPIError.apiError(statusCode: resp.statusCode, message: msg)
        }
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw PixivAPIError.decodingError("\(error)")
        }
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private static func isOAuthExpiredError(data: Data) -> Bool {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any] {
            if let rawMsg = err["message"] as? String,
               rawMsg.range(of: "OAuth", options: .caseInsensitive) != nil {
                return true
            }
            if let userMsg = err["user_message"] as? String,
               userMsg.range(of: "OAuth", options: .caseInsensitive) != nil {
                return true
            }
            return false
        }
        if let preview = String(data: data.prefix(512), encoding: .utf8),
           preview.range(of: "OAuth", options: .caseInsensitive) != nil {
            return true
        }
        return false
    }

    private static func looksLikeHTMLErrorPage(_ data: Data) -> Bool {
        guard let preview = String(data: data.prefix(512), encoding: .utf8)?.lowercased() else {
            return false
        }
        return preview.contains("<html") || preview.contains("<!doctype")
    }

    private static func extractPixivErrorMessage(
        from data: Data,
        statusCode: Int = 0,
        headers: [String: String] = [:],
        networkMode: NetworkMode? = nil
    ) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any] {
            if let userMsg = err["user_message"] as? String, !userMsg.isEmpty { return userMsg }
            if let msg = err["message"] as? String, !msg.isEmpty { return msg }
        }
        if (statusCode == 403 || (502...504).contains(statusCode)),
           looksLikeHTMLErrorPage(data) {
            let modeLabel: String = {
                guard let networkMode else { return "unknown" }
                return networkMode == .standard ? "standard" : "compat"
            }()
            let serverRaw = headers.first(where: { $0.key.caseInsensitiveCompare("Server") == .orderedSame })?.value
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let serverLabel = serverRaw.isEmpty ? "unknown" : serverRaw
            return "HTTP \(statusCode) (mode: \(modeLabel), server: \(serverLabel))"
        }
        return String(data: data.prefix(200), encoding: .utf8) ?? "Unknown Pixiv API error"
    }

    /// Exact unpadded date format (`YYYY-M-D`) matching `ApiClient.getSearchIllust`.
    private static func unpaddedDate(_ date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 2026)-\(c.month ?? 1)-\(c.day ?? 1)"
    }

    private static func extractDemoIntParam(_ urlString: String?, name: String) -> Int? {
        guard let urlString, let comps = URLComponents(string: urlString),
              let val = comps.queryItems?.first(where: { $0.name == name })?.value else {
            return nil
        }
        return Int(val)
    }
}

// MARK: - PixivAPIClient 3.0 Unified Feed & Artist Discovery APIs

extension PixivAPIClient {
    /// Paginated recommended artists feed powering the 3.0 Home "Artists" horizontal shelf tab.
    public func getUserRecommended(nextURL: String?) async throws -> PixivUserPreviewsResponse {
        if settings.isDemoMode {
            return await demo.userPreviews(onlyFollowing: false)
        }
        let (resp, ctx): (PixivUserPreviewsResponse, IllustFetchContext)
        if let nextURL, !nextURL.isEmpty {
            (resp, ctx) = try await getNextWithContext(nextURL)
        } else {
            (resp, ctx) = try await getJSONWithContext(
                path: "/v1/user/recommended",
                query: ["filter": "for_android"]
            )
        }
        return cacheFetchedUserPreviews(resp, context: ctx)
    }

    // 用户决策：3.0 首页「小说」分类支持「推荐 / 最新」切换，接入 /v1/novel/new。
    public func getNewNovels(nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode {
            return await demo.newNovels()
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(
            path: "/v1/novel/new",
            query: ["filter": "for_android"]
        )
    }

    // 用户决策：3.0 动态流将「好 P 友」融入「好友」档，小说侧同步提供 /v1/novel/mypixiv。
    public func getMyPixivNovels(nextURL: String? = nil) async throws -> PixivNovelListResponse {
        if settings.isDemoMode {
            return await demo.myPixivNovels()
        }
        if let nextURL, !nextURL.isEmpty {
            return try await getNext(nextURL)
        }
        return try await getJSON(
            path: "/v1/novel/mypixiv",
            query: ["filter": "for_android"]
        )
    }
}
