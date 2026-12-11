import Foundation

/// Content category for a remote-hosted harmless demo asset in `assets/demo-gallery/`.
public enum DemoGalleryKind: String, Sendable, Equatable, Hashable {
    case artwork
    case avatar
    case manga
    case novel
    case banner
}

/// Metadata for a single remote-hosted harmless anime illustration, manga page, novel cover,
/// wide banner, or artist avatar stored in the repository's `assets/demo-gallery/` directory
/// (outside the app bundle so the IPA stays lightweight while DemoMode displays rich Pixiv-style art).
public struct DemoGalleryItem: Sendable, Equatable, Hashable {
    public let file: String
    public let width: Int
    public let height: Int
    public let title: String
    public let tags: [String]
    public let fallbackIndex: Int
    public let kind: DemoGalleryKind
    public let authorId: Int
    public let caption: String

    public var isAvatar: Bool { kind == .avatar }

    public init(
        file: String,
        width: Int,
        height: Int,
        title: String,
        tags: [String],
        fallbackIndex: Int,
        isAvatar: Bool = false,
        kind: DemoGalleryKind? = nil,
        authorId: Int = 1,
        caption: String = ""
    ) {
        self.file = file
        self.width = width
        self.height = height
        self.title = title
        self.tags = tags
        self.fallbackIndex = fallbackIndex
        self.kind = kind ?? (isAvatar ? .avatar : .artwork)
        self.authorId = authorId
        self.caption = caption
    }

    public var primaryURLString: String {
        DemoGalleryCatalog.rawBaseURL + file
    }

    public var fallbackCDNURLString: String {
        DemoGalleryCatalog.jsDelivrBaseURL + file
    }

    /// Ordered download channels: GitHub Raw primary, jsDelivr CDN automatic fallback.
    public var candidateURLs: [URL] {
        [primaryURLString, fallbackCDNURLString].compactMap(URL.init(string:))
    }
}

/// Curated multi-category catalog of 80 clean, zero-oil-texture Pixiv-style assets
/// (40 artworks, 10 artist avatars, 13 manga pages/covers including 5 crisp Japanese-dialogue
/// showcase pages for image translation, 9 novel covers, 8 unique 16:9 artist banners)
/// hosted under `assets/demo-gallery/` in the `Duke486/PixAP` GitHub repository.
// 用户决策：演示模式图片存放于仓库独立目录 `assets/demo-gallery/`（不打包进 IPA），采用纯平滑数字板绘/赛璐璐/像素/网点漫画等去油画味多元风格，并按作品、漫画、小说封面、宽幅横幅与画师头像严格匹配情景与文字；优先 GitHub Raw 并自动降级 jsDelivr CDN，本地独立缓存 7 天（清理缓存可清空），断网时回退内置轻量占位图。
public enum DemoGalleryCatalog {
    public static let rawBaseURL = "https://raw.githubusercontent.com/Duke486/PixAP/main/assets/demo-gallery/"
    public static let jsDelivrBaseURL = "https://cdn.jsdelivr.net/gh/Duke486/PixAP@main/assets/demo-gallery/"

    /// 7-day dedicated disk cache TTL for remote demo gallery assets.
    public static let cacheTTL: TimeInterval = 7 * 24 * 60 * 60

