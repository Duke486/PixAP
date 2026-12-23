import Foundation
import ImageIO
import PixAPCore
import UIKit

/// Pure-Swift strongly-typed data and action service backed directly by `PixAPRuntime.shared`.
final class NativeCoreService: Sendable {
    static let shared = NativeCoreService()

    var runtime: PixAPRuntime { PixAPRuntime.shared }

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
            let activeWindowBounds = scene?.windows.first(where: {
                $0.windowLevel == .normal && $0.isKeyWindow && $0.bounds.width > 1 && $0.bounds.height > 1
            })?.bounds
                ?? scene?.windows.first(where: {
                    $0.windowLevel == .normal && $0.bounds.width > 1 && $0.bounds.height > 1
                })?.bounds
                ?? scene?.windows.first(where: { $0.bounds.width > 1 && $0.bounds.height > 1 })?.bounds
            let effectiveBounds = scene?.effectiveGeometry.coordinateSpace.bounds
            let bounds = activeWindowBounds
                ?? ((effectiveBounds?.width ?? 0) > 1 ? effectiveBounds : nil)
                ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
            resolvedSize = bounds.size
        }
        let isLandscape = resolvedSize.width > resolvedSize.height
        let treatAsPad = UIDevice.current.isPadOrMac(for: resolvedSize)
        let cols = s.effectiveColumns(
            isLandscape: isLandscape,
            containerWidth: Double(resolvedSize.width),
            preferPadDefaults: treatAsPad
        )
        return FeedDisplayConfig(
            columns: cols,
            pureImageMode: s.isTopMode,
            showAIBadge: s.feedAIBadge,
            nsfwMode: s.nsfwDisplayMode.rawValue
        )
    }

    func resolveLocalOrRemote(_ ref: String?) -> (path: String?, url: String?) {
        resolveLocalOrRemote(ref, runtime: runtime)
    }

    func resolveLocalOrRemote(_ ref: String?, runtime rt: PixAPRuntime) -> (path: String?, url: String?) {
        guard let ref, !ref.isEmpty else { return (nil, nil) }
        if DemoAssetBundle.extractIndex(from: ref) != nil || ref.hasPrefix("assets/") { return (ref, nil) }
        if ref.hasPrefix("/") { return FileManager.default.fileExists(atPath: ref) ? (ref, nil) : (nil, nil) }
        if let cached = rt.imagePipeline.cachedFileURLIfPresent(for: ref) { return (cached.path, nil) }
        return (nil, ref)
    }

    func cardItem(from ill: PixivIllust, allowAI: Bool = false, forceMuted: Bool? = nil) -> ArtworkCardItem {
        cardItem(from: ill, allowAI: allowAI, forceMuted: forceMuted, runtime: runtime)
    }

    private func cardItem(
        from ill: PixivIllust,
        allowAI: Bool = false,
        forceMuted: Bool? = nil,
        runtime rt: PixAPRuntime
    ) -> ArtworkCardItem {
        let preview = ill.cardPreviewURL(feedPreviewQuality: rt.settings.feedPreviewQuality)
        let (path, url) = resolveLocalOrRemote(preview, runtime: rt)
        let muted = forceMuted ?? ill.isMuted
        let decision = rt.evaluateContentFilter(for: ill, allowAI: allowAI)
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
            totalBookmarks: ill.totalBookmarks,
            isManga: ill.isManga,
            isR18G: ill.isR18G,
            isSpoiler: ill.isSpoiler
        )
    }

    func spotlightItem(from art: PixivSpotlightArticle) -> SpotlightItem {
        spotlightItem(from: art, runtime: runtime)
    }

    private func spotlightItem(from art: PixivSpotlightArticle, runtime rt: PixAPRuntime) -> SpotlightItem {
        let (path, url) = resolveLocalOrRemote(art.thumbnail, runtime: rt)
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
        userPreviewItem(from: preview, runtime: runtime)
    }

    private func userPreviewItem(from preview: PixivUserPreview, runtime rt: PixAPRuntime) -> UserPreviewItem {
        let (avPath, avUrl) = resolveLocalOrRemote(preview.user.profileImageUrls.medium, runtime: rt)
        return UserPreviewItem(
            id: preview.user.id,
            name: preview.user.name,
            account: preview.user.account,
            avatarPath: avPath,
            avatarUrl: avUrl,
            isFollowed: preview.user.isFollowed ?? false,
            illusts: preview.illusts.prefix(3).map { cardItem(from: $0, runtime: rt) }
        )
    }

    func filterMuted(_ illusts: [PixivIllust], allowAI: Bool = false) async -> [PixivIllust] {
        let rt = self.runtime
        return await filterMuted(illusts, allowAI: allowAI, runtime: rt)
    }

    private func filterMuted(
        _ illusts: [PixivIllust],
        allowAI: Bool = false,
        runtime rt: PixAPRuntime
    ) async -> [PixivIllust] {
        await rt.filterMuted(illusts, allowAI: allowAI)
    }

    private func mapFilteredTrendTags(
        _ rawTags: [PixivTrendTag],
        muteSnapshot: MuteFilterSnapshot,
        runtime rt: PixAPRuntime
    ) -> [TrendTagItem] {
        let quality = rt.settings.feedPreviewQuality
        return rawTags.compactMap { t in
            if muteSnapshot.isTagMuted(name: t.tag, translatedName: t.translatedName) {
                return nil
            }
            if let ill = t.illust,
               muteSnapshot.isUserMuted(userId: ill.user.id) || muteSnapshot.isMuted(ill) {
                return nil
            }
            let preview = t.illust?.cardPreviewURL(feedPreviewQuality: quality)
            let (p, u) = resolveLocalOrRemote(preview, runtime: rt)
            return TrendTagItem(tag: t.tag, translatedName: t.translatedName, imagePath: p, imageUrl: u)
        }
    }

    // MARK: - Home / Ranking / Search Landing Direct Typed Fetchers

    func fetchHomeFeed(nextURL: String? = nil) async throws -> HomeFeedSnapshot {
        let rt = self.runtime
        let lang = rt.settings.language
        let cfg = await MainActor.run { self.currentDisplayConfig() }

        if let nextURL, !nextURL.isEmpty {
            let recResp = try await rt.api.getRecommend(nextURL: nextURL)
            let visible = await filterMuted(recResp.illusts, runtime: rt)
            return HomeFeedSnapshot(
                spotlights: [],
                users: [],
                artworks: visible.map { cardItem(from: $0, runtime: rt) },
                nextUrl: recResp.nextUrl,
                config: cfg,
                spotlightTitle: PixAPL10n.text("spotlight", language: lang),
                moreTitle: PixAPL10n.text("more", language: lang),
                recommendTitle: PixAPL10n.text("recommend_for_you", language: lang)
            )
        }

        let requestScope = rt.auth.activeScopeSnapshot
        async let recTask = rt.api.getRecommend(nextURL: nil)
        async let spotTask = try? rt.api.getSpotlightArticles(nextURL: nil)
        async let userTask = try? rt.api.getUserRecommended()
        let recResp = try await recTask
        let spotResp = await spotTask
        let userResp = await userTask

        let visible = await filterMuted(recResp.illusts, runtime: rt)
        let spotlights = (spotResp?.spotlightArticles ?? []).map { spotlightItem(from: $0, runtime: rt) }
        let muteSnap = rt.muteStore.snapshot()
        let users: [RecommendedUserItem] = (userResp?.userPreviews ?? []).compactMap { p in
            if muteSnap.isUserMuted(userId: p.user.id) { return nil }
            let (avP, avU) = resolveLocalOrRemote(p.user.profileImageUrls.medium, runtime: rt)
            return RecommendedUserItem(id: p.user.id, name: p.user.name, avatarPath: avP, avatarUrl: avU)
        }

        // Publish to Tinker Widget asynchronously (live iOS/iPadOS only, bound to pre-request account scope).
        #if !targetEnvironment(macCatalyst)
        if !visible.isEmpty && !rt.isDemoMode && rt === PixAPRuntime.shared && rt.auth.activeScopeSnapshot.matchesActiveSession(requestScope) {
            Task.detached(priority: .utility) { [rt] in
                guard rt === PixAPRuntime.shared else { return }
                await rt.widgetPublisher.publish(sourceType: "recom", illusts: visible, expectedScope: requestScope)
            }
        }
        #endif

        return HomeFeedSnapshot(
            spotlights: spotlights,
            users: users,
            artworks: visible.map { cardItem(from: $0, runtime: rt) },
            nextUrl: recResp.nextUrl,
            config: cfg,
            spotlightTitle: PixAPL10n.text("spotlight", language: lang),
            moreTitle: PixAPL10n.text("more", language: lang),
            recommendTitle: PixAPL10n.text("recommend_for_you", language: lang)
        )
    }

    func fetchRankingFeed(mode: String, date: String?, nextURL: String? = nil) async throws -> RankingPageSnapshot {
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        let allowAI = mode.contains("ai")
        let resp = try await rt.api.getIllustRanking(mode: mode, date: date, nextURL: nextURL)
        let visible = await filterMuted(resp.illusts, allowAI: allowAI, runtime: rt)
        #if !targetEnvironment(macCatalyst)
        if nextURL == nil && mode == "day" && !visible.isEmpty && !rt.isDemoMode && rt === PixAPRuntime.shared {
            Task.detached(priority: .utility) { [rt] in
                guard rt === PixAPRuntime.shared else { return }
                await rt.widgetPublisher.publish(sourceType: "rank", illusts: visible)
            }
        }
        #endif
        return RankingPageSnapshot(
            artworks: visible.map { cardItem(from: $0, allowAI: allowAI, runtime: rt) },
            nextUrl: resp.nextUrl,
            config: cfg
        )
    }

    /// Fetches trending search tags filtered through the active `MuteFilterSnapshot`
    /// (excluding muted tags, muted cover artworks, muted authors, and hidden content categories).
    func fetchSearchTrendTags() async throws -> [TrendTagItem] {
        let rt = self.runtime
        let rawTags = try await rt.api.getIllustTrendTags()
        let muteSnap = await rt.makeMuteFilterSnapshot()
        return mapFilteredTrendTags(rawTags, muteSnapshot: muteSnap, runtime: rt)
    }

    func fetchAutocomplete(query: String) async -> [(tag: String, translatedName: String?)] {
        let rt = self.runtime
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tags = (try? await rt.api.getSearchAutocomplete(word: trimmed)) ?? []
        return tags.map { ($0.name, $0.translatedName) }
    }

    // MARK: - Artwork Detail & Comments

    func fetchUgoiraFrames(illustId: Int, forceRefresh: Bool = false) async -> [UgoiraFrameEntry] {
        let rt = self.runtime
        return await fetchUgoiraFrames(illustId: illustId, forceRefresh: forceRefresh, runtime: rt)
    }

    private func fetchUgoiraFrames(
        illustId: Int,
        forceRefresh: Bool = false,
        runtime rt: PixAPRuntime
    ) async -> [UgoiraFrameEntry] {
        guard illustId > 0 else { return [] }
        guard let frames = try? await rt.ugoira.loadFrames(illustId: illustId, forceRefresh: forceRefresh),
              !frames.isEmpty,
              rt === PixAPRuntime.shared else {
            return []
        }
        return frames.map {
            UgoiraFrameEntry(path: $0.path, url: nil, delayMs: $0.delayMs)
        }
    }

    func fetchArtworkDetail(
        id: Int,
        recordHistory: Bool = true,
        includeUgoiraFrames: Bool = true
    ) async -> ArtworkDetailPayload? {
        let rt = self.runtime
        let requestScope = rt.auth.activeScopeSnapshot
        let capturedBookmarkSeq = rt.historyStore.currentBookmarkMutationSequence()
        guard id > 0,
              let ill = try? await rt.api.getIllustDetail(id: id, preferCache: true, expectedScope: requestScope) else {
            return nil
        }
        if recordHistory && rt === PixAPRuntime.shared && rt.auth.activeScopeSnapshot.matchesActiveSession(requestScope) {
            rt.recordHistory(illust: ill, expectedScope: requestScope, capturedBookmarkSeq: capturedBookmarkSeq)
        }

        let selectedQuality = ill.isManga ? rt.settings.mangaQuality : rt.settings.pictureQuality
        let pageCount = ill.pageCountNormalized()
        let w = max(1, ill.width)
        let h = max(1, ill.height)

        var pages: [ArtworkDetailPayload.PageImage] = []
        pages.reserveCapacity(pageCount)
        for idx in 0..<pageCount {
            let previewUrlStr = ill.detailURL(pageIndex: idx, quality: selectedQuality)
            let originalUrlStr = ill.originalImageURL(at: idx) ?? previewUrlStr
            let lowUrlStr = ill.lowerTierDetailURL(pageIndex: idx, selectedQuality: selectedQuality)

            let (prevP, prevU) = resolveLocalOrRemote(previewUrlStr, runtime: rt)
            let (origP, origU) = resolveLocalOrRemote(originalUrlStr, runtime: rt)
            let (lowP, lowU) = resolveLocalOrRemote(lowUrlStr, runtime: rt)

            pages.append(ArtworkDetailPayload.PageImage(
                lowPreviewPath: lowP,
                lowPreviewUrl: lowU,
                previewPath: prevP,
                previewUrl: prevU,
                canonicalPreviewUrl: previewUrlStr,
                originalPath: origP,
                originalUrl: origU,
                width: w,
                height: h
            ))
        }

        let (avPath, avUrl) = resolveLocalOrRemote(ill.user.profileImageUrls.medium, runtime: rt)
        var ugoiraFrames: [ArtworkDetailPayload.UgoiraFrame]?
        if includeUgoiraFrames, ill.isUgoira {
            let loadedFrames = await fetchUgoiraFrames(illustId: ill.id, runtime: rt)
            if !loadedFrames.isEmpty {
                ugoiraFrames = loadedFrames
            }
        }
        silentlyIndexBookmarkedArtworkTags(workId: ill.id, tags: ill.tags, isBookmarked: ill.isBookmarked, expectedScope: requestScope, runtime: rt)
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
            nsfwMode: rt.settings.nsfwDisplayMode.rawValue,
            zoomIsOriginal: rt.settings.zoomQuality == 1,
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
        let rt = self.runtime
        guard id > 0 else { return RelatedArtworksPage(items: [], nextUrl: nil) }
        var cursor = nextUrl
        var attempts = 0
        while attempts < 3 {
            attempts += 1
            do {
                let resp = try await rt.api.getIllustRelated(id: id, nextURL: cursor)
                let visible = await filterMuted(resp.illusts, allowAI: isAI, runtime: rt)
                cursor = resp.nextUrl
                if !visible.isEmpty || cursor == nil {
                    return RelatedArtworksPage(
                        items: visible.map { cardItem(from: $0, allowAI: isAI, runtime: rt) },
                        nextUrl: cursor
                    )
                }
            } catch {
                return RelatedArtworksPage(items: [], nextUrl: nil, error: error.localizedDescription)
            }
        }
        return RelatedArtworksPage(items: [], nextUrl: nil)
    }

    private func mapComments(_ raw: [PixivComment], runtime rt: PixAPRuntime) -> [CommentDisplayItem] {
        // 评论屏蔽：评论者黑名单 / 旧版单条屏蔽 / 关键词·正则规则，命中整条不显示、不留占位。
        let blockSnap = rt.muteStore.commentBlockSnapshot()
        return raw.compactMap { c in
            if blockSnap.isBlocked(c) { return nil }
            let (avP, avU) = resolveLocalOrRemote(c.user.profileImageUrls.medium, runtime: rt)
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
        let rt = self.runtime
        guard illustId > 0 else {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: 0, error: nil)
        }
        do {
            let resp = isNovel
                ? try await rt.api.getNovelComments(novelId: illustId, nextURL: nextUrl)
                : try await rt.api.getIllustComments(illustId: illustId, nextURL: nextUrl)
            return CommentPageSnapshot(
                items: mapComments(resp.comments, runtime: rt),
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
        let rt = self.runtime
        guard commentId > 0 else {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: 0, error: nil)
        }
        do {
            let resp = isNovel
                ? try await rt.api.getNovelCommentReplies(commentId: commentId, nextURL: nextUrl)
                : try await rt.api.getIllustCommentReplies(commentId: commentId, nextURL: nextUrl)
            return CommentPageSnapshot(
                items: mapComments(resp.comments, runtime: rt),
                nextUrl: resp.nextUrl,
                totalComments: resp.totalComments,
                error: nil
            )
        } catch {
            return CommentPageSnapshot(items: [], nextUrl: nil, totalComments: nil, error: error.localizedDescription)
        }
    }

    func fetchCommentCount(illustId: Int) async -> CommentCountResult? {
        let rt = self.runtime
        guard illustId > 0 else { return nil }
        // Feed list endpoints omit `total_comments`, so a cached `PixivIllust` may lack it.
        // Request fresh `/v1/illust/detail` first to retrieve Pixiv's exact `total_comments`
        // (and hydrate the cache) instead of capping at `/v3/illust/comments`'s 30-item page size.
        if let freshDetail = try? await rt.api.getIllustDetail(id: illustId, preferCache: false),
           let exactTotal = freshDetail.totalComments {
            return CommentCountResult(count: exactTotal, isLowerBound: false)
        }
        guard let resp = try? await rt.api.getIllustComments(illustId: illustId) else {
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
        let rt = self.runtime
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard illustId > 0, (!trimmed.isEmpty || stampId != nil) else {
            return false
        }
        do {
            if isNovel {
                try await rt.api.addNovelComment(
                    novelId: illustId,
                    comment: trimmed,
                    parentCommentId: parentCommentId,
                    stampId: stampId
                )
            } else {
                try await rt.api.postIllustComment(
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

    /// 把评论者加入评论黑名单（评论专用，不影响其作品展示）。
    @discardableResult
    func blockCommentUser(userId: Int, name: String) -> Bool {
        (try? runtime.muteStore.addCommentBlockedUser(userId: userId, name: name)) != nil
    }

    /// 新增评论关键词/正则规则。校验失败返回校验结果，成功返回 nil。
    func addCommentKeywordRule(pattern: String, isRegex: Bool) -> CommentKeywordRuleValidation? {
        do {
            _ = try runtime.muteStore.addCommentKeywordRule(pattern: pattern, isRegex: isRegex)
            return nil
        } catch let error as CommentKeywordRuleError {
            return error.validation
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    // MARK: - Bookmark Detail & Tag Editor

    func fetchIllustBookmarkDetail(id: Int) async -> PixivBookmarkDetail? {
        let rt = self.runtime
        guard id > 0 else { return nil }
        return try? await rt.api.getIllustBookmarkDetail(id: id)
    }

    @discardableResult
    func saveIllustBookmark(
        id: Int,
        restrict: String,
        tags: [String],
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async -> Bool {
        let rt = self.runtime
        guard id > 0 else { return false }
        do {
            try await rt.api.postLikeIllust(
                id: id,
                restrict: restrict,
                tags: tags.isEmpty ? nil : tags,
                expectedScope: expectedScope
            )
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func removeIllustBookmark(
        id: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async -> Bool {
        let rt = self.runtime
        guard id > 0 else { return false }
        do {
            try await rt.api.postUnlikeIllust(id: id, expectedScope: expectedScope); silentlyRemoveBookmarkIndex(workId: id, expectedScope: expectedScope, runtime: rt)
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
        let rt = self.runtime
        guard id > 0 else { return nil }

        async let detailTask = try? rt.api.getUserDetail(userId: id)
        async let worksTask = try? rt.api.getUserIllusts(userId: id, type: workType)
        async let bmTask: PixivIllustsResponse? = includeBookmarks
            ? (try? await rt.api.getUserBookmarks(userId: id, restrict: restrict, tag: bookmarkTag))
            : nil

        guard let detail = await detailTask else { return nil }
        let worksResp = await worksTask
        let bmResp = await bmTask

        let myId = await rt.auth.activeAccount()?.userIdInt
        let storedAccounts = await rt.auth.allAccounts()
        let profileUserIdStr = String(detail.user.id)
        let freshAvatarURL = detail.user.profileImageUrls.medium
        if rt === PixAPRuntime.shared,
           storedAccounts.contains(where: { $0.userId == profileUserIdStr }),
           !freshAvatarURL.isEmpty {
            await rt.auth.updateAccountProfileMetadata(
                userId: profileUserIdStr,
                userImage: freshAvatarURL,
                name: detail.user.name,
                account: detail.user.account
            )
            Task.detached(priority: .utility) { [rt] in
                guard rt === PixAPRuntime.shared else { return }
                await AccountAvatarLoader.syncAvatarFromProfile(
                    userId: profileUserIdStr,
                    imageURL: freshAvatarURL
                )
            }
        }
        let (avP, avU) = resolveLocalOrRemote(freshAvatarURL, runtime: rt)
        let (bgP, bgU) = resolveLocalOrRemote(detail.profile.backgroundImageUrl, runtime: rt)
        let visibleWorks = await filterMuted(worksResp?.illusts ?? [], runtime: rt)
        let bookmarks: [ArtworkCardItem]?
        if includeBookmarks {
            let visibleBm = await filterMuted(bmResp?.illusts ?? [], runtime: rt)
            bookmarks = visibleBm.map { cardItem(from: $0, runtime: rt) }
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
            works: visibleWorks.map { cardItem(from: $0, runtime: rt) },
            worksNextUrl: worksResp?.nextUrl,
            bookmarks: bookmarks,
            bookmarksNextUrl: bmResp?.nextUrl
        )
    }

    func fetchUserWorksPage(userId: Int, workType: String = "illust", nextUrl: String? = nil) async -> RelatedArtworksPage {
        let rt = self.runtime
        guard userId > 0 else {
            return RelatedArtworksPage(items: [], nextUrl: nil, error: nil)
        }
        do {
            let resp = try await rt.api.getUserIllusts(userId: userId, type: workType, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return RelatedArtworksPage(
                items: visible.map { cardItem(from: $0, runtime: rt) },
                nextUrl: resp.nextUrl,
                error: nil
            )
        } catch {
            return RelatedArtworksPage(items: [], nextUrl: nil, error: error.localizedDescription)
        }
    }

    func fetchUserBookmarksPage(
        userId: Int,
        restrict: String = "public",
        tag: String? = nil,
        nextUrl: String? = nil
    ) async -> RelatedArtworksPage {
        let rt = self.runtime
        guard userId > 0 else {
            return RelatedArtworksPage(items: [], nextUrl: nil, error: nil)
        }
        do {
            let resp = try await rt.api.getUserBookmarks(userId: userId, restrict: restrict, tag: tag, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return RelatedArtworksPage(
                items: visible.map { cardItem(from: $0, runtime: rt) },
                nextUrl: resp.nextUrl,
                error: nil
            )
        } catch {
            return RelatedArtworksPage(items: [], nextUrl: nil, error: error.localizedDescription)
        }
    }

    func fetchUserBookmarkTags(userId: Int, restrict: String = "public") async -> [PixivBookmarkTag] {
        let rt = self.runtime
        guard userId > 0 else { return [] }
        return (try? await rt.api.getUserBookmarkTags(userId: userId, restrict: restrict)) ?? []
    }

    func fetchUserFollowingPage(userId: Int, restrict: String = "public", nextUrl: String? = nil) async -> UserSearchSnapshot {
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        guard userId > 0 else {
            return UserSearchSnapshot(users: [], nextUrl: nil, config: cfg, error: nil)
        }
        do {
            let resp = try await rt.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: nextUrl)
            let muteSnap = rt.muteStore.snapshot()
            let visible = resp.userPreviews.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
            return UserSearchSnapshot(
                users: visible.map { userPreviewItem(from: $0, runtime: rt) },
                nextUrl: resp.nextUrl,
                config: cfg,
                error: nil
            )
        } catch {
            return UserSearchSnapshot(users: [], nextUrl: nil, config: cfg, error: error.localizedDescription)
        }
    }

    func fetchRelatedUsers(userId: Int, nextURL: String? = nil) async -> UserSearchSnapshot {
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        guard userId > 0 else {
            return UserSearchSnapshot(users: [], nextUrl: nil, config: cfg, error: nil)
        }
        do {
            let resp = try await rt.api.getRelatedUsers(seedUserId: userId, nextURL: nextURL)
            let muteSnap = rt.muteStore.snapshot()
            let visible = resp.userPreviews.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
            return UserSearchSnapshot(
                users: visible.map { userPreviewItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        return await PixivisionClient.fetchArticle(urlString: url, settings: rt.settings, demo: rt.demo)
    }

    func fetchSpotlightList(nextUrl: String? = nil) async -> SpotlightListSnapshot? {
        let rt = self.runtime
        guard let resp = try? await rt.api.getSpotlightArticles(nextURL: nextUrl) else { return nil }
        return SpotlightListSnapshot(
            articles: resp.spotlightArticles.map { spotlightItem(from: $0, runtime: rt) },
            nextUrl: resp.nextUrl
        )
    }

    // MARK: - History

    @discardableResult
    func deleteHistoryItem(illustId: Int) -> Bool {
        do {
            try runtime.historyStore.delete(illustId: illustId); removeMangaContinueReading(illustId: illustId)
            return true
        } catch {
            return false
        }
    }

    func clearHistory() throws {
        try runtime.historyStore.deleteAll(); clearMangaContinueReading()
    }

    // MARK: - Reverse Image Search (SauceNAO / Ascii2D / Trace.moe)

    func searchReverseImage(imagePath: String, engine: ReverseSearchEngine) async -> ReverseSearchSnapshot {
        let rt = self.runtime
        guard !imagePath.isEmpty else {
            return ReverseSearchSnapshot(engine: engine, results: [], error: "无效的图片路径")
        }
        let fileURL = URL(fileURLWithPath: imagePath)
        let jpegData: Data? = await Task.detached(priority: .userInitiated) {
            Self.prepareNormalizedJPEG(at: fileURL, maxPixelSize: 1280, compressionQuality: 0.88)
                ?? (try? Data(contentsOf: fileURL))
        }.value
        guard let jpegData else {
            return ReverseSearchSnapshot(engine: engine, results: [], error: "无法读取图片文件")
        }

        do {
            let apiKey = rt.settings.sauceNaoApiKey
            let matches = try await SauceNaoClient.searchReverseImage(
                jpegData: jpegData,
                engine: engine,
                apiKey: apiKey.isEmpty ? nil : apiKey,
                apiClient: rt.api,
                isDemoMode: rt.isDemoMode
            )
            let results: [ReverseSearchEntry] = matches.map { item in
                if let ill = item.illust {
                    let card = cardItem(from: ill, runtime: rt)
                    let resolvedThumb: (path: String?, url: String?)
                    if card.imagePath != nil || (card.imageUrl?.isEmpty == false) {
                        resolvedThumb = (card.imagePath, card.imageUrl)
                    } else {
                        resolvedThumb = resolveLocalOrRemote(item.thumbnailURL, runtime: rt)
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

                let (thumbPath, thumbUrl) = resolveLocalOrRemote(item.thumbnailURL, runtime: rt)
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

    @discardableResult
    func setArtworkBookmarked(
        id: Int,
        bookmarked: Bool,
        isPrivate: Bool? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async -> Bool {
        let rt = self.runtime
        let effectiveScope = expectedScope ?? rt.auth.activeScopeSnapshot
        guard id > 0, rt.auth.activeScopeSnapshot.matchesActiveSession(effectiveScope), await rt.auth.isLoggedIn() else { return false }
        do {
            _ = try await rt.setBookmarked(illustId: id, bookmarked: bookmarked, forcePrivate: isPrivate, expectedScope: effectiveScope)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func toggleArtworkBookmark(
        id: Int,
        currentlyBookmarked: Bool?,
        forcePrivate: Bool? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async -> Bool? {
        let rt = self.runtime
        let effectiveScope = expectedScope ?? rt.auth.activeScopeSnapshot
        guard id > 0, rt.auth.activeScopeSnapshot.matchesActiveSession(effectiveScope), await rt.auth.isLoggedIn() else { return nil }
        do {
            let confirmed = try await rt.toggleBookmark(illustId: id, currentlyBookmarked: currentlyBookmarked, forcePrivate: forcePrivate, expectedScope: effectiveScope); await silentlySyncBookmarkTagIndexAfterToggle(workId: id, bookmarked: confirmed, expectedScope: effectiveScope, runtime: rt); return confirmed
        } catch {
            return nil
        }
    }

    func bookmarkArtwork(id: Int, isPrivate: Bool = false) async {
        _ = await toggleArtworkBookmark(
            id: id,
            currentlyBookmarked: nil,
            forcePrivate: isPrivate ? true : nil
        )
    }

    func saveArtwork(id: Int, page: Int = 0) async {
        let rt = self.runtime
        let lang = rt.settings.language
        do {
            let outcome = try await rt.saveArtwork(illustId: id, pageIndex: page, forceRetry: false)
            guard rt === PixAPRuntime.shared else { return }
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
        let rt = self.runtime
        let lang = rt.settings.language
        do {
            let count = try await rt.saveAllPages(illustId: id)
            guard rt === PixAPRuntime.shared else { return }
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
        let rt = self.runtime
        let lang = rt.settings.language
        await MainActor.run { NativeHUD.showInfo(PixAPL10n.text("ugoira_encoding_gif", language: lang)) }
        do {
            let description = await buildUgoiraMetadataDescription(id: id, runtime: rt)
            let useFinder = await MainActor.run { MacFinderSaveManager.shared.hasConfiguredFolder }
            if useFinder {
                let gifURL = try await rt.ugoira.renderGIFFile(illustId: id, description: description)
                defer { try? FileManager.default.removeItem(at: gifURL) }
                if !rt.isDemoMode && rt === PixAPRuntime.shared {
                    let data = try Data(contentsOf: gifURL)
                    try MacFinderSaveManager.writeToBookmarkedFolder(data: data, relativeFileName: "\(id).gif")
                }
                await MainActor.run { NativeHUD.showSuccess(PixAPL10n.text("ugoira_gif_saved_finder", language: lang)) }
            } else {
                let gifURL = try await rt.ugoira.exportGIFToPhotos(illustId: id, description: description)
                try? FileManager.default.removeItem(at: gifURL)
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

    @discardableResult
    func followAuthorWithResult(id: Int, follow: Bool, isPrivate: Bool = false) async -> Bool {
        let rt = self.runtime
        guard id > 0, await rt.auth.isLoggedIn() else { return false }
        do {
            if follow {
                try await rt.api.postFollowUser(userId: id, restrict: isPrivate ? "private" : "public")
            } else {
                try await rt.api.postUnfollowUser(userId: id)
            }
            return true
        } catch {
            return false
        }
    }

    func followAuthor(userId: Int, follow: Bool, isPrivate: Bool = false) async {
        _ = await followAuthorWithResult(id: userId, follow: follow, isPrivate: isPrivate)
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
        let rt = self.runtime
        await rt.muteWork(illustId: id)
    }

    func muteAuthor(id: Int) async {
        let rt = self.runtime
        await rt.muteAuthor(userId: id)
    }

    // MARK: - Search

    func fetchSearchFilterInit() async -> SearchFilterInitSnapshot {
        let rt = self.runtime
        let prefs = rt.settings.searchFilterPreferences
        let isPremium = await rt.auth.activeAccount()?.isPremiumBool ?? false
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
        let rt = self.runtime
        if rememberSelection {
            rt.settings.searchFilterPreferences = SearchFilterPreferences(
                rememberSelection: true,
                sort: sort,
                searchTarget: searchTarget,
                ugoiraFilter: ugoiraFilter,
                searchAIType: searchAIType
            )
        } else {
            rt.settings.searchFilterPreferences = SearchFilterPreferences(rememberSelection: false)
        }
    }

    func searchIllusts(_ request: IllustSearchRequest) async -> IllustSearchSnapshot {
        let rt = self.runtime
        if request.persistPreferences {
            if request.rememberSelection {
                rt.settings.searchFilterPreferences = SearchFilterPreferences(
                    rememberSelection: true,
                    sort: request.sort,
                    searchTarget: request.searchTarget,
                    ugoiraFilter: request.ugoiraFilter,
                    searchAIType: request.searchAIType
                )
            } else {
                rt.settings.searchFilterPreferences = SearchFilterPreferences(rememberSelection: false)
            }
        }

        let isPremium = await rt.auth.activeAccount()?.isPremiumBool ?? false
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
                    resp = try await rt.api.searchIllusts(SearchIllustQuery(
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
                var list = await filterMuted(resp.illusts, allowAI: true, runtime: rt)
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
                artworks: collected.map { cardItem(from: $0, allowAI: true, runtime: rt) },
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
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await rt.api.searchUsers(word: word, nextURL: nextUrl)
            let muteSnap = rt.muteStore.snapshot()
            let visible = resp.userPreviews.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
            return UserSearchSnapshot(
                users: visible.map { userPreviewItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        guard let account = await rt.auth.activeAccount(), let userId = account.userIdInt else {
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
                let resp = try await rt.api.getUserBookmarks(userId: userId, restrict: restrict, tag: tag, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts, runtime: rt)
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: visible.map { cardItem(from: $0, runtime: rt) },
                    users: [],
                    series: [],
                    nextUrl: resp.nextUrl,
                    config: cfg,
                    error: nil
                )

            case .activity:
                let requestScope = rt.auth.activeScopeSnapshot
                let resp = try await rt.api.getFollowIllusts(restrict: restrict, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts, runtime: rt)
                #if !targetEnvironment(macCatalyst)
                if nextUrl == nil && !visible.isEmpty && !rt.isDemoMode && rt === PixAPRuntime.shared && rt.auth.activeScopeSnapshot.matchesActiveSession(requestScope) {
                    Task.detached(priority: .utility) { [rt] in
                        guard rt === PixAPRuntime.shared else { return }
                        await rt.widgetPublisher.publish(sourceType: "follow_illust", illusts: visible, expectedScope: requestScope)
                    }
                }
                #endif
                return QuickViewSnapshot(loggedIn: true, artworks: visible.map { cardItem(from: $0, runtime: rt) }, users: [], series: [], nextUrl: resp.nextUrl, config: cfg, error: nil)

            case .watchlist:
                let resp = try await rt.api.getWatchlistManga(nextURL: nextUrl)
                let seriesList: [WatchlistSeriesItem] = resp.series.map { s in
                    let (covP, covU) = resolveLocalOrRemote(s.url, runtime: rt)
                    let (avP, avU) = resolveLocalOrRemote(s.user.profileImageUrls.medium, runtime: rt)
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
                let resp = try await rt.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: nextUrl)
                let muteSnap = rt.muteStore.snapshot()
                let visible = resp.userPreviews.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
                return QuickViewSnapshot(
                    loggedIn: true,
                    artworks: [],
                    users: visible.map { userPreviewItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        guard let uid = await rt.auth.activeAccount()?.userIdInt else {
            return []
        }
        return (try? await rt.api.getUserBookmarkTags(userId: uid, restrict: restrict)) ?? []
    }

    func fetchSeriesIllusts(seriesId: Int, nextUrl: String? = nil) async -> SeriesIllustsSnapshot {
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await rt.api.getIllustSeries(seriesId: seriesId, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return SeriesIllustsSnapshot(
                title: resp.illustSeriesDetail.title,
                caption: resp.illustSeriesDetail.caption,
                watchlistAdded: resp.illustSeriesDetail.watchlistAdded,
                authorId: resp.illustSeriesDetail.user.id,
                authorName: resp.illustSeriesDetail.user.name,
                artworks: visible.map { cardItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        do {
            try await rt.api.toggleWatchlistManga(seriesId: seriesId, add: add)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Auth & OOBE

    func setLanguage(index: Int) {
        runtime.settings.languageNum = index
        PixAPNavigationBus.postRefreshShellAppearance()
    }

    func setNetworkMode(_ mode: NetworkMode) async {
        let rt = self.runtime
        rt.settings.networkMode = mode
        rt.settings.oauthNetworkMode = mode
        await rt.network.invalidateConnections()
    }

    func setBrowsingStatsEnabled(_ enabled: Bool) {
        runtime.settings.browsingStatsEnabled = enabled
    }

    func completeOOBESteps(_ steps: [OOBEStep]) {
        runtime.settings.markOOBEStepsCompleted(steps)
    }

    func generateLoginURL(create: Bool) async -> String {
        let rt = self.runtime
        return await rt.auth.generateLoginURL(create: create)
    }

    func completeOAuth(callbackURL: String) async -> AuthOutcome {
        let rt = self.runtime
        do {
            // `AuthSessionManager.saveAuthenticatedAccount` already posts `.pixapAccountDidChange` once;
            // do not post a duplicate notification here to avoid double login refresh storms.
            let rec = try await rt.auth.completeOAuth(callbackURLString: callbackURL)
            return AuthOutcome(ok: true, userId: rec.userId, name: rec.name, error: nil)
        } catch {
            return AuthOutcome(ok: false, userId: nil, name: nil, error: error.localizedDescription)
        }
    }

    func loginWithRefreshToken(_ token: String) async -> AuthOutcome {
        let rt = self.runtime
        do {
            // `AuthSessionManager.saveAuthenticatedAccount` already posts `.pixapAccountDidChange` once.
            let rec = try await rt.auth.loginWithRefreshToken(token)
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
        let rt = self.runtime
        return await rt.downloads.jobs(status: status, asc: asc)
    }

    @discardableResult
    func retryDownloadJob(id: Int?, url: String?) async -> Bool {
        let rt = self.runtime
        return await rt.downloads.retry(id: id, url: url)
    }

    func retryFailedDownloadJobs() async {
        let rt = self.runtime
        await rt.downloads.retryAllFailed()
    }

    @discardableResult
    func deleteDownloadJob(id: Int) async -> Bool {
        let rt = self.runtime
        return await rt.downloads.delete(id: id)
    }

    func clearDownloadJobs(onlyCompleted: Bool) async {
        let rt = self.runtime
        await rt.downloads.clear(onlyCompleted: onlyCompleted)
    }

    func fetchBoardNotices(refresh: Bool = false) async -> (failed: Bool, items: [BoardNotice]) {
        let rt = self.runtime
        return await rt.board.fetchNotices(forceRefresh: refresh)
    }

    func fetchRecommendedManga(nextUrl: String? = nil) async -> RecommendedMangaSnapshot {
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await rt.api.getMangaRecommend(nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await rt.api.getNewIllusts(contentType: contentType, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let resp = try await rt.api.getMyPixivIllusts(nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, runtime: rt)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0, runtime: rt) },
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
        let rt = self.runtime
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        do {
            let allowAI = mode.contains("ai")
            let resp = try await rt.api.getIllustRanking(mode: mode, date: date, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts, allowAI: allowAI, runtime: rt)
            return RecommendedMangaSnapshot(
                artworks: visible.map { cardItem(from: $0, allowAI: allowAI, runtime: rt) },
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
        let rt = self.runtime
        let lang = rt.settings.language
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
                do {
                    guard rt === PixAPRuntime.shared else { return }
                    _ = try await rt.saveArtwork(illustId: illustId, pageIndex: page, forceRetry: true)
                    await MainActor.run { NativeHUD.showSuccess(PixAPL10n.text("download_readded_to_queue", language: lang)) }
                } catch {
                    await MainActor.run { NativeHUD.showError(error.localizedDescription) }
                }
            }
        })
        alert.addAction(UIAlertAction(title: PixAPL10n.text("cancel", language: lang), style: .cancel))
        presenter.present(alert, animated: true)
    }

    static func prepareNormalizedJPEG(at url: URL, maxPixelSize: Int = 1280, compressionQuality: CGFloat = 0.88) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        // If the input file is already an upright JPEG within dimension bounds (<= 1280px),
        // read its raw bytes directly to avoid destructive second lossy JPEG re-encoding.
        if let uti = CGImageSourceGetType(source) as String?,
           uti == "public.jpeg",
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
                ?? (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
                ?? (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let topOrient = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
                ?? (props[kCGImagePropertyOrientation] as? Int)
            let tiffOrient = ((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)?.intValue
            let orient = topOrient ?? tiffOrient ?? 1
            if w > 0, h > 0, max(w, h) <= maxPixelSize, orient == 1,
               let raw = try? Data(contentsOf: url), !raw.isEmpty, raw.count <= 4_000_000 {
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
