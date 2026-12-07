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
    public static let fixedTimestamp = "2026-12-06T20:15:00+09:00"

    private static let names = [
        "凪咲ハル", "小鳥遊みお", "蒼井レン", "shiori*",
        "kuroha_7", "柚木そら", "mira.sketch", "星見カナタ",
    ]
    private static let accounts = [
        "nagisaki_haru", "takanashi_mio", "aoi_ren_art", "shiori_illust",
        "kuroha_works", "yuzuki_sora", "mira_sketch", "hoshimi_kanata",
    ]
    private static let regions = [
        "Tokyo", "Osaka", "Kyoto", "Kanagawa",
        "Fukuoka", "Sapporo", "Tokyo", "Nagoya",
    ]
    private static let bios = [
        "青空と海辺の風景、透明感のある少女イラストを描いています。お仕事のご連絡はプロフィール記載のメールまで。無断転載・AI学習禁止。",
        "オリジナル中心に喫茶店や日常のひとコマを描いてます☕️ フォロー・ブクマ励みになります！作品集はBOOTHにて頒布中。",
        "ファンタジー背景と光影表現が好きです。水彩ブラシで温かみのある世界を描いています。Skeb受付中！",
        "ボカロと創作イラストを描いています🎵 ライブ衣装や季節イラスト多めです。リクエストいつもありがとうございます！",
        "夕暮れ・星空・雨上がりの街並みなど、少しノスタルジックな風景を描きます。画集『夏色ノスタルジア』発売中。",
        "和風・浴衣・季節の花をテーマに描いています🌸 たまに短編小説や挿絵も投稿してます。",
        "Original character illustrations, street fashion, and pastel studies. Thank you for every bookmark and comment!",
        "夜空と魔法少女、静かな町の情景を描いています✨ 連作シリーズ『星降る窓辺』更新中。",
    ]
    private static let extraTitles = [
        "風の吹く丘で", "放課後の図書室", "茜色の帰り道", "雨音とクリームソーダ",
        "銀世界のメモリー", "夜明けのプラネタリウム", "花びらの舞う中庭", "青い夏を閉じ込めて",
        "Starlight Promenade", "静かな港町の朝", "木漏れ日のベンチ", "紫陽花の咲く路地裏",
        "真夜中のアトリエ", "潮風と白いワンピース", "秋風の通学路", "ガラス玉の夏休み",
        "Morning Coffee Sketch", "星屑のランタン", "雨上がりの踏切", "春霞の向こう側",
        "午後のレコードショップ", "紅い鳥居と夕凪", "月の見えるベランダ", "Pastel Daydream",
        "雲海を越える列車", "初夏の風鈴", "雪解けの駅ホーム", "ひまわり畑の記憶",
        "Twilight Rooftop", "硝子窓の雨粒", "古い時計塔の下で", "夏の終わりの線香花火",
        "碧い海の記憶", "白い自転車と坂道", "宵闇のランデブー", "Mint Breeze Study",
        "桜並木と制服", "星降る夜の約束", "喫茶店の窓際席", "茜空と観覧車",
        "霧の朝の森", "夏の入道雲", "紙飛行機と青空", "Quiet Harbor Light",
        "雨宿りのバス停", "夜風に揺れるカーテン", "秋の古書店めぐり", "初雪の並木道",
        "薄明の海岸線", "窓辺の黒猫", "琥珀色のティーカップ", "Summer Breeze 2026",
    ]
    private static let longTitles = [
        "静かな海辺の喫茶店で過ごした夏の午後と、窓の外に広がる入道雲のスケッチ記録",
        "雨上がりの石畳と紫陽花の小道で見つけた木漏れ日・制作メモ＆メイキング付き",
        "A Quiet Afternoon Walk Along the Harbor Station — Watercolor & Light Study",
        "星降る夜の天文台とランタンの灯り：冬コミ新刊イラスト集の表紙イラスト",
    ]
    private static let tagTranslations: [String: String] = [
        "オリジナル": "original",
        "風景": "scenery",
        "女の子": "girl",
        "初音ミク": "Hatsune Miku",
        "雪ミク": "Snow Miku",
        "VOCALOID": "VOCALOID",
        "青空": "blue sky",
        "夕焼け": "sunset",
        "海辺": "seaside",
        "星空": "starry sky",
        "喫茶店": "cafe",
        "水彩": "watercolor",
        "桜": "cherry blossoms",
        "夏": "summer",
        "夏休み": "summer vacation",
        "冬": "winter",
        "紅葉": "autumn leaves",
        "和風": "Japanese style",
        "浴衣": "yukata",
        "紫陽花": "hydrangea",
        "セーラー服": "sailor uniform",
        "メイド": "maid",
        "猫耳": "cat ears",
        "魔女": "witch",
        "エルフ": "elf",
        "巫女": "shrine maiden",
        "ファンタジー": "fantasy",
        "テックウェア": "techwear",
        "ポップ": "pop",
        "宇宙服": "spacesuit",
        "入道雲": "cumulonimbus",
        "蛍": "fireflies",
        "日常": "daily life",
        "落書き": "doodle",
        "創作": "original work",
        "スケッチ": "sketch",
        "背景": "background",
        "透明感": "transparency",
        "ノスタルジー": "nostalgia",
    ]
    private static let foreignTags = [
        "オリジナル", "風景", "女の子", "桜", "夏休み", "夕焼け",
        "海辺", "星空", "喫茶店", "水彩", "透明感", "背景",
    ]
    private static let themes = [
        "日常", "青空", "紫陽花", "浴衣", "紅葉", "和風", "魔女", "ファンタジー",
        "入道雲", "セーラー服", "猫耳", "メイド", "雪ミク", "初音ミク", "VOCALOID", "ノスタルジー",
        "スケッチ", "創作", "落書き", "蛍", "夏", "冬", "ポップ", "テックウェア",
    ]
    private static let drawingTools: [[String]] = [
        ["CLIP STUDIO PAINT"],
        ["CLIP STUDIO PAINT EX"],
        ["Procreate"],
        ["CLIP STUDIO PAINT", "Photoshop"],
        ["SAI2"],
        ["Photoshop"],
        ["ibisPaint X"],
    ]
    private static let captions = [
        "光の表現と空気感にこだわって描きました✨<br />ブクマ・いいね・コメントいつも励みになっています！",
        "週末に訪れた静かな喫茶店をイメージして描いたオリジナル作品です☕️ 差分は後ほど追加予定です。",
        "Painted with soft watercolor brushes to capture that quiet golden-hour atmosphere. Thank you for viewing!",
        "季節の節目に合わせて描いた一枚です。背景の雲と逆光のグラデーションを丁寧に塗り込みました🎨",
        "以前から描きたかった構図にようやく挑戦できました！よければ高解像度で細部まで見てもらえると嬉しいです。",
        "画集『星降る窓辺』収録予定の描き下ろしイラストです。感想などいただけたら飛び跳ねて喜びます！",
    ]
    private static let createTimestamps = [
        "2026-12-06T21:10:00+09:00",
        "2026-12-06T18:45:00+09:00",
        "2026-12-05T22:30:00+09:00",
        "2026-12-05T14:20:00+09:00",
        "2026-12-04T20:05:00+09:00",
        "2026-12-03T19:40:00+09:00",
        "2026-12-02T23:15:00+09:00",
        "2026-12-01T17:50:00+09:00",
        "2026-11-30T21:00:00+09:00",
        "2026-11-28T16:35:00+09:00",
        "2026-11-26T20:25:00+09:00",
        "2026-11-24T19:10:00+09:00",
    ]

    private var bookmarks: Set<Int> = [1, 3, 5, 8, 11, 14, 17, 23, 29]
    private var bookmarkRestrictByIllust: [Int: String] = [:]
    private var bookmarkTagsByIllust: [Int: [String]] = [
        1: ["初音ミク", "青空"],
        3: ["風景", "夕焼け"],
        5: ["雪ミク", "星空"],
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
            account: Self.accounts[idx],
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
        let cycle = (clampedId - 1) / max(1, shuffledArtworks.count)
        if clampedId % 12 == 10 {
            title = Self.longTitles[(clampedId / 12) % Self.longTitles.count]
        } else if cycle == 0 && !art.title.isEmpty {
            title = art.title
        } else {
            title = Self.extraTitles[(clampedId - 1) % Self.extraTitles.count]
        }

        let metaPages: [PixivMetaPage] = multiPage ? (0..<pageCount).map { pageIdx in
            let p = photoURL(clampedId + pageIdx)
            return PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p))
        } : []

        let foreign1 = Self.foreignTags[(clampedId - 1) % Self.foreignTags.count]
        let foreign2 = Self.foreignTags[(clampedId + 3) % Self.foreignTags.count]
        var tags: [PixivTag] = []
        var seenTags = Set<String>()
        for artTag in art.tags where seenTags.insert(artTag).inserted {
            tags.append(PixivTag(name: artTag, translatedName: Self.tagTranslations[artTag]))
        }
        if seenTags.insert(foreign1).inserted {
            tags.append(PixivTag(name: foreign1, translatedName: Self.tagTranslations[foreign1]))
        }
        if tags.count < 5, seenTags.insert(foreign2).inserted {
            tags.append(PixivTag(name: foreign2, translatedName: Self.tagTranslations[foreign2]))
        }
        if isOfficialAI && clampedId % 14 == 0 {
            tags.append(PixivTag(name: "AIイラスト", translatedName: "AI illustration"))
        } else if isTagOnlyAI {
            tags.append(PixivTag(name: "AI生成", translatedName: "AI-generated"))
        }
        if clampedId % 18 == 0 {
            tags.append(PixivTag(name: "ネタバレ", translatedName: "spoiler"))
        }
        if forceNsfw {
            tags.append(PixivTag(name: "R-18", translatedName: "R-18"))
        }

        let organicSeed = Self.stableSeed("stats-\(clampedId)")
        let totalBookmarks = 320 + (organicSeed % 18_400)
        let totalView = totalBookmarks * (4 + (organicSeed % 5)) + (organicSeed % 940)
        if totalBookmarks >= 5_000, let primaryTag = art.tags.first {
            let milestoneTag = "\(primaryTag)5000users入り"
            if seenTags.insert(milestoneTag).inserted {
                tags.append(PixivTag(name: milestoneTag, translatedName: nil))
            }
        } else if totalBookmarks >= 1_000, let primaryTag = art.tags.first {
            let milestoneTag = "\(primaryTag)1000users入り"
            if seenTags.insert(milestoneTag).inserted {
                tags.append(PixivTag(name: milestoneTag, translatedName: nil))
            }
        }

        let tools = isToolOnlyAI ? ["Stable Diffusion"] : Self.drawingTools[(clampedId - 1) % Self.drawingTools.count]
        let caption = Self.captions[(clampedId - 1) % Self.captions.count]
        let createDate = Self.createTimestamps[(clampedId - 1) % Self.createTimestamps.count]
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
            createDate: createDate,
            pageCount: pageCount,
            width: w,
            height: h,
            sanityLevel: forceNsfw ? 6 : 2,
            xRestrict: forceNsfw ? 1 : 0,
            series: clampedId % 9 == 0 ? PixivIllustSeriesSummary(id: (clampedId % 7) + 1, title: "星降る窓辺") : nil,
            metaSinglePage: multiPage ? nil : PixivMetaSinglePage(originalImageUrl: imgPath),
            metaPages: metaPages,
            totalView: totalView,
            totalBookmarks: totalBookmarks,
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

    /// Pins a specific gallery artwork to slot 1 (`id == 1`, single-page non-ugoira) so both initial
    /// presentation and subsequent `illustDetail(id: 1)` calls display the exact requested artwork.
    public func illust(forArtworkFile file: String) -> PixivIllust {
        if let idx = shuffledArtworks.firstIndex(where: { $0.file == file }), idx != 0 {
            shuffledArtworks.swapAt(0, idx)
        }
        return buildIllust(id: 1)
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
        let idx = (((userId - 1) % Self.names.count) + Self.names.count) % Self.names.count
        let user = buildUser(id: userId)
        let banner = photoURL(userId + 10)
        let followCounts = [142, 89, 234, 67, 318, 115, 54, 196]
        let illustCounts = [86, 124, 64, 152, 93, 71, 48, 108]
        let bookmarkCounts = [640, 420, 910, 530, 1280, 390, 275, 760]
        let handle = Self.accounts[idx]
        let profile = PixivUserProfile(
            webpage: "https://www.pixiv.net/users/\(userId)",
            region: Self.regions[idx],
            totalFollowUsers: followCounts[idx],
            totalIllusts: illustCounts[idx],
            totalManga: 12 + idx * 3,
            totalNovels: userId == 7 ? 0 : 9,
            totalIllustBookmarksPublic: bookmarkCounts[idx],
            backgroundImageUrl: banner,
            twitterAccount: handle,
            twitterUrl: "https://x.com/\(handle)",
            isPremium: idx % 3 == 0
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
        var counts: [String: Int] = ["オリジナル": max(1, bookmarks.count), "風景": 6, "初音ミク": 4, "星空": 3]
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
            mutedTags: [PixivMutedTag(name: "ネタバレ")],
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
            result.append(PixivTrendTag(tag: tag, translatedName: Self.tagTranslations[tag], illust: buildIllust(id: i + 1)))
        }
        for (i, theme) in Self.themes.enumerated() {
            result.append(PixivTrendTag(tag: theme, translatedName: Self.tagTranslations[theme], illust: buildIllust(id: i + 13)))
        }
        return result
    }

    public func autocomplete(word: String) -> [PixivTag] {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = Self.foreignTags + Self.themes
        let matched = q.isEmpty ? Array(pool.prefix(12)) : pool.filter { $0.lowercased().contains(q) }
        return Array((matched.isEmpty ? Array(pool.prefix(6)) : matched).prefix(12)).map {
            PixivTag(name: $0, translatedName: Self.tagTranslations[$0])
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

    public func spotlightArticles(language: AppLanguage = .zhCN) -> PixivSpotlightResponse {
        let isEN = (language == .enUS)
        let isJA = (language == .ja)
        var list: [PixivSpotlightArticle] = [
            PixivSpotlightArticle(
                id: 1,
                title: isEN
                    ? "Blue Skies & Summer Light - Original Illustration Feature -"
                    : (isJA ? "青空と夏の光 - オリジナルイラスト特集 -" : "青空与夏日微光 - 原创插画特辑 -"),
                pureTitle: isEN ? "Original Illustration Feature" : (isJA ? "オリジナルイラスト特集" : "原创插画特辑"),
                thumbnail: photoURL(1),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/1",
                publishDate: "2026-12-01",
                category: "spotlight",
                subcategoryLabel: isEN ? "Illust" : (isJA ? "イラスト" : "插画")
            ),
            PixivSpotlightArticle(
                id: 12176,
                title: isEN
                    ? "[Artist's Spotlight] Haru Nagisaki: Painting Sea Breeze & Clear Skies"
                    : "【Artist's Spotlight】凪咲ハル専訪：青空と海風を描く透明感の秘密",
                pureTitle: isEN ? "Haru Nagisaki Interview" : "凪咲ハル専訪",
                thumbnail: photoURL(9),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12176",
                publishDate: "2026-11-30",
                category: "inspiration",
                subcategoryLabel: isEN ? "Interview" : (isJA ? "インタビュー" : "专访")
            ),
            PixivSpotlightArticle(
                id: 12231,
                title: isEN
                    ? "Keeping Your Creative Rhythm: Advice Column for Illustrators"
                    : (isJA ? "自分のペースで描き続けるための創作コラム" : "「担心冷门题材没人看？」保持热爱与节奏的创作随笔"),
                pureTitle: isEN ? "Creator Advice Column" : (isJA ? "創作コラム" : "创作者咨询专栏"),
                thumbnail: photoURL(14),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12231",
                publishDate: "2026-11-29",
                category: "inspiration",
                subcategoryLabel: isEN ? "Column" : (isJA ? "コラム" : "专栏")
            ),
            PixivSpotlightArticle(
                id: 12259,
                title: isEN
                    ? "[pixiv Encyclopedia Ranking] Nov 2026 - Trending Art Keywords"
                    : (isJA ? "【pixiv百科事典 閲覧ランキング】2026年11月" : "【pixiv百科全书 浏览排行榜】2026年11月 - 风景光影热词上榜！"),
                pureTitle: isEN ? "Nov Encyclopedia Ranking" : (isJA ? "11月閲覧ランキング" : "11月百科浏览排行榜"),
                thumbnail: photoURL(16),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12259",
                publishDate: "2026-11-29",
                category: "inspiration",
                subcategoryLabel: isEN ? "News" : (isJA ? "ニュース" : "趣闻")
            ),
            PixivSpotlightArticle(
                id: 11634,
                title: isEN
                    ? "Translated Short Manga Selection [11] - Warm Slice of Life -"
                    : (isJA ? "癒やしの日常ショートマンガ特集 [11]" : "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -"),
                pureTitle: isEN ? "Short Manga Selection" : (isJA ? "日常マンガ特集" : "汉化漫画作品特辑"),
                thumbnail: photoURL(3),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/11634",
                publishDate: "2026-11-28",
                category: "spotlight",
                subcategoryLabel: isEN ? "Manga" : (isJA ? "マンガ" : "漫画")
            ),
            PixivSpotlightArticle(
                id: 9567,
                title: isEN
                    ? "5-Step Transparent Watercolor Painting Tutorial Feature"
                    : (isJA ? "5ステップで描く透明水彩メイキング特集" : "竟然这么简单！？ - 只需五步的水彩绘画教程特辑 -"),
                pureTitle: isEN ? "5-Step Watercolor Guide" : (isJA ? "透明水彩講座" : "五步水彩教程"),
                thumbnail: photoURL(7),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9567",
                publishDate: "2026-11-27",
                category: "tutorial",
                subcategoryLabel: isEN ? "Tutorial" : (isJA ? "講座" : "画法教程")
            ),
            PixivSpotlightArticle(
                id: 9502,
                title: isEN
                    ? "Coloring Mini-Class: Luminous Pastel Shading Process"
                    : (isJA ? "透明感パステル塗りの制作プロセス特集" : "上色小讲座！ - 透明水彩创作过程特辑 -"),
                pureTitle: isEN ? "Pastel Shading Process" : (isJA ? "塗りメイキング" : "透明水彩创作过程"),
                thumbnail: photoURL(11),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9502",
                publishDate: "2026-11-26",
                category: "tutorial",
                subcategoryLabel: isEN ? "Making" : (isJA ? "メイキング" : "创作过程")
            ),
            PixivSpotlightArticle(
                id: 9599,
                title: isEN
                    ? "Floral Cover Backgrounds & Textures for Novel Creators"
                    : (isJA ? "小説表紙に使える花の背景素材特集" : "为故事增添花样 - 花元素小说封面素材特辑 -"),
                pureTitle: isEN ? "Floral Cover Materials" : (isJA ? "表紙素材特集" : "花元素封面素材"),
                thumbnail: photoURL(13),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9599",
                publishDate: "2026-11-25",
                category: "tutorial",
                subcategoryLabel: isEN ? "Materials" : (isJA ? "素材" : "素材")
            ),
            PixivSpotlightArticle(
                id: 539,
                title: isEN
                    ? "[Novel Covers] Starlight & Seaside Story Illustrators"
                    : (isJA ? "【小説表紙】星海と海辺を描く装画作家特集" : "【小说封面】清晨星海封面作家特辑"),
                pureTitle: isEN ? "Novel Cover Illustrators" : (isJA ? "小説表紙作家特集" : "小说封面作家特辑"),
                thumbnail: photoURL(15),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/539",
                publishDate: "2026-11-24",
                category: "spotlight",
                subcategoryLabel: isEN ? "Novel" : (isJA ? "小説" : "小说")
            ),
            PixivSpotlightArticle(
                id: 12288,
                title: isEN
                    ? "2026 Soothing Scenery Illustration Features Roundup"
                    : (isJA ? "2026年 癒やしの風景イラスト特集まとめ" : "2026 年度治愈系风景插画特辑合集"),
                pureTitle: isEN ? "2026 Scenery Roundup" : (isJA ? "風景特集まとめ" : "治愈系风景特辑合集"),
                thumbnail: photoURL(5),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12288",
                publishDate: "2026-11-23",
                category: "spotlight",
                subcategoryLabel: isEN ? "Roundup" : (isJA ? "まとめ" : "特辑合集")
            ),
        ]
        for idx in 2...10 {
            let titleBase = Self.extraTitles[(idx - 1) % Self.extraTitles.count]
            list.append(PixivSpotlightArticle(
                id: idx,
                title: isEN ? "\(titleBase) - Illustration Feature -" : "\(titleBase) - 插画特辑 -",
                pureTitle: titleBase,
                thumbnail: photoURL(idx),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/\(idx)",
                publishDate: "2026-11-\(String(format: "%02d", max(1, 22 - idx)))",
                category: "spotlight",
                subcategoryLabel: isEN ? "Illust" : (isJA ? "イラスト" : "插画")
            ))
        }
        return PixivSpotlightResponse(spotlightArticles: list, nextUrl: nil)
    }

    public func watchlistManga() -> PixivWatchlistMangaResponse {
        let seriesTitles = [
            "星降る窓辺", "海辺の喫茶店メモワール", "雨上がりの紫陽花日和",
            "古書店とラベンダーの記憶", "夕暮れ無人駅ダイアリー", "見習い魔女の星図鑑", "夏色ノスタルジア",
        ]
        let series = watchedSeries.sorted().map { sid -> PixivWatchlistMangaSeries in
            let authorId = ((sid - 1) % Self.names.count) + 1
            return PixivWatchlistMangaSeries(
                id: sid,
                title: seriesTitles[(sid - 1) % seriesTitles.count],
                url: photoURL(sid + 4),
                maskText: nil,
                publishedContentCount: 8,
                lastPublishedContentTimestamp: "2026-12-04",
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
            title: "星降る窓辺 Vol.\(seriesId)",
            caption: "季節ごとの光影と少女たちを描くオリジナル連作イラスト集。",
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
                comment: "光の使い方が本当に素敵です！夏の風を感じました✨",
                date: "2026-12-06",
                user: buildUser(id: 2),
                hasReplies: true
            ),
            PixivComment(
                id: illustId * 100 + 2,
                comment: "The pastel color palette and brushwork on the clouds are breathtaking!",
                date: "2026-12-05",
                user: PixivUser(
                    id: 3,
                    name: "あめいろ珈琲＠お仕事募集中",
                    account: "ameiro_coffee",
                    profileImageUrls: PixivProfileImageUrls(medium: avatarURL(3))
                ),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 3,
                comment: "構図がとても綺麗ですね。ずっと見ていたくなります。",
                date: "2026-12-04",
                user: buildUser(id: 4),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 4,
                comment: "色合いが優しくてすごく癒されます！次回作も楽しみにしてます！",
                date: "2026-12-03",
                user: buildUser(id: 5),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 5,
                comment: "逆光の表現が神すぎる…ブクマしました！",
                date: "2026-12-02",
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
        "潮風の喫茶店と、夏の終わりの約束",
        "星降る丘の小さな天文台",
        "雨上がりの古書店で拾った栞",
        "白銀の灯台守と七通の手紙",
        "春の並木道とフィルムカメラ",
        "夕暮れの海辺列車に揺られて",
        "紫陽花の路地と傘を忘れた午後",
        "見習い魔女と星屑のレシピ",
        "夜空とランタンの夏祭り",
        "無人駅のベンチで待つ君へ",
        "朝露の庭園と古い懐中時計",
        "秋風の丘で交わした合言葉",
        "雪ミクと真冬のプラネタリウム",
        "窓辺のメロンソーダと秘密基地",
        "蛍火の鉄塔と十七歳の夏",
        "硝子瓶に詰めた入道雲",
        "放課後のアトリエと青い絵の具",
        "薄明の防波堤で聴いた波音",
    ]

    private static let novelSeriesTitles = [
        201: "星降る海辺の短編集",
        202: "白銀の灯台と星夜旅人",
        203: "雨上がりの街角メモワール",
    ]

    private static let novelTagsPool = [
        "オリジナル", "恋愛", "青春", "短編", "ファンタジー", "日常", "星空", "海辺", "切ない", "喫茶店",
    ]

    public func buildNovel(id: Int) -> PixivNovel {
        let safeId = max(101, id)
        let idx = (safeId - 101) % Self.novelTitles.count
        let authorId = (idx % Self.names.count) + 1
        let seriesId = 201 + (idx % 3)
        let cover = photoURL(safeId)
        let title = Self.novelTitles[idx]
        let t1 = Self.novelTagsPool[idx % Self.novelTagsPool.count]
        let t2 = Self.novelTagsPool[(idx + 2) % Self.novelTagsPool.count]
        let t3 = Self.novelTagsPool[(idx + 4) % Self.novelTagsPool.count]
        var tags = [
            PixivTag(name: t1, translatedName: Self.tagTranslations[t1]),
            PixivTag(name: t2, translatedName: Self.tagTranslations[t2]),
            PixivTag(name: t3, translatedName: Self.tagTranslations[t3]),
        ]
        if idx == 9 {
            tags.append(PixivTag(name: "AI小説", translatedName: "AI novel"))
        }
        let caption = "潮風と柔らかな光に包まれた海辺の街で綴る、少し切なくて温かい青春短編です。挿絵と一緒にゆっくりお楽しみください。"
        let novelSeed = Self.stableSeed("novel-\(safeId)")
        let totalBookmarks = 180 + (novelSeed % 4_200)
        let totalView = totalBookmarks * 6 + (novelSeed % 850)
        return PixivNovel(
            id: safeId,
            title: title,
            caption: caption,
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: cover, medium: cover, large: cover),
            createDate: Self.createTimestamps[idx % Self.createTimestamps.count],
            tags: tags,
            pageCount: 3,
            textLength: 3_420 + idx * 640,
            user: buildUser(id: authorId),
            series: PixivNovelSeriesRef(id: seriesId, title: Self.novelSeriesTitles[seriesId]),
            isBookmarked: novelBookmarks.contains(safeId),
            totalBookmarks: totalBookmarks,
            totalView: totalView,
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
            PixivNovelTrendTag(tag: name, translatedName: Self.tagTranslations[name], coverURL: photoURL(idx + 5))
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

        氷の入ったメロンソーダの中で、細かい泡が光を受けながら次々と浮かび上がっていく。通りを挟んだ向こう側の防波堤では、制服姿の学生たちが自転車を押しながら笑い合っていた。

        ページをめくると、少し滲んだ水彩の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。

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
            title: Self.novelSeriesTitles[safeSid] ?? "星降る海辺の短編集",
            caption: "海風と季節の情景を舞台にしたオリジナル短編連作集です。どの話からでもお読みいただけます。",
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
