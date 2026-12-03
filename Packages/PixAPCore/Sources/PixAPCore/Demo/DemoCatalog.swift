import Foundation

/// Resolves bundled local harmless demo assets (`assets/demo/landscape-0.png` .. `landscape-35.png`)
/// directly from `PixAPCore`'s `Bundle.module` with ZERO dependency on `FlutterDartProject`.
public enum DemoAssetBundle {
    private static let demoRegex = try! NSRegularExpression(pattern: #"landscape-(\d{1,2})\.png$"#)
    private static let loopbackRegex = try! NSRegularExpression(pattern: #"^http://127\.0\.0\.1:\d+/demo/(\d{1,2})\.png$"#)

    public static func canonicalAssetPath(index: Int) -> String {
        let clamped = ((index % 36) + 36) % 36
        return "assets/demo/landscape-\(clamped).png"
    }

    /// Resolves `"assets/demo/landscape-N.png"` or legacy `"http://127.0.0.1:<port>/demo/N.png"`
    /// to an actual readable filesystem URL inside `Bundle.module`.
    public static func fileURL(for reference: String) -> URL? {
        if let idx = extractIndex(from: reference) {
            return urlForIndex(idx)
        }
        if reference.hasPrefix("assets/images/") {
            let filename = URL(fileURLWithPath: reference).deletingPathExtension().lastPathComponent
            let ext = URL(fileURLWithPath: reference).pathExtension
            if let url = Bundle.module.url(forResource: filename, withExtension: ext, subdirectory: "Images") {
                return url
            }
        }
        return nil
    }

    public static func filePath(for reference: String) -> String? {
        fileURL(for: reference)?.path
    }

    public static func urlForIndex(_ index: Int) -> URL? {
        let clamped = ((index % 36) + 36) % 36
        let name = "landscape-\(clamped)"
        if let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Demo") {
            return url
        }
        if let url = Bundle.module.url(forResource: name, withExtension: "png") {
            return url
        }
        return nil
    }

    public static func extractIndex(from reference: String) -> Int? {
        let ns = reference as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let m = demoRegex.firstMatch(in: reference, range: range), m.numberOfRanges > 1 {
            return Int(ns.substring(with: m.range(at: 1)))
        }
        if let m = loopbackRegex.firstMatch(in: reference, range: range), m.numberOfRanges > 1 {
            return Int(ns.substring(with: m.range(at: 1)))
        }
        return nil
    }
}

/// 100% pure-Swift offline demonstration dataset (parity with `lib/network/demo_catalog.dart`).
/// Provides harmless local pastel landscape imagery, 8 artists, 72 works (multi-page, AI, Ugoira,
/// ultra-tall, plus harmless artist-2 work-10 NSFW test card), mutable bookmarks/follows/watchlist/
/// comments, 19 Pixivision spotlights (feature + roundup `12288` + interview `12176`), SauceNAO, and Board.
public actor DemoCatalog {
    public static let fixedTimestamp = "2026-04-18T09:30:00+09:00"

    private static let names = ["晴川", "小舟", "山野手记", "林间来信", "海盐", "谷雨", "白岸", "晚风"]
    private static let bios = [
        "風景と光のイラストを描いています。お仕事のご相談はメールまで。主にオリジナル作品と季節のスケッチを更新中。",
        "水彩とデジタルで海辺や喫茶店の日常を描きます。無断転載・AI学習禁止。作品集はBoothにて頒布中です。",
        "山の風景と静かな朝の記録。週末にスケッチブックを持って出かけています。感想いつもありがとうございます！",
        "森と光の物語を描いています。オリジナル企画『四季手記』連載中。お気軽にフォローしてください。",
        "Sea breeze, clouds, and quiet afternoons. Sharing original landscape studies and watercolor sketches.",
        "雨上がりの空と植物を描くのが好きです。たまにメイキングや制作メモも載せています。",
        "白い砂浜と午後の光。日常の小さな景色をイラストにしています。",
        "夕暮れの街並みと星空のイラスト。最近は長編イラストシリーズにも挑戦しています。",
    ]
    private static let subjects = [
        "春の光と散歩道", "海辺の午後", "山間の小さな駅", "雨上がりの森",
        "夕焼けの帰り道", "静かな喫茶店", "夏の雲と自転車", "星空のキャンプ場",
        "朝露の庭園", "秋風の並木道", "Morning Light Study", "Quiet Harbor Sketch",
        "晴天与白帆", "林间茶室", "山野手记", "夜色灯塔",
    ]
    private static let longTitles = [
        "静かな海辺の小さな喫茶店で過ごした夏の午後と、窓の外に広がる入道雲のスケッチ記録",
        "雨上がりの森の小道で見つけた木漏れ日と古い石橋の風景スケッチ・制作メモ付き",
        "A Quiet Afternoon Walk Along the Harbor Lighthouse and Sea Breeze Watercolor Study",
        "晴川夏日写生集：从清晨的海岸线到黄昏山顶灯塔的整日色彩光线观察记录",
    ]
    private static let foreignTags = [
        "オリジナル", "風景", "落書き", "桜", "夏休み", "rkgk",
        "夕焼け", "海辺", "星空", "喫茶店", "スケッチ", "創作",
    ]
    private static let themes = [
        "日常", "风景", "晴空", "森林", "海风", "山谷", "微光", "清晨", "黄昏",
        "草地", "溪流", "云海", "花田", "湖畔", "秋叶", "冬雪", "木屋", "灯塔",
        "茶室", "田野", "雨后", "星夜", "月色", "远山", "青空", "花园",
    ]
    private static let captions = [
        "晴れた午後に海辺を散歩しながら描いた風景スケッチです。光の表現と雲のグラデーションにこだわりました。<br />感想やブックマークいつも励みになっています！",
        "週末に訪れた静かな喫茶店での一枚。窓から差し込む夕方の柔らかな光とコーヒーの香りをイメージして描きました。",
        "Original landscape study painted with soft watercolor brushes. Trying out a warmer sunset color palette this week!",
        "春の朝、山間の小道を歩きながら撮った写真をもとに描いたオリジナル作品です。次回は夜のバージョンも描いてみたいと思います。",
    ]

    private var bookmarks: Set<Int> = [1, 3, 5, 8, 11, 14, 17, 23, 29]
    private var following: Set<Int> = [2, 3, 4, 6, 8]
    private var watchedSeries: Set<Int> = [1, 2, 4, 5, 7]
    private var restrictedMode = false
    private var showAI = true
    private var commentsByIllust: [Int: [PixivComment]] = [:]
    private var nextCommentId = 90_000

    public init() {}

    // MARK: - Deterministic Helpers

    private static func photoPath(_ id: Int) -> String {
        DemoAssetBundle.canonicalAssetPath(index: ((id % 32) + 32) % 32)
    }

    private static func avatarPath(_ userId: Int) -> String {
        DemoAssetBundle.canonicalAssetPath(index: 32 + (((userId - 1) % 4) + 4) % 4)
    }

    private static func illustSize(_ id: Int) -> (Int, Int) {
        switch id % 8 {
        case 0: return (1200, 720)
        case 1: return (800, 1160)
        case 2: return (900, 900)
        case 3: return (800, 2600)
        case 4: return (1200, 800)
        case 5: return (960, 1200)
        case 6: return (1080, 1080)
        default: return (1000, 700)
        }
    }

    private static func stableSeed(_ key: String) -> Int {
        var h = 17
        for u in key.utf8 {
            h = (h &* 31 &+ Int(u)) & 0x7fffffff
        }
        return h
    }

    private func buildUser(id: Int) -> PixivUser {
        let idx = (((id - 1) % Self.names.count) + Self.names.count) % Self.names.count
        let av = Self.avatarPath(id)
        return PixivUser(
            id: id,
            name: Self.names[idx],
            account: "studio\(id)",
            profileImageUrls: PixivProfileImageUrls(medium: av),
            comment: Self.bios[idx],
            isFollowed: following.contains(id)
        )
    }

    public func buildIllust(id: Int, forceNsfw: Bool = false) -> PixivIllust {
        let clampedId = max(1, id)
        let authorId = ((clampedId - 1) % Self.names.count) + 1
        let user = buildUser(id: authorId)
        let (w, h) = Self.illustSize(clampedId)
        let imgPath = Self.photoPath(clampedId)
        let multiPage = (clampedId % 5 == 0)
        let pageCount = multiPage ? (clampedId % 10 == 0 ? 4 : 3) : 1
        let isAI = !multiPage && (clampedId % 7 == 0)
        let isUgoira = !multiPage && (clampedId % 11 == 0)

        let title: String
        if clampedId % 6 == 4 {
            title = Self.longTitles[(clampedId / 6) % Self.longTitles.count]
        } else {
            title = "\(Self.subjects[(clampedId - 1) % Self.subjects.count]) · \(clampedId)"
        }

        let metaPages: [PixivMetaPage] = multiPage ? (0..<pageCount).map { pageIdx in
            let p = Self.photoPath(clampedId + pageIdx)
            return PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p))
        } : []

