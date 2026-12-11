import Foundation

// MARK: - Rich Demo Articles Covering ALL Pixivision Categories

extension PixivisionClient {
    private static func galleryURL(_ file: String) -> String {
        DemoGalleryCatalog.item(named: file)?.primaryURLString
            ?? DemoGalleryCatalog.artworks[0].primaryURLString
    }

    private static func makeWork(from ill: PixivIllust) -> PixivisionWork {
        PixivisionWork(
            id: ill.id,
            title: ill.title,
            authorName: ill.user.name,
            authorId: ill.user.id,
            width: ill.width,
            height: ill.height,
            imagePath: nil,
            imageUrl: ill.imageUrls.large,
            avatarPath: nil,
            avatarUrl: ill.user.profileImageUrls.medium
        )
    }

    static func buildDemoArticle(
        urlString: String,
        nsfwMode: String,
        demo: DemoCatalog
    ) async -> PixivisionArticleDetail {
        let articleId = firstCapture(urlString, pattern: #"/a/(\d+)"#).flatMap(Int.init) ?? 1

        if articleId == 12176 {
            let ill1 = await demo.illustByFile("art-01.jpg")
            let ill2 = await demo.illustByFile("art-11.jpg")
            let ill3 = await demo.illustByFile("art-03.jpg")
            let coverUrl = galleryURL("art-08.jpg")
            let deskUrl = galleryURL("banner-05.jpg")
            let videoUrl = galleryURL("banner-02.jpg")
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(
                    type: "profile",
                    avatarUrl: ill1.user.profileImageUrls.medium,
                    speakerName: "凪咲ハル (Nagisaki Haru)",
                    bio: "青空と海辺の風景、透明感のある少女イラストで人気を集めるイラストレーター。代表作『青空のバルコニー』『ブルー・ジャンプ！』『海辺の無人駅・17:30』。",
                    userId: 1,
                    links: [
                        PixivisionInterviewLink(label: "Pixiv 主页", url: "https://www.pixiv.net/users/1"),
                        PixivisionInterviewLink(label: "X (Twitter)", url: "https://x.com/nagisaki_haru"),
                    ]
                ),
                PixivisionInterviewBlock(type: "heading", text: "创作契机与光影灵感"),
                PixivisionInterviewBlock(type: "question", text: "最初是如何开始以海岸和夏日青空作为核心创作主题的呢？"),
                PixivisionInterviewBlock(type: "answer", text: "学生时代每天放学都会沿着海边骑车回家，傍晚云层从澄蓝过渡到暖金色的那一刻一直印在脑海里。后来拿起数位笔时，就自然地想把那种带着海风温度的透明感留下来。"),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill1.title,
                    imageUrl: ill1.imageUrls.large,
                    avatarUrl: ill1.user.profileImageUrls.medium,
                    illustId: ill1.id,
                    authorName: ill1.user.name,
                    authorId: ill1.user.id,
                    width: ill1.width,
                    height: ill1.height
                ),
                PixivisionInterviewBlock(type: "subheading", text: "彩线与干净平涂的小秘密"),
                PixivisionInterviewBlock(type: "question", text: "在绘制蓝白高明度少女与清透阴影时，有没有常用的小技巧？"),
                PixivisionInterviewBlock(type: "answer", text: "我会把线稿改为偏浅的天蓝或灰紫色（色トレス），再搭配边缘干脆的冷蓝二分阴影，避免过度糊化涂抹，这样整体画面就会显得格外清爽通透。"),
                PixivisionInterviewBlock(
                    type: "image",
                    caption: "日常作画的数位屏工作台与色卡参考",
                    imageUrl: deskUrl
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill2.title,
                    imageUrl: ill2.imageUrls.large,
                    avatarUrl: ill2.user.profileImageUrls.medium,
                    illustId: ill2.id,
                    authorName: ill2.user.name,
                    authorId: ill2.user.id,
                    width: ill2.width,
                    height: ill2.height
                ),
                PixivisionInterviewBlock(type: "paragraph", text: "完整访谈幕后花絮与色盘设定也已收录于年度画集特辑中，欢迎点击下方延伸阅读继续探索。"),
                PixivisionInterviewBlock(
                    type: "movie",
                    title: "凪咲ハル 青空海岸板绘过程延时录像",
                    imageUrl: videoUrl,
                    videoUrl: "https://www.pixivision.net/zh/a/12176"
                ),
                PixivisionInterviewBlock(
                    type: "article_card",
                    title: "青空与夏日微光 - 原创插画特辑 -",
                    imageUrl: ill3.imageUrls.large,
                    articleId: 1,
                    articleUrl: "https://www.pixivision.net/zh/a/1",
                    publishDate: "2026-12-01",
                    category: "spotlight",
                    subcategoryLabel: "插画",
                    tags: ["青空", "オリジナル", "透明感"]
                ),
            ]
            return PixivisionArticleDetail(
                title: "【Artist's Spotlight】凪咲ハル专访：描绘青空与海风的透明感秘诀",
                publishDate: "2026-11-30",
                category: "专访",
                coverPath: nil,
                coverUrl: coverUrl,
                description: "本期 Artist's Spotlight 邀请到人气插画师凪咲ハル，聊一聊青空、海风与彩线透明感配色的创作故事。",
                tags: ["专访", "青空", "透明感", "オリジナル"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12231 {
            let illCafe = await demo.illustByFile("art-10.jpg")
            let coverUrl = galleryURL("banner-03.jpg")
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(
                    type: "image",
                    caption: "专栏插图 · 午后窗边与松弛的创作节奏",
                    imageUrl: coverUrl
                ),
                PixivisionInterviewBlock(type: "credit", text: "文／pixivision 编辑部"),
                PixivisionInterviewBlock(
                    type: "callout",
                    text: "老师您好，我一直默默坚持画日常小物件与咖啡馆题材，有时会担心自己的画风不够华丽，不知道该如何在保持热爱的同时让作品被更多人看到。",
                    title: "读者来信"
                ),
                PixivisionInterviewBlock(type: "heading", text: "坚持个人视角，就是作品最珍贵的辨识度"),
                PixivisionInterviewBlock(
                    type: "paragraph",
                    text: "其实在庞大的创作社区里，真正能让人一眼记住并反复回味的作品，往往不是堆砌特效的模板，而是创作者发自内心热爱并打磨多年的日常观察。\n\n不必急着迎合所有人的审美，先为自己画出一杯冰爽的蜜瓜苏打和窗台打盹的小猫，同频的读者自然会在某个转角与你相遇。"
                ),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "创作最大的礼物，是在多年以后翻开画册时，依然能想起当时按下画笔那一刻的风与光线。",
                    caption: "摘自《创作者手记》"
                ),
                PixivisionInterviewBlock(
                    type: "profile",
                    avatarUrl: illCafe.user.profileImageUrls.medium,
                    speakerName: illCafe.user.name,
                    bio: "长期分享日常角色插画与轻松可爱的喫茶店短篇漫画，每月在 pixivision 撰写创作随笔。",
                    userId: 2,
                    links: [
                        PixivisionInterviewLink(label: "Pixiv 主页", url: "https://www.pixiv.net/users/2"),
                    ]
                ),
            ]
            return PixivisionArticleDetail(
                title: "「担心冷门题材没人看？」保持热爱与节奏的创作随笔",
                publishDate: "2026-11-26",
                category: "专栏",
                coverPath: nil,
                coverUrl: coverUrl,
                description: "给每一位坚持画下自己所爱世界的创作者：在快节奏时代，如何守住松弛而长久的创作热情。",
                tags: ["专栏", "创作咨询", "日常"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12259 {
            let illPixel = await demo.illustByFile("art-19.jpg")
            let illPop = await demo.illustByFile("art-18.jpg")
            let coverUrl = galleryURL("banner-04.jpg")
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(type: "heading", text: "第1名：16-bit 像素游戏画面风（ドット絵）"),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "以利落点阵与怀旧对话窗口再现海边无人车站，本月在社区引发大量收藏与点阵绘制技巧讨论。",
                    caption: "摘自 pixiv 百科全书"
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: illPixel.title,
                    imageUrl: illPixel.imageUrls.large,
                    avatarUrl: illPixel.user.profileImageUrls.medium,
                    illustId: illPixel.id,
                    authorName: illPixel.user.name,
                    authorId: illPixel.user.id,
                    width: illPixel.width,
                    height: illPixel.height
                ),
                PixivisionInterviewBlock(type: "heading", text: "第2名：高饱和波普平涂与专辑封套设计"),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "青、品红与纯白碰撞出的干脆平面色块搭配利落排版，成为近期极具辨识度的人气音乐插画风格。",
                    caption: "摘自 pixiv 百科全书"
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: illPop.title,
                    imageUrl: illPop.imageUrls.large,
                    avatarUrl: illPop.user.profileImageUrls.medium,
                    illustId: illPop.id,
                    authorName: illPop.user.name,
                    authorId: illPop.user.id,
                    width: illPop.width,
                    height: illPop.height
                ),
                PixivisionInterviewBlock(
                    type: "button",
                    text: "查看完整榜单原报道",
                    title: "查看完整榜单原报道",
                    links: [PixivisionInterviewLink(label: "查看完整榜单原报道", url: "https://www.pixivision.net/zh/c/news")]
                ),
                PixivisionInterviewBlock(
                    type: "article_card",
                    title: "2026 年度多元画风与治愈系特辑合集",
                    imageUrl: galleryURL("banner-06.jpg"),
                    articleId: 12288,
                    articleUrl: "https://www.pixivision.net/zh/a/12288",
                    publishDate: "2026-11-28",
                    category: "spotlight",
                    subcategoryLabel: "特辑合集",
                    tags: ["特辑合集", "ドット絵", "ポップ"]
                ),
            ]
            return PixivisionArticleDetail(
                title: "【pixiv百科全书 浏览排行榜】2026年11月 - 像素风与波普插画热词上榜！",
                publishDate: "2026-11-29",
                category: "趣闻",
                coverPath: nil,
                coverUrl: coverUrl,
                description: "盘点本月 pixiv 百科全书浏览量飙升的创作热词与代表作品，一起感受社区最新多元画风。",
                tags: ["趣闻", "排行榜", "ドット絵", "ポップ"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12288 {
            let entries: [PixivisionCollectionEntry] = [
                PixivisionCollectionEntry(id: 1, title: "青空与夏日微光 - 原创插画特辑 -", articleUrl: "https://www.pixivision.net/zh/a/1", publishDate: "2026-12-01", category: "spotlight", subcategoryLabel: "插画", thumbnailPath: nil, thumbnailUrl: galleryURL("banner-02.jpg"), sectionHeading: "人气插画与漫画特辑", tags: ["青空", "透明感"]),
                PixivisionCollectionEntry(id: 11634, title: "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -", articleUrl: "https://www.pixivision.net/zh/a/11634", publishDate: "2026-11-28", category: "spotlight", subcategoryLabel: "漫画", thumbnailPath: nil, thumbnailUrl: galleryURL("manga-05-p1.jpg"), sectionHeading: "人气插画与漫画特辑", tags: ["漫画", "日常"]),
                PixivisionCollectionEntry(id: 12176, title: "凪咲ハル专访：描绘青空与海风的透明感秘诀", articleUrl: "https://www.pixivision.net/zh/a/12176", publishDate: "2026-11-30", category: "inspiration", subcategoryLabel: "专访", thumbnailPath: nil, thumbnailUrl: galleryURL("art-08.jpg"), sectionHeading: "编辑精选阅读", tags: ["专访", "青空"]),
                PixivisionCollectionEntry(id: 12231, title: "保持热爱与节奏的创作随笔", articleUrl: "https://www.pixivision.net/zh/a/12231", publishDate: "2026-11-26", category: "inspiration", subcategoryLabel: "专栏", thumbnailPath: nil, thumbnailUrl: galleryURL("banner-03.jpg"), sectionHeading: "编辑精选阅读", tags: ["专栏", "日常"]),
                PixivisionCollectionEntry(id: 12259, title: "2026年11月百科浏览排行榜热门画风", articleUrl: "https://www.pixivision.net/zh/a/12259", publishDate: "2026-11-29", category: "inspiration", subcategoryLabel: "趣闻", thumbnailPath: nil, thumbnailUrl: galleryURL("banner-04.jpg"), sectionHeading: "编辑精选阅读", tags: ["趣闻", "ドット絵"]),
                PixivisionCollectionEntry(id: 9567, title: "只需五步的彩线平涂上色教程特辑", articleUrl: "https://www.pixivision.net/zh/a/9567", publishDate: "2026-11-27", category: "tutorial", subcategoryLabel: "画法教程", thumbnailPath: nil, thumbnailUrl: galleryURL("banner-05.jpg"), sectionHeading: "编辑精选阅读", tags: ["教程", "色トレス"]),
            ]
            return PixivisionArticleDetail(
                title: "2026 年度多元画风与治愈系特辑合集",
                publishDate: "2026-11-28",
                category: "特辑合集",
                coverPath: nil,
                coverUrl: galleryURL("banner-06.jpg"),
                description: "精选 2026 年最受读者喜爱的 6 组清透板绘、日常漫画、画师专访与实用教程特辑，一次看个够。",
                tags: ["特辑合集", "オリジナル", "漫画", "透明感"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: false,
                interviewBlocks: [],
                works: [],
                collectionArticles: entries
            )
        }

        struct FeatureConfig {
            let category: String
            let title: String
            let coverFile: String
            let description: String
            let tags: [String]
            let workFiles: [String]
            let mangaIds: [Int]
        }

        let featureMap: [Int: FeatureConfig] = [
            1: FeatureConfig(
                category: "插画",
                title: "青空与夏日微光 - 原创插画特辑 -",
                coverFile: "banner-02.jpg",
                description: "收集那些被澄澈蓝天、夏日积云与海风点亮的清透画面，一起感受爽朗明快的二次元板绘魅力。",
                tags: ["插画", "青空", "夏", "透明感"],
                workFiles: ["art-40.jpg", "art-35.jpg", "art-26.jpg", "art-11.jpg", "art-01.jpg", "art-08.jpg", "art-03.jpg", "art-20.jpg"],
                mangaIds: []
            ),
            11634: FeatureConfig(
                category: "漫画",
                title: "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -",
                coverFile: "manga-05-p1.jpg",
                description: "放学后纯喫茶店的哈密瓜苏打约定、截稿前夜的猫主子、即卖会新刊完售四格与波子汽水日常——轻松治愈的短篇漫画合集。",
                tags: ["漫画", "日常", "4コマ", "オリジナル"],
                workFiles: ["art-33.jpg", "art-34.jpg"],
                mangaIds: [1001, 1002, 1003, 1004, 1005, 1006]
            ),
            9567: FeatureConfig(
                category: "画法教程",
                title: "竟然这么简单！？ - 只需五步的彩线平涂上色教程特辑 -",
                coverFile: "banner-05.jpg",
                description: "告别脏暗涂抹感！从角色三视图设定、随身物品平铺到利落硬边二分阴影，轻松画出清透干净的现代日系板绘。",
                tags: ["画法教程", "設定資料", "透明感", "ポップ"],
                workFiles: ["art-31.jpg", "art-35.jpg", "art-37.jpg", "art-11.jpg", "art-21.jpg", "art-24.jpg", "art-32.jpg", "art-36.jpg"],
                mangaIds: []
            ),
            9502: FeatureConfig(
                category: "创作过程",
                title: "上色小讲座！ - 清透数位板绘创作过程特辑 -",
                coverFile: "art-31.jpg",
                description: "从角色设定三视图、线稿配色到立体剖面构图，拆解清爽通透的日系角色插画创作步骤。",
                tags: ["创作过程", "透明感", "設定資料", "オリジナル"],
                workFiles: ["art-31.jpg", "art-34.jpg", "art-39.jpg", "art-29.jpg", "art-38.jpg", "art-06.jpg", "art-07.jpg", "art-13.jpg"],
                mangaIds: []
            ),
            9599: FeatureConfig(
                category: "和风",
                title: "四季古韵 - 和风浴衣与雪夜白狐插画特辑 -",
                coverFile: "banner-01.jpg",
                description: "雨后透明伞紫阳花浴衣、秋日木漏红叶与雪夜白狐少女——领略清爽明快的现代日系和风插画。",
                tags: ["和風", "浴衣", "狐耳", "紅葉"],
                workFiles: ["art-15.jpg", "art-13.jpg", "art-07.jpg", "art-09.jpg", "art-17.jpg", "art-06.jpg"],
                mangaIds: []
            ),
            539: FeatureConfig(
                category: "小说",
                title: "【小说封面】星夜与海风装帧封面特辑",
                coverFile: "novel-04.jpg",
                description: "为青春短篇与都市奇幻物语量身定制的留白构图与轻小说插画封面精选。",
                tags: ["小说", "星空", "海辺", "オリジナル"],
                workFiles: ["novel-01.jpg", "novel-02.jpg", "novel-03.jpg", "novel-04.jpg", "novel-05.jpg", "novel-06.jpg", "novel-07.jpg", "novel-08.jpg", "novel-09.jpg"],
                mangaIds: []
            ),
            2: FeatureConfig(
                category: "插画",
                title: "海边车站与点阵世界 - 像素艺术与场景特辑 -",
                coverFile: "art-19.jpg",
                description: "在利落的像素格子与建筑剖面中凝聚海风温度、复古游戏界面与城市黄昏微光。",
                tags: ["ドット絵", "ゲーム画面風", "風景", "断面図"],
                workFiles: ["art-19.jpg", "art-39.jpg", "art-28.jpg", "art-29.jpg", "art-17.jpg", "art-30.jpg"],
                mangaIds: []
            ),
            3: FeatureConfig(
                category: "插画",
                title: "仰望无尽夏日 - 青空阶梯与清透人像特辑 -",
                coverFile: "art-26.jpg",
                description: "通往夏日积云的纯白阶梯、清透蓝白双人浮空与海边黄昏微风精选。",
                tags: ["青空", "透明感", "海辺", "夏"],
                workFiles: ["art-26.jpg", "art-40.jpg", "art-35.jpg", "art-03.jpg", "art-20.jpg", "art-08.jpg"],
                mangaIds: []
            ),
            4: FeatureConfig(
                category: "插画",
                title: "撞色与节拍 - 波普音乐与潮流杂志特辑 -",
                coverFile: "art-36.jpg",
                description: "高饱和纯平撞色、日系潮流杂志排版与活力满满的音乐专辑封套插画。",
                tags: ["ポップ", "音楽", "雑誌風", "VOCALOID"],
                workFiles: ["art-36.jpg", "art-32.jpg", "art-18.jpg", "art-04.jpg", "art-24.jpg", "art-12.jpg"],
                mangaIds: []
            ),
        ]

        let config = featureMap[articleId] ?? FeatureConfig(
            category: "插画",
            title: "光と季節のイラスト特集",
            coverFile: "banner-02.jpg",
            description: "收集风格多元的原创日系板绘作品，涵盖赛璐璐、波普、像素、和风与微缩场景。",
            tags: ["插画", "オリジナル", "透明感"],
            workFiles: ["art-01.jpg", "art-18.jpg", "art-19.jpg", "art-21.jpg", "art-24.jpg", "art-26.jpg", "art-28.jpg", "art-29.jpg", "art-30.jpg", "art-15.jpg"],
            mangaIds: []
        )

        var works: [PixivisionWork] = []
        for mid in config.mangaIds {
            let ill = await demo.buildIllust(id: mid)
            works.append(makeWork(from: ill))
        }
        for file in config.workFiles {
            let ill = await demo.illustByFile(file)
            works.append(makeWork(from: ill))
        }

        return PixivisionArticleDetail(
            title: config.title,
            publishDate: "2026-12-01",
            category: config.category,
            coverPath: nil,
            coverUrl: galleryURL(config.coverFile),
            description: config.description,
            tags: config.tags,
            loadFailed: false,
            nsfwMode: nsfwMode,
            isInterview: false,
            interviewBlocks: [],
            works: works,
            collectionArticles: []
        )
    }
}
