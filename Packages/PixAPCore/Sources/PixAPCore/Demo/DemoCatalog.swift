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
    private var bookmarkRestrictByIllust: [Int: String] = [:]
    private var bookmarkTagsByIllust: [Int: [String]] = [
        1: ["日常", "风景"],
        3: ["晴空"],
        5: ["海边"],
    ]
    private var novelBookmarks: Set<Int> = [101, 103, 105, 108]
    private var novelMarkersById: [Int: Int] = [101: 2]
    private var following: Set<Int> = [2, 3, 4, 6, 8]
    private var watchedSeries: Set<Int> = [1, 2, 4, 5, 7]
    private var watchedNovelSeries: Set<Int> = [201, 202]
    private var restrictedMode = false
    private var showAI = true
    private var commentsByIllust: [Int: [PixivComment]] = [:]
    private var repliesByComment: [Int: [PixivComment]] = [:]
    private var commentsByNovel: [Int: [PixivComment]] = [:]
    private var nextCommentId = 90_000

    // 用户决策：每次开启演示模式或冷启动时，将 20 张二次元演示插画与 6 张二次元画师头像各洗牌一次，全应用各榜单与瀑布流按该随机序列循环取图，且作品宽高与实际图片比例精确对齐。
    private var shuffledArtworks: [DemoGalleryItem]
    private var shuffledAvatars: [DemoGalleryItem]

    public init(
        shuffledArtworks: [DemoGalleryItem]? = nil,
        shuffledAvatars: [DemoGalleryItem]? = nil
    ) {
        self.shuffledArtworks = (shuffledArtworks?.isEmpty == false)
            ? shuffledArtworks!
            : DemoGalleryCatalog.artworks.shuffled()
        self.shuffledAvatars = (shuffledAvatars?.isEmpty == false)
            ? shuffledAvatars!
            : DemoGalleryCatalog.avatars.shuffled()
    }

    public func reshuffle() {
        shuffledArtworks = DemoGalleryCatalog.artworks.shuffled()
        shuffledAvatars = DemoGalleryCatalog.avatars.shuffled()
    }

    public func currentArtworkSequence() -> [DemoGalleryItem] {
        shuffledArtworks
    }

    public func currentAvatarSequence() -> [DemoGalleryItem] {
        shuffledAvatars
    }

    // MARK: - Session-Shuffled Gallery Helpers

    private func artwork(for slot: Int) -> DemoGalleryItem {
        let count = shuffledArtworks.count
        guard count > 0 else { return DemoGalleryCatalog.artworks[0] }
        let idx = ((slot % count) + count) % count
        return shuffledArtworks[idx]
    }

    private func avatar(for userId: Int) -> DemoGalleryItem {
        let count = shuffledAvatars.count
        guard count > 0 else { return DemoGalleryCatalog.avatars[0] }
        let idx = (((userId - 1) % count) + count) % count
        return shuffledAvatars[idx]
    }

    private func photoURL(_ id: Int) -> String {
        artwork(for: id - 1).primaryURLString
    }

    private func avatarURL(_ userId: Int) -> String {
        avatar(for: userId).primaryURLString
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
        let av = avatarURL(id)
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
        let art = artwork(for: clampedId - 1)
        let (w, h) = (art.width, art.height)
        let imgPath = art.primaryURLString
        let multiPage = (clampedId % 5 == 0)
        let pageCount = multiPage ? (clampedId % 10 == 0 ? 4 : 3) : 1
        let isOfficialAI = !multiPage && (clampedId % 7 == 0)
        let isTagOnlyAI = !multiPage && !isOfficialAI && (clampedId % 19 == 0)
        let isToolOnlyAI = !multiPage && !isOfficialAI && !isTagOnlyAI && (clampedId == 23 || clampedId == 47)
        let isUgoira = !multiPage && (clampedId % 11 == 0)

        let title: String
        if clampedId % 6 == 4 {
            title = Self.longTitles[(clampedId / 6) % Self.longTitles.count]
        } else if !art.title.isEmpty {
            let cycle = (clampedId - 1) / max(1, shuffledArtworks.count)
            title = cycle == 0 ? art.title : "\(art.title) · \(cycle + 1)"
        } else {
            title = "\(Self.subjects[(clampedId - 1) % Self.subjects.count]) · \(clampedId)"
        }

        let metaPages: [PixivMetaPage] = multiPage ? (0..<pageCount).map { pageIdx in
            let p = photoURL(clampedId + pageIdx)
            return PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p))
        } : []

        let foreign1 = Self.foreignTags[(clampedId - 1) % Self.foreignTags.count]
        let foreign2 = Self.foreignTags[(clampedId + 3) % Self.foreignTags.count]
        let theme = Self.themes[(clampedId - 1) % Self.themes.count]
        var tags: [PixivTag] = []
        var seenTags = Set<String>()
        for artTag in art.tags where seenTags.insert(artTag).inserted {
            tags.append(PixivTag(name: artTag, translatedName: nil))
        }
        if seenTags.insert(foreign1).inserted {
            tags.append(PixivTag(name: foreign1, translatedName: nil))
        }
        if seenTags.insert(foreign2).inserted {
            tags.append(PixivTag(name: foreign2, translatedName: nil))
        }
        if seenTags.insert(theme).inserted {
            tags.append(PixivTag(name: theme, translatedName: "插画"))
        }
        if isOfficialAI && clampedId % 14 == 0 {
            tags.append(PixivTag(name: "AIイラスト", translatedName: "AI插画"))
        } else if isTagOnlyAI {
            tags.append(PixivTag(name: "AI生成", translatedName: "AI-generated"))
        }
        if clampedId % 18 == 0 {
            tags.append(PixivTag(name: "ネタバレ", translatedName: "剧透"))
        }
        if forceNsfw {
            tags.append(PixivTag(name: "R-18", translatedName: "R-18"))
        }

        let tools = isToolOnlyAI ? ["Stable Diffusion"] : ["相机"]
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
            tools: tools,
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
            illustAIType: isOfficialAI ? 2 : 1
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

    public func newIllusts(contentType: String = "illust", offset: Int = 0, limit: Int = 24) -> PixivIllustsResponse {
        let allIds = Array((1...72).reversed())
        let ids = contentType == "manga" ? allIds.filter { $0 % 2 == 0 } : allIds
        let slice = Array(ids.dropFirst(offset).prefix(limit)).map { id -> PixivIllust in
            var item = buildIllust(id: id)
            if contentType == "manga" { item.type = "manga" }
            return item
        }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < ids.count ? "demo://new?type=\(contentType)&offset=\(nextOffset)" : nil
        )
    }

    public func myPixivIllusts(offset: Int = 0, limit: Int = 24) -> PixivIllustsResponse {
        let ids = (1...72).filter { $0 % 3 == 0 }
        let slice = Array(ids.dropFirst(offset).prefix(limit)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < ids.count ? "demo://mypixiv?offset=\(nextOffset)" : nil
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
            (photoURL(1), 420),
            (photoURL(2), 420),
            (photoURL(3), 420),
            (photoURL(4), 420),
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
        let banner = photoURL(userId + 10)
        let profile = PixivUserProfile(
            webpage: "https://example.invalid/studio\(userId)",
            region: "Tokyo",
            totalFollowUsers: following.count,
            totalIllusts: 9,
            totalManga: 9,
            totalNovels: userId == 7 ? 0 : 9,
            totalIllustBookmarksPublic: bookmarks.count,
            backgroundImageUrl: banner,
            twitterAccount: "studio\(userId)",
            twitterUrl: "https://example.invalid/@studio\(userId)",
            isPremium: false
        )
        return PixivUserDetailResponse(user: user, profile: profile)
    }

    public func userIllusts(userId: Int, type: String, offset: Int = 0, limit: Int = 12) -> PixivIllustsResponse {
        let baseIds = (1...72).filter { (($0 - 1) % Self.names.count) + 1 == ((userId - 1) % Self.names.count) + 1 }
        // Provide 18 works per demo artist so multi-page pagination is visibly testable in DemoMode.
        let expanded = baseIds + baseIds.map { $0 + 72 }
        let slice = Array(expanded.dropFirst(offset).prefix(limit)).map { id -> PixivIllust in
            var ill = buildIllust(id: id)
            if type == "manga" { ill.type = "manga" }
            return ill
        }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < expanded.count ? "demo://user_illusts?user_id=\(userId)&type=\(type)&offset=\(nextOffset)" : nil
        )
    }

    public func userBookmarks(restrict: String, tag: String?, offset: Int = 0, limit: Int = 12) -> PixivIllustsResponse {
        let sorted = bookmarks.sorted()
        var items = sorted.map { buildIllust(id: $0) }
        if let tag, !tag.isEmpty {
            items = items.filter { ill in
                let savedTags = bookmarkTagsByIllust[ill.id] ?? []
                return savedTags.contains(tag) || ill.tags.contains { $0.name == tag || $0.translatedName == tag }
            }
        }
        let slice = Array(items.dropFirst(offset).prefix(limit))
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < items.count ? "demo://bookmarks?restrict=\(restrict)&offset=\(nextOffset)" : nil
        )
    }

    public func bookmarkTags() -> [PixivBookmarkTag] {
        var counts: [String: Int] = ["日常": max(1, bookmarks.count), "风景": 4, "晴空": 3, "海边": 2]
        for tags in bookmarkTagsByIllust.values {
            for t in tags { counts[t, default: 0] += 1 }
        }
        return counts
            .map { PixivBookmarkTag(name: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    public func illustBookmarkDetail(id: Int) -> PixivBookmarkDetail {
        let ill = buildIllust(id: id)
        let saved = Set(bookmarkTagsByIllust[id] ?? [])
        var seen = Set<String>()
        var tags: [PixivBookmarkDetailTag] = []
        for t in ill.tags.map(\.name) where seen.insert(t).inserted {
            tags.append(PixivBookmarkDetailTag(name: t, isRegistered: saved.contains(t)))
        }
        for t in saved where seen.insert(t).inserted {
            tags.append(PixivBookmarkDetailTag(name: t, isRegistered: true))
        }
        return PixivBookmarkDetail(
            isBookmarked: bookmarks.contains(id),
            tags: tags,
            restrict: bookmarkRestrictByIllust[id] ?? "public"
        )
    }

    public func officialMuteList() -> PixivMuteListResponse {
        PixivMuteListResponse(
            mutedTags: [PixivMutedTag(name: "演示官方屏蔽词")],
            mutedUsers: [PixivMutedUser(user: buildUser(id: 7))]
        )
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
        } else if searchAIType == 2 {
            items = items.filter(\.isAI)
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
                thumbnail: photoURL(1),
                articleUrl: "https://www.pixivision.net/zh/a/1",
                publishDate: "2026-12-01",
                category: "spotlight",
                subcategoryLabel: "插画"
            ),
            PixivSpotlightArticle(
                id: 12176,
                title: "【Artist's Spotlight】画师晴川专访：用光影定格海风与午后",
                pureTitle: "画师晴川专访",
                thumbnail: photoURL(9),
                articleUrl: "https://www.pixivision.net/zh/a/12176",
                publishDate: "2026-11-30",
                category: "inspiration",
                subcategoryLabel: "专访"
            ),
            PixivSpotlightArticle(
                id: 12231,
                title: "「担心冷门题材没人看？」保持热爱与节奏的创作随笔",
                pureTitle: "创作者咨询专栏",
                thumbnail: photoURL(14),
                articleUrl: "https://www.pixivision.net/zh/a/12231",
                publishDate: "2026-11-29",
                category: "inspiration",
                subcategoryLabel: "专栏"
            ),
            PixivSpotlightArticle(
                id: 12259,
                title: "【pixiv百科全书 浏览排行榜】2026年11月 - 风景光影热词上榜！",
                pureTitle: "11月百科浏览排行榜",
                thumbnail: photoURL(16),
                articleUrl: "https://www.pixivision.net/zh/a/12259",
                publishDate: "2026-11-29",
                category: "inspiration",
                subcategoryLabel: "趣闻"
            ),
            PixivSpotlightArticle(
                id: 11634,
                title: "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -",
                pureTitle: "汉化漫画作品特辑",
                thumbnail: photoURL(3),
                articleUrl: "https://www.pixivision.net/zh/a/11634",
                publishDate: "2026-11-28",
                category: "spotlight",
                subcategoryLabel: "漫画"
            ),
            PixivSpotlightArticle(
                id: 9567,
                title: "竟然这么简单！？ - 只需五步的水彩绘画教程特辑 -",
                pureTitle: "五步水彩教程",
                thumbnail: photoURL(7),
                articleUrl: "https://www.pixivision.net/zh/a/9567",
                publishDate: "2026-11-27",
                category: "tutorial",
                subcategoryLabel: "画法教程"
            ),
            PixivSpotlightArticle(
                id: 9502,
                title: "上色小讲座！ - 透明水彩创作过程特辑 -",
                pureTitle: "透明水彩创作过程",
                thumbnail: photoURL(11),
                articleUrl: "https://www.pixivision.net/zh/a/9502",
                publishDate: "2026-11-26",
                category: "tutorial",
                subcategoryLabel: "创作过程"
            ),
            PixivSpotlightArticle(
                id: 9599,
                title: "为故事增添花样 - 花元素小说封面素材特辑 -",
                pureTitle: "花元素封面素材",
                thumbnail: photoURL(13),
                articleUrl: "https://www.pixivision.net/zh/a/9599",
                publishDate: "2026-11-25",
                category: "tutorial",
                subcategoryLabel: "素材"
            ),
            PixivSpotlightArticle(
                id: 539,
                title: "【小说封面】清晨星海封面作家特辑",
                pureTitle: "小说封面作家特辑",
                thumbnail: photoURL(15),
                articleUrl: "https://www.pixivision.net/zh/a/539",
                publishDate: "2026-11-24",
                category: "spotlight",
                subcategoryLabel: "小说"
            ),
            PixivSpotlightArticle(
                id: 12288,
                title: "2026 年度治愈系风景插画特辑合集",
                pureTitle: "治愈系风景特辑合集",
                thumbnail: photoURL(5),
                articleUrl: "https://www.pixivision.net/zh/a/12288",
                publishDate: "2026-11-23",
                category: "spotlight",
                subcategoryLabel: "特辑合集"
            ),
        ]
        for idx in 2...10 {
            list.append(PixivSpotlightArticle(
                id: idx,
                title: "\(Self.subjects[(idx - 1) % Self.subjects.count]) - 插画特辑 -",
                pureTitle: Self.subjects[(idx - 1) % Self.subjects.count],
                thumbnail: photoURL(idx),
                articleUrl: "https://www.pixivision.net/zh/a/\(idx)",
                publishDate: "2026-11-\(String(format: "%02d", max(1, 22 - idx)))",
                category: "spotlight",
                subcategoryLabel: "插画"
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
                url: photoURL(sid + 4),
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
                    profileImageUrls: PixivProfileImageUrls(medium: avatarURL(3))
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

    public func commentsPage(for illustId: Int, offset: Int = 0, limit: Int = 5) -> PixivCommentsResponse {
        let all = comments(for: illustId)
        let slice = Array(all.dropFirst(offset).prefix(limit))
        let nextOffset = offset + slice.count
        return PixivCommentsResponse(
            comments: slice,
            nextUrl: nextOffset < all.count ? "demo://comments?illust_id=\(illustId)&offset=\(nextOffset)" : nil,
            totalComments: all.count
        )
    }

    public func commentReplies(for commentId: Int) -> PixivCommentsResponse {
        if let existing = repliesByComment[commentId] {
            return PixivCommentsResponse(comments: existing, nextUrl: nil, totalComments: existing.count)
        }
        let seeded: [PixivComment] = [
            PixivComment(
                id: commentId * 10 + 1,
                comment: "ありがとうございます！海辺の光は何度も塗り直しました。",
                date: "2026-04-18",
                user: buildUser(id: 1),
                hasReplies: false
            ),
            PixivComment(
                id: commentId * 10 + 2,
                comment: "同感です！雲の質感が最高ですね。",
                date: "2026-04-18",
                user: buildUser(id: 5),
                hasReplies: false
            ),
        ]
        repliesByComment[commentId] = seeded
        return PixivCommentsResponse(comments: seeded, nextUrl: nil, totalComments: seeded.count)
    }

    // MARK: - Interactive Demo Mutations

    public func setBookmark(
        illustId: Int,
        bookmarked: Bool,
        restrict: String = "public",
        tags: [String]? = nil
    ) {
        if bookmarked {
            bookmarks.insert(illustId)
            bookmarkRestrictByIllust[illustId] = restrict
            if let tags {
                bookmarkTagsByIllust[illustId] = tags
            }
        } else {
            bookmarks.remove(illustId)
            bookmarkRestrictByIllust.removeValue(forKey: illustId)
            bookmarkTagsByIllust.removeValue(forKey: illustId)
        }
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

    public func postComment(
        illustId: Int,
        text: String,
        parentCommentId: Int? = nil,
        stampId: Int? = nil
    ) {
        nextCommentId += 1
        let stamp = stampId.map { id in
            PixivCommentStamp(
                stampId: id,
                stampUrl: PixivOfficialStamp.catalog.first(where: { $0.id == id })?.urlString
            )
        }
        let item = PixivComment(
            id: nextCommentId,
            comment: text,
            date: "2026-04-18",
            user: buildUser(id: 1),
            hasReplies: false,
            stamp: stamp
        )
        if let parentCommentId {
            var replies = commentReplies(for: parentCommentId).comments
            replies.append(item)
            repliesByComment[parentCommentId] = replies
            var list = comments(for: illustId)
            if let idx = list.firstIndex(where: { $0.id == parentCommentId }) {
                list[idx].hasReplies = true
                commentsByIllust[illustId] = list
            }
        } else {
            var list = comments(for: illustId)
            list.insert(item, at: 0)
            commentsByIllust[illustId] = list
        }
    }

    public func novelMarkers() -> PixivNovelMarkersResponse {
        let items = novelMarkersById.sorted(by: { $0.key < $1.key }).map { (nid, page) in
            PixivMarkedNovel(novel: buildNovel(id: nid), novelMarker: PixivNovelMarkerInfo(page: page))
        }
        return PixivNovelMarkersResponse(markedNovels: items, nextUrl: nil)
    }

    public func setNovelMarker(novelId: Int, page: Int) {
        novelMarkersById[novelId] = max(1, page)
    }

    public func deleteNovelMarker(novelId: Int) {
        novelMarkersById.removeValue(forKey: novelId)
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

    // MARK: - Harmless Offline Demo Novels

    private static let novelTitles = [
        "潮風の喫茶店と夏の記録",
        "星降る山の小さな天文台",
        "雨上がりの図書館で拾った栞",
        "白岸灯塔守的航海日志",
        "春の並木道と古いカメラ",
        "夕暮れの列車に揺られて",
        "静かな湖畔の週末スケッチ",
        "林间茶室的四季手记",
        "夜空とランタンの約束",
        "海辺の駅で待つ手紙",
        "朝露の庭園と小さな時計屋",
        "秋風の丘で交わした言葉",
    ]

    private static let novelSeriesTitles = [
        201: "四季手記 · 海辺と山の短編集",
        202: "白岸灯塔与星夜旅人",
        203: "雨上がりの街角メモワール",
    ]

    private static let novelTagsPool = [
        "オリジナル", "風景", "日常", "短編", "癒し", "海辺", "星空", "創作", "四季", "喫茶店",
    ]

    public func buildNovel(id: Int) -> PixivNovel {
        let safeId = max(101, id)
        let idx = (safeId - 101) % Self.novelTitles.count
        let authorId = (idx % Self.names.count) + 1
        let seriesId = 201 + (idx % 3)
        let cover = photoURL(safeId)
        let title = "\(Self.novelTitles[idx]) · 第\((safeId - 101) / 3 + 1)话"
        var tags = [
            PixivTag(name: Self.novelTagsPool[idx % Self.novelTagsPool.count], translatedName: "原创"),
            PixivTag(name: Self.novelTagsPool[(idx + 2) % Self.novelTagsPool.count], translatedName: "日常"),
            PixivTag(name: Self.novelTagsPool[(idx + 4) % Self.novelTagsPool.count], translatedName: "风景"),
        ]
        if idx == 9 {
            tags.append(PixivTag(name: "AI小説", translatedName: "AI小说"))
        }
        let caption = "潮風と柔らかな光に包まれた海辺の街で綴る、穏やかな日常の短編小説です。挿絵と一緒にゆっくりお楽しみください。"
        return PixivNovel(
            id: safeId,
            title: title,
            caption: caption,
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: cover, medium: cover, large: cover),
            createDate: Self.fixedTimestamp,
            tags: tags,
            pageCount: 3,
            textLength: 1480 + idx * 210,
            user: buildUser(id: authorId),
            series: PixivNovelSeriesRef(id: seriesId, title: Self.novelSeriesTitles[seriesId]),
            isBookmarked: novelBookmarks.contains(safeId),
            totalBookmarks: 68 + idx * 19,
            totalView: 420 + idx * 85,
            visible: true,
            totalComments: 4,
            isMuted: false,
            isMypixivOnly: false,
            isXRestricted: false,
            novelAIType: (idx == 4) ? 2 : 1
        )
    }

    public func recommendedNovels() -> PixivNovelListResponse {
        PixivNovelListResponse(novels: (101...118).map { buildNovel(id: $0) }, nextUrl: nil)
    }

    public func rankingNovels(mode: String) -> PixivNovelListResponse {
        let shift = abs(mode.hashValue) % 6
        let ids = (0..<18).map { 101 + (($0 + shift) % 18) }
        return PixivNovelListResponse(novels: ids.map { buildNovel(id: $0) }, nextUrl: nil)
    }

    public func followNovels() -> PixivNovelListResponse {
        let items = (101...118).map { buildNovel(id: $0) }.filter { following.contains($0.user.id) }
        return PixivNovelListResponse(novels: items, nextUrl: nil)
    }

    public func bookmarkedNovels() -> PixivNovelListResponse {
        let items = novelBookmarks.sorted().map { buildNovel(id: $0) }
        return PixivNovelListResponse(novels: items, nextUrl: nil)
    }

    public func userNovels(userId: Int) -> PixivNovelListResponse {
        if userId == 7 {
            return PixivNovelListResponse(novels: [], nextUrl: nil)
        }
        let items = (101...118).map { buildNovel(id: $0) }.filter { $0.user.id == userId }
        return PixivNovelListResponse(novels: items.isEmpty ? [buildNovel(id: 101), buildNovel(id: 109)] : items, nextUrl: nil)
    }

    public func novelTrendTags() -> [PixivNovelTrendTag] {
        Self.novelTagsPool.enumerated().map { idx, name in
            PixivNovelTrendTag(tag: name, translatedName: "小说", coverURL: photoURL(idx + 5))
        }
    }

    public func searchNovels(word: String, sort: String, searchAIType: Int = 0) -> PixivNovelListResponse {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items = (101...118).map { buildNovel(id: $0) }
        if !q.isEmpty {
            let matched = items.filter { n in
                n.title.lowercased().contains(q)
                    || n.user.name.lowercased().contains(q)
                    || n.tags.contains { $0.name.lowercased().contains(q) || ($0.translatedName?.lowercased().contains(q) == true) }
            }
            if !matched.isEmpty { items = matched }
        }
        if searchAIType == 1 {
            items = items.filter { !$0.isAI }
        } else if searchAIType == 2 {
            items = items.filter(\.isAI)
        }
        if sort == "date_asc" {
            items.reverse()
        } else if sort == "popular_desc" {
            items.sort { $0.totalBookmarks > $1.totalBookmarks }
        }
        return PixivNovelListResponse(novels: items, nextUrl: nil)
    }

    public func novelWebData(id: Int) -> PixivNovelWebResponse {
        let novel = buildNovel(id: id)
        let prevLink: PixivNovelNavLink? = id > 101
            ? PixivNovelNavLink(id: id - 1, viewable: true, contentOrder: "1", title: buildNovel(id: id - 1).title, coverUrl: photoURL(id - 1))
            : nil
        let nextLink: PixivNovelNavLink? = id < 118
            ? PixivNovelNavLink(id: id + 1, viewable: true, contentOrder: "3", title: buildNovel(id: id + 1).title, coverUrl: photoURL(id + 1))
            : nil
        let bodyText = """
        [chapter:第一章 · 午後の海辺にて]
        柔らかな[[rb:潮風 > しおかぜ]]が窓辺のカーテンを揺らした。遠くの水平線には白い雲がゆっくりと流れ、喫茶店のカウンターからは焙煎したばかりの珈琲の香りが漂っている。

        「今日もいい天気ですね」とマスターが微笑んだ。机の上に開いたスケッチブックの端には、昨日拾った小さな貝殻が文鎮のように置かれていた。

        [pixivimage:2]

        [newpage]
        [chapter:第二章 · 夕暮れの散歩道]
        日が傾き始める頃、石畳の小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、木々の葉擦れが静かなリズムを刻んでいる。

        [uploadedimage:demo1]

        ポケットから取り出した手紙には、次の季節にまたこの場所で再会しようと綴られていた。

        [newpage]
        [chapter:第三章 · 星降る夜の約束]
        夜のとばりが下りると、丘の上には満天の[[rb:星空 > ほしぞら]]が広がった。ランタンの温かな灯りを頼りに、二人は小さなノートへ今日の記憶を書き留めた。

        [[jumpuri:Pixiv 公式ガイド > https://www.pixiv.net]]
        """

        return PixivNovelWebResponse(
            id: String(novel.id),
            title: novel.title,
            seriesId: novel.series.id,
            seriesTitle: novel.series.title,
            seriesIsWatched: novel.series.id.map { watchedNovelSeries.contains($0) },
            userId: String(novel.user.id),
            coverUrl: novel.imageUrls.medium,
            tags: novel.tags.map(\.name),
            caption: novel.caption,
            cdate: novel.createDate,
            rating: PixivNovelRating(like: novel.totalBookmarks + 24, bookmark: novel.totalBookmarks, view: novel.totalView),
            text: bodyText,
            seriesNavigation: PixivNovelSeriesNavigation(prevNovel: prevLink, nextNovel: nextLink),
            images: [
                "demo1": PixivNovelUploadedImage(
                    novelImageId: "demo1",
                    urls: PixivNovelUploadedImageURLs(x1200: photoURL(id + 3), original: photoURL(id + 3))
                )
            ],
            illusts: [
                "2": PixivNovelEmbeddedIllustContainer(
                    illust: .init(images: PixivNovelEmbeddedIllustImages(medium: photoURL(2), original: photoURL(2)))
                )
            ],
            aiType: novel.novelAIType,
            isOriginal: novel.isOriginal
        )
    }

    public func novelSeries(seriesId: Int) -> PixivNovelSeriesResponse {
        let safeSid = Self.novelSeriesTitles.keys.contains(seriesId) ? seriesId : 201
        let all = (101...118).map { buildNovel(id: $0) }.filter { $0.series.id == safeSid }
        let author = all.first?.user ?? buildUser(id: 1)
        let detail = PixivNovelSeriesDetail(
            id: safeSid,
            title: Self.novelSeriesTitles[safeSid] ?? "演示小说系列",
            caption: "以海风、晴空与山间风景为舞台的短篇连载合集，每篇均可独立阅读。",
            isOriginal: true,
            isConcluded: safeSid == 203,
            contentCount: all.count,
            totalCharacterCount: all.reduce(0) { $0 + $1.textLength },
            user: author,
            displayText: "共 \(all.count) 话",
            novelAIType: 1,
            watchlistAdded: watchedNovelSeries.contains(safeSid)
        )
        return PixivNovelSeriesResponse(novelSeriesDetail: detail, novels: all, nextUrl: nil)
    }

    public func novelWatchlist() -> PixivNovelWatchlistResponse {
        let items: [PixivNovelWatchlistItem] = watchedNovelSeries.sorted().map { sid in
            let s = novelSeries(seriesId: sid)
            let latest = s.novels.last
            return PixivNovelWatchlistItem(
                id: sid,
                title: s.novelSeriesDetail.title,
                url: latest?.imageUrls.medium,
                maskText: nil,
                publishedContentCount: s.novels.count,
                lastPublishedContentDatetime: Self.fixedTimestamp,
                latestContentId: latest?.id ?? 101,
                user: s.novelSeriesDetail.user
            )
        }
        return PixivNovelWatchlistResponse(series: items, nextUrl: nil)
    }

    public func setNovelBookmark(novelId: Int, bookmarked: Bool) {
        if bookmarked { novelBookmarks.insert(novelId) } else { novelBookmarks.remove(novelId) }
    }

    public func setNovelWatchlist(seriesId: Int, add: Bool) {
        if add { watchedNovelSeries.insert(seriesId) } else { watchedNovelSeries.remove(seriesId) }
    }

    public func novelComments(for novelId: Int) -> [PixivComment] {
        if let existing = commentsByNovel[novelId] { return existing }
        let seeded: [PixivComment] = [
            PixivComment(
                id: novelId * 100 + 1,
                comment: "情景描写がとても美しくて、潮風の匂いまで伝わってくるようでした！",
                date: "2026-04-18",
                user: buildUser(id: 2),
                hasReplies: false
            ),
            PixivComment(
                id: novelId * 100 + 2,
                comment: "挿絵と文章の雰囲気がぴったりですね。次のお話も楽しみにしています。",
                date: "2026-04-17",
                user: buildUser(id: 4),
                hasReplies: false
            ),
            PixivComment(
                id: novelId * 100 + 3,
                comment: "节奏很温柔，读起来非常治愈，期待续篇！",
                date: "2026-04-16",
                user: buildUser(id: 6),
                hasReplies: false
            ),
        ]
        commentsByNovel[novelId] = seeded
        return seeded
    }

    public func postNovelComment(
        novelId: Int,
        text: String,
        parentCommentId: Int? = nil,
        stampId: Int? = nil
    ) {
        nextCommentId += 1
        let stamp = stampId.map { id in
            PixivCommentStamp(
                stampId: id,
                stampUrl: PixivOfficialStamp.catalog.first(where: { $0.id == id })?.urlString
            )
        }
        let item = PixivComment(
            id: nextCommentId,
            comment: text,
            date: "2026-04-18",
            user: buildUser(id: 1),
            hasReplies: false,
            stamp: stamp
        )
        if let parentCommentId {
            var replies = commentReplies(for: parentCommentId).comments
            replies.append(item)
            repliesByComment[parentCommentId] = replies
            var list = novelComments(for: novelId)
            if let idx = list.firstIndex(where: { $0.id == parentCommentId }) {
                list[idx].hasReplies = true
                commentsByNovel[novelId] = list
            }
        } else {
            var list = novelComments(for: novelId)
            list.insert(item, at: 0)
            commentsByNovel[novelId] = list
        }
    }
}
