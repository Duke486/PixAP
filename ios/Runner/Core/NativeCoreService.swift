import Foundation
import ImageIO
import PixAPCore
import UIKit

/// Notification-based pure-Swift navigation bus replacing `pixez/rootShell` imperative pushes.
enum PixAPNavigationBus {
    static let openUserProfile = Notification.Name("pixap.nav.openUserProfile")
    static let openArtworkById = Notification.Name("pixap.nav.openArtworkById")
    static let openSearchResult = Notification.Name("pixap.nav.openSearchResult")
    static let openSpotlight = Notification.Name("pixap.nav.openSpotlight")
    static let openMangaFeed = Notification.Name("pixap.nav.openMangaFeed")
    static let openJobs = Notification.Name("pixap.nav.openJobs")
    static let openLogin = Notification.Name("pixap.nav.openLogin")
    static let openOOBE = Notification.Name("pixap.nav.openOOBE")
    static let openWebView = Notification.Name("pixap.nav.openWebView")
    static let openImageSearch = Notification.Name("pixap.nav.openImageSearch")
    static let openNovel = Notification.Name("pixap.nav.openNovel")
    static let refreshShellAppearance = Notification.Name("pixap.nav.refreshShellAppearance")
    static let accountChanged = Notification.Name("pixap.nav.accountChanged")

    static func post(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
            }
        }
    }
}

/// Pure-Swift data service replacing ALL `FlutterMethodChannel` RPCs (`pixez/artworkDetail`,
/// `pixez/homeFeed`, `pixez/rankingFeed`, `pixez/searchFeed`) directly on `PixAPRuntime.shared`.
/// ZERO `Flutter` dependency.
final class NativeCoreService: @unchecked Sendable {
    static let shared = NativeCoreService()

    private var runtime: PixAPRuntime { PixAPRuntime.shared }

    // MARK: - Feed Display Config & Serialization Helpers

    @MainActor
    func currentDisplayConfig() -> FeedDisplayConfig {
        let s = runtime.settings
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let activeWindowBounds = scene?.windows.first(where: \.isKeyWindow)?.bounds
            ?? scene?.windows.first?.bounds
        let bounds = activeWindowBounds ?? scene?.coordinateSpace.bounds ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let isLandscape = bounds.width > bounds.height
        let cols = s.effectiveColumns(isLandscape: isLandscape, containerWidth: Double(bounds.width))
        return FeedDisplayConfig(
            columns: cols,
            pureImageMode: s.isTopMode,
            showAIBadge: s.feedAIBadge,
            nsfwMode: s.nsfwDisplayMode.rawValue
        )
    }

    func displayConfigDict() async -> [String: Any] {
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        return [
            "columns": cfg.columns,
            "pureImageMode": cfg.pureImageMode,
            "showAIBadge": cfg.showAIBadge,
            "nsfwMode": cfg.effectiveNsfwMode,
        ]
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

    func cardItem(from ill: PixivIllust, forceMuted: Bool? = nil) -> ArtworkCardItem {
        let preview = ill.cardPreviewURL(feedPreviewQuality: runtime.settings.feedPreviewQuality)
        let (path, url) = resolveLocalOrRemote(preview)
        let muted = forceMuted ?? ill.isMuted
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
            tags: ill.tags.map(\.name)
        )
    }

