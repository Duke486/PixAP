import Foundation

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
