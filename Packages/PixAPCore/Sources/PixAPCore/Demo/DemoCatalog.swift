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
        "オリジナル中心に喫茶店や猫耳、日常のひとコマとショート漫画を描いてます☕️ 作品集はBOOTHにて頒布中。",
        "王道アニメ塗りの女の子や放課後ショート漫画、メカ線画を描いています✏️ Skeb受付中！",
        "ポップな音楽イラストやオリジナルキャラクターを描いています🎵 ライブ衣装や高彩度グラフィック多めです！",
        "ドット絵・80sレトロセル画・夜の街並みなど、少しノスタルジックな情景を描きます。画集『雨夜のスケッチ』発売中。",
        "和風・浴衣・巫女・現代浮世絵をテーマに描いています🌸 たまに季節の短編小説も投稿してます。",
        "Original character illustrations, Y2K streetwear, and minimal pastel flat studies. Thank you for every bookmark!",
        "夜空とキャンプ、無重力や天文台など静かな星の情景を描いています✨ 連作『星降る丘』更新中。",
    ]
    private static let tagTranslations: [String: String] = [
        "オリジナル": "original",
        "風景": "scenery",
        "女の子": "girl",
        "ライブ": "live stage",
        "雪": "snow",
        "ショートヘア": "short hair",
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
        "猫": "cat",
        "狐": "fox",
        "魔女": "witch",
        "星地図": "star map",
        "巫女": "shrine maiden",
        "ファンタジー": "fantasy",
        "テックウェア": "techwear",
        "ファッション": "fashion",
        "ポップ": "pop",
        "音楽": "music",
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
        "ツインテール": "twin tails",
        "ドット絵": "pixel art",
        "レトロ": "retro",
        "版画": "woodblock print",
        "アイソメトリック": "isometric",
        "メカ": "mecha",
        "SF": "sci-fi",
        "キャンプ": "camping",
        "夜": "night",
        "漫画": "manga",
        "4コマ": "4-koma",
        "恋愛": "romance",
        "青春": "youth",
        "短編": "short story",
        "切ない": "bittersweet",
        "秋": "autumn",
        "狐耳": "fox ears",
        "ゲーム画面風": "game screen",
        "設定資料": "character sheet",
        "キャラクターデザイン": "character design",
        "雑誌風": "magazine cover",
        "ちびキャラ": "chibi",
        "グッズ": "merchandise",
        "アクスタ": "acrylic standee",
        "持ち物": "everyday carry",
        "食べ物": "food",
        "スイーツ": "sweets",
        "断面図": "cutaway",
    ]
    private static let tagTranslationsZhHans: [String: String] = [
        "オリジナル": "原创",
        "風景": "风景",
        "女の子": "女孩子",
        "ライブ": "演唱会",
        "ショートヘア": "短发",
        "青空": "蓝天",
        "夕焼け": "夕阳",
        "海辺": "海边",
        "喫茶店": "咖啡馆",
        "水彩": "水彩画",
        "桜": "樱花",
        "夏": "夏天",
        "夏休み": "暑假",
        "冬": "冬天",
        "紅葉": "红叶",
        "和風": "和风",
        "紫陽花": "绣球花",
        "セーラー服": "水手服",
        "メイド": "女仆",
        "猫": "猫咪",
        "狐": "狐狸",
        "星地図": "星图",
        "ファンタジー": "奇幻",
        "テックウェア": "机能风",
        "ファッション": "时尚",
        "ポップ": "流行",
        "音楽": "音乐",
        "宇宙服": "宇航服",
        "入道雲": "积雨云",
        "蛍": "萤火虫",
        "落書き": "涂鸦",
        "創作": "创作",
        "スケッチ": "素描",
        "ノスタルジー": "怀旧",
        "ツインテール": "双马尾",
        "ドット絵": "像素画",
        "レトロ": "复古",
        "アイソメトリック": "等距视角",
        "メカ": "机甲",
        "SF": "科幻",
        "キャンプ": "露营",
        "夜": "夜晚",
        "4コマ": "四格",
        "恋愛": "恋爱",
        "短編": "短篇",
        "切ない": "酸涩",
        "秋": "秋天",
        "ゲーム画面風": "游戏画面风",
        "設定資料": "设定资料",
        "キャラクターデザイン": "角色设计",
        "雑誌風": "杂志风",
        "ちびキャラ": "Q版",
        "グッズ": "周边",
        "アクスタ": "亚克力立牌",
        "持ち物": "随身物品",
        "食べ物": "美食",
        "スイーツ": "甜点",
        "断面図": "剖面图",
    ]
    private static func translatedTag(for raw: String, language: AppLanguage) -> String? {
        switch language {
        case .zhCN, .zhTW:
            guard let zh = Self.tagTranslationsZhHans[raw], zh != raw else { return nil }
            return zh
        case .ja:
            return nil
        case .enUS, .ko:
            return Self.tagTranslations[raw]
        }
    }
    private static let foreignTags = [
        "オリジナル", "青空", "ドット絵", "ポップ", "和風", "音楽",
        "セーラー服", "喫茶店", "星空", "風景", "テックウェア", "猫耳",
    ]
    private static let themes = [
        "透明感", "ツインテール", "日常", "浴衣", "紅葉", "設定資料", "グッズ", "スイーツ",
        "アイソメトリック", "メカ", "キャンプ", "雪", "ライブ", "落書き", "漫画", "4コマ",
        "宇宙服", "ファンタジー", "メイド", "入道雲", "蛍", "夏", "冬", "夕焼け",
    ]
    private static let drawingTools: [[String]] = [
        ["CLIP STUDIO PAINT"],
        ["CLIP STUDIO PAINT EX"],
        ["Procreate"],
        ["CLIP STUDIO PAINT", "Photoshop"],
        ["SAI2"],
        ["Aseprite"],
        ["ibisPaint X"],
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

    struct DemoMangaDefinition {
        let id: Int
        let title: String
        let authorId: Int
        let pageFiles: [String]
        let tags: [String]
        let caption: String
        let seriesId: Int?
        let seriesTitle: String?
    }

    static let mangaCatalog: [DemoMangaDefinition] = [
        DemoMangaDefinition(
            id: 1001,
            title: "放課後のメロンソーダ約束",
            authorId: 2,
            pageFiles: ["manga-05-p1.jpg", "manga-05-p2.jpg", "manga-05-p3.jpg"],
            tags: ["漫画", "日常", "喫茶店", "セーラー服", "オリジナル"],
            caption: "放課後の純喫茶でメロンソーダと苺ケーキを分け合うフルカラー3ページ短編漫画です🍈🍰 ぜひスワイプ＆画像翻訳でも読んでみてください！",
            seriesId: 2,
            seriesTitle: "放課後の純喫茶メモ"
        ),
        DemoMangaDefinition(
            id: 1002,
            title: "締切とねこ",
            authorId: 5,
            pageFiles: ["manga-06.jpg"],
            tags: ["漫画", "4コマ", "猫", "創作", "日常"],
            caption: "「あと一時間で原稿が終わるぞ…！」からの猫ちゃん乱入モノクロ4コマ漫画🐈",
            seriesId: 3,
            seriesTitle: "作画デスクの日常"
        ),
        DemoMangaDefinition(
            id: 1003,
            title: "新刊と即売会の朝",
            authorId: 3,
            pageFiles: ["manga-07.jpg"],
            tags: ["漫画", "4コマ", "創作", "日常", "オリジナル"],
            caption: "初めて新刊とアクスタを頒布した即売会の朝の思い出フルカラー4コマ✨",
            seriesId: 1,
            seriesTitle: "放課後スケッチ部"
        ),
        DemoMangaDefinition(
            id: 1004,
            title: "放課後のラムネ",
            authorId: 3,
            pageFiles: ["manga-01-p1.jpg", "manga-01-p2.jpg", "manga-01-p3.jpg"],
            tags: ["漫画", "日常", "セーラー服", "夏", "オリジナル"],
            caption: "放課後の自販機と川原でラムネを飲むだけの3ページ短編漫画です🫧 続きもゆるく描いていく予定です。",
            seriesId: 1,
            seriesTitle: "放課後スケッチ部"
        ),
        DemoMangaDefinition(
            id: 1005,
            title: "猫耳喫茶の研修日記",
            authorId: 2,
            pageFiles: ["manga-02-p1.jpg", "manga-02-p2.jpg", "manga-02-p3.jpg"],
            tags: ["漫画", "猫耳", "喫茶店", "日常", "オリジナル"],
            caption: "新人猫耳店員と看板三毛猫のほのぼの喫茶店ショート漫画☕️ 三段アイス運びに奮闘する回！",
            seriesId: 2,
            seriesTitle: "猫耳喫茶の研修日記"
        ),
        DemoMangaDefinition(
            id: 1006,
            title: "急な雨とミニ傘",
            authorId: 3,
            pageFiles: ["manga-03.jpg"],
            tags: ["漫画", "4コマ", "日常", "セーラー服", "女の子"],
            caption: "下校時ににわか雨が降ったのにミニ折りたたみ傘しか持ってなかったフルカラー4コマ☔️🌈",
            seriesId: 1,
            seriesTitle: "放課後スケッチ部"
        ),
        DemoMangaDefinition(
            id: 1007,
            title: "締切前夜のペンタブ猫",
            authorId: 2,
            pageFiles: ["manga-04.jpg"],
            tags: ["漫画", "猫", "創作", "日常", "オリジナル"],
            caption: "原稿の締切前夜に限って液タブのど真ん中で寝始めるうちの猫あるある漫画🐈",
            seriesId: 3,
            seriesTitle: "作画デスクの日常"
        ),
        DemoMangaDefinition(
            id: 1008,
            title: "放課後のラムネ · 夕暮れ番外編",
            authorId: 1,
            pageFiles: ["manga-01-p2.jpg", "manga-01-p3.jpg"],
            tags: ["漫画", "日常", "夏", "夕焼け"],
            caption: "本編からモノクロ2ページを抜粋した番外編カットです。川風の涼しさが伝われば嬉しいです！",
            seriesId: 1,
            seriesTitle: "放課後スケッチ部"
        ),
        DemoMangaDefinition(
            id: 1009,
            title: "放課後のふたり・ミニ落書き集",
            authorId: 3,
            pageFiles: ["art-14.jpg", "manga-03.jpg", "manga-01-p2.jpg"],
            tags: ["漫画", "セーラー服", "日常", "落書き"],
            caption: "カラー扉絵と4コマ＋モノクロおまけの3ページまとめログです。",
            seriesId: 4,
            seriesTitle: "放課後まとめログ"
        ),
        DemoMangaDefinition(
            id: 1010,
            title: "ティータイム落書き＆猫エッセイ",
            authorId: 2,
            pageFiles: ["art-25.jpg", "manga-02-p2.jpg", "manga-06.jpg"],
            tags: ["漫画", "日常", "猫", "落書き"],
            caption: "お題箱のカラーイラストと喫茶店・愛猫エッセイ漫画のまとめです☕️",
            seriesId: 3,
            seriesTitle: "作画デスクの日常"
        ),
    ]

    var bookmarks: Set<Int> = [1, 3, 5, 8, 11, 14, 17, 23, 29]
    var bookmarkRestrictByIllust: [Int: String] = [14: "private", 23: "private"]
    var bookmarkTagsByIllust: [Int: [String]] = [
        1: ["オリジナル", "青空"],
        3: ["風景", "夕焼け"],
        5: ["冬", "星空"],
    ]
    let bookmarkPersistenceURL: URL?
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

    // 用户决策：每次开启演示模式或冷启动时，将 40 张多元风格演示插画洗牌一次以保持发现页新鲜感，但每张作品的标题、标签、简介、画师身份、头像与主页横幅均与其真实画面精确绑定，杜绝图文错配。
    var shuffledArtworks: [DemoGalleryItem]
    private var shuffledAvatars: [DemoGalleryItem]
    // 用户决策：演示模式排行页「剧透」（`day_r18`）分栏使用无害演示图库随机顺序展示并启用模糊遮罩。
    private var shuffledR18RankingIds: [Int]

    private static func makeShuffledArtworks() -> [DemoGalleryItem] {
        var list = DemoGalleryCatalog.artworks.shuffled()
        // Keep art-10.jpg (authored by artist 2, 小鳥遊みお) at slot 10 (`id == 10`) so artist 2's
        // harmless NSFW preview test card always matches its exact detail view & existing tests.
        if let idx = list.firstIndex(where: { $0.file == "art-10.jpg" }), list.count > 9, idx != 9 {
            list.swapAt(idx, 9)
        }
        return list
    }

    public init(
        shuffledArtworks: [DemoGalleryItem]? = nil,
        shuffledAvatars: [DemoGalleryItem]? = nil,
        bookmarkPersistenceURL: URL? = nil
    ) {
        self.bookmarkPersistenceURL = bookmarkPersistenceURL
        self.shuffledArtworks = (shuffledArtworks?.isEmpty == false) ? shuffledArtworks! : Self.makeShuffledArtworks()
        self.shuffledAvatars = (shuffledAvatars?.isEmpty == false) ? shuffledAvatars! : DemoGalleryCatalog.avatars
        let uniqueCount = max(1, self.shuffledArtworks.count)
        let firstWave = Array(1...uniqueCount).shuffled()
        let secondWave = uniqueCount < 72 ? Array((uniqueCount + 1)...72).shuffled() : []
        self.shuffledR18RankingIds = firstWave + secondWave
        if let restored = Self.loadResolvedBookmarkState(from: bookmarkPersistenceURL, shuffledArtworks: self.shuffledArtworks) {
            (self.bookmarks, self.bookmarkRestrictByIllust, self.bookmarkTagsByIllust) = restored
        }
    }

    public func currentArtworkSequence() -> [DemoGalleryItem] {
        shuffledArtworks
    }

    // MARK: - Session-Shuffled Gallery Helpers

    func artwork(for slot: Int) -> DemoGalleryItem {
        let count = shuffledArtworks.count
        guard count > 0 else { return DemoGalleryCatalog.artworks[0] }
        let idx = ((slot % count) + count) % count
        return shuffledArtworks[idx]
    }

    private func avatar(for userId: Int) -> DemoGalleryItem {
        DemoGalleryCatalog.avatar(forArtistId: userId)
    }

    private func photoURL(_ id: Int) -> String {
        artwork(for: id - 1).primaryURLString
    }

    private func assetURL(_ file: String, fallbackSlot: Int = 1) -> String {
        DemoGalleryCatalog.item(named: file)?.primaryURLString ?? photoURL(fallbackSlot)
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

    private func buildSyntheticLongManga(id: Int, pageCount: Int) -> PixivIllust {
        let count = max(2, pageCount)
        let pool = DemoGalleryCatalog.artworks
        let cover = pool[0]
        let user = buildUser(id: 1)
        let imgPath = cover.primaryURLString
        var metaPages: [PixivMetaPage] = []
        metaPages.reserveCapacity(count)
        for i in 0..<count {
            let p = pool[i % pool.count].primaryURLString
            metaPages.append(PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p)))
        }
        return PixivIllust(
            id: id,
            title: "长篇漫画演示（\(count) 页）",
            type: "manga",
            imageUrls: PixivImageUrls(squareMedium: imgPath, medium: imgPath, large: imgPath, original: imgPath),
            caption: "演示模式本地多图漫画样例，用于检验 \(count) 页虚拟化滚动、跳页与大图返回定位。",
            restrict: 0,
            user: user,
            tags: [PixivTag(name: "漫画", translatedName: "Manga"), PixivTag(name: "オリジナル", translatedName: "Original")],
            tools: ["CLIP STUDIO PAINT EX"],
            createDate: Self.createTimestamps[0],
            pageCount: count,
            width: cover.width,
            height: cover.height,
            sanityLevel: 2,
            xRestrict: 0,
            series: nil,
            metaSinglePage: nil,
            metaPages: metaPages,
            totalView: 12_800,
            totalBookmarks: 2_560,
            isBookmarked: bookmarks.contains(id),
            visible: true,
            isMuted: false,
            totalComments: 4,
            illustAIType: 1
        )
    }

    private func buildMangaWork(from def: DemoMangaDefinition) -> PixivIllust {
        let pages: [DemoGalleryItem] = def.pageFiles.compactMap { DemoGalleryCatalog.item(named: $0) }
        let cover = pages.first ?? DemoGalleryCatalog.manga[0]
        let user = buildUser(id: def.authorId)
        let imgPath = cover.primaryURLString
        let multiPage = pages.count > 1
        let metaPages: [PixivMetaPage] = multiPage ? pages.map { item in
            let p = item.primaryURLString
            return PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p))
        } : []
        let tags = def.tags.map { PixivTag(name: $0, translatedName: Self.tagTranslations[$0]) }
        let seed = Self.stableSeed("manga-\(def.id)")
        let totalBookmarks = 680 + (seed % 9_800)
        let totalView = totalBookmarks * 5 + (seed % 720)
        return PixivIllust(
            id: def.id,
            title: def.title,
            type: "manga",
            imageUrls: PixivImageUrls(squareMedium: imgPath, medium: imgPath, large: imgPath, original: imgPath),
            caption: def.caption,
            restrict: 0,
            user: user,
            tags: tags,
            tools: ["CLIP STUDIO PAINT EX"],
            createDate: Self.createTimestamps[(def.id) % Self.createTimestamps.count],
            pageCount: max(1, pages.count),
            width: cover.width,
            height: cover.height,
            sanityLevel: 2,
            xRestrict: 0,
            series: def.seriesId.map { PixivIllustSeriesSummary(id: $0, title: def.seriesTitle ?? def.title) },
            metaSinglePage: multiPage ? nil : PixivMetaSinglePage(originalImageUrl: imgPath),
            metaPages: metaPages,
            totalView: totalView,
            totalBookmarks: totalBookmarks,
            isBookmarked: bookmarks.contains(def.id),
            visible: true,
            isMuted: false,
            totalComments: (commentsByIllust[def.id]?.count ?? 4),
            illustAIType: 1
        )
    }

    public func buildIllust(id: Int, forceNsfw: Bool = false) -> PixivIllust {
        if id == 9008 || id == 9009 || id == 9050 {
            return buildSyntheticLongManga(id: id, pageCount: id - 9000)
        }
        if let mangaDef = Self.mangaCatalog.first(where: { $0.id == id }) {
            return buildMangaWork(from: mangaDef)
        }
        if id >= 2001, id < 2001 + DemoGalleryCatalog.novels.count {
            return buildIllust(for: DemoGalleryCatalog.novels[id - 2001], id: id, forceNsfw: forceNsfw)
        }
        if id >= 2101, id < 2101 + DemoGalleryCatalog.banners.count {
            return buildIllust(for: DemoGalleryCatalog.banners[id - 2101], id: id, forceNsfw: forceNsfw)
        }
        let clampedId = max(1, id)
        let art = artwork(for: clampedId - 1)
        return buildIllust(for: art, id: clampedId, forceNsfw: forceNsfw)
    }

    /// Builds a `PixivIllust` whose author, title, tags, caption, and dimensions strictly match `art`.
    public func buildIllust(for art: DemoGalleryItem, id: Int, forceNsfw: Bool = false) -> PixivIllust {
        let clampedId = max(1, id)
        let authorId = art.authorId
        let user = buildUser(id: authorId)
        let (w, h) = (art.width, art.height)
        let imgPath = art.primaryURLString
        let isArtwork = art.kind == .artwork
        let multiPage = isArtwork && (clampedId % 5 == 0)
        let pageCount = multiPage ? (clampedId % 10 == 0 ? 4 : 3) : 1
        let isOfficialAI = isArtwork && !multiPage && (clampedId % 7 == 0)
        let isTagOnlyAI = isArtwork && !multiPage && !isOfficialAI && (clampedId % 19 == 0)
        let isToolOnlyAI = isArtwork && !multiPage && !isOfficialAI && !isTagOnlyAI && (clampedId == 23 || clampedId == 47)
        let isUgoira = isArtwork && !multiPage && (clampedId % 11 == 0)

        let title: String
        let cycle = isArtwork ? (clampedId - 1) / max(1, shuffledArtworks.count) : 0
        if isArtwork && clampedId % 12 == 10 {
            let leadTag = art.tags.first ?? "オリジナル"
            title = "\(art.title) — \(leadTag)イラスト制作メモ＆ラフ差分まとめ"
        } else if cycle == 0 {
            title = art.title
        } else if cycle == 1 {
            title = "\(art.title) · 差分"
        } else {
            title = "\(art.title) (Sketch)"
        }

        // For multi-page works, prefer fellow artworks by the same artist so pages stay thematically cohesive.
        let metaPages: [PixivMetaPage]
        if multiPage {
            let sameAuthor = DemoGalleryCatalog.artworks.filter { $0.authorId == authorId && $0.file != art.file }
            let others = shuffledArtworks.filter { $0.file != art.file && $0.authorId != authorId }
            let pageItems = [art] + Array((sameAuthor + others).prefix(pageCount - 1))
            metaPages = pageItems.map { item in
                let p = item.primaryURLString
                return PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p, medium: p, large: p, original: p))
            }
        } else {
            metaPages = []
        }

        var tags: [PixivTag] = []
        var seenTags = Set<String>()
        for artTag in art.tags where seenTags.insert(artTag).inserted {
            tags.append(PixivTag(name: artTag, translatedName: Self.tagTranslations[artTag]))
        }
        if isOfficialAI && clampedId % 14 == 0 {
            tags.append(PixivTag(name: "AIイラスト", translatedName: "AI illustration"))
        } else if isTagOnlyAI {
            tags.append(PixivTag(name: "AI生成", translatedName: "AI-generated"))
        }
        if clampedId % 18 == 0 {
            tags.append(PixivTag(name: "ネタバレ", translatedName: "spoiler"))
        }
        // 用户决策：演示模式下绝不向作品注入 "R-18" 标签文本；星尘遮罩演示仅由无害本地数据的 `xRestrict` 驱动。

        let organicSeed = Self.stableSeed("stats-\(clampedId)-\(art.file)")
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

        let tools: [String]
        if isToolOnlyAI {
            tools = ["Stable Diffusion"]
        } else if art.tags.contains("ドット絵") {
            tools = ["Aseprite"]
        } else {
            tools = Self.drawingTools[(authorId - 1) % Self.drawingTools.count]
        }
        let caption = art.caption.isEmpty
            ? "ご覧いただきありがとうございます！ブクマ・いいね励みになります✨"
            : art.caption
        let createDate = Self.createTimestamps[(clampedId - 1) % Self.createTimestamps.count]
        let seriesTitles = [
            "青空スケッチ集", "喫茶店の午後", "放課後スケッチ部", "POP SOUND COLLECTION",
            "雨夜ノスタルジア", "季節の和風帖", "Mint Street Lookbook", "星降る丘",
        ]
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
            series: clampedId % 9 == 0
                ? PixivIllustSeriesSummary(id: authorId, title: seriesTitles[(authorId - 1) % seriesTitles.count])
                : nil,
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

    /// Resolves a specific catalog artwork by filename while preserving its session slot ID if present.
    public func illustByFile(_ file: String) -> PixivIllust {
        if let idx = shuffledArtworks.firstIndex(where: { $0.file == file }) {
            return buildIllust(id: idx + 1)
        }
        if let mangaDef = Self.mangaCatalog.first(where: { $0.pageFiles.contains(file) }) {
            return buildMangaWork(from: mangaDef)
        }
        if let novelIdx = DemoGalleryCatalog.novels.firstIndex(where: { $0.file == file }) {
            return buildIllust(for: DemoGalleryCatalog.novels[novelIdx], id: 2001 + novelIdx)
        }
        if let bannerIdx = DemoGalleryCatalog.banners.firstIndex(where: { $0.file == file }) {
            return buildIllust(for: DemoGalleryCatalog.banners[bannerIdx], id: 2101 + bannerIdx)
        }
        if let item = DemoGalleryCatalog.item(named: file) {
            let syntheticId = 2200 + abs(Self.stableSeed(file) % 500)
            return buildIllust(for: item, id: syntheticId)
        }
        return buildIllust(id: 1)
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
        let curatedManga = Self.mangaCatalog.map { buildMangaWork(from: $0) }
        let extraStoryWorks = (1...30).filter { $0 % 3 == 0 }.map { id -> PixivIllust in
            var item = buildIllust(id: id)
            item.type = "manga"
            return item
        }
        let all = curatedManga + extraStoryWorks
        let slice = Array(all.dropFirst(offset).prefix(limit))
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < all.count ? "demo://manga?offset=\(nextOffset)" : nil
        )
    }

    public func newIllusts(contentType: String = "illust", offset: Int = 0, limit: Int = 24) -> PixivIllustsResponse {
        if contentType == "manga" {
            let curated = Self.mangaCatalog.reversed().map { buildMangaWork(from: $0) }
            let extra = Array((1...30).reversed()).filter { $0 % 3 == 0 }.map { id -> PixivIllust in
                var item = buildIllust(id: id)
                item.type = "manga"
                return item
            }
            let all = curated + extra
            let slice = Array(all.dropFirst(offset).prefix(limit))
            let nextOffset = offset + slice.count
            return PixivIllustsResponse(
                illusts: slice,
                nextUrl: nextOffset < all.count ? "demo://new?type=manga&offset=\(nextOffset)" : nil
            )
        }
        let allIds = Array((1...72).reversed())
        let slice = Array(allIds.dropFirst(offset).prefix(limit)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < allIds.count ? "demo://new?type=\(contentType)&offset=\(nextOffset)" : nil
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
        let isR18 = mode.contains("r18")
        var ids = isR18 ? shuffledR18RankingIds : Array(1...72)
        if mode.contains("ai") {
            let ai = ids.filter { $0 % 7 == 0 && $0 % 5 != 0 }
            let rest = ids.filter { !ai.contains($0) }
            ids = ai + rest
        }
        let shift = isR18
            ? (date.map { Self.stableSeed("r18/\($0)") % max(1, ids.count) } ?? 0)
            : (Self.stableSeed("\(mode)/\(date ?? "latest")") % max(1, ids.count))
        let rotated = Array(ids[shift...]) + Array(ids[..<shift])
        let slice = Array(rotated.dropFirst(offset).prefix(24)).map { buildIllust(id: $0, forceNsfw: isR18) }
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
        let banner = DemoGalleryCatalog.banner(forArtistId: userId).primaryURLString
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

    private func artworkIds(forArtistId artistId: Int) -> [Int] {
        let target = (((artistId - 1) % Self.names.count) + Self.names.count) % Self.names.count + 1
        let own = (1...shuffledArtworks.count).filter { artwork(for: $0 - 1).authorId == target }
        return own.isEmpty ? [target] : own
    }

    public func userIllusts(userId: Int, type: String, offset: Int = 0, limit: Int = 12) -> PixivIllustsResponse {
        let target = (((userId - 1) % Self.names.count) + Self.names.count) % Self.names.count + 1
        if type == "manga" {
            let ownManga = Self.mangaCatalog.filter { $0.authorId == target }.map { buildMangaWork(from: $0) }
            let fallbackManga = Self.mangaCatalog.filter { $0.authorId != target }.map { buildMangaWork(from: $0) }
            let combined = ownManga + fallbackManga
            let slice = Array(combined.dropFirst(offset).prefix(limit))
            let nextOffset = offset + slice.count
            return PixivIllustsResponse(
                illusts: slice,
                nextUrl: nextOffset < combined.count ? "demo://user_illusts?user_id=\(userId)&type=manga&offset=\(nextOffset)" : nil
            )
        }
        let ownIds = artworkIds(forArtistId: target)
        // Expand cleanly across cycles while keeping every work authored by this artist for pagination testing.
        var expanded: [Int] = []
        let cycleStep = max(1, shuffledArtworks.count)
        var cycle = 0
        while expanded.count < 18 {
            for baseId in ownIds where expanded.count < 18 {
                expanded.append(baseId + cycle * cycleStep)
            }
            cycle += 1
        }
        let slice = Array(expanded.dropFirst(offset).prefix(limit)).map { buildIllust(id: $0) }
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < expanded.count ? "demo://user_illusts?user_id=\(userId)&type=\(type)&offset=\(nextOffset)" : nil
        )
    }

    public func userBookmarks(restrict: String, tag: String?, offset: Int = 0, limit: Int = 12) -> PixivIllustsResponse {
        let normalizedRestrict = restrict.lowercased()
        let sorted = bookmarks.sorted().filter { id in
            if normalizedRestrict == "private" {
                return (bookmarkRestrictByIllust[id] ?? "public") == "private"
            }
            if normalizedRestrict == "public" {
                return (bookmarkRestrictByIllust[id] ?? "public") == "public"
            }
            return true
        }
        var items = sorted.map { buildIllust(id: $0) }
        if let tag, !tag.isEmpty {
            items = items.filter { ill in
                let savedTags = bookmarkTagsByIllust[ill.id] ?? []
                return savedTags.contains(tag) || ill.tags.contains { $0.name == tag || $0.translatedName == tag }
            }
        }
        let slice = Array(items.dropFirst(offset).prefix(limit))
        let nextOffset = offset + slice.count
        var nextURL: String?
        if nextOffset < items.count {
            var comps = URLComponents()
            comps.scheme = "demo"
            comps.host = "bookmarks"
            var queryItems = [
                URLQueryItem(name: "restrict", value: restrict),
                URLQueryItem(name: "offset", value: String(nextOffset)),
            ]
            if let tag, !tag.isEmpty {
                queryItems.append(URLQueryItem(name: "tag", value: tag))
            }
            comps.queryItems = queryItems
            nextURL = comps.string
        }
        return PixivIllustsResponse(illusts: slice, nextUrl: nextURL)
    }

    public func bookmarkTags() -> [PixivBookmarkTag] {
        var counts: [String: Int] = ["オリジナル": max(1, bookmarks.count), "風景": 6, "青空": 4, "星空": 3]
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
        let all = (1...72).map { buildIllust(id: $0) }.filter { following.contains($0.user.id) }
        let slice = Array(all.dropFirst(offset).prefix(24))
        let nextOffset = offset + slice.count
        return PixivIllustsResponse(
            illusts: slice,
            nextUrl: nextOffset < all.count ? "demo://follow?restrict=\(restrict)&offset=\(nextOffset)" : nil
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
            // Pull up to 3 authentic artworks authored by this artist; pad cleanly if an artist has fewer than 3 base works.
            var ownIds = artworkIds(forArtistId: artistId)
            if artistId == 2, let idx10 = ownIds.firstIndex(of: 10) {
                ownIds.remove(at: idx10)
                ownIds.insert(10, at: min(1, ownIds.count))
            }
            if ownIds.count < 3 {
                let extra = DemoGalleryCatalog.artworks.indices
                    .map { $0 + 1 }
                    .filter { !ownIds.contains($0) }
                ownIds.append(contentsOf: extra.prefix(3 - ownIds.count))
            }
            let works = Array(ownIds.prefix(3)).map { wid in
                // Keep harmless local NSFW test card on artist 2 work 10 (exact parity with existing tests).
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

    public func relatedUsers(seedUserId: Int) -> PixivUserPreviewsResponse {
        let all = userPreviews(onlyFollowing: false).userPreviews
        let filtered = all.filter { $0.user.id != seedUserId }
        let pool = filtered.isEmpty ? all : filtered
        guard !pool.isEmpty else {
            return PixivUserPreviewsResponse(userPreviews: [], nextUrl: nil)
        }
        let shift = Self.stableSeed("related-user-\(seedUserId)") % pool.count
        let rotated = Array(pool[shift...]) + Array(pool[..<shift])
        return PixivUserPreviewsResponse(userPreviews: rotated, nextUrl: nil)
    }

    public func trendTags(language: AppLanguage = .enUS) -> [PixivTrendTag] {
        var usedIds = Set<Int>()
        func matchedIllust(for tag: String, fallbackSlot: Int) -> PixivIllust {
            if (tag == "漫画" || tag == "4コマ"), let m = Self.mangaCatalog.first(where: { $0.tags.contains(tag) }) { return buildMangaWork(from: m) }
            if let idx = shuffledArtworks.indices.first(where: { !usedIds.contains($0 + 1) && shuffledArtworks[$0].file != "art-19.jpg" && shuffledArtworks[$0].tags.contains(tag) }) {
                usedIds.insert(idx + 1); return buildIllust(id: idx + 1)
            }
            let total = shuffledArtworks.count
            for off in 0..<total {
                let id = ((fallbackSlot - 1 + off) % total) + 1
                if !usedIds.contains(id) && shuffledArtworks[id - 1].file != "art-19.jpg" { usedIds.insert(id); return buildIllust(id: id) }
            }
            return buildIllust(id: fallbackSlot)
        }
        let f = Self.foreignTags.enumerated().map { PixivTrendTag(tag: $0.element, translatedName: Self.translatedTag(for: $0.element, language: language), illust: matchedIllust(for: $0.element, fallbackSlot: $0.offset + 1)) }
        let t = Self.themes.enumerated().map { PixivTrendTag(tag: $0.element, translatedName: Self.translatedTag(for: $0.element, language: language), illust: matchedIllust(for: $0.element, fallbackSlot: $0.offset + 13)) }
        return f + t
    }

    public func autocomplete(word: String, language: AppLanguage = .enUS) -> [PixivTag] {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = Self.foreignTags + Self.themes
        let matched = q.isEmpty ? Array(pool.prefix(12)) : pool.filter {
            $0.lowercased().contains(q)
                || (Self.translatedTag(for: $0, language: language)?.lowercased().contains(q) == true)
        }
        return Array((matched.isEmpty ? Array(pool.prefix(6)) : matched).prefix(12)).map {
            PixivTag(name: $0, translatedName: Self.translatedTag(for: $0, language: language))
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
                thumbnail: assetURL("banner-02.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/1",
                publishDate: "2026-12-01",
                category: "spotlight",
                subcategoryLabel: isEN ? "Illust" : (isJA ? "イラスト" : "插画")
            ),
            PixivSpotlightArticle(
                id: 12176,
                title: isEN
                    ? "[Artist's Spotlight] Haru Nagisaki: Clear Skies & Sea Breeze"
                    : (isJA
                        ? "【Artist's Spotlight】凪咲ハルインタビュー：青空と海風を描く透明感の秘密"
                        : "【Artist's Spotlight】凪咲ハル专访：描绘青空与海风的透明感秘诀"),
                pureTitle: isEN ? "Haru Nagisaki Interview" : (isJA ? "凪咲ハルインタビュー" : "凪咲ハル专访"),
                thumbnail: assetURL("art-08.jpg"),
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
                thumbnail: assetURL("banner-03.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12231",
                publishDate: "2026-11-29",
                category: "inspiration",
                subcategoryLabel: isEN ? "Column" : (isJA ? "コラム" : "专栏")
            ),
            PixivSpotlightArticle(
                id: 12259,
                title: isEN
                    ? "[pixiv Encyclopedia Ranking] Nov 2026 - Pop & Pixel Trends"
                    : (isJA ? "【pixiv百科事典 閲覧ランキング】2026年11月 - ドット絵・ポップ熱詞" : "【pixiv百科全书 浏览排行榜】2026年11月 - 像素风与波普插画热词上榜！"),
                pureTitle: isEN ? "Nov Encyclopedia Ranking" : (isJA ? "11月閲覧ランキング" : "11月百科浏览排行榜"),
                thumbnail: assetURL("banner-04.jpg"),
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
                thumbnail: assetURL("manga-05-p1.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/11634",
                publishDate: "2026-11-28",
                category: "spotlight",
                subcategoryLabel: isEN ? "Manga" : (isJA ? "マンガ" : "漫画")
            ),
            PixivSpotlightArticle(
                id: 9567,
                title: isEN
                    ? "5-Step Clean Cel-Shading & Colored Lineart Tutorial Feature"
                    : (isJA ? "5ステップで描く色トレス＆アニメ塗り講座特集" : "竟然这么简单！？ - 只需五步的彩线平涂上色教程特辑 -"),
                pureTitle: isEN ? "5-Step Cel-Shading Guide" : (isJA ? "アニメ塗り講座" : "五步彩线平涂教程"),
                thumbnail: assetURL("banner-05.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9567",
                publishDate: "2026-11-27",
                category: "tutorial",
                subcategoryLabel: isEN ? "Tutorial" : (isJA ? "講座" : "画法教程")
            ),
            PixivSpotlightArticle(
                id: 9502,
                title: isEN
                    ? "Coloring Mini-Class: Crisp Pastel Digital Shading Process"
                    : (isJA ? "爽やかパステル塗りの制作プロセス特集" : "上色小讲座！ - 清透数位板绘创作过程特辑 -"),
                pureTitle: isEN ? "Pastel Shading Process" : (isJA ? "塗りメイキング" : "板绘上色创作过程"),
                thumbnail: assetURL("art-11.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9502",
                publishDate: "2026-11-26",
                category: "tutorial",
                subcategoryLabel: isEN ? "Making" : (isJA ? "メイキング" : "创作过程")
            ),
            PixivSpotlightArticle(
                id: 9599,
                title: isEN
                    ? "Seasonal Wafuu & Shrine Motifs - Japanese Style Feature -"
                    : (isJA ? "四季を彩る和風イラスト特集 - 浴衣・紅葉・白狐 -" : "四季古韵 - 和风浴衣与鸟居插画特辑 -"),
                pureTitle: isEN ? "Seasonal Wafuu Feature" : (isJA ? "四季の和風特集" : "四季和风插画特辑"),
                thumbnail: assetURL("banner-01.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/9599",
                publishDate: "2026-11-25",
                category: "tutorial",
                subcategoryLabel: isEN ? "Materials" : (isJA ? "和風" : "和风")
            ),
            PixivSpotlightArticle(
                id: 539,
                title: isEN
                    ? "[Novel Covers] Starlight & Seaside Story Illustrators"
                    : (isJA ? "【小説表紙】星夜と海辺を描く装画作家特集" : "【小说封面】星夜与海风装帧封面特辑"),
                pureTitle: isEN ? "Novel Cover Illustrators" : (isJA ? "小説表紙作家特集" : "小说封面作家特辑"),
                thumbnail: assetURL("novel-02.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/539",
                publishDate: "2026-11-24",
                category: "spotlight",
                subcategoryLabel: isEN ? "Novel" : (isJA ? "小説" : "小说")
            ),
            PixivSpotlightArticle(
                id: 12288,
                title: isEN
                    ? "2026 Soothing Scenery & Multi-Style Illustration Roundup"
                    : (isJA ? "2026年 多彩な画風＆癒やしイラスト特集まとめ" : "2026 年度多元画风与治愈系特辑合集"),
                pureTitle: isEN ? "2026 Feature Roundup" : (isJA ? "2026特集まとめ" : "2026 年度特辑合集"),
                thumbnail: assetURL("banner-06.jpg"),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/12288",
                publishDate: "2026-11-23",
                category: "spotlight",
                subcategoryLabel: isEN ? "Roundup" : (isJA ? "まとめ" : "特辑合集")
            ),
        ]
        let extraSpotlights: [(id: Int, file: String, zh: String, ja: String, en: String)] = [
            (2, "art-19.jpg", "雨夜与复古点阵 - 像素艺术特辑 -", "雨夜とレトロなドット絵特集", "Rainy Night Pixel Art Feature"),
            (3, "art-26.jpg", "80年代复古海岸 - City-Pop 赛璐璐特辑 -", "80年代シティポップ・セル画風特集", "80s City-Pop Cel Anime Feature"),
            (4, "art-18.jpg", "撞色与节拍 - 波普音乐角色特辑 -", "ポップ＆ビビッド音楽イラスト特集", "Vivid Pop Music Character Feature"),
            (5, "art-28.jpg", "掌中微缩小世界 - 等距建筑插画特辑 -", "小さな街のアイソメトリック特集", "Tiny Isometric World Feature"),
            (6, "art-29.jpg", "洁净线稿的浪漫 - 作业用机甲设定特辑 -", "クリアラインで描く作業用メカ特集", "Ligne-Claire Utility Mecha Feature"),
            (7, "art-30.jpg", "围炉夜话与星空 - 冬日露营插画特辑 -", "星空と焚き火の冬キャンプ特集", "Starry Winter Campfire Feature"),
            (8, "art-27.jpg", "Y2K 与机能穿搭 - 原创街头服饰特辑 -", "Y2K＆テックウェアファッション特集", "Y2K & Techwear Fashion Feature"),
            (9, "art-15.jpg", "雪夜狐影 - 现代新浮世绘特辑 -", "現代ネオ浮世絵・版画風特集", "Modern Neo-Ukiyo-e Print Feature"),
            (10, "art-05.jpg", "雪原与四季光景 - 原创幻想精选 -", "白銀の雪原と四季の幻想イラスト特集", "Winter Spirit & Seasonal Fantasy"),
        ]
        for entry in extraSpotlights {
            let localizedTitle = isEN ? entry.en : (isJA ? entry.ja : entry.zh)
            list.append(PixivSpotlightArticle(
                id: entry.id,
                title: localizedTitle,
                pureTitle: localizedTitle,
                thumbnail: assetURL(entry.file),
                articleUrl: "https://www.pixivision.net/\(isEN ? "en" : (isJA ? "ja" : "zh"))/a/\(entry.id)",
                publishDate: "2026-11-\(String(format: "%02d", max(1, 22 - entry.id)))",
                category: "spotlight",
                subcategoryLabel: isEN ? "Illust" : (isJA ? "イラスト" : "插画")
            ))
        }
        return PixivSpotlightResponse(spotlightArticles: list, nextUrl: nil)
    }

    public func watchlistManga() -> PixivWatchlistMangaResponse {
        let catalog: [(sid: Int, title: String, cover: String, authorId: Int, latestId: Int, count: Int)] = [
            (1, "放課後スケッチ部", "manga-07.jpg", 3, 1003, 12),
            (2, "放課後の純喫茶メモ", "manga-05-p1.jpg", 2, 1001, 9),
            (3, "作画デスクの日常", "manga-06.jpg", 5, 1002, 15),
            (4, "放課後まとめログ", "manga-01-p1.jpg", 3, 1004, 7),
            (5, "夕暮れ無人駅ダイアリー", "art-03.jpg", 1, 1008, 8),
            (6, "四季の和風帖", "art-13.jpg", 6, 1006, 6),
            (7, "星降る丘のスケッチ", "art-39.jpg", 8, 1007, 10),
        ]
        let series = watchedSeries.sorted().map { sid -> PixivWatchlistMangaSeries in
            let meta = catalog.first(where: { $0.sid == sid }) ?? catalog[0]
            return PixivWatchlistMangaSeries(
                id: sid,
                title: meta.title,
                url: assetURL(meta.cover),
                maskText: nil,
                publishedContentCount: meta.count,
                lastPublishedContentTimestamp: "2026-12-04",
                latestContentId: meta.latestId,
                user: buildUser(id: meta.authorId)
            )
        }
        return PixivWatchlistMangaResponse(series: series, nextUrl: nil)
    }

    public func illustSeries(seriesId: Int) -> PixivIllustSeriesResponse {
        let titles = [
            "青空スケッチ集", "猫耳喫茶の研修日記", "放課後スケッチ部", "POP SOUND COLLECTION",
            "雨夜ノスタルジア", "季節の和風帖", "Mint Street Lookbook", "星降る丘",
        ]
        let idx = ((max(1, seriesId) - 1) % titles.count)
        let authorId = idx + 1
        let detail = PixivIllustSeriesDetail(
            id: seriesId,
            title: titles[idx],
            caption: Self.bios[idx],
            watchlistAdded: watchedSeries.contains(seriesId),
            user: buildUser(id: authorId)
        )
        let ownIds = artworkIds(forArtistId: authorId)
        let mangaWorks = Self.mangaCatalog.filter { $0.authorId == authorId }.map { buildMangaWork(from: $0) }
        let works = mangaWorks + ownIds.map { buildIllust(id: $0) }
        return PixivIllustSeriesResponse(illustSeriesDetail: detail, illusts: works, nextUrl: nil)
    }

    public func comments(for illustId: Int) -> [PixivComment] {
        if let existing = commentsByIllust[illustId] {
            return existing
        }
        let extraAvatar9 = assetURL("avatar-09.jpg")
        let extraAvatar10 = assetURL("avatar-10.jpg")
        let seeded: [PixivComment] = [
            PixivComment(
                id: illustId * 100 + 1,
                comment: "色使いと線がめちゃくちゃ綺麗です！思わずブクマしました✨",
                date: "2026-12-06",
                user: buildUser(id: 2),
                hasReplies: true
            ),
            PixivComment(
                id: illustId * 100 + 2,
                comment: "Such crisp linework and fresh color harmony — love your style!",
                date: "2026-12-05",
                user: PixivUser(
                    id: 9,
                    name: "あめいろ珈琲＠お仕事募集中",
                    account: "ameiro_coffee",
                    profileImageUrls: PixivProfileImageUrls(medium: extraAvatar9)
                ),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 3,
                comment: "構図がとても可愛くてずっと見ていたくなります。",
                date: "2026-12-04",
                user: PixivUser(
                    id: 10,
                    name: "しばけんスケッチ",
                    account: "shiba_sketch",
                    profileImageUrls: PixivProfileImageUrls(medium: extraAvatar10)
                ),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 4,
                comment: "雰囲気すごく好きです！次回作も楽しみにしてます！",
                date: "2026-12-03",
                user: buildUser(id: 5),
                hasReplies: false
            ),
            PixivComment(
                id: illustId * 100 + 5,
                comment: "表情の描き方が最高すぎる…フォローさせていただきました！",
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
                date: "2026-12-06",
                user: buildUser(id: 1),
                hasReplies: false
            ),
            PixivComment(
                id: commentId * 10 + 2,
                comment: "同感です！雲の質感が最高ですね。",
                date: "2026-12-06",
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
        persistBookmarkStateIfConfigured()
    }

    public func isBookmarked(_ illustId: Int) -> Bool { bookmarks.contains(illustId) }
    public func bookmarkedIds() -> Set<Int> { bookmarks }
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
            date: "2026-12-06",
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

    private struct DemoNovelSpec {
        let title: String
        let coverFile: String
        let authorId: Int
        let seriesId: Int
        let tags: [String]
        let caption: String
        let chapterImage1: String
        let chapterImage2: String
    }

    private static let novelSpecs: [DemoNovelSpec] = [
        DemoNovelSpec(
            title: "白い自転車と、夏の終わりの約束",
            coverFile: "novel-01.jpg", authorId: 1, seriesId: 201,
            tags: ["オリジナル", "青春", "海辺", "夏"],
            caption: "向日葵の咲く海辺の坂道で、白い自転車を押しながら交わした夏の終わりの約束。爽やかな青春短編です。",
            chapterImage1: "banner-03.jpg", chapterImage2: "banner-02.jpg"
        ),
        DemoNovelSpec(
            title: "星降る丘の小さな天文台",
            coverFile: "novel-02.jpg", authorId: 8, seriesId: 202,
            tags: ["オリジナル", "星空", "ファンタジー", "短編"],
            caption: "満天の銀河を見上げる丘の上の小さな天文台で、ランタンの灯りとともに紡がれる静かな星夜の物語。",
            chapterImage1: "banner-06.jpg", chapterImage2: "art-30.jpg"
        ),
        DemoNovelSpec(
            title: "雨上がりの古書店で拾った栞",
            coverFile: "novel-03.jpg", authorId: 2, seriesId: 203,
            tags: ["オリジナル", "日常", "短編", "切ない"],
            caption: "春雨のやんだ午後、街角の古い本屋で見つけた押し花の栞。誰かが忘れた記憶をたどる優しい日常譚。",
            chapterImage1: "banner-03.jpg", chapterImage2: "art-10.jpg"
        ),
        DemoNovelSpec(
            title: "白銀の灯台守と七通の手紙",
            coverFile: "novel-04.jpg", authorId: 1, seriesId: 202,
            tags: ["オリジナル", "海辺", "切ない", "短編"],
            caption: "岬の白い灯台から海風へ放たれた七通の白い封筒。遠く離れた街へ届く小さな奇跡を描いた連作短編。",
            chapterImage1: "banner-02.jpg", chapterImage2: "art-03.jpg"
        ),
        DemoNovelSpec(
            title: "春の並木道とフィルムカメラ",
            coverFile: "novel-05.jpg", authorId: 3, seriesId: 201,
            tags: ["オリジナル", "青春", "桜", "恋愛"],
            caption: "舞い散る桜並木の下、35mmフィルムの最後の一枚に残したかった笑顔。甘酸っぱい春の学園ストーリー。",
            chapterImage1: "art-14.jpg", chapterImage2: "art-01.jpg"
        ),
        DemoNovelSpec(
            title: "夕暮れの海辺列車に揺られて",
            coverFile: "novel-06.jpg", authorId: 5, seriesId: 201,
            tags: ["オリジナル", "海辺", "夕焼け", "切ない"],
            caption: "茜色の水平線を映すローカル線の車窓から。少しだけ日常を離れて海辺の終着駅へ向かう夕暮れの小旅行。",
            chapterImage1: "art-03.jpg", chapterImage2: "banner-02.jpg"
        ),
        DemoNovelSpec(
            title: "見習い魔女と星屑のレシピ",
            coverFile: "novel-07.jpg", authorId: 8, seriesId: 202,
            tags: ["オリジナル", "ファンタジー", "魔女", "星空"],
            caption: "港町のバルコニーで小瓶いっぱいの星屑キャンディを作る見習い魔女の、あたたかな夜のお菓子作りファンタジー。",
            chapterImage1: "banner-06.jpg", chapterImage2: "art-06.jpg"
        ),
        DemoNovelSpec(
            title: "夜空とランタンの夏祭り",
            coverFile: "novel-08.jpg", authorId: 6, seriesId: 203,
            tags: ["オリジナル", "夏", "浴衣", "恋愛"],
            caption: "水色の浴衣に団扇を手にして見上げた、神社の高台から舞い上がる無数のスカイランタン。ひと夏の忘れられない夜。",
            chapterImage1: "art-13.jpg", chapterImage2: "art-17.jpg"
        ),
        DemoNovelSpec(
            title: "紫陽花の路地と傘を忘れた午後",
            coverFile: "art-13.jpg", authorId: 6, seriesId: 203,
            tags: ["オリジナル", "紫陽花", "浴衣", "日常"],
            caption: "雨上がりの石畳に咲く青紫の紫陽花。傘を忘れた軒先から始まる、しっとりと穏やかな梅雨の短編。",
            chapterImage1: "banner-01.jpg", chapterImage2: "art-07.jpg"
        ),
        DemoNovelSpec(
            title: "無人駅のベンチで待つ君へ",
            coverFile: "art-03.jpg", authorId: 1, seriesId: 201,
            tags: ["オリジナル", "海辺", "夕焼け", "切ない"],
            caption: "17時30分発の海辺列車を待ちながら、誰もいないホームのベンチで交わした言葉の記録。",
            chapterImage1: "banner-02.jpg", chapterImage2: "art-20.jpg"
        ),
        DemoNovelSpec(
            title: "雪夜の白狐と朱い鳥居",
            coverFile: "art-15.jpg", authorId: 6, seriesId: 203,
            tags: ["オリジナル", "和風", "冬", "ファンタジー"],
            caption: "しんしんと雪の降る夜、鳥居の灯りの下で雪の結晶を差し出してくれた白狐の少女にまつわる和風奇譚。",
            chapterImage1: "banner-01.jpg", chapterImage2: "art-07.jpg"
        ),
        DemoNovelSpec(
            title: "雨夜の歩道橋とミント色の自販機",
            coverFile: "novel-09.jpg", authorId: 7, seriesId: 203,
            tags: ["オリジナル", "夜", "日常", "ノスタルジー"],
            caption: "雨上がりの歩道橋、淡いミント色に光る自販機の前で交わした言葉。都会の黄昏が心をそっと照らす短編。",
            chapterImage1: "banner-07.jpg", chapterImage2: "banner-08.jpg"
        ),
        DemoNovelSpec(
            title: "白銀の夜と真冬のプラネタリウム",
            coverFile: "art-05.jpg", authorId: 4, seriesId: 202,
            tags: ["オリジナル", "冬", "星空", "音楽"],
            caption: "粉雪が舞う冬の夜、小さなプラネタリウムに響き渡る透明な歌声を描いたウィンターショートストーリー。",
            chapterImage1: "banner-06.jpg", chapterImage2: "art-01.jpg"
        ),
        DemoNovelSpec(
            title: "窓辺のメロンソーダと秘密基地",
            coverFile: "art-10.jpg", authorId: 2, seriesId: 203,
            tags: ["オリジナル", "喫茶店", "猫耳", "日常"],
            caption: "放課後いつも座る窓際の特等席。緑色のクリームソーダの泡を眺めながら夢を語り合う喫茶店メモワール。",
            chapterImage1: "banner-03.jpg", chapterImage2: "art-28.jpg"
        ),
        DemoNovelSpec(
            title: "蛍火の鉄塔と十七歳の夏",
            coverFile: "art-17.jpg", authorId: 5, seriesId: 201,
            tags: ["オリジナル", "蛍", "夏", "青春"],
            caption: "川辺の葦の向こうに浮かぶ淡い蛍火と鉄塔のシルエット。戻れない十七歳の夏休みを綴った短編。",
            chapterImage1: "art-20.jpg", chapterImage2: "art-03.jpg"
        ),
        DemoNovelSpec(
            title: "星空キャンプの夜に交わした約束",
            coverFile: "art-30.jpg", authorId: 8, seriesId: 202,
            tags: ["オリジナル", "キャンプ", "星空", "冬"],
            caption: "白い息と温かいココア、パチパチと弾ける焚き火の音。満天の星の下で語り明かす冬キャンプの記録。",
            chapterImage1: "banner-06.jpg", chapterImage2: "novel-02.jpg"
        ),
        DemoNovelSpec(
            title: "放課後のアトリエと青い線画",
            coverFile: "novel-03.jpg", authorId: 3, seriesId: 201,
            tags: ["オリジナル", "創作", "青春", "日常"],
            caption: "夕陽の差し込む部室で白いキャンバスに向き合うふたり。それぞれの色を探し続ける創作部の青春譚。",
            chapterImage1: "banner-05.jpg", chapterImage2: "art-11.jpg"
        ),
        DemoNovelSpec(
            title: "無重力の桜が咲く夜に",
            coverFile: "art-09.jpg", authorId: 8, seriesId: 202,
            tags: ["オリジナル", "宇宙服", "桜", "SF"],
            caption: "地球の春を忘れられない軌道ステーションで、満月の光とともに舞い上がる一輪の桜の記憶。",
            chapterImage1: "banner-06.jpg", chapterImage2: "art-29.jpg"
        ),
    ]

    private static let novelSeriesTitles = [
        201: "星降る海辺の短編集",
        202: "白銀の灯台と星夜旅人",
        203: "雨上がりの街角メモワール",
    ]

    private static let novelTagsPool = [
        "オリジナル", "青春", "星空", "海辺", "日常", "ファンタジー", "短編", "恋愛", "切ない", "喫茶店",
    ]

    public func buildNovel(id: Int) -> PixivNovel {
        let safeId = max(101, id)
        let idx = (safeId - 101) % Self.novelSpecs.count
        let spec = Self.novelSpecs[idx]
        let cover = assetURL(spec.coverFile, fallbackSlot: idx + 1)
        var tags = spec.tags.map { PixivTag(name: $0, translatedName: Self.tagTranslations[$0]) }
        if idx == 9 {
            tags.append(PixivTag(name: "AI小説", translatedName: "AI novel"))
        }
        let novelSeed = Self.stableSeed("novel-\(safeId)-\(spec.coverFile)")
        let totalBookmarks = 180 + (novelSeed % 4_200)
        let totalView = totalBookmarks * 6 + (novelSeed % 850)
        return PixivNovel(
            id: safeId,
            title: spec.title,
            caption: spec.caption,
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: cover, medium: cover, large: cover),
            createDate: Self.createTimestamps[idx % Self.createTimestamps.count],
            tags: tags,
            pageCount: 3,
            textLength: 3_420 + idx * 640,
            user: buildUser(id: spec.authorId),
            series: PixivNovelSeriesRef(id: spec.seriesId, title: Self.novelSeriesTitles[spec.seriesId]),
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
        let shift = Self.stableSeed(mode) % 6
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

    public func novelTrendTags(language: AppLanguage = .enUS) -> [PixivNovelTrendTag] {
        Self.novelTagsPool.enumerated().map { idx, name in
            let matchedCover = Self.novelSpecs.first(where: { $0.tags.contains(name) })?.coverFile ?? "novel-01.jpg"
            return PixivNovelTrendTag(tag: name, translatedName: Self.translatedTag(for: name, language: language), coverURL: assetURL(matchedCover, fallbackSlot: idx + 1))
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
        let safeId = novel.id
        let spec = Self.novelSpecs[(safeId - 101) % Self.novelSpecs.count]
        let prevNovel = safeId > 101 ? buildNovel(id: safeId - 1) : nil
        let nextNovel = safeId < 118 ? buildNovel(id: safeId + 1) : nil
        let prevLink: PixivNovelNavLink? = prevNovel.map {
            PixivNovelNavLink(id: $0.id, viewable: true, contentOrder: "1", title: $0.title, coverUrl: $0.imageUrls.medium)
        }
        let nextLink: PixivNovelNavLink? = nextNovel.map {
            PixivNovelNavLink(id: $0.id, viewable: true, contentOrder: "3", title: $0.title, coverUrl: $0.imageUrls.medium)
        }
        let bodyText = """
        [chapter:第一章 · 午後の海辺にて]
        柔らかな[[rb:潮風 > しおかぜ]]が窓辺のカーテンを揺らした。遠くの水平線には白い雲がゆっくりと流れ、喫茶店のカウンターからは焙煎したばかりの珈琲の香りが漂っている。

        「今日もいい天気ですね」とマスターが微笑んだ。机の上に開いたスケッチブックの端には、昨日拾った小さな貝殻が文鎮のように置かれていた。

        氷の入ったメロンソーダの中で、細かい泡が光を受けながら次々と浮かび上がっていく。通りを挟んだ向こう側の防波堤では、制服姿の学生たちが自転車を押しながら笑い合っていた。

        ページをめくると、澄んだ空の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。

        [pixivimage:2]

        [newpage]
        [chapter:第二章 · 夕暮れの散歩道]
        日が傾き始める頃、海沿いの小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、波の音が静かなリズムを刻んでいる。

        [uploadedimage:demo1]

        ポケットから取り出した手紙には、次の季節にまたこの場所で再会しようと綴られていた。

        [newpage]
        [chapter:第三章 · 星降る夜の約束]
        夜のとばりが下りると、丘の上には満天の[[rb:星空 > ほしぞら]]が広がった。ランタンの温かな灯りを頼りに、二人は小さなノートへ今日の記憶を書き留めた。

        [[jumpuri:Pixiv 公式ガイド > https://www.pixiv.net]]
        """
        let embeddedImg1 = assetURL(spec.chapterImage1)
        let embeddedImg2 = assetURL(spec.chapterImage2)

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
                    urls: PixivNovelUploadedImageURLs(x1200: embeddedImg2, original: embeddedImg2)
                )
            ],
            illusts: [
                "2": PixivNovelEmbeddedIllustContainer(
                    illust: .init(images: PixivNovelEmbeddedIllustImages(medium: embeddedImg1, original: embeddedImg1))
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
            date: "2026-12-06",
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