    public static let artworks: [DemoGalleryItem] = [
        DemoGalleryItem(
            file: "art-01.jpg", width: 687, height: 1024,
            title: "青空のバルコニー",
            tags: ["初音ミク", "青空", "VOCALOID", "透明感"],
            fallbackIndex: 0, kind: .artwork, authorId: 1,
            caption: "初夏の澄んだ青空と風になびくツインテールを意識して描きました✨ ブクマ・いいねいつも励みになります！"
        ),
        DemoGalleryItem(
            file: "art-02.jpg", width: 765, height: 1024,
            title: "午後三時のティータイム",
            tags: ["オリジナル", "メイド", "女の子", "日常"],
            fallbackIndex: 1, kind: .artwork, authorId: 2,
            caption: "ミントグリーンのメイド服でおやつの時間☕️ ステッカー風の白フチがお気に入りです。"
        ),
        DemoGalleryItem(
            file: "art-03.jpg", width: 1024, height: 765,
            title: "海辺の無人駅・17:30",
            tags: ["風景", "夕焼け", "海辺", "背景"],
            fallbackIndex: 2, kind: .artwork, authorId: 1,
            caption: "日が傾き始める17時半の海辺ホーム。電線と雲のシルエットをすっきりまとめてみました。"
        ),
        DemoGalleryItem(
            file: "art-04.jpg", width: 960, height: 960,
            title: "Pop☆Miku!",
            tags: ["初音ミク", "VOCALOID", "ポップ"],
            fallbackIndex: 3, kind: .artwork, authorId: 4,
            caption: "元気いっぱいポップな配色でミクちゃんを描きました🎵 ハーフトーンのドット背景が楽しかったです！"
        ),
        DemoGalleryItem(
            file: "art-05.jpg", width: 1024, height: 765,
            title: "SNOW MIKU 2026",
            tags: ["雪ミク", "初音ミク", "冬", "透明感"],
            fallbackIndex: 4, kind: .artwork, authorId: 4,
            caption: "2026年の雪ミク記念イラスト❄️ 雪の結晶と淡い氷色のグラデーションにこだわりました。"
        ),
        DemoGalleryItem(
            file: "art-06.jpg", width: 768, height: 1024,
            title: "夕映えの旅エルフ",
            tags: ["ファンタジー", "エルフ", "夕焼け", "透明感"],
            fallbackIndex: 5, kind: .artwork, authorId: 3,
            caption: "茜色の夕空と黄金の逆光に包まれる旅のエルフ少女✨ 透明感のあるアニメ塗りを目指しました。"
        ),
        DemoGalleryItem(
            file: "art-07.jpg", width: 768, height: 1024,
            title: "木漏れ日と紅葉",
            tags: ["紅葉", "秋", "女の子", "透明感"],
            fallbackIndex: 6, kind: .artwork, authorId: 6,
            caption: "秋晴れの木漏れ日と真っ赤な紅葉🍁 ニット帽とカーディガンのあったかコーデを描きました。"
        ),
        DemoGalleryItem(
            file: "art-08.jpg", width: 1200, height: 670,
            title: "夏の歩道橋",
            tags: ["初音ミク", "VOCALOID", "夏", "青空"],
            fallbackIndex: 7, kind: .artwork, authorId: 1,
            caption: "線路の上の歩道橋で少し立ち止まって。夏の強い日差しと爽やかな空気感を詰め込みました。"
        ),
        DemoGalleryItem(
            file: "art-09.jpg", width: 670, height: 1200,
            title: "無重力の桜",
            tags: ["オリジナル", "宇宙服", "桜", "星空"],
            fallbackIndex: 8, kind: .artwork, authorId: 8,
            caption: "春の満月と無重力空間に舞う桜の花びら🌸 縦長構図で浮遊感を出してみました。"
        ),
        DemoGalleryItem(
            file: "art-10.jpg", width: 765, height: 1024,
            title: "窓辺のメロンソーダ",
            tags: ["オリジナル", "猫耳", "喫茶店", "日常"],
            fallbackIndex: 9, kind: .artwork, authorId: 2,
            caption: "晴れた午後の喫茶店でクリームソーダをひと休み🍈 窓から差し込む木漏れ日が心地いい席です。"
        ),
        DemoGalleryItem(
            file: "art-11.jpg", width: 768, height: 1024,
            title: "ブルー・ジャンプ！",
            tags: ["オリジナル", "セーラー服", "青空", "透明感"],
            fallbackIndex: 10, kind: .artwork, authorId: 1,
            caption: "水色の色トレスとパキッとしたグラフィック背景で爽やかに仕上げました！手を伸ばす構図に挑戦✨"
        ),
        DemoGalleryItem(
            file: "art-12.jpg", width: 960, height: 960,
            title: "Mint Street",
            tags: ["オリジナル", "テックウェア", "女の子"],
            fallbackIndex: 11, kind: .artwork, authorId: 7,
            caption: "Mint green oversized jacket study with crisp graphic lines. Thank you for every bookmark!"
        ),
        DemoGalleryItem(
            file: "art-13.jpg", width: 768, height: 1024,
            title: "雨上がりの紫陽花",
            tags: ["オリジナル", "浴衣", "紫陽花", "透明感"],
            fallbackIndex: 12, kind: .artwork, authorId: 6,
            caption: "雨上がりの青空とビニール傘に光る水滴☔️ 水色の紫陽花浴衣で爽やかにまとめました。"
        ),
        DemoGalleryItem(
            file: "art-14.jpg", width: 1024, height: 768,
            title: "放課後のふたり",
            tags: ["オリジナル", "セーラー服", "日常", "女の子"],
            fallbackIndex: 13, kind: .artwork, authorId: 3,
            caption: "元気なクラスメイトとちょっと照れ屋な相棒の放課後スナップ✌️ 素直なアニメ塗りでまとめました。"
        ),
        DemoGalleryItem(
            file: "art-15.jpg", width: 768, height: 1024,
            title: "雪夜の白狐少女",
            tags: ["和風", "狐耳", "冬", "女の子"],
            fallbackIndex: 14, kind: .artwork, authorId: 6,
            caption: "雪の降る神社で手のひらに雪の結晶を乗せる白狐少女❄️ 白と朱のコントラストにこだわりました。"
        ),
        DemoGalleryItem(
            file: "art-16.jpg", width: 960, height: 960,
            title: "After School Mirror",
            tags: ["オリジナル", "日常", "女の子"],
            fallbackIndex: 15, kind: .artwork, authorId: 2,
            caption: "お出かけ前の鏡チェック📱 猫のヘアピンとパステルカーディガンがお気に入りコーデです。"
        ),
        DemoGalleryItem(
            file: "art-17.jpg", width: 765, height: 1024,
            title: "蛍と鉄塔の夜",
            tags: ["風景", "星空", "蛍", "夏"],
            fallbackIndex: 16, kind: .artwork, authorId: 5,
            caption: "初夏の川辺で揺れる蛍の光と遠くの鉄塔。静かな夜のグラデーションを意識しました。"
        ),
        DemoGalleryItem(
            file: "art-18.jpg", width: 768, height: 1024,
            title: "BASS☆BEAT!",
            tags: ["オリジナル", "ポップ", "音楽", "女の子"],
            fallbackIndex: 17, kind: .artwork, authorId: 4,
            caption: "シアン×マゼンタ×イエローの潔いベタ塗りでベース少女を描きました🎸 ライブポスター風！"
        ),
        DemoGalleryItem(
            file: "art-19.jpg", width: 1024, height: 768,
            title: "しおかぜ駅 · 16bit RPG",
            tags: ["ドット絵", "ゲーム画面風", "海辺", "風景"],
            fallbackIndex: 18, kind: .artwork, authorId: 5,
            caption: "懐かしの携帯機JRPG風に海辺のローカル駅をドット絵で打ちました🚃 会話ウィンドウまで全部ドットです！"
        ),
        DemoGalleryItem(
            file: "art-20.jpg", width: 960, height: 960,
            title: "夏雲と水鏡",
            tags: ["風景", "入道雲", "夏休み", "夕焼け"],
            fallbackIndex: 19, kind: .artwork, authorId: 1,
            caption: "夕陽に染まる入道雲がそのまま湖面に映る瞬間。シンプルで気持ちのいい色面にまとめました。"
        ),
        DemoGalleryItem(
            file: "art-21.jpg", width: 960, height: 960,
            title: "ピース☆",
            tags: ["オリジナル", "セーラー服", "女の子", "ポップ"],
            fallbackIndex: 20, kind: .artwork, authorId: 3,
            caption: "レモンイエロー背景にリボンとウインクで王道アニメ塗り！表情を可愛く描けて満足です☆"
        ),
        DemoGalleryItem(
            file: "art-22.jpg", width: 960, height: 960,
            title: "✌️✌️",
            tags: ["オリジナル", "ツインテール", "落書き", "女の子"],
            fallbackIndex: 21, kind: .artwork, authorId: 7,
            caption: "低彩度ミントグレーのフラット塗り練習。ゆるいダブルピース✌️✌️"
        ),
        DemoGalleryItem(
            file: "art-23.jpg", width: 960, height: 960,
            title: "照れ顔",
            tags: ["オリジナル", "セーラー服", "女の子", "創作"],
            fallbackIndex: 22, kind: .artwork, authorId: 3,
            caption: "姫カット黒髪ちゃんの照れ表情リクエスト絵です！いつもリクエストありがとうございます。"
        ),
        DemoGalleryItem(
            file: "art-24.jpg", width: 960, height: 960,
            title: "ミント☆ステージ",
            tags: ["初音ミク", "VOCALOID", "ポップ", "ツインテール"],
            fallbackIndex: 23, kind: .artwork, authorId: 4,
            caption: "ピンク背景×ミントツインテールのパキッと映えるステージ衣装イラスト🎤"
        ),
        DemoGalleryItem(
            file: "art-25.jpg", width: 1024, height: 768,
            title: "ティータイム落書き",
            tags: ["オリジナル", "日常", "落書き", "女の子"],
            fallbackIndex: 24, kind: .artwork, authorId: 2,
            caption: "お題箱から「ほっぺをぷにっとする仲良し二人」☕️ ゆるっと描いた日常まとめの一枚です。"
        ),
        DemoGalleryItem(
            file: "art-26.jpg", width: 768, height: 1024,
            title: "青空へと続く白い階段",
            tags: ["青空", "夏", "透明感", "女の子"],
            fallbackIndex: 25, kind: .artwork, authorId: 1,
            caption: "入道雲の広がる夏の空へまっすぐ伸びる白い階段☁️ 振り返る一瞬の透明感を大切にしました。"
        ),
        DemoGalleryItem(
            file: "art-27.jpg", width: 768, height: 1024,
            title: "PORTABLE CD 2002",
            tags: ["オリジナル", "テックウェア", "ファッション", "女の子"],
            fallbackIndex: 26, kind: .artwork, authorId: 7,
            caption: "Y2K fashion OC with a clear mint CD player and twin silver braids. Clean cel-shaded character sheet!"
        ),
        DemoGalleryItem(
            file: "art-28.jpg", width: 960, height: 960,
            title: "角のパン屋さんと猫",
            tags: ["アイソメトリック", "喫茶店", "猫", "背景"],
            fallbackIndex: 27, kind: .artwork, authorId: 2,
            caption: "小さな街角のパン屋さんと二階ベランダのお昼寝猫をアイソメトリックで描きました🥐"
        ),
        DemoGalleryItem(
            file: "art-29.jpg", width: 1024, height: 768,
            title: "スカイポートの相棒ドロイド",
            tags: ["SF", "メカ", "女の子", "オリジナル"],
            fallbackIndex: 28, kind: .artwork, authorId: 3,
            caption: "晴れた空中港デッキで相棒の小型浮遊ドロイドと記念撮影✌️ 白×コバルトブルーの爽やかSF配色！"
        ),
        DemoGalleryItem(
            file: "art-30.jpg", width: 768, height: 1024,
            title: "星空キャンプの夜",
            tags: ["キャンプ", "星空", "冬", "日常"],
            fallbackIndex: 29, kind: .artwork, authorId: 8,
            caption: "満天の星の下、焚き火を囲んで温かいココアで乾杯🔥 冬の夜キャンプって最高ですよね。"
        ),
        DemoGalleryItem(
            file: "art-31.jpg", width: 1024, height: 768,
            title: "キャラクター設定資料 · ハル",
            tags: ["設定資料", "オリジナル", "セーラー服", "キャラクターデザイン"],
            fallbackIndex: 10, kind: .artwork, authorId: 1,
            caption: "看板っ子ハルちゃんの三面図＋表情差分＋カラーパレット設定シートです📐 創作の参考にどうぞ！"
        ),
        DemoGalleryItem(
            file: "art-32.jpg", width: 768, height: 1024,
            title: "MINT STYLE · 秋号",
            tags: ["ファッション", "テックウェア", "オリジナル", "雑誌風"],
            fallbackIndex: 11, kind: .artwork, authorId: 7,
            caption: "架空のシティガール雑誌表紙風イラスト！ミント配色ウインドブレーカーと縦組みタイポでまとめました。"
        ),
        DemoGalleryItem(
            file: "art-33.jpg", width: 960, height: 960,
            title: "猫耳カフェのちびステッカー",
            tags: ["ちびキャラ", "猫耳", "グッズ", "喫茶店"],
            fallbackIndex: 9, kind: .artwork, authorId: 2,
            caption: "次回のイベント頒布用に描いた猫耳ちゃん6種ちびステッカーシートです🐱 どれがお好きですか？"
        ),
        DemoGalleryItem(
            file: "art-34.jpg", width: 768, height: 1024,
            title: "新作アクスタ届きました！",
            tags: ["グッズ", "アクスタ", "セーラー服", "オリジナル"],
            fallbackIndex: 10, kind: .artwork, authorId: 1,
            caption: "ハルちゃんのアクリルスタンドとミニステッカーのサンプルが届きました✨ 印刷くっきりで大満足です！"
        ),
        DemoGalleryItem(
            file: "art-35.jpg", width: 960, height: 960,
            title: "窓辺のひとやすみ",
            tags: ["オリジナル", "透明感", "セーラー服", "青空"],
            fallbackIndex: 0, kind: .artwork, authorId: 1,
            caption: "朝の光が差し込む教室でちょっと休憩☀️ 白×水色のハイキーな透明感を目指しました。"
        ),
        DemoGalleryItem(
            file: "art-36.jpg", width: 960, height: 960,
            title: "BLUE FREQUENCY // EP",
            tags: ["初音ミク", "VOCALOID", "音楽", "ポップ"],
            fallbackIndex: 3, kind: .artwork, authorId: 4,
            caption: "ボカロオリジナルミニアルバムのジャケット風イラスト🎤 シアン×マゼンタの爽快なグラフィック構成です！"
        ),
        DemoGalleryItem(
            file: "art-37.jpg", width: 960, height: 960,
            title: "絵描きのカバンの中身",
            tags: ["持ち物", "創作", "日常", "オリジナル"],
            fallbackIndex: 20, kind: .artwork, authorId: 3,
            caption: "お出かけスケッチの日の持ち物をフラットレイ風に並べてみました🎒 猫パスケースと液タブは必須です。"
        ),
        DemoGalleryItem(
            file: "art-38.jpg", width: 768, height: 1024,
            title: "純喫茶の苺パフェとメロンソーダ",
            tags: ["食べ物", "スイーツ", "喫茶店", "日常"],
            fallbackIndex: 1, kind: .artwork, authorId: 2,
            caption: "レースカーテン越しの午後光にきらめく苺パフェとクリームソーダ🍓 飯テロ失礼します！"
        ),
        DemoGalleryItem(
            file: "art-39.jpg", width: 1024, height: 768,
            title: "海辺の古書店と屋根裏アトリエ",
            tags: ["背景", "断面図", "星空", "猫"],
            fallbackIndex: 29, kind: .artwork, authorId: 8,
            caption: "1階が古書店、2階が望遠鏡と液タブのある屋根裏アトリエな海辺の小さな家の断面図です🌙"
        ),
        DemoGalleryItem(
            file: "art-40.jpg", width: 768, height: 1024,
            title: "青空のふたり",
            tags: ["オリジナル", "青空", "セーラー服", "透明感"],
            fallbackIndex: 7, kind: .artwork, authorId: 1,
            caption: "水色と紺色の対照的なセーラー服で夏の雲海をふわりと舞うふたり☁️✨"
        ),
    ]