        let foreign1 = Self.foreignTags[(clampedId - 1) % Self.foreignTags.count]
        let foreign2 = Self.foreignTags[(clampedId + 3) % Self.foreignTags.count]
        let theme = Self.themes[(clampedId - 1) % Self.themes.count]
        var tags: [PixivTag] = [
            PixivTag(name: foreign1, translatedName: nil),
            PixivTag(name: foreign2, translatedName: nil),
            PixivTag(name: theme, translatedName: "插画"),
        ]
        if forceNsfw {
            tags.append(PixivTag(name: "R-18", translatedName: "R-18"))
        }

        let caption = Self.captions[(clampedId - 1) % Self.captions.count]
        return PixivIllust(
            id: clampedId,
            title: title,
            type: isUgoira ? "ugoira" : "illust",
            imageUrls: PixivImageUrls(squareMedium: imgPath, medium: imgPath, large: imgPath, original: imgPath),
            caption: caption,
            restrict: 0,
            user: user,
            tags: tags,
            tools: ["相机"],
            createDate: Self.fixedTimestamp,
            pageCount: pageCount,
            width: w,
            height: h,
            sanityLevel: forceNsfw ? 6 : 2,
            xRestrict: forceNsfw ? 1 : 0,
            series: clampedId % 9 == 0 ? PixivIllustSeriesSummary(id: (clampedId % 7) + 1, title: "四季手记") : nil,
            metaSinglePage: multiPage ? nil : PixivMetaSinglePage(originalImageUrl: imgPath),
            metaPages: metaPages,
            totalView: 300 + clampedId,
            totalBookmarks: 42 + (clampedId % 30) * 5,
            isBookmarked: bookmarks.contains(clampedId),
            visible: true,
            isMuted: false,
            totalComments: (commentsByIllust[clampedId]?.count ?? 5),
            illustAIType: isAI ? 2 : 1
        )
    }

    // MARK: - Feeds, Rankings, Search, QuickView, Profile, Comments, Spotlights

    public func recommendIllusts(offset: Int = 0, limit: Int = 24) -> PixivIllustsResponse {
        let all = (1...72).map { buildIllust(id: $0) }
        let slice = Array(all.dropFirst(offset).prefix(limit))
        let nextOffset = offset + slice.count
        let nextUrl = nextOffset < all.count ? "demo://recommend?offset=\(nextOffset)" : nil
        return PixivIllustsResponse(illusts: slice, nextUrl: nextUrl, rankingIllusts: Array(all.prefix(12)))
    }

    public func mangaRecommend(offset: Int = 0, limit: Int = 24) -> PixivIllustsResponse {
        let ids = (1...72).filter { $0 % 2 == 0 }
        let slice = Array(ids.dropFirst(offset).prefix(limit)).map { id -> PixivIllust in
            var item = buildIllust(id: id)
            item.type = "manga"
            return item
        }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < ids.count ? "demo://manga?offset=\(nextOffset)" : nil
        )
    }

    public func rankingIllusts(mode: String, date: String?, offset: Int = 0) -> PixivIllustsResponse {
        var ids = Array(1...72)
        if mode.contains("ai") {
            let ai = ids.filter { $0 % 7 == 0 && $0 % 5 != 0 }
            let rest = ids.filter { !ai.contains($0) }
            ids = ai + rest
        }
        let shift = Self.stableSeed("\(mode)/\(date ?? "latest")") % ids.count
        let rotated = Array(ids[shift...]) + Array(ids[..<shift])
        let slice = Array(rotated.dropFirst(offset).prefix(24)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < rotated.count ? "demo://ranking?mode=\(mode)&date=\(date ?? "")&offset=\(nextOffset)" : nil
        )
    }

    public func illustDetail(id: Int) -> PixivIllust {
        buildIllust(id: id)
    }

    public func ugoiraDemoFrames() -> [(path: String, delayMs: Int)] {
        [
            (DemoAssetBundle.canonicalAssetPath(index: 1), 420),
            (DemoAssetBundle.canonicalAssetPath(index: 2), 420),
            (DemoAssetBundle.canonicalAssetPath(index: 3), 420),
            (DemoAssetBundle.canonicalAssetPath(index: 4), 420),
        ]
    }

    public func relatedIllusts(id: Int, offset: Int = 0) -> PixivIllustsResponse {
        let pool = (1...72).filter { $0 != id }
        let slice = Array(pool.dropFirst(offset).prefix(24)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < pool.count ? "demo://related?id=\(id)&offset=\(nextOffset)" : nil
        )
    }

    public func userDetail(userId: Int) -> PixivUserDetailResponse {
        let user = buildUser(id: userId)
        let banner = Self.photoPath(userId + 10)
        let profile = PixivUserProfile(
            webpage: "https://example.invalid/studio\(userId)",
            region: "Tokyo",
            totalFollowUsers: following.count,
            totalIllusts: 9,
            totalManga: 9,
            totalNovels: 9,
            totalIllustBookmarksPublic: bookmarks.count,
            backgroundImageUrl: banner,
            twitterAccount: "studio\(userId)",
            twitterUrl: "https://example.invalid/@studio\(userId)",
            isPremium: false
        )
        return PixivUserDetailResponse(user: user, profile: profile)
    }

    public func userIllusts(userId: Int, type: String) -> PixivIllustsResponse {
        let ids = (1...72).filter { (($0 - 1) % Self.names.count) + 1 == ((userId - 1) % Self.names.count) + 1 }
        let items = ids.map { id -> PixivIllust in
            var ill = buildIllust(id: id)
            if type == "manga" { ill.type = "manga" }
            return ill
        }
        return PixivIllustsResponse(illusts: items, nextUrl: nil)
    }

    public func userBookmarks(restrict: String, tag: String?) -> PixivIllustsResponse {
        let sorted = bookmarks.sorted()
        var items = sorted.map { buildIllust(id: $0) }
        if let tag, !tag.isEmpty {
            items = items.filter { ill in
                ill.tags.contains { $0.name == tag || $0.translatedName == tag }
            }
        }
        return PixivIllustsResponse(illusts: items, nextUrl: nil)
    }

    public func bookmarkTags() -> [PixivBookmarkTag] {
        [PixivBookmarkTag(name: "日常", count: bookmarks.count)]
    }

    public func followIllusts(restrict: String, offset: Int = 0) -> PixivIllustsResponse {
        let ids = (1...72).filter { following.contains((($0 - 1) % Self.names.count) + 1) }
        let slice = Array(ids.dropFirst(offset).prefix(24)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < ids.count ? "demo://follow?restrict=\(restrict)&offset=\(nextOffset)" : nil
        )
    }

    public func userPreviews(onlyFollowing: Bool = false, query: String? = nil) -> PixivUserPreviewsResponse {
        let q = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var previews: [PixivUserPreview] = []
        for artistId in 1...Self.names.count {
            if onlyFollowing && !following.contains(artistId) { continue }
            let user = buildUser(id: artistId)
            if !q.isEmpty && !user.name.lowercased().contains(q) && !user.account.lowercased().contains(q) {
                continue
            }
            let workIds = (1...72).filter { (($0 - 1) % Self.names.count) + 1 == artistId }.prefix(3)
            let works = workIds.map { wid in
                // Harmless local NSFW test card on artist 2 work 10 (exact parity with `demo_catalog.dart`)
                buildIllust(id: wid, forceNsfw: (artistId == 2 && wid == 10))
            }
            previews.append(PixivUserPreview(user: user, illusts: works, isMuted: false))
        }
        if previews.isEmpty && !q.isEmpty {
            // Keep search users helpful even with arbitrary queries
            return userPreviews(onlyFollowing: onlyFollowing, query: nil)
        }
        return PixivUserPreviewsResponse(userPreviews: previews, nextUrl: nil)
    }

    public func trendTags() -> [PixivTrendTag] {
        var result: [PixivTrendTag] = []
        for (i, tag) in Self.foreignTags.enumerated() {
            result.append(PixivTrendTag(tag: tag, translatedName: nil, illust: buildIllust(id: i + 1)))
        }
        for (i, theme) in Self.themes.enumerated() {
            result.append(PixivTrendTag(tag: theme, translatedName: "插画", illust: buildIllust(id: i + 13)))
        }
        return result
    }

    public func autocomplete(word: String) -> [PixivTag] {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = Self.foreignTags + Self.themes + Self.subjects
        let matched = q.isEmpty ? Array(pool.prefix(12)) : pool.filter { $0.lowercased().contains(q) }
        return Array((matched.isEmpty ? Array(pool.prefix(6)) : matched).prefix(12)).map {
            PixivTag(name: $0, translatedName: Self.foreignTags.contains($0) ? nil : "插画")
        }
    }

    public func searchIllusts(word: String, sort: String, ugoiraFilter: Int, searchAIType: Int) -> PixivIllustsResponse {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items = (1...72).map { buildIllust(id: $0) }
        if !q.isEmpty {
            let filtered = items.filter { ill in
                ill.title.lowercased().contains(q)
                    || ill.user.name.lowercased().contains(q)
                    || ill.tags.contains { $0.name.lowercased().contains(q) || ($0.translatedName?.lowercased().contains(q) == true) }
            }
            if !filtered.isEmpty { items = filtered }
        }
        if ugoiraFilter == 1 {
            items = items.filter(\.isUgoira)
        } else if ugoiraFilter == 2 {
            items = items.filter { !$0.isUgoira }
        }
        if searchAIType == 1 {
            items = items.filter { !$0.isAI }
        }
        if sort == "date_asc" {
            items.reverse()
        } else if sort == "popular_desc" || sort == "estimated" {
            items.sort { $0.totalBookmarks > $1.totalBookmarks }
        }
        return PixivIllustsResponse(illusts: items, nextUrl: nil)
    }

    public func spotlightArticles() -> PixivSpotlightResponse {
        var list: [PixivSpotlightArticle] = [
            PixivSpotlightArticle(
                id: 1,
                title: "小心大灰狼！ - 小红帽插画特辑 -",
                pureTitle: "小红帽插画特辑",
                thumbnail: Self.photoPath(1),
                articleUrl: "https://www.pixivision.net/zh/a/1",
                publishDate: "2026-12-01",
                category: "spotlight",
                subcategoryLabel: "插画特辑"
            ),
            PixivSpotlightArticle(
                id: 12288,
                title: "2026 年度治愈系风景插画特辑合集",
                pureTitle: "治愈系风景特辑合集",
                thumbnail: Self.photoPath(5),
                articleUrl: "https://www.pixivision.net/zh/a/12288",
                publishDate: "2026-11-28",
                category: "spotlight",
                subcategoryLabel: "特辑合集"
            ),
            PixivSpotlightArticle(
                id: 12176,
                title: "【Artist's Spotlight】画师晴川专访：用光影定格海风与午后",
                pureTitle: "画师晴川专访",
                thumbnail: Self.photoPath(9),
                articleUrl: "https://www.pixivision.net/zh/a/12176",
                publishDate: "2026-11-20",
                category: "interview",
                subcategoryLabel: "专访"
            ),
        ]
        for idx in 2...17 {
            list.append(PixivSpotlightArticle(
                id: idx,
                title: "\(Self.subjects[(idx - 1) % Self.subjects.count]) - 插画特辑 -",
                pureTitle: Self.subjects[(idx - 1) % Self.subjects.count],
                thumbnail: Self.photoPath(idx),
                articleUrl: "https://www.pixivision.net/zh/a/\(idx)",
                publishDate: "2026-11-\(String(format: "%02d", max(1, 20 - idx)))",
                category: "spotlight",
                subcategoryLabel: "插画特辑"
            ))
        }
        return PixivSpotlightResponse(spotlightArticles: list, nextUrl: nil)
    }

    public func watchlistManga() -> PixivWatchlistMangaResponse {
        let series = watchedSeries.sorted().map { sid -> PixivWatchlistMangaSeries in
            let authorId = ((sid - 1) % Self.names.count) + 1
            return PixivWatchlistMangaSeries(
                id: sid,
                title: "四季手记 · 第\(sid)卷",
                url: Self.photoPath(sid + 4),
                maskText: nil,
                publishedContentCount: 8,
                lastPublishedContentTimestamp: "2026-04-18",
                latestContentId: sid * 3,
                user: buildUser(id: authorId)
            )
        }
        return PixivWatchlistMangaResponse(series: series, nextUrl: nil)
    }

    public func illustSeries(seriesId: Int) -> PixivIllustSeriesResponse {
        let authorId = ((max(1, seriesId) - 1) % Self.names.count) + 1
        let detail = PixivIllustSeriesDetail(
            id: seriesId,
            title: "四季手记 · 第\(seriesId)卷",
            caption: "以春夏秋冬的海岸、森林与山谷为主题的连载风景插画合集。",
            watchlistAdded: watchedSeries.contains(seriesId),
            user: buildUser(id: authorId)
        )
        let works = (0..<8).map { buildIllust(id: ((seriesId - 1) * 4 + $0) % 72 + 1) }
        return PixivIllustSeriesResponse(illustSeriesDetail: detail, illusts: works, nextUrl: nil)
    }

    public func comments(for illustId: Int) -> [PixivComment] {
        if let existing = commentsByIllust[illustId] {
            return existing
        }
        let seeded: [PixivComment] = [
            PixivComment(
                id: illustId * 100 + 1,
                comment: "光の使い方が本当に素敵です！夏の風を感じました。",
                date: "2026-04-18",
                user: buildUser(id: 2),
                hasReplies: true
            ),
            PixivComment(
                id: illustId * 100 + 2,
                comment: "This color palette is so soothing, love the watercolor texture on the clouds!",
                date: "2026-04-17",
                user: PixivUser(
                    id: 3,
                    name: "山野手记_超长用户名测试防重叠折行展示用昵称",
                    account: "studio3",
                    profileImageUrls: PixivProfileImageUrls(medium: Self.avatarPath(3))
                ),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 3,
                comment: "構図がとても綺麗ですね。ずっと見ていたくなります。",
                date: "2026-04-16",
                user: buildUser(id: 4),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 4,
                comment: "色合いがとても優しくて癒されます！これからも応援しています！",
                date: "2026-04-15",
                user: buildUser(id: 5),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 5,
                comment: "光影太温柔了，构图很有呼吸感！",
                date: "2026-04-14",
                user: buildUser(id: 6),
                hasReplies: false
            ),
        ]
        commentsByIllust[illustId] = seeded
        return seeded
    }

    // MARK: - Interactive Demo Mutations

    public func setBookmark(illustId: Int, bookmarked: Bool) {
        if bookmarked { bookmarks.insert(illustId) } else { bookmarks.remove(illustId) }
    }

    public func isBookmarked(_ illustId: Int) -> Bool {
        bookmarks.contains(illustId)
    }

    public func setFollow(userId: Int, follow: Bool) {
        if follow { following.insert(userId) } else { following.remove(userId) }
    }

    public func setWatchlist(seriesId: Int, add: Bool) {
        if add { watchedSeries.insert(seriesId) } else { watchedSeries.remove(seriesId) }
    }

    public func postComment(illustId: Int, text: String) {
        var list = comments(for: illustId)
        nextCommentId += 1
        let item = PixivComment(
            id: nextCommentId,
            comment: text,
            date: "2026-04-18",
            user: buildUser(id: 1),
            hasReplies: false
        )
        list.insert(item, at: 0)
        commentsByIllust[illustId] = list
    }

    public func getShowAI() -> Bool { showAI }
    public func setShowAI(_ value: Bool) { showAI = value }
    public func getRestrictedMode() -> Bool { restrictedMode }
    public func setRestrictedMode(_ value: Bool) { restrictedMode = value }

    public func demoSauceNaoMatches() -> [(similarity: String, illust: PixivIllust)] {
        [
            ("96.4%", buildIllust(id: 1)),
            ("91.8%", buildIllust(id: 4)),
            ("88.2%", buildIllust(id: 6)),
            ("83.5%", buildIllust(id: 12)),
        ]
    }
}
