import Foundation

// MARK: - Rich Demo Articles Covering ALL Pixivision Categories

extension PixivisionClient {
    static func buildDemoArticle(
        urlString: String,
        nsfwMode: String,
        demo: DemoCatalog
    ) async -> PixivisionArticleDetail {
        let articleId = firstCapture(urlString, pattern: #"/a/(\d+)"#).flatMap(Int.init) ?? 1

        if articleId == 12176 {
            let ill1 = await demo.buildIllust(id: 1)
            let ill2 = await demo.buildIllust(id: 4)
            let illCover = await demo.buildIllust(id: 9)
            let illSketch = await demo.buildIllust(id: 12)
            let illVideo = await demo.buildIllust(id: 15)
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(
                    type: "profile",
                    avatarPath: ill1.user.profileImageUrls.medium,
                    speakerName: "凪咲ハル (Nagisaki Haru)",
                    bio: "青空と海辺の風景、透明感のある少女イラストで人気を集めるイラストレーター。代表作『星降る窓辺』『海辺の無人駅・17:30』。",
                    userId: 1,
                    links: [
                        PixivisionInterviewLink(label: "Pixiv 主页", url: "https://www.pixiv.net/users/1"),
                        PixivisionInterviewLink(label: "X (Twitter)", url: "https://x.com/nagisaki_haru"),
                    ]
                ),
                PixivisionInterviewBlock(type: "heading", text: "创作契机与光影灵感"),
                PixivisionInterviewBlock(type: "question", text: "最初是如何开始以海岸和夏日天空作为核心创作主题的呢？"),
                PixivisionInterviewBlock(type: "answer", text: "学生时代每天放学都会沿着海边骑车回家，傍晚云层从澄蓝过渡到暖金色的那一刻一直印在脑海里。后来拿起画笔时，就自然地想把那种带着海风温度的空气感留下来。"),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill1.title,
                    imagePath: ill1.imageUrls.large,
                    avatarPath: ill1.user.profileImageUrls.medium,
                    illustId: ill1.id,
                    authorName: ill1.user.name,
                    authorId: ill1.user.id,
                    width: ill1.width,
                    height: ill1.height
                ),
                PixivisionInterviewBlock(type: "subheading", text: "配色与质感的小秘密"),
                PixivisionInterviewBlock(type: "question", text: "在绘制水彩透明感与高光层次时，有没有常用的小技巧？"),
                PixivisionInterviewBlock(type: "answer", text: "我会先用偏冷的青灰色铺出整张画的暗部基调，再在受光边缘叠一点点暖橙色，这样即便画面主体是清爽的蓝色系，也会显得格外温暖通透。"),
                PixivisionInterviewBlock(
                    type: "image",
                    caption: "色彩速写与光影构图参考",
                    imagePath: illSketch.imageUrls.large
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill2.title,
                    imagePath: ill2.imageUrls.large,
                    avatarPath: ill2.user.profileImageUrls.medium,
                    illustId: ill2.id,
                    authorName: ill2.user.name,
                    authorId: ill2.user.id,
                    width: ill2.width,
                    height: ill2.height
                ),
                PixivisionInterviewBlock(type: "paragraph", text: "完整访谈幕后花絮与笔刷设定也已收录于年度画集特辑中，欢迎点击下方延伸阅读继续探索。"),
                PixivisionInterviewBlock(
                    type: "movie",
                    title: "凪咲ハル 透明水彩厚涂过程延时录像",
                    imagePath: illVideo.imageUrls.large,
                    videoUrl: "https://www.pixivision.net/zh/a/12176"
                ),
                PixivisionInterviewBlock(
                    type: "article_card",
                    title: "小心大灰狼！ - 小红帽插画特辑 -",
                    imagePath: ill1.imageUrls.large,
                    articleId: 1,
                    articleUrl: "https://www.pixivision.net/zh/a/1",
                    publishDate: "2026-12-01",
                    category: "spotlight",
                    subcategoryLabel: "插画",
                    tags: ["風景", "オリジナル"]
                ),
            ]
            return PixivisionArticleDetail(
                title: "【Artist's Spotlight】凪咲ハル専訪：青空と海風を描く透明感の秘密",
                publishDate: "2026-11-30",
                category: "专访",
                coverPath: illCover.imageUrls.large,
                coverUrl: nil,
                description: "本期 Artist's Spotlight 邀请到人气插画师凪咲ハル，聊一聊海风、云海与透明感配色的创作故事。",
                tags: ["专访", "風景", "透明感", "水彩"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12231 {
            let illCol = await demo.buildIllust(id: 14)
            let illAuthor = await demo.buildIllust(id: 2)
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(
                    type: "image",
                    caption: "专栏插图 · 创作与日常的平衡",
                    imagePath: illCol.imageUrls.large
                ),
                PixivisionInterviewBlock(type: "credit", text: "文／pixivision 编辑部"),
                PixivisionInterviewBlock(
                    type: "callout",
                    text: "老师您好，我一直默默坚持画冷门题材的风景速写，有时会担心自己的画风不够流行，不知道该如何在保持热爱的同时让作品被更多人看到。",
                    title: "读者来信"
                ),
                PixivisionInterviewBlock(type: "heading", text: "坚持个人视角，就是作品最珍贵的辨识度"),
                PixivisionInterviewBlock(
                    type: "paragraph",
                    text: "其实在庞大的创作社区里，真正能让人一眼记住并反复回味的作品，往往不是追逐潮流的模板，而是创作者发自内心热爱并打磨多年的日常观察。\n\n不必急着迎合所有人的审美，先为自己画出一张满意的午后风景，同频的读者自然会在某个转角与你相遇。"
                ),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "创作最大的礼物，是在多年以后翻开画册时，依然能想起当时按下画笔那一刻的风与光线。",
                    caption: "摘自《创作者手记》"
                ),
                PixivisionInterviewBlock(
                    type: "profile",
                    avatarPath: illAuthor.user.profileImageUrls.medium,
                    speakerName: illAuthor.user.name,
                    bio: "长期关注插画创作心理与色彩构成，每月在 pixivision 分享轻松实用的创作随笔。",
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
                coverPath: illCol.imageUrls.large,
                coverUrl: nil,
                description: "给每一位坚持画下自己所爱世界的创作者：在快节奏时代，如何守住松弛而长久的创作热情。",
                tags: ["专栏", "创作咨询", "随笔"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12259 {
            // Demo News Ranking article (趣闻: headings + quotes + works + CTA button + related cards)
            let ill1 = await demo.buildIllust(id: 2)
            let ill2 = await demo.buildIllust(id: 5)
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(type: "heading", text: "第1名：湖畔晴空与水彩写生"),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "以清澈通透的水彩质感描绘初夏湖畔与光影折射，本月在社区引发大量临摹与讨论的热门主题。",
                    caption: "摘自 pixiv 百科全书"
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill1.title,
                    imagePath: ill1.imageUrls.large,
                    avatarPath: ill1.user.profileImageUrls.medium,
                    illustId: ill1.id,
                    authorName: ill1.user.name,
                    authorId: ill1.user.id,
                    width: ill1.width,
                    height: ill1.height
                ),
                PixivisionInterviewBlock(type: "heading", text: "第2名：海岸灯塔与夕照云海"),
                PixivisionInterviewBlock(
                    type: "quote",
                    text: "黄昏海平线与暖橙色晚霞交织的叙事感构图，成为秋季人气飙升的风景创作关键词。",
                    caption: "摘自 pixiv 百科全书"
                ),
                PixivisionInterviewBlock(
                    type: "pixiv_illust",
                    title: ill2.title,
                    imagePath: ill2.imageUrls.large,
                    avatarPath: ill2.user.profileImageUrls.medium,
                    illustId: ill2.id,
                    authorName: ill2.user.name,
                    authorId: ill2.user.id,
                    width: ill2.width,
                    height: ill2.height
                ),
                PixivisionInterviewBlock(
                    type: "button",
                    text: "查看完整榜单原报道",
                    title: "查看完整榜单原报道",
                    links: [PixivisionInterviewLink(label: "查看完整榜单原报道", url: "https://www.pixivision.net/zh/c/news")]
                ),
                PixivisionInterviewBlock(
                    type: "article_card",
                    title: "2026 年度治愈系风景插画特辑合集",
                    imagePath: ill2.imageUrls.large,
                    articleId: 12288,
                    articleUrl: "https://www.pixivision.net/zh/a/12288",
                    publishDate: "2026-11-28",
                    category: "spotlight",
                    subcategoryLabel: "特辑合集",
                    tags: ["特辑合集", "風景"]
                ),
            ]
            return PixivisionArticleDetail(
                title: "【pixiv百科全书 浏览排行榜】2026年11月 - 风景光影与水彩热词接连上榜！",
                publishDate: "2026-11-29",
                category: "趣闻",
                coverPath: ill1.imageUrls.large,
                coverUrl: nil,
                description: "盘点本月 pixiv 百科全书浏览量飙升的创作热词与代表作品，一起感受社区最新风向。",
                tags: ["趣闻", "排行榜", "热词"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12288 {
            let t1 = await demo.buildIllust(id: 1).imageUrls.large
            let t3 = await demo.buildIllust(id: 3).imageUrls.large
            let t5 = await demo.buildIllust(id: 5).imageUrls.large
            let t7 = await demo.buildIllust(id: 7).imageUrls.large
            let t9 = await demo.buildIllust(id: 9).imageUrls.large
            let t14 = await demo.buildIllust(id: 14).imageUrls.large
            let t16 = await demo.buildIllust(id: 16).imageUrls.large
            let entries: [PixivisionCollectionEntry] = [
                PixivisionCollectionEntry(id: 1, title: "小心大灰狼！ - 小红帽插画特辑 -", articleUrl: "https://www.pixivision.net/zh/a/1", publishDate: "2026-12-01", category: "spotlight", subcategoryLabel: "插画", thumbnailPath: t1, thumbnailUrl: nil, sectionHeading: "人气插画特辑", tags: ["風景", "癒し"]),
                PixivisionCollectionEntry(id: 11634, title: "精选汉化版漫画作品特辑 [11]", articleUrl: "https://www.pixivision.net/zh/a/11634", publishDate: "2026-11-27", category: "spotlight", subcategoryLabel: "漫画", thumbnailPath: t3, thumbnailUrl: nil, sectionHeading: "人气插画特辑", tags: ["漫画", "日常"]),
                PixivisionCollectionEntry(id: 12176, title: "凪咲ハル専訪：青空と海風を描く透明感の秘密", articleUrl: "https://www.pixivision.net/zh/a/12176", publishDate: "2026-11-30", category: "inspiration", subcategoryLabel: "专访", thumbnailPath: t9, thumbnailUrl: nil, sectionHeading: "编辑精选阅读", tags: ["专访", "水彩"]),
                PixivisionCollectionEntry(id: 12231, title: "保持热爱与节奏的创作随笔", articleUrl: "https://www.pixivision.net/zh/a/12231", publishDate: "2026-11-26", category: "inspiration", subcategoryLabel: "专栏", thumbnailPath: t14, thumbnailUrl: nil, sectionHeading: "编辑精选阅读", tags: ["专栏", "随笔"]),
                PixivisionCollectionEntry(id: 12259, title: "2026年11月浏览排行榜热门话题", articleUrl: "https://www.pixivision.net/zh/a/12259", publishDate: "2026-11-29", category: "inspiration", subcategoryLabel: "趣闻", thumbnailPath: t16, thumbnailUrl: nil, sectionHeading: "编辑精选阅读", tags: ["趣闻", "排行榜"]),
                PixivisionCollectionEntry(id: 9567, title: "只需五步的透明水彩绘画教程特辑", articleUrl: "https://www.pixivision.net/zh/a/9567", publishDate: "2026-11-24", category: "tutorial", subcategoryLabel: "画法教程", thumbnailPath: t7, thumbnailUrl: nil, sectionHeading: "编辑精选阅读", tags: ["教程", "水彩"]),
            ]
            return PixivisionArticleDetail(
                title: "2026 年度治愈系风景插画特辑合集",
                publishDate: "2026-11-28",
                category: "特辑合集",
                coverPath: t5,
                coverUrl: nil,
                description: "精选 2026 年最受读者喜爱的 6 组治愈系插画、漫画、专访与教程特辑，一次看个够。",
                tags: ["特辑合集", "風景", "癒し"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: false,
                interviewBlocks: [],
                works: [],
                collectionArticles: entries
            )
        }

        let demoCatMap: [Int: (cat: String, title: String)] = [
            11634: ("漫画", "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -"),
            9567: ("画法教程", "竟然这么简单！？ - 只需五步的水彩教程特辑 -"),
            9502: ("创作过程", "上色小讲座！ - 透明水彩创作过程特辑 -"),
            9599: ("素材", "为故事增添花样 - 花元素小说封面素材特辑 -"),
            539: ("小说", "【小说封面】清晨星海封面作家特辑"),
        ]

        var works: [PixivisionWork] = []
        for i in 1...12 {
            let ill = await demo.buildIllust(id: ((articleId - 1) * 3 + i) % 72 + 1)
            works.append(PixivisionWork(
                id: ill.id,
                title: ill.title,
                authorName: ill.user.name,
                authorId: ill.user.id,
                width: ill.width,
                height: ill.height,
                imagePath: ill.imageUrls.large,
                imageUrl: nil,
                avatarPath: ill.user.profileImageUrls.medium,
                avatarUrl: nil
            ))
        }
        let coverIllust = await demo.buildIllust(id: max(1, (articleId % 20) + 1))
        let mapped = demoCatMap[articleId]
        return PixivisionArticleDetail(
            title: mapped?.title ?? (articleId == 1 ? "小心大灰狼！ - 小红帽插画特辑 -" : "光と季節のイラスト特集"),
            publishDate: "2026-12-01",
            category: mapped?.cat ?? "插画",
            coverPath: coverIllust.imageUrls.large,
            coverUrl: nil,
            description: "收集那些在阳光与微风中闪耀的温柔画面，一起走进色彩斑斓的创作世界吧。",
            tags: [mapped?.cat ?? "插画", "風景", "オリジナル", "透明感"],
            loadFailed: false,
            nsfwMode: nsfwMode,
            isInterview: false,
            interviewBlocks: [],
            works: works,
            collectionArticles: []
        )
    }
}