    public static let avatars: [DemoGalleryItem] = [
        DemoGalleryItem(file: "avatar-01.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 32, kind: .avatar, authorId: 1),
        DemoGalleryItem(file: "avatar-02.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 33, kind: .avatar, authorId: 2),
        DemoGalleryItem(file: "avatar-03.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 34, kind: .avatar, authorId: 3),
        DemoGalleryItem(file: "avatar-04.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 35, kind: .avatar, authorId: 4),
        DemoGalleryItem(file: "avatar-05.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 32, kind: .avatar, authorId: 8),
        DemoGalleryItem(file: "avatar-06.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 33, kind: .avatar, authorId: 6),
        DemoGalleryItem(file: "avatar-07.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 34, kind: .avatar, authorId: 5),
        DemoGalleryItem(file: "avatar-08.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 35, kind: .avatar, authorId: 7),
        DemoGalleryItem(file: "avatar-09.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 32, kind: .avatar, authorId: 4),
        DemoGalleryItem(file: "avatar-10.jpg", width: 360, height: 360, title: "", tags: [], fallbackIndex: 33, kind: .avatar, authorId: 2),
    ]

    public static let manga: [DemoGalleryItem] = [
        DemoGalleryItem(
            file: "manga-01-p1.jpg", width: 810, height: 1080,
            title: "放課後のラムネ",
            tags: ["漫画", "日常", "セーラー服", "夏"],
            fallbackIndex: 13, kind: .manga, authorId: 3,
            caption: "放課後の自販機と川原でラムネを飲むだけのゆるい3ページ短編漫画です🫧 右スワイプでどうぞ！"
        ),
        DemoGalleryItem(
            file: "manga-01-p2.jpg", width: 810, height: 1080,
            title: "放課後のラムネ P2",
            tags: ["漫画", "日常", "セーラー服", "夏"],
            fallbackIndex: 14, kind: .manga, authorId: 3,
            caption: "冷たいラムネを頬にペタッとする定番のやつ。"
        ),
        DemoGalleryItem(
            file: "manga-01-p3.jpg", width: 810, height: 1080,
            title: "放課後のラムネ P3",
            tags: ["漫画", "日常", "セーラー服", "夏"],
            fallbackIndex: 15, kind: .manga, authorId: 3,
            caption: "夕暮れの土手で乾杯！読んでいただきありがとうございます。"
        ),
        DemoGalleryItem(
            file: "manga-02-p1.jpg", width: 810, height: 1080,
            title: "猫耳喫茶の研修日記",
            tags: ["漫画", "猫耳", "喫茶店", "日常"],
            fallbackIndex: 9, kind: .manga, authorId: 2,
            caption: "新人猫耳店員と看板三毛猫のほのぼの喫茶店ショート漫画☕️ 全3ページです。"
        ),
        DemoGalleryItem(
            file: "manga-02-p2.jpg", width: 810, height: 1080,
            title: "猫耳喫茶の研修日記 P2",
            tags: ["漫画", "猫耳", "喫茶店", "日常"],
            fallbackIndex: 10, kind: .manga, authorId: 2,
            caption: "アイスを三段盛ってしまってプルプル運ぶ回。"
        ),
        DemoGalleryItem(
            file: "manga-02-p3.jpg", width: 810, height: 1080,
            title: "猫耳喫茶の研修日記 P3",
            tags: ["漫画", "猫耳", "喫茶店", "日常"],
            fallbackIndex: 11, kind: .manga, authorId: 2,
            caption: "閉店後は看板猫とご褒美ショートケーキ🍰"
        ),
        DemoGalleryItem(
            file: "manga-03.jpg", width: 810, height: 1080,
            title: "急な雨とミニ傘",
            tags: ["漫画", "4コマ", "日常", "セーラー服"],
            fallbackIndex: 12, kind: .manga, authorId: 3,
            caption: "にわか雨の日に超ミニ折りたたみ傘しか持ってなかったフルカラー4コマ☔️🌈"
        ),
        DemoGalleryItem(
            file: "manga-04.jpg", width: 810, height: 1080,
            title: "締切前夜のペンタブ猫",
            tags: ["漫画", "猫", "創作", "日常"],
            fallbackIndex: 16, kind: .manga, authorId: 2,
            caption: "液タブの上って一番あったかいもんね……（実話ベースのエッセイ漫画）"
        ),
        DemoGalleryItem(
            file: "manga-05-p1.jpg", width: 810, height: 1080,
            title: "放課後のメロンソーダ約束",
            tags: ["漫画", "日常", "喫茶店", "セーラー服"],
            fallbackIndex: 9, kind: .manga, authorId: 2,
            caption: "放課後の純喫茶でメロンソーダと苺ケーキを分け合うフルカラー3ページ短編漫画です🍈🍰"
        ),
        DemoGalleryItem(
            file: "manga-05-p2.jpg", width: 810, height: 1080,
            title: "放課後のメロンソーダ約束 P2",
            tags: ["漫画", "日常", "喫茶店", "セーラー服"],
            fallbackIndex: 10, kind: .manga, authorId: 2,
            caption: "一口ちょうだい作戦がバレた瞬間！"
        ),
        DemoGalleryItem(
            file: "manga-05-p3.jpg", width: 810, height: 1080,
            title: "放課後のメロンソーダ約束 P3",
            tags: ["漫画", "日常", "喫茶店", "セーラー服"],
            fallbackIndex: 11, kind: .manga, authorId: 2,
            caption: "来週は限定いちごパフェを食べに行く約束🍓"
        ),
        DemoGalleryItem(
            file: "manga-06.jpg", width: 810, height: 1080,
            title: "締切とねこ",
            tags: ["漫画", "4コマ", "猫", "創作"],
            fallbackIndex: 16, kind: .manga, authorId: 5,
            caption: "あと一時間で原稿が終わるはずだった夜のモノクロ4コマです🐈"
        ),
        DemoGalleryItem(
            file: "manga-07.jpg", width: 810, height: 1080,
            title: "新刊と即売会の朝",
            tags: ["漫画", "4コマ", "創作", "日常"],
            fallbackIndex: 13, kind: .manga, authorId: 3,
            caption: "初めて新刊とアクスタを頒布した日の思い出フルカラー4コマ✨ いつも応援ありがとうございます！"
        ),
    ]

    public static let novels: [DemoGalleryItem] = [
        DemoGalleryItem(file: "novel-01.jpg", width: 640, height: 960, title: "白い自転車と、夏の終わりの約束", tags: ["オリジナル", "青春", "海辺"], fallbackIndex: 20, kind: .novel, authorId: 1),
        DemoGalleryItem(file: "novel-02.jpg", width: 640, height: 960, title: "星降る丘の小さな天文台", tags: ["オリジナル", "星空", "ファンタジー"], fallbackIndex: 21, kind: .novel, authorId: 8),
        DemoGalleryItem(file: "novel-03.jpg", width: 640, height: 960, title: "雨上がりの古書店で拾った栞", tags: ["オリジナル", "日常", "短編"], fallbackIndex: 22, kind: .novel, authorId: 2),
        DemoGalleryItem(file: "novel-04.jpg", width: 640, height: 960, title: "白銀の灯台守と七通の手紙", tags: ["オリジナル", "海辺", "切ない"], fallbackIndex: 23, kind: .novel, authorId: 1),
        DemoGalleryItem(file: "novel-05.jpg", width: 640, height: 960, title: "春の並木道とフィルムカメラ", tags: ["オリジナル", "青春", "桜"], fallbackIndex: 24, kind: .novel, authorId: 3),
        DemoGalleryItem(file: "novel-06.jpg", width: 640, height: 960, title: "夕暮れの海辺列車に揺られて", tags: ["オリジナル", "海辺", "切ない"], fallbackIndex: 25, kind: .novel, authorId: 5),
        DemoGalleryItem(file: "novel-07.jpg", width: 640, height: 960, title: "見習い魔女と星屑のレシピ", tags: ["オリジナル", "ファンタジー", "星空"], fallbackIndex: 26, kind: .novel, authorId: 8),
        DemoGalleryItem(file: "novel-08.jpg", width: 640, height: 960, title: "夜空とランタンの夏祭り", tags: ["オリジナル", "夏", "恋愛"], fallbackIndex: 27, kind: .novel, authorId: 6),
        DemoGalleryItem(file: "novel-09.jpg", width: 640, height: 960, title: "雨夜の歩道橋とミント色の自販機", tags: ["オリジナル", "夜", "日常"], fallbackIndex: 22, kind: .novel, authorId: 7),
    ]

    public static let banners: [DemoGalleryItem] = [
        DemoGalleryItem(file: "banner-01.jpg", width: 1200, height: 675, title: "雪夜の朱橋", tags: ["和風", "冬", "風景"], fallbackIndex: 28, kind: .banner, authorId: 6),
        DemoGalleryItem(file: "banner-02.jpg", width: 1200, height: 675, title: "海を渡る夏列車", tags: ["青空", "海辺", "風景"], fallbackIndex: 29, kind: .banner, authorId: 1),
        DemoGalleryItem(file: "banner-03.jpg", width: 1200, height: 675, title: "窓辺の喫茶時間", tags: ["喫茶店", "猫", "日常"], fallbackIndex: 30, kind: .banner, authorId: 2),
        DemoGalleryItem(file: "banner-04.jpg", width: 1200, height: 674, title: "STARLIGHT LIVE STAGE", tags: ["ポップ", "音楽", "VOCALOID"], fallbackIndex: 31, kind: .banner, authorId: 4),
        DemoGalleryItem(file: "banner-05.jpg", width: 1200, height: 675, title: "晴れた日のデジタルデスク", tags: ["創作", "スケッチ", "日常"], fallbackIndex: 30, kind: .banner, authorId: 3),
        DemoGalleryItem(file: "banner-06.jpg", width: 1200, height: 675, title: "銀河と天文台", tags: ["星空", "風景", "夜"], fallbackIndex: 31, kind: .banner, authorId: 8),
        DemoGalleryItem(file: "banner-07.jpg", width: 1200, height: 674, title: "黄昏の高架線", tags: ["風景", "夕焼け", "ノスタルジー"], fallbackIndex: 29, kind: .banner, authorId: 5),
        DemoGalleryItem(file: "banner-08.jpg", width: 1200, height: 674, title: "MINT SKYLINE", tags: ["風景", "テックウェア", "ファッション"], fallbackIndex: 28, kind: .banner, authorId: 7),
    ]

    public static let allItems: [DemoGalleryItem] = artworks + avatars + manga + novels + banners

    public static let itemsByFilename: [String: DemoGalleryItem] = {
        var map: [String: DemoGalleryItem] = [:]
        for item in allItems {
            map[item.file] = item
        }
        return map
    }()

    /// Direct filename lookup so spotlights, novels, manga, and banners stay semantically bound.
    public static func item(named file: String) -> DemoGalleryItem? {
        itemsByFilename[file]
    }

    /// Stable artist-to-avatar mapping so each of the 8 demo artists keeps their unique matching avatar everywhere.
    public static func avatar(forArtistId artistId: Int) -> DemoGalleryItem {
        let clamped = ((artistId - 1) % 8 + 8) % 8 + 1
        let file: String
        switch clamped {
        case 1: file = "avatar-01.jpg" // 凪咲ハル: 清透蓝发少女
        case 2: file = "avatar-02.jpg" // 小鳥遊みお: 贝雷帽画笔三花猫
        case 3: file = "avatar-03.jpg" // 蒼井レン: 银白发耳机少女
        case 4: file = "avatar-04.jpg" // shiori*: 暖黄 Q 版数位笔画师
        case 5: file = "avatar-07.jpg" // kuroha_7: 黑白 G 笔红围巾
        case 6: file = "avatar-06.jpg" // 柚木そら: 红发星星发夹眨眼
        case 7: file = "avatar-08.jpg" // mira.sketch: 白底灵魂小白猫涂鸦
        default: file = "avatar-05.jpg" // 星見カナタ: 弯月睡觉白狐
        }
        return itemsByFilename[file] ?? avatars[0]
    }

    /// Stable artist-to-banner mapping so each artist profile displays a curated 16:9 header matching their bio & works.
    public static func banner(forArtistId artistId: Int) -> DemoGalleryItem {
        let clamped = ((artistId - 1) % 8 + 8) % 8 + 1
        let file: String
        switch clamped {
        case 1: file = "banner-02.jpg" // 凪咲ハル: 晴空海岸电车
        case 2: file = "banner-03.jpg" // 小鳥遊みお: 午后咖啡馆窗景
        case 3: file = "banner-05.jpg" // 蒼井レン: 清透数位屏工作台
        case 4: file = "banner-04.jpg" // shiori*: 星光音乐舞台
        case 5: file = "banner-07.jpg" // kuroha_7: 黄昏雨后高架电车
        case 6: file = "banner-01.jpg" // 柚木そら: 雪夜朱红拱桥
        case 7: file = "banner-08.jpg" // mira.sketch: 薄荷青都市天际线
        default: file = "banner-06.jpg" // 星見カナタ: 银河天文台
        }
        return itemsByFilename[file] ?? banners[0]
    }

    /// Resolves a remote DemoGallery URL (either GitHub Raw or jsDelivr CDN) back to its catalog item.
    public static func item(forRemoteURL reference: String) -> DemoGalleryItem? {
        if reference.hasPrefix(rawBaseURL) {
            let file = String(reference.dropFirst(rawBaseURL.count))
            return itemsByFilename[file]
        }
        if reference.hasPrefix(jsDelivrBaseURL) {
            let file = String(reference.dropFirst(jsDelivrBaseURL.count))
            return itemsByFilename[file]
        }
        return nil
    }

    /// Resolves a remote DemoGallery URL to its bundled lightweight offline placeholder PNG.
    public static func fallbackBundledURL(for reference: String) -> URL? {
        guard let item = item(forRemoteURL: reference) else { return nil }
        return DemoAssetBundle.urlForIndex(item.fallbackIndex)
    }

    /// Lightweight magic-byte check so captive portals or CDN HTML error pages are never cached as images.
    public static func isLikelyValidImageData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let b = [UInt8](data.prefix(12))
        // JPEG: FF D8 FF
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return true }
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return true }
        // GIF: GIF8
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38 { return true }
        // WebP: RIFF....WEBP
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
            b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 {
            return true
        }
        return false
    }
}