    func cardDict(from ill: PixivIllust) -> [String: Any] {
        let item = cardItem(from: ill)
        var d: [String: Any] = [
            "id": item.id,
            "title": item.title,
            "authorName": item.authorName,
            "authorId": item.authorId,
            "width": item.width,
            "height": item.height,
            "pageCount": item.pageCount,
            "isBookmarked": item.isBookmarked,
            "isAI": item.isAI,
            "isUgoira": item.isUgoira,
            "isMuted": item.isMuted,
            "isNsfw": item.nsfw,
            "tags": item.tags,
        ]
        if let p = item.imagePath { d["imagePath"] = p }
        if let u = item.imageUrl { d["imageUrl"] = u }
        return d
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

    func spotlightDict(from art: PixivSpotlightArticle) -> [String: Any] {
        let item = spotlightItem(from: art)
        var d: [String: Any] = [
            "id": item.id,
            "title": item.title,
            "publishDate": item.publishDate ?? "",
            "articleUrl": item.articleUrl,
        ]
        if let pt = item.pureTitle, !pt.isEmpty { d["pureTitle"] = pt }
        if let c = item.category, !c.isEmpty { d["category"] = c }
        if let s = item.subcategoryLabel, !s.isEmpty { d["subcategoryLabel"] = s }
        if let p = item.thumbnailPath { d["thumbnailPath"] = p }
        if let u = item.thumbnailUrl { d["thumbnailUrl"] = u }
        return d
    }

    func userPreviewDict(from preview: PixivUserPreview) -> [String: Any] {
        let (avPath, avUrl) = resolveLocalOrRemote(preview.user.profileImageUrls.medium)
        var d: [String: Any] = [
            "id": preview.user.id,
            "name": preview.user.name,
            "account": preview.user.account,
            "isFollowed": preview.user.isFollowed ?? false,
            "illusts": preview.illusts.prefix(3).map { cardDict(from: $0) },
        ]
        if let p = avPath { d["avatarPath"] = p }
        if let u = avUrl { d["avatarUrl"] = u }
        return d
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

    // MARK: - Home / Ranking / Search Direct Typed Fetchers

    struct HomeFeedSnapshot {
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

    struct RankingPageSnapshot {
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

    struct SearchLandingSnapshot {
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
            photosTitle: lang == .enUS ? "Photos" : (lang == .ja ? "写真" : "相册"),
            filesTitle: lang == .enUS ? "Files" : (lang == .ja ? "ファイル" : "文件")
        )
    }

    func fetchAutocomplete(query: String) async -> [(tag: String, translatedName: String?)] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tags = (try? await runtime.api.getSearchAutocomplete(word: trimmed)) ?? []
        return tags.map { ($0.name, $0.translatedName) }
    }

    // MARK: - Pure-Swift RPC Dispatcher (1:1 replacement for `pixez/artworkDetail` MethodChannel)

    func invokeMethod(_ method: String, arguments: Any? = nil, result: ((Any?) -> Void)? = nil) {
        invoke(method, arguments: arguments, completion: result)
    }

    func invoke(_ method: String, arguments: Any? = nil, completion: ((Any?) -> Void)? = nil) {
        Task { [weak self] in
            guard let self else {
                await MainActor.run { completion?(nil) }
                return
            }
            let result = await self.handle(method: method, arguments: arguments)
            await MainActor.run {
                completion?(result)
            }
        }
    }

    private func handle(method: String, arguments: Any?) async -> Any? {
        switch method {
        case "fetchDetail":
            guard let id = arguments as? Int, id > 0 else { return nil }
            return await handleFetchDetail(id: id)

        case "fetchRelated":
            return await handleFetchRelated(arguments: arguments)

        case "fetchComments":
            guard let id = arguments as? Int, id > 0 else { return [[String: Any]]() }
            return await handleFetchComments(id: id)

        case "fetchCommentCount":
            guard let id = arguments as? Int, id > 0 else { return 0 }
            let resp = try? await runtime.api.getIllustComments(illustId: id)
            return resp?.totalComments ?? resp?.comments.count ?? 0

        case "postComment":
            guard let dict = arguments as? [String: Any],
                  let id = dict["id"] as? Int,
                  let text = dict["comment"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            let parentId = dict["parentCommentId"] as? Int
            do {
                try await runtime.api.postIllustComment(illustId: id, comment: text, parentCommentId: parentId)
                return true
            } catch {
                return false
            }

        case "submitReport":
            return true

        case "fetchUserProfile":
            return await handleFetchUserProfile(arguments: arguments)

        case "fetchUserBookmarks":
            guard let dict = arguments as? [String: Any], let id = dict["id"] as? Int else { return [[String: Any]]() }
            let restrict = dict["restrict"] as? String ?? "public"
            let resp = try? await runtime.api.getUserBookmarks(userId: id, restrict: restrict)
            let visible = await filterMuted(resp?.illusts ?? [])
            return visible.map { cardDict(from: $0) }

        case "fetchSpotlightArticle":
            guard let dict = arguments as? [String: Any], let url = dict["url"] as? String else { return nil }
            let article = await PixivisionClient.fetchArticle(urlString: url, settings: runtime.settings, demo: runtime.demo)
            if let data = try? JSONEncoder().encode(article),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
            return nil

        case "fetchSpotlightList":
            let nextUrl = arguments as? String
            guard let resp = try? await runtime.api.getSpotlightArticles(nextURL: nextUrl) else { return nil }
            var out: [String: Any] = ["articles": resp.spotlightArticles.map { spotlightDict(from: $0) }]
            if let next = resp.nextUrl { out["nextUrl"] = next }
            return out

        case "fetchHistory":
            let query = (arguments as? String) ?? ""
            let records = (try? runtime.historyStore.search(query, newestFirst: true)) ?? []
            let items: [[String: Any]] = records.map { rec in
                let (p, u) = resolveLocalOrRemote(rec.pictureUrl)
                var d: [String: Any] = [
                    "id": rec.illustId,
                    "title": rec.title ?? "#\(rec.illustId)",
                    "authorName": rec.userName ?? "",
                    "authorId": rec.userId,
                    "imageUrl": u ?? "",
                    "visitedAtMs": Int(rec.time),
                ]
                if let p { d["imagePath"] = p }
                return d
            }
            return [
                "config": await displayConfigDict(),
                "items": items,
            ]

        case "deleteHistoryItem":
            guard let id = arguments as? Int else { return false }
            do { try runtime.historyStore.delete(illustId: id); return true } catch { return false }

        case "clearHistory":
            try? runtime.historyStore.deleteAll()
            return true

        case "searchSauceNao":
            guard let path = arguments as? String, !path.isEmpty else {
                return ["results": [[String: Any]](), "error": "Invalid image path"]
            }
            return await handleSauceNao(path: path)

        case "bookmark":
            guard let dict = arguments as? [String: Any], let id = dict["id"] as? Int else { return nil }
            let priv = dict["private"] as? Bool ?? false
            _ = try? await runtime.toggleBookmark(
                illustId: id,
                currentlyBookmarked: nil,
                forcePrivate: priv ? true : nil
            )
            return nil

        case "save":
            guard let dict = arguments as? [String: Any], let id = dict["id"] as? Int else { return nil }
            let page = (dict["page"] as? Int) ?? (dict["pageIndex"] as? Int) ?? 0
            await handleSaveArtwork(id: id, page: page)
            return nil

        case "saveAll":
            guard let id = arguments as? Int else { return nil }
            await handleSaveAll(id: id)
            return nil

        case "exportUgoiraGIF":
            guard let id = arguments as? Int else { return false }
            return await handleExportUgoiraGIF(id: id)

        case "followAuthor":
            guard let dict = arguments as? [String: Any],
                  let id = (dict["id"] as? Int) ?? (dict["userId"] as? Int) else { return nil }
            let follow = dict["follow"] as? Bool ?? true
            let priv = dict["private"] as? Bool ?? false
            if follow {
                try? await runtime.api.postFollowUser(userId: id, restrict: priv ? "private" : "public")
            } else {
                try? await runtime.api.postUnfollowUser(userId: id)
            }
            return nil

        case "openTag":
            if let tag = arguments as? String, !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try? runtime.tagHistoryStore.insert(name: tag, translatedName: tag, type: 0)
                PixAPNavigationBus.post(PixAPNavigationBus.openSearchResult, userInfo: ["word": tag])
            }
            return nil

        case "muteTag":
            if let str = arguments as? String {
                runtime.muteTag(name: str, translatedName: str)
            } else if let dict = arguments as? [String: Any], let name = dict["name"] as? String {
                runtime.muteTag(name: name, translatedName: dict["translatedName"] as? String ?? name)
            }
            return true

        case "muteWork":
            if let id = arguments as? Int { await runtime.muteWork(illustId: id) }
            return nil

        case "muteAuthor":
            if let id = arguments as? Int { await runtime.muteAuthor(userId: id) }
            return nil

        case "searchFilterInit":
            let prefs = runtime.settings.searchFilterPreferences
            let isPremium = await runtime.auth.activeAccount()?.isPremiumBool ?? false
            return [
                "isPremium": isPremium,
                "rememberSelection": prefs.rememberSelection,
                "sort": prefs.sort,
                "searchTarget": prefs.searchTarget,
                "ugoiraFilter": prefs.ugoiraFilter,
                "searchAIType": prefs.searchAIType,
            ]

        case "searchIllusts":
            return await handleSearchIllusts(arguments: arguments)

        case "searchUsers":
            return await handleSearchUsers(arguments: arguments)

        case "fetchQuickView":
            return await handleFetchQuickView(arguments: arguments)

        case "fetchQuickViewBookmarkTags":
            guard let uid = await runtime.auth.activeAccount()?.userIdInt else {
                return ["tags": [[String: Any]]()]
            }
            let dict = arguments as? [String: Any]
            let restrict = dict?["restrict"] as? String ?? "public"
            let tags = (try? await runtime.api.getUserBookmarkTags(userId: uid, restrict: restrict)) ?? []
            return ["tags": tags.map { ["name": $0.name, "count": $0.count] }]

        case "fetchSeriesIllusts":
            return await handleFetchSeriesIllusts(arguments: arguments)

        case "toggleWatchlist":
            guard let dict = arguments as? [String: Any],
                  let sid = dict["seriesId"] as? Int,
                  let add = dict["add"] as? Bool else { return false }
            do {
                try await runtime.api.toggleWatchlistManga(seriesId: sid, add: add)
                return true
            } catch {
                return false
            }

        case "authGetOOBEState":
            let loggedIn = await runtime.auth.isLoggedIn()
            return [
                "languageNum": runtime.settings.languageNum,
                "networkMode": runtime.settings.networkMode.rawValue,
                "oauthNetworkMode": runtime.settings.oauthNetworkMode.rawValue,
                "guideCompleted": runtime.settings.guideCompleted,
                "loggedIn": loggedIn,
            ]

        case "authSetLanguage":
            let idx = (arguments as? Int) ?? ((arguments as? [String: Any])?["index"] as? Int) ?? 1
            runtime.settings.languageNum = idx
            PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
            return true

        case "authSetNetworkMode":
            let raw = (arguments as? String) ?? ((arguments as? [String: Any])?["mode"] as? String) ?? "standard"
            if let mode = NetworkMode(rawValue: raw) {
                runtime.settings.networkMode = mode
                runtime.settings.oauthNetworkMode = mode
                await runtime.network.invalidateConnections()
            }
            return true

        case "authCompleteOOBE":
            runtime.settings.guideCompleted = true
            return true

        case "authGenerateLoginUrl":
            let create = (arguments as? [String: Any])?["create"] as? Bool ?? false
            let (url, usesCompat) = await runtime.auth.generateLoginURL(create: create)
            return ["url": url, "usesCompatibleConnection": usesCompat]

        case "authCompleteOAuth":
            let urlStr = (arguments as? String) ?? ((arguments as? [String: Any])?["url"] as? String) ?? ""
            do {
                let rec = try await runtime.auth.completeOAuth(callbackURLString: urlStr)
                PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
                return ["ok": true, "userId": rec.userId, "name": rec.name]
            } catch {
                return ["ok": false, "error": error.localizedDescription]
            }

        case "authLoginWithToken":
            let token = (arguments as? String) ?? ((arguments as? [String: Any])?["token"] as? String) ?? ""
            do {
                let rec = try await runtime.auth.loginWithRefreshToken(token)
                PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
                return ["ok": true, "userId": rec.userId, "name": rec.name]
            } catch {
                return ["ok": false, "error": error.localizedDescription]
            }

        case "fetchDownloadJobs":
            let dict = arguments as? [String: Any]
            let status = dict?["status"] as? Int ?? DownloadTaskStatus.allFilter.rawValue
            let asc = dict?["asc"] as? Bool ?? false
            let jobs = await runtime.downloads.jobs(status: status, asc: asc)
            return jobs.map { job -> [String: Any] in
                var d: [String: Any] = [
                    "id": job.id,
                    "illustId": job.illustId,
                    "userId": job.userId,
                    "title": job.title,
                    "userName": job.userName,
                    "fileName": job.fileName,
                    "url": job.url,
                    "status": job.status,
                ]
                if let p = job.progress { d["progress"] = p }
                return d
            }

        case "retryDownloadJob":
            let dict = arguments as? [String: Any]
            return await runtime.downloads.retry(id: dict?["id"] as? Int, url: dict?["url"] as? String)

        case "retryFailedDownloadJobs":
            await runtime.downloads.retryAllFailed()
            return true

        case "deleteDownloadJob":
            guard let id = (arguments as? [String: Any])?["id"] as? Int else { return false }
            return await runtime.downloads.delete(id: id)

        case "clearDownloadJobs":
            let onlyCompleted = (arguments as? [String: Any])?["onlyCompleted"] as? Bool ?? false
            await runtime.downloads.clear(onlyCompleted: onlyCompleted)
            return true

        case "fetchBoardNotices":
            let refresh = (arguments as? [String: Any])?["refresh"] as? Bool ?? false
            let (failed, items) = await runtime.board.fetchNotices(forceRefresh: refresh)
            return [
                "failed": failed,
                "items": items.map { n -> [String: Any] in
                    var d: [String: Any] = ["title": n.title, "content": n.content]
                    if let s = n.startDate { d["startDate"] = s }
                    if let e = n.endDate { d["endDate"] = e }
                    return d
                },
            ]

        case "fetchRecommendedManga":
            let nextUrl = (arguments as? [String: Any])?["nextUrl"] as? String
            do {
                let resp = try await runtime.api.getMangaRecommend(nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts)
                var out: [String: Any] = [
                    "artworks": visible.map { cardDict(from: $0) },
                    "config": await displayConfigDict(),
                ]
                if let next = resp.nextUrl { out["nextUrl"] = next }
                return out
            } catch {
                return [
                    "artworks": [[String: Any]](),
                    "config": await displayConfigDict(),
                    "error": error.localizedDescription,
                ]
            }

        default:
            return nil
        }
    }

    // MARK: - Detailed Handlers

    private func handleFetchDetail(id: Int) async -> [String: Any]? {
        guard let ill = try? await runtime.api.getIllustDetail(id: id, preferCache: true) else {
            return nil
        }
        runtime.recordHistory(illust: ill)

        let selectedQuality = ill.isManga ? runtime.settings.mangaQuality : runtime.settings.pictureQuality
        let pageCount = ill.pageCountNormalized()
        var pages: [[String: Any]] = []
        for idx in 0..<pageCount {
            let previewUrlStr = ill.detailURL(pageIndex: idx, quality: selectedQuality)
            let originalUrlStr = ill.originalImageURL(at: idx) ?? previewUrlStr
            let lowUrlStr = ill.lowerTierDetailURL(pageIndex: idx, selectedQuality: selectedQuality)

            let (prevP, prevU) = resolveLocalOrRemote(previewUrlStr)
            let (origP, origU) = resolveLocalOrRemote(originalUrlStr)
            let (lowP, lowU) = resolveLocalOrRemote(lowUrlStr)

            var pageDict: [String: Any] = [
                "previewUrl": prevU ?? "",
                "originalUrl": origU ?? "",
                "width": max(1, ill.width),
                "height": max(1, ill.height),
            ]
            if let prevP { pageDict["previewPath"] = prevP }
            if let origP { pageDict["originalPath"] = origP }
            if let lowP { pageDict["lowPreviewPath"] = lowP }
            if let lowU { pageDict["lowPreviewUrl"] = lowU }
            pages.append(pageDict)
        }

        let (avPath, avUrl) = resolveLocalOrRemote(ill.user.profileImageUrls.medium)
        var out: [String: Any] = [
            "id": ill.id,
            "title": ill.title,
            "caption": ill.caption,
            "authorId": ill.user.id,
            "authorName": ill.user.name,
            "authorAvatarUrl": avUrl ?? "",
            "isFollowed": ill.user.isFollowed ?? false,
            "isBookmarked": ill.isBookmarked,
            "totalBookmarks": ill.totalBookmarks,
            "totalView": ill.totalView,
            "createDate": ill.shortCreateDate,
            "width": max(1, ill.width),
            "height": max(1, ill.height),
            "isAI": ill.isAI,
            "isUgoira": ill.isUgoira,
            "isNsfw": ill.isNsfw,
            "nsfwMode": runtime.settings.nsfwDisplayMode.rawValue,
            "zoomIsOriginal": runtime.settings.zoomQuality == 1,
            "pages": pages,
            "tags": ill.tags.map { t -> [String: Any] in
                var d: [String: Any] = ["name": t.name]
                if let tr = t.translatedName { d["translatedName"] = tr }
                return d
            },
        ]
        if let avPath { out["authorAvatarPath"] = avPath }
        if let tc = ill.totalComments { out["totalComments"] = tc }

        // Real live + demo Ugoira playback frames!
        if ill.isUgoira, let frames = try? await runtime.ugoira.loadFrames(illustId: ill.id), !frames.isEmpty {
            out["ugoiraFrames"] = frames.map { f -> [String: Any] in
                ["path": f.path, "delayMs": f.delayMs]
            }
        }
        return out
    }

    private func handleFetchRelated(arguments: Any?) async -> [String: Any] {
        let id: Int
        let nextUrl: String?
        let isAI: Bool
        if let rawId = arguments as? Int {
            id = rawId; nextUrl = nil; isAI = false
        } else if let dict = arguments as? [String: Any] {
            id = dict["id"] as? Int ?? 0
            nextUrl = dict["nextUrl"] as? String
            isAI = dict["isAI"] as? Bool ?? false
        } else {
            return ["items": [[String: Any]]()]
        }

        var cursor = nextUrl
        var attempts = 0
        while attempts < 3 {
            attempts += 1
            guard let resp = try? await runtime.api.getIllustRelated(id: id, nextURL: cursor) else {
                return ["items": [[String: Any]]()]
            }
            let visible = await filterMuted(resp.illusts, allowAI: isAI)
            cursor = resp.nextUrl
            if !visible.isEmpty || cursor == nil {
                var out: [String: Any] = ["items": visible.map { cardDict(from: $0) }]
                if let cursor { out["nextUrl"] = cursor }
                return out
            }
        }
        return ["items": [[String: Any]]()]
    }

    private func handleFetchComments(id: Int) async -> [[String: Any]] {
        guard let resp = try? await runtime.api.getIllustComments(illustId: id) else { return [] }
        return resp.comments.compactMap { c -> [String: Any]? in
            if runtime.muteStore.isCommentMuted(commentId: c.id) { return nil }
            let (avP, avU) = resolveLocalOrRemote(c.user.profileImageUrls.medium)
            var d: [String: Any] = [
                "id": c.id,
                "userName": c.user.name,
                "userId": c.user.id,
                "date": c.shortDate,
                "comment": c.comment,
                "hasReplies": c.hasReplies,
            ]
            if let avP { d["avatarPath"] = avP }
            if let avU { d["avatarUrl"] = avU }
            if let stamp = c.stamp?.stampUrl { d["stampUrl"] = stamp }
            return d
        }
    }

    private func handleFetchUserProfile(arguments: Any?) async -> [String: Any]? {
        guard let dict = arguments as? [String: Any], let id = dict["id"] as? Int, id > 0 else { return nil }
        let workType = dict["workType"] as? String ?? "illust"
        let restrict = dict["restrict"] as? String ?? "public"
        let includeBookmarks = dict["includeBookmarks"] as? Bool ?? false

        async let detailTask = try? runtime.api.getUserDetail(userId: id)
        async let worksTask = try? runtime.api.getUserIllusts(userId: id, type: workType)
        async let bmTask: PixivIllustsResponse? = includeBookmarks
            ? (try? await runtime.api.getUserBookmarks(userId: id, restrict: restrict))
            : nil

        guard let detail = await detailTask else { return nil }
        let worksResp = await worksTask
        let bmResp = await bmTask

        let myId = await runtime.auth.activeAccount()?.userIdInt
        let (avP, avU) = resolveLocalOrRemote(detail.user.profileImageUrls.medium)
        let (bgP, bgU) = resolveLocalOrRemote(detail.profile.backgroundImageUrl)

        let visibleWorks = await filterMuted(worksResp?.illusts ?? [])
        var out: [String: Any] = [
            "id": detail.user.id,
            "name": detail.user.name,
            "account": detail.user.account,
            "avatarUrl": avU ?? "",
            "isFollowed": detail.user.isFollowed ?? false,
            "isMe": myId == detail.user.id,
            "comment": detail.user.comment ?? "",
            "totalFollowUsers": detail.profile.totalFollowUsers,
            "totalIllusts": detail.profile.totalIllusts,
            "totalManga": detail.profile.totalManga,
            "config": await displayConfigDict(),
            "works": visibleWorks.map { cardDict(from: $0) },
        ]
        if let avP { out["avatarPath"] = avP }
        if let bgP { out["bannerPath"] = bgP }
        if let bgU { out["bannerUrl"] = bgU }
        if let wp = detail.profile.webpage, !wp.isEmpty { out["webpage"] = wp }
        if let tw = detail.profile.twitterUrl, !tw.isEmpty { out["twitterUrl"] = tw }
        if let reg = detail.profile.region, !reg.isEmpty { out["region"] = reg }
        if includeBookmarks {
            let visibleBm = await filterMuted(bmResp?.illusts ?? [])
            out["bookmarks"] = visibleBm.map { cardDict(from: $0) }
        }
        return out
    }

    private func handleSauceNao(path: String) async -> [String: Any] {
        let jpegData: Data
        if let thumb = Self.prepareThumbnailJPEG(at: URL(fileURLWithPath: path), maxPixelSize: 1440, compressionQuality: 0.78) {
            jpegData = thumb
        } else if let raw = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            jpegData = raw
        } else {
            return ["results": [[String: Any]](), "error": "Unable to read image file"]
        }

        do {
            let matches = try await SauceNaoClient.search(
                jpegData: jpegData,
                apiClient: runtime.api,
                isDemoMode: runtime.isDemoMode
            )
            let results: [[String: Any]] = matches.map { item in
                var entry: [String: Any] = ["card": cardDict(from: item.illust)]
                if let sim = item.similarity { entry["similarity"] = sim }
                return entry
            }
            return ["results": results]
        } catch {
            return ["results": [[String: Any]](), "error": error.localizedDescription]
        }
    }

    private func handleSearchIllusts(arguments: Any?) async -> [String: Any] {
        guard let dict = arguments as? [String: Any], let word = dict["word"] as? String else {
            return ["artworks": [[String: Any]](), "config": await displayConfigDict(), "isPremium": false]
        }
        let sort = dict["sort"] as? String ?? "date_desc"
        let target = dict["searchTarget"] as? String ?? "partial_match_for_tags"
        let ugoiraFilter = dict["ugoiraFilter"] as? Int ?? 0
        let starValue = dict["starValue"] as? Int ?? 0
        let aiType = dict["searchAIType"] as? Int ?? 0
        let popularPreview = dict["popularPreview"] as? Bool ?? false
        let force = dict["force"] as? Bool ?? false
        let nextUrl = dict["nextUrl"] as? String
        let sessionKey = dict["sessionKey"] as? String ?? word
        let persistPrefs = dict["persistPreferences"] as? Bool ?? false
        let rememberSelection = dict["rememberSelection"] as? Bool ?? false
        let startDate = (dict["startDateMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000.0) }
        let endDate = (dict["endDateMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000.0) }

        if persistPrefs {
            runtime.settings.searchFilterPreferences = SearchFilterPreferences(
                rememberSelection: rememberSelection,
                sort: sort,
                searchTarget: target,
                ugoiraFilter: ugoiraFilter,
                searchAIType: aiType
            )
        }

        let isPremium = await runtime.auth.activeAccount()?.isPremiumBool ?? false
        do {
            let resp = try await runtime.api.searchIllusts(SearchIllustQuery(
                word: word,
                sort: sort,
                searchTarget: target,
                ugoiraFilter: ugoiraFilter,
                starValue: starValue,
                searchAIType: aiType,
                popularPreview: popularPreview,
                startDate: startDate,
                endDate: endDate,
                nextUrl: nextUrl,
                sessionKey: sessionKey,
                force: force
            ))
            var list = await filterMuted(resp.illusts, allowAI: aiType == 0)
            if ugoiraFilter == 1 {
                list = list.filter(\.isUgoira)
            } else if ugoiraFilter == 2 {
                list = list.filter { !$0.isUgoira }
            }
            var out: [String: Any] = [
                "artworks": list.map { cardDict(from: $0) },
                "config": await displayConfigDict(),
                "isPremium": isPremium,
            ]
            if let next = resp.nextUrl { out["nextUrl"] = next }
            return out
        } catch {
            return [
                "artworks": [[String: Any]](),
                "config": await displayConfigDict(),
                "isPremium": isPremium,
                "error": error.localizedDescription,
            ]
        }
    }

    private func handleSearchUsers(arguments: Any?) async -> [String: Any] {
        let dict = arguments as? [String: Any]
        let word = dict?["word"] as? String ?? ""
        let nextUrl = dict?["nextUrl"] as? String
        do {
            let resp = try await runtime.api.searchUsers(word: word, nextURL: nextUrl)
            let visible = resp.userPreviews.filter { !runtime.muteStore.isUserMuted(userId: $0.user.id) }
            var out: [String: Any] = [
                "users": visible.map { userPreviewDict(from: $0) },
                "config": await displayConfigDict(),
            ]
            if let next = resp.nextUrl { out["nextUrl"] = next }
            return out
        } catch {
            return [
                "users": [[String: Any]](),
                "config": await displayConfigDict(),
                "error": error.localizedDescription,
            ]
        }
    }

    private func handleFetchQuickView(arguments: Any?) async -> [String: Any] {
        let cfg = await displayConfigDict()
        guard let account = await runtime.auth.activeAccount(), let userId = account.userIdInt else {
            return ["loggedIn": false, "config": cfg]
        }
        let dict = arguments as? [String: Any]
        let tab = dict?["tab"] as? String ?? "bookmark"
        let restrict = dict?["restrict"] as? String ?? "public"
        let tag = dict?["tag"] as? String
        let nextUrl = dict?["nextUrl"] as? String

        do {
            switch tab {
            case "bookmark":
                let resp = try await runtime.api.getUserBookmarks(userId: userId, restrict: restrict, tag: tag, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts)
                var out: [String: Any] = [
                    "loggedIn": true,
                    "artworks": visible.map { cardDict(from: $0) },
                    "config": cfg,
                ]
                if let next = resp.nextUrl { out["nextUrl"] = next }
                return out

            case "activity":
                let resp = try await runtime.api.getFollowIllusts(restrict: restrict, nextURL: nextUrl)
                let visible = await filterMuted(resp.illusts)
                var out: [String: Any] = [
                    "loggedIn": true,
                    "artworks": visible.map { cardDict(from: $0) },
                    "config": cfg,
                ]
                if let next = resp.nextUrl { out["nextUrl"] = next }
                return out

            case "watchlist":
                let resp = try await runtime.api.getWatchlistManga(nextURL: nextUrl)
                let seriesList: [[String: Any]] = resp.series.map { s in
                    let (covP, covU) = resolveLocalOrRemote(s.url)
                    let (avP, avU) = resolveLocalOrRemote(s.user.profileImageUrls.medium)
                    var d: [String: Any] = [
                        "id": s.id,
                        "title": s.title,
                        "latestContentId": s.latestContentId,
                        "count": s.publishedContentCount,
                        "updatedAt": s.lastPublishedContentTimestamp,
                        "userId": s.user.id,
                        "authorName": s.user.name,
                    ]
                    if let covP { d["coverPath"] = covP }
                    if let covU { d["coverUrl"] = covU }
                    if let avP { d["avatarPath"] = avP }
                    if let avU { d["avatarUrl"] = avU }
                    return d
                }
                var out: [String: Any] = [
                    "loggedIn": true,
                    "series": seriesList,
                    "config": cfg,
                ]
                if let next = resp.nextUrl { out["nextUrl"] = next }
                return out

            default: // "following"
                let resp = try await runtime.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: nextUrl)
                let visible = resp.userPreviews.filter { !runtime.muteStore.isUserMuted(userId: $0.user.id) }
                var out: [String: Any] = [
                    "loggedIn": true,
                    "users": visible.map { userPreviewDict(from: $0) },
                    "config": cfg,
                ]
                if let next = resp.nextUrl { out["nextUrl"] = next }
                return out
            }
        } catch {
            return [
                "loggedIn": true,
                "error": error.localizedDescription,
                "artworks": [[String: Any]](),
                "users": [[String: Any]](),
                "series": [[String: Any]](),
                "config": cfg,
            ]
        }
    }

    private func handleFetchSeriesIllusts(arguments: Any?) async -> [String: Any] {
        let dict = arguments as? [String: Any]
        let seriesId = dict?["seriesId"] as? Int ?? 0
        let nextUrl = dict?["nextUrl"] as? String
        do {
            let resp = try await runtime.api.getIllustSeries(seriesId: seriesId, nextURL: nextUrl)
            let visible = await filterMuted(resp.illusts)
            var out: [String: Any] = [
                "title": resp.illustSeriesDetail.title,
                "caption": resp.illustSeriesDetail.caption,
                "watchlistAdded": resp.illustSeriesDetail.watchlistAdded,
                "authorId": resp.illustSeriesDetail.user.id,
                "authorName": resp.illustSeriesDetail.user.name,
                "artworks": visible.map { cardDict(from: $0) },
                "config": await displayConfigDict(),
            ]
            if let next = resp.nextUrl { out["nextUrl"] = next }
            return out
        } catch {
            return [
                "error": error.localizedDescription,
                "artworks": [[String: Any]](),
                "config": await displayConfigDict(),
            ]
        }
    }

    private func handleSaveArtwork(id: Int, page: Int) async {
        do {
            let outcome = try await runtime.saveArtwork(illustId: id, pageIndex: page, forceRetry: false)
            await MainActor.run {
                switch outcome {
                case .enqueued, .demoSimulated:
                    NativeHUD.showSuccess("已加入下载队列")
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

    private func handleSaveAll(id: Int) async {
        do {
            let count = try await runtime.saveAllPages(illustId: id)
            await MainActor.run {
                if count > 0 {
                    NativeHUD.showSuccess("已加入 \(count) 项下载任务")
                } else {
                    NativeHUD.showInfo("全部页面已在下载队列中")
                }
            }
        } catch {
            await MainActor.run { NativeHUD.showError(error.localizedDescription) }
        }
    }

    private func handleExportUgoiraGIF(id: Int) async -> Bool {
        await MainActor.run { NativeHUD.showInfo("正在编码 GIF…") }
        do {
            let useFinder = await MainActor.run { MacFinderSaveManager.shared.hasConfiguredFolder }
            if useFinder {
                let gifURL = try await runtime.ugoira.renderGIFFile(illustId: id)
                if !runtime.isDemoMode {
                    let data = try Data(contentsOf: gifURL)
                    try MacFinderSaveManager.writeToBookmarkedFolder(data: data, relativeFileName: "\(id).gif")
                }
                await MainActor.run { NativeHUD.showSuccess("动图 GIF 已保存到访达目录") }
            } else {
                _ = try await runtime.ugoira.exportGIFToPhotos(illustId: id)
                await MainActor.run { NativeHUD.showSuccess("动图 GIF 已保存到相册") }
            }
            return true
        } catch {
            await MainActor.run { NativeHUD.showError("GIF 导出失败：\(error.localizedDescription)") }
            return false
        }
    }

    @MainActor
    private func presentAlreadyInQueueAlert(illustId: Int, page: Int) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let lang = runtime.settings.language
        let alert = UIAlertController(
            title: PixAPL10n.text("save", language: lang),
            message: lang == .enUS ? "This artwork is already in the download queue." : "该作品已在下载队列中。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: PixAPL10n.text("task_progress", language: lang), style: .default) { _ in
            PixAPNavigationBus.post(PixAPNavigationBus.openJobs)
        })
        alert.addAction(UIAlertAction(title: PixAPL10n.text("retry", language: lang), style: .default) { _ in
            Task {
                _ = try? await PixAPRuntime.shared.saveArtwork(illustId: illustId, pageIndex: page, forceRetry: true)
                await MainActor.run { NativeHUD.showSuccess("已重新加入下载队列") }
            }
        })
        alert.addAction(UIAlertAction(title: PixAPL10n.text("cancel", language: lang), style: .cancel))
        presenter.present(alert, animated: true)
    }

    static func prepareThumbnailJPEG(at url: URL, maxPixelSize: Int, compressionQuality: CGFloat) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image).jpegData(compressionQuality: compressionQuality)
    }
}
