import Foundation

// MARK: - Pixivision (Spotlight) Pure Swift HTML Parser & Client

public struct PixivisionWork: Codable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let authorName: String
    public let authorId: Int
    public let width: Int?
    public let height: Int?
    public let imagePath: String?
    public let imageUrl: String?
    public let avatarPath: String?
    public let avatarUrl: String?
}

public struct PixivisionCollectionEntry: Codable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let articleUrl: String
    public let publishDate: String?
    public let category: String?
    public let subcategoryLabel: String?
    public let thumbnailPath: String?
    public let thumbnailUrl: String?
    public let sectionHeading: String?
    public let tags: [String]?
}

public struct PixivisionInterviewLink: Codable, Equatable, Sendable {
    public let label: String
    public let url: String
}

public struct PixivisionInterviewBlock: Codable, Equatable, Sendable {
    public let type: String
    public let text: String?
    public let title: String?
    public let caption: String?
    public let imagePath: String?
    public let imageUrl: String?
    public let avatarPath: String?
    public let avatarUrl: String?
    public let speakerName: String?
    public let bio: String?
    public let userId: Int?
    public let links: [PixivisionInterviewLink]?
    public let illustId: Int?
    public let authorName: String?
    public let authorId: Int?
    public let width: Int?
    public let height: Int?
    public let articleId: Int?
    public let articleUrl: String?
    public let publishDate: String?
    public let category: String?
    public let subcategoryLabel: String?
    public let tags: [String]?
    public let videoUrl: String?

    public init(
        type: String,
        text: String? = nil,
        title: String? = nil,
        caption: String? = nil,
        imagePath: String? = nil,
        imageUrl: String? = nil,
        avatarPath: String? = nil,
        avatarUrl: String? = nil,
        speakerName: String? = nil,
        bio: String? = nil,
        userId: Int? = nil,
        links: [PixivisionInterviewLink]? = nil,
        illustId: Int? = nil,
        authorName: String? = nil,
        authorId: Int? = nil,
        width: Int? = nil,
        height: Int? = nil,
        articleId: Int? = nil,
        articleUrl: String? = nil,
        publishDate: String? = nil,
        category: String? = nil,
        subcategoryLabel: String? = nil,
        tags: [String]? = nil,
        videoUrl: String? = nil
    ) {
        self.type = type
        self.text = text
        self.title = title
        self.caption = caption
        self.imagePath = imagePath
        self.imageUrl = imageUrl
        self.avatarPath = avatarPath
        self.avatarUrl = avatarUrl
        self.speakerName = speakerName
        self.bio = bio
        self.userId = userId
        self.links = links
        self.illustId = illustId
        self.authorName = authorName
        self.authorId = authorId
        self.width = width
        self.height = height
        self.articleId = articleId
        self.articleUrl = articleUrl
        self.publishDate = publishDate
        self.category = category
        self.subcategoryLabel = subcategoryLabel
        self.tags = tags
        self.videoUrl = videoUrl
    }
}

public struct PixivisionArticleDetail: Codable, Equatable, Sendable {
    public let title: String?
    public let publishDate: String?
    public let category: String?
    public let coverPath: String?
    public let coverUrl: String?
    public let description: String
    public let tags: [String]
    public let loadFailed: Bool
    public let nsfwMode: String
    public let isInterview: Bool
    public let interviewBlocks: [PixivisionInterviewBlock]
    public let works: [PixivisionWork]
    public let collectionArticles: [PixivisionCollectionEntry]
}

public enum PixivisionClient {
    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    private static let promoFilterKeywords = [
        "立刻注册pixiv", "立即注册pixiv", "pixiv上已有一亿多件", "馬上註冊pixiv",
        "pixivに無料登録", "Sign up for pixiv", "pixivに登録", "無料で登録",
        "免費註冊pixiv", "무료로 pixiv",
    ]

    public static func fetchArticle(
        urlString: String,
        settings: AppSettingsStore,
        demo: DemoCatalog
    ) async -> PixivisionArticleDetail {
        let nsfw = settings.nsfwDisplayMode.rawValue
        if settings.isDemoMode {
            return await buildDemoArticle(urlString: urlString, nsfwMode: nsfw, demo: demo)
        }
        let localizedURLString = localizeArticleURL(urlString, language: settings.language)
        let jaFallbackURLString = localizeArticleURL(urlString, language: .ja)

        var candidates: [String] = []
        for candidate in [localizedURLString, urlString, jaFallbackURLString] {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !candidates.contains(trimmed) {
                candidates.append(trimmed)
            }
        }

        for candidateURLString in candidates {
            guard let url = URL(string: candidateURLString) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.setValue(settings.language.acceptLanguage, forHTTPHeaderField: "Accept-Language")
            req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.pixivision.net/", forHTTPHeaderField: "Referer")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    return emptyFailed(nsfwMode: nsfw)
                }
                if http.statusCode == 404 {
                    continue
                }
                guard (200..<300).contains(http.statusCode),
                      let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                    return emptyFailed(nsfwMode: nsfw)
                }
                return parseHTML(html, url: candidateURLString, nsfwMode: nsfw)
            } catch {
                return emptyFailed(nsfwMode: nsfw)
            }
        }
        return emptyFailed(nsfwMode: nsfw)
    }

    private static let localizeURLRegex = try! NSRegularExpression(
        pattern: #"https?://www\.pixivision\.net/(?:[a-z]{2}(?:-[a-z]{2})?/)?a/(\d+)"#,
        options: .caseInsensitive
    )

    public static func localizeArticleURL(_ urlString: String, language: AppLanguage) -> String {
        let ns = urlString as NSString
        guard let m = Self.localizeURLRegex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else {
            return urlString
        }
        let articleId = ns.substring(with: m.range(at: 1))
        return "https://www.pixivision.net/\(language.pixivisionPathSegment)/a/\(articleId)"
    }

    /// Pure-Swift DOM HTML parser supporting ALL Pixivision article categories & layouts:
    /// - Pure artwork features (`插画`, `小说封面`, `画法教程`, `创作过程`, `素材`) -> masonry `.am__work`
    /// - Pure collection roundups (`特辑合集`) -> section headings + `_article-card` grid
    /// - Rich editorial & mixed articles (`专访`, `专栏`, `趣闻`, `漫画` with mixed works/text/related cards)
    ///   -> full DOM-ordered blocks (`profile`, `heading`, `subheading`, `credit`, `callout`, `quote`,
    ///      `paragraph`, `question`, `answer`, `image`, `pixiv_illust`, `movie`, `button`, `article_card`).
    public static func parseHTML(_ html: String, url: String = "", nsfwMode: String) -> PixivisionArticleDetail {
        let doc = SimpleHTMLParser.parse(html)

        let canonicalURL = doc.firstDescendant { $0.tag == "link" && $0.attr("rel")?.lowercased() == "canonical" }?.attr("href")
            ?? metaContent(in: doc, property: "og:url")
            ?? url
        let currentArticleId = extractPixivisionArticleId(from: canonicalURL)

        let articleEl = doc.firstDescendant { $0.tag == "article" && $0.hasClass("am__article-body-container") }
            ?? doc.firstByTag("article")
            ?? doc.firstByTag("body")
            ?? doc

        let headerEl = articleEl.firstDescendant { $0.tag == "header" && $0.hasClass("am__header") }
            ?? articleEl.firstByTag("header")

        // 1) Top-level metadata
        let h1Title = headerEl?.firstDescendant { $0.tag == "h1" }?.normalizedText
            ?? articleEl.firstDescendant { $0.tag == "h1" && ($0.hasClass("am__title") || $0.hasClass("arc__title")) }?.normalizedText
            ?? doc.firstByTag("h1")?.normalizedText
        let title = (h1Title?.isEmpty == false ? h1Title : nil)
            ?? metaContent(in: doc, property: "og:title")

        let headerTime = headerEl?.firstByTag("time") ?? articleEl.firstByTag("time")
        let publishDate: String? = {
            if let dt = headerTime?.attr("datetime")?.trimmingCharacters(in: .whitespacesAndNewlines), !dt.isEmpty {
                return String(dt.prefix(10))
            }
            if let raw = headerTime?.normalizedText, !raw.isEmpty {
                return raw.replacingOccurrences(of: ".", with: "-")
            }
            return nil
        }()

        let category: String? = {
            if let catNode = headerEl?.firstByClass("_category-label")
                ?? headerEl?.firstByClass("arc__category")
                ?? articleEl.firstDescendant(where: {
                    ($0.hasClass("_category-label") || $0.hasClass("arc__category"))
                        && !$0.hasAncestor(where: { $0.hasClass("_article-card") || $0.hasClass("_related-articles") })
                }) {
                let text = catNode.normalizedText
                if !text.isEmpty { return text }
            }
            return nil
        }()

        let coverUrl: String? = {
            if let og = metaContent(in: doc, property: "og:image"), !og.isEmpty {
                return resolvePixivisionURL(og)
            }
            if let aie = articleEl.firstByClass("aie__image"), let src = imageSource(from: aie) {
                return resolvePixivisionURL(src)
            }
            if let thumbBlock = articleEl.firstDescendant(where: { $0.classContains("article_thumbnail") }),
               let img = thumbBlock.firstByTag("img"),
               let src = imageSource(from: img) {
                return resolvePixivisionURL(src)
            }
            return nil
        }()

        // 2) Tags strictly from this article's header / `.am__tags` (never from child `_article-card` or `_related-articles`)
        var tags: [String] = []
        var seenTags = Set<String>()
        func addTag(_ raw: String) {
            let cleaned = raw.replacingOccurrences(of: "#", with: "")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty, cleaned.count <= 40, seenTags.insert(cleaned).inserted {
                tags.append(cleaned)
            }
        }
        let tagNodes = articleEl.descendants { node in
            if node.hasAncestor(where: { $0.hasClass("_article-card") || $0.hasClass("_related-articles") }) {
                return false
            }
            if node.hasClass("tls__list-item-tag") || node.hasClass("tls__list-item") {
                return true
            }
            if node.tag == "a" {
                if node.hasAncestor(where: {
                    $0.hasClass("am__header-tags") || $0.hasClass("am__tags") || $0.hasClass("_tag-list") || $0.hasClass("tls__list-item-container")
                }) {
                    return true
                }
                if let href = node.attr("href"), (href.contains("/t/") || href.contains("/tag/")),
                   (headerEl == nil || node.hasAncestor(where: { $0 === headerEl })) {
                    return true
                }
            }
            return false
        }
        for node in tagNodes {
            addTag(node.normalizedText)
        }

        // 3) Main feature body container
        let featureBody = articleEl.firstByClass("_feature-article-body")
            ?? articleEl.firstByClass("am__body")

        // 4) Extract lead introduction (`导语`) before the first content/editorial block
        var introParagraphs: [String] = []
        var skippedIntroIDs = Set<ObjectIdentifier>()

        if let classicDesc = articleEl.firstByClass("am__description") {
            introParagraphs.append(contentsOf: extractCleanParagraphs(from: classicDesc))
            skippedIntroIDs.insert(ObjectIdentifier(classicDesc))
        }

        if introParagraphs.isEmpty, let body = featureBody {
            for child in body.elementChildren {
                let cls = child.classAttribute
                if cls.contains("article_thumbnail") || cls.contains("table_of_contents") {
                    continue
                }
                if isNonIntroLeadBlocker(child) {
                    if !introParagraphs.isEmpty { break }
                    // For articles starting directly with image/credit/profile/heading (e.g. Columns),
                    // stop scanning lead paragraphs so later body prose stays in the article body.
                    if cls.contains("heading") || cls.contains("profile") || cls.contains("question")
                        || cls.contains("answer") || cls.contains("image") || cls.contains("credit")
                        || cls.contains("link") || cls.contains("quote") || cls.contains("pixiv_illust")
                        || cls.contains("am__work") || cls.contains("article_card") {
                        break
                    }
                    continue
                }
                if cls.contains("paragraph") || cls.contains("description") || child.tag == "p" {
                    let extracted = extractCleanParagraphs(from: child)
                    if !extracted.isEmpty {
                        introParagraphs.append(contentsOf: extracted)
                        skippedIntroIDs.insert(ObjectIdentifier(child))
                    }
                } else if let nested = child.firstDescendant(where: { $0.hasClass("fab__paragraph") || $0.hasClass("am__description") }),
                          !nested.hasClass("question"), !nested.hasClass("answer"), !nested.hasClass("fab__quote") {
                    let extracted = extractCleanParagraphs(from: nested)
                    if !extracted.isEmpty {
                        introParagraphs.append(contentsOf: extracted)
                        skippedIntroIDs.insert(ObjectIdentifier(child))
                    }
                }
            }
        }

        if introParagraphs.isEmpty {
            let metaDesc = metaContent(in: doc, property: "og:description")
                ?? metaContent(in: doc, name: "description")
                ?? ""
            let cleanedMeta = metaDesc.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedMeta.isEmpty && !isPromoText(cleanedMeta) {
                introParagraphs.append(cleanedMeta)
            }
        }
        let description = introParagraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)

        // 5) Parse all body blocks in exact DOM order
        let parsedBlocks: [PixivisionInterviewBlock]
        if let body = featureBody {
            parsedBlocks = parseEditorialBlocks(
                in: body,
                currentArticleId: currentArticleId,
                skippedIntroIDs: skippedIntroIDs
            )
        } else {
            parsedBlocks = []
        }

        // 6) Extract standalone works list (always accurate, NEVER uses author avatar as work image)
        let works = parseAllWorks(in: articleEl, featureBody: featureBody)

        // 7) Determine the best native layout mode:
        //    - Pure artwork gallery: body only has `pixiv_illust` blocks (and optional captions already attached)
        //      -> Use the crisp 2-column iPad / 1-column iPhone masonry artwork waterfall.
        //    - Pure collection roundup: body only has `heading`/`subheading` + `article_card` (no works, no prose)
        //      -> Use the dedicated section-heading + 2-column collection card grid.
        //    - Rich editorial / mixed article (interviews, columns, news rankings, manga with related cards, etc.):
        //      -> Render all blocks in exact DOM order!
        let editorialBlockTypes: Set<String> = [
            "profile", "question", "answer", "quote", "callout", "credit",
            "image", "movie", "button", "paragraph",
        ]
        let hasRichEditorialBlocks = parsedBlocks.contains { editorialBlockTypes.contains($0.type) }
        let hasWorksInBlocks = parsedBlocks.contains { $0.type == "pixiv_illust" }
        let hasCardsInBlocks = parsedBlocks.contains { $0.type == "article_card" }
        let hasHeadingsInBlocks = parsedBlocks.contains { $0.type == "heading" || $0.type == "subheading" }

        let shouldUseEditorialFlow = !parsedBlocks.isEmpty && (
            hasRichEditorialBlocks
            || (hasWorksInBlocks && (hasCardsInBlocks || hasHeadingsInBlocks))
        )

        if shouldUseEditorialFlow {
            return PixivisionArticleDetail(
                title: title,
                publishDate: publishDate,
                category: category,
                coverPath: nil,
                coverUrl: coverUrl,
                description: description,
                tags: tags,
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: parsedBlocks,
                works: works,
                collectionArticles: []
            )
        }

        // Pure collection roundup (e.g. monthly spotlight roundup `/zh/a/12288`)
        if works.isEmpty && hasCardsInBlocks {
            let collection = buildCollectionEntries(from: parsedBlocks)
            return PixivisionArticleDetail(
                title: title,
                publishDate: publishDate,
                category: category,
                coverPath: nil,
                coverUrl: coverUrl,
                description: description,
                tags: tags,
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: false,
                interviewBlocks: [],
                works: [],
                collectionArticles: collection
            )
        }

        // Fallback collection scan if `_feature-article-body` wasn't present on an old roundup page
        let fallbackCollection = (works.isEmpty && !hasCardsInBlocks)
            ? parseFallbackCollectionEntries(in: articleEl, currentArticleId: currentArticleId)
            : []

        return PixivisionArticleDetail(
            title: title,
            publishDate: publishDate,
            category: category,
            coverPath: nil,
            coverUrl: coverUrl,
            description: description,
            tags: tags,
            loadFailed: false,
            nsfwMode: nsfwMode,
            isInterview: false,
            interviewBlocks: [],
            works: works,
            collectionArticles: fallbackCollection
        )
    }

    // MARK: - DOM-Based Editorial Block Parser

    private static func isNonIntroLeadBlocker(_ child: HTMLNode) -> Bool {
        let cls = child.classAttribute
        if cls.contains("pixiv_illust")
            || cls.contains("am__work")
            || cls.contains("article_card")
            || cls.contains("heading")
            || cls.contains("subheading")
            || cls.contains("profile")
            || cls.contains("question")
            || cls.contains("answer")
            || cls.contains("quote")
            || cls.contains("image")
            || cls.contains("credit")
            || cls.contains("link")
            || cls.contains("button")
            || cls.contains("widget")
            || cls.contains("table_of_contents")
            || cls.contains("movie")
            || cls.contains("_related-articles") {
            return true
        }
        return child.firstDescendant { node in
            node.hasClass("am__work")
                || node.hasClass("_article-card")
                || node.hasClass("making-profile")
                || node.hasClass("fab__quote")
                || node.hasClass("fab__button")
                || node.hasClass("comment-content")
                || (node.hasClass("fab__paragraph") && (node.hasClass("question") || node.hasClass("answer")))
                || (node.tag == "a" && (node.attr("href")?.contains("/artworks/") == true))
        } != nil
    }

    private static func parseEditorialBlocks(
        in featureBody: HTMLNode,
        currentArticleId: Int,
        skippedIntroIDs: Set<ObjectIdentifier>
    ) -> [PixivisionInterviewBlock] {
        var blocks: [PixivisionInterviewBlock] = []
        var primarySpeakerName: String?
        var primarySpeakerAvatar: String?

        for child in featureBody.elementChildren {
            if skippedIntroIDs.contains(ObjectIdentifier(child)) { continue }
            let cls = child.classAttribute

            if cls.contains("article_thumbnail")
                || cls.contains("table_of_contents")
                || child.hasClass("_related-articles")
                || child.hasClass("am__tags")
                || child.hasClass("am__footer") {
                continue
            }

            // 1) Creator / Author Profile Card (`.making-profile` / `_feature-article-body__profile`)
            if cls.contains("__profile") || child.firstByClass("making-profile") != nil {
                let profileRoot = child.firstByClass("making-profile") ?? child
                let portraitImg = profileRoot.firstByClass("profile-wrapper")?.elementChildren.first(where: { $0.tag == "img" })
                    ?? profileRoot.firstByTag("img")
                let avatarUrl = portraitImg.flatMap(imageSource).map(resolvePixivisionURL)

                var speakerName: String?
                var bio: String?
                var userId: Int?
                var links: [PixivisionInterviewLink] = []
                var seenLinks = Set<String>()

                let contentItems: [HTMLNode]
                if let ul = profileRoot.firstByClass("profile-contents")?.firstByTag("ul") {
                    contentItems = ul.elementChildren.filter { $0.tag == "li" }
                } else {
                    contentItems = profileRoot.firstByClass("profile-contents")?.allByTag("li") ?? []
                }

                for li in contentItems {
                    if li.hasClass("_medium-editor-text") {
                        let paras = extractCleanParagraphs(from: li)
                        if !paras.isEmpty { bio = paras.joined(separator: "\n\n") }
                        continue
                    }
                    let anchors = li.allByTag("a").filter { !($0.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
                    if !anchors.isEmpty {
                        for a in anchors {
                            guard let rawHref = a.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines), !rawHref.isEmpty else { continue }
                            let resolved = resolvePixivisionURL(rawHref)
                            let uid = extractPixivUserId(from: resolved)
                            if uid > 0 && (userId ?? 0) == 0 { userId = uid }
                            var label = a.normalizedText
                            if label.isEmpty {
                                label = URL(string: resolved)?.host ?? resolved
                            }
                            if seenLinks.insert(resolved).inserted {
                                links.append(PixivisionInterviewLink(label: label, url: resolved))
                            }
                        }
                        continue
                    }
                    if speakerName == nil {
                        let nameText = li.normalizedText
                        if !nameText.isEmpty { speakerName = nameText }
                    }
                }
                if speakerName == nil, let alt = portraitImg?.attr("alt")?.trimmingCharacters(in: .whitespacesAndNewlines), !alt.isEmpty {
                    speakerName = alt
                }
                if primarySpeakerName == nil, let speakerName {
                    primarySpeakerName = speakerName
                    primarySpeakerAvatar = avatarUrl
                }
                if speakerName != nil || bio != nil || avatarUrl != nil {
                    blocks.append(PixivisionInterviewBlock(
                        type: "profile",
                        avatarUrl: avatarUrl,
                        speakerName: speakerName,
                        bio: bio,
                        userId: userId,
                        links: links.isEmpty ? nil : links
                    ))
                }
                continue
            }

            // 2) Subheading (MUST check before `heading`)
            if cls.contains("subheading") {
                let headingEl = child.firstDescendant { ["h4", "h5", "h3", "h2"].contains($0.tag) }
                let text = (headingEl ?? child).normalizedText
                if !text.isEmpty && !isPromoText(text) {
                    blocks.append(PixivisionInterviewBlock(type: "subheading", text: text))
                }
                continue
            }

            // 3) Section Heading (`_feature-article-body__heading`)
            if cls.contains("heading") {
                let headingEl = child.firstDescendant { ["h2", "h3", "h4"].contains($0.tag) }
                let text = (headingEl ?? child).normalizedText
                if !text.isEmpty && !isPromoText(text) {
                    blocks.append(PixivisionInterviewBlock(type: "heading", text: text))
                }
                continue
            }

            // 4) Author / Editor Credit (`_feature-article-body__credit`)
            if cls.contains("credit") || child.firstByClass("fab__credit") != nil {
                let text = (child.firstByClass("fab__credit") ?? child).normalizedText
                if !text.isEmpty && !isPromoText(text) {
                    blocks.append(PixivisionInterviewBlock(type: "credit", text: text))
                }
                continue
            }

            // 5) Interview Question (`.fab__paragraph.question`)
            if cls.contains("question") || child.firstDescendant(where: { $0.hasClass("fab__paragraph") && $0.hasClass("question") }) != nil {
                let paras = extractCleanParagraphs(from: child)
                if !paras.isEmpty {
                    let cleaned = paras.joined(separator: "\n\n")
                        .replacingOccurrences(of: #"^[─—–―\-]+\s*"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        blocks.append(PixivisionInterviewBlock(type: "question", text: cleaned))
                    }
                }
                continue
            }

            // 6) Interview Answer (`.answer.fab__paragraph`)
            if cls.contains("answer") || child.firstDescendant(where: { ($0.hasClass("answer") && $0.hasClass("fab__paragraph")) || $0.hasClass("answer-text") }) != nil {
                let answerRoot = child.firstDescendant(where: { $0.hasClass("answer") && $0.hasClass("fab__paragraph") }) ?? child
                let avatarImg = answerRoot.elementChildren.first(where: { $0.tag == "img" }) ?? answerRoot.firstByTag("img")
                let avatarUrl = avatarImg.flatMap(imageSource).map(resolvePixivisionURL)
                let textContainer = answerRoot.firstByClass("answer-text") ?? answerRoot
                let paras = extractCleanParagraphs(from: textContainer)
                if !paras.isEmpty {
                    let altSpeaker = avatarImg?.attr("alt")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let speaker = !altSpeaker.isEmpty ? altSpeaker : primarySpeakerName
                    blocks.append(PixivisionInterviewBlock(
                        type: "answer",
                        text: paras.joined(separator: "\n\n"),
                        avatarUrl: avatarUrl ?? primarySpeakerAvatar,
                        speakerName: speaker
                    ))
                }
                continue
            }

            // 7) Editorial Quote (`_feature-article-body__quote` / `blockquote.fab__quote`)
            if cls.contains("__quote") || child.firstByClass("fab__quote") != nil {
                let quoteRoot = child.firstByClass("fab__quote") ?? child
                let bodyNode = quoteRoot.firstByClass("fab__quote__body") ?? quoteRoot
                let bodyParas = extractCleanParagraphs(from: bodyNode)
                let sourceText = quoteRoot.firstByClass("fab__quote__source")?.normalizedText
                let links = extractLinks(from: quoteRoot)
                let joined = bodyParas.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    blocks.append(PixivisionInterviewBlock(
                        type: "quote",
                        text: joined,
                        caption: (sourceText?.isEmpty == false) ? sourceText : nil,
                        links: links.isEmpty ? nil : links
                    ))
                }
                continue
            }

            // 8) CTA Button (`_feature-article-body__button` / `a.fab__button`)
            if cls.contains("__button") || child.firstByClass("fab__button") != nil {
                let btn = child.firstByClass("fab__button") ?? child.firstByTag("a")
                if let href = btn?.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty {
                    let resolved = resolvePixivisionURL(href)
                    let label = btn?.normalizedText ?? ""
                    let cleanLabel = label.isEmpty ? (URL(string: resolved)?.host ?? "查看详情") : label
                    blocks.append(PixivisionInterviewBlock(
                        type: "button",
                        text: cleanLabel,
                        title: cleanLabel,
                        links: [PixivisionInterviewLink(label: cleanLabel, url: resolved)]
                    ))
                }
                continue
            }

            // 9) Link / Reader Callout Box (`_feature-article-body__link`)
            //    In Pixivision Columns (e.g. `/zh/a/12231`), `.comment-content` carries a multi-paragraph
            //    reader submission letter inside `_feature-article-body__link`!
            if cls.contains("__link") {
                if let commentBox = child.firstByClass("comment-content") {
                    let boxTitle = commentBox.firstByClass("comment-title")?.normalizedText
                    let bodyNode = commentBox.firstByClass("fab__paragraph") ?? commentBox
                    let paras = extractCleanParagraphs(from: bodyNode)
                    let links = extractLinks(from: commentBox)
                    if !paras.isEmpty {
                        blocks.append(PixivisionInterviewBlock(
                            type: "callout",
                            text: paras.joined(separator: "\n\n"),
                            title: (boxTitle?.isEmpty == false) ? boxTitle : nil,
                            links: links.isEmpty ? nil : links
                        ))
                        continue
                    }
                }
                let links = extractLinks(from: child)
                let paras = extractCleanParagraphs(from: child)
                if links.count == 1 && (paras.isEmpty || paras.joined().count <= links[0].label.count + 8) {
                    blocks.append(PixivisionInterviewBlock(
                        type: "button",
                        text: links[0].label,
                        title: links[0].label,
                        links: links
                    ))
                } else if !paras.isEmpty {
                    blocks.append(PixivisionInterviewBlock(
                        type: "callout",
                        text: paras.joined(separator: "\n\n"),
                        links: links.isEmpty ? nil : links
                    ))
                }
                continue
            }

            // 10) Embedded Social Widget (`_feature-article-body__widget`, e.g. X/Twitter blockquote)
            if cls.contains("__widget") {
                let text = extractCleanParagraphs(from: child).joined(separator: "\n\n")
                let links = extractLinks(from: child)
                if !text.isEmpty || !links.isEmpty {
                    let isTweet = child.firstByClass("twitter-tweet") != nil
                        || links.contains { $0.url.contains("twitter.com") || $0.url.contains("x.com") }
                    blocks.append(PixivisionInterviewBlock(
                        type: "quote",
                        text: text.isEmpty ? (links.first?.label ?? "") : text,
                        title: isTweet ? "X / 社交动态" : nil,
                        caption: isTweet ? "来自 X (Twitter)" : nil,
                        links: links.isEmpty ? nil : links
                    ))
                }
                continue
            }

            // 11) Embedded Pixiv Artwork (`.am__work` / `_feature-article-body__pixiv_illust`)
            if cls.contains("pixiv_illust") || child.firstByClass("am__work") != nil {
                let workRoot = child.firstByClass("am__work") ?? child
                if let extracted = extractWork(from: workRoot) {
                    let inlineCaption: String? = {
                        guard let desc = workRoot.firstByClass("illust__description")
                            ?? child.firstByClass("fab__caption") else { return nil }
                        let t = extractCleanParagraphs(from: desc).joined(separator: "\n")
                        return t.isEmpty ? nil : t
                    }()
                    blocks.append(PixivisionInterviewBlock(
                        type: "pixiv_illust",
                        title: extracted.title,
                        caption: inlineCaption,
                        imageUrl: extracted.imageUrl,
                        avatarUrl: extracted.avatarUrl,
                        illustId: extracted.id,
                        authorName: extracted.authorName,
                        authorId: extracted.authorId
                    ))
                }
                continue
            }

            // 12) Editorial Image (`.fab__image-block__image img` / `_feature-article-body__image`)
            // Checked BEFORE standalone caption so image blocks carrying an inline `.fab__caption` are never swallowed.
            if cls.contains("__image") || child.firstByClass("fab__image-block__image") != nil {
                let img = child.firstByClass("fab__image-block__image")?.firstByTag("img") ?? child.firstByTag("img")
                if let src = img.flatMap(imageSource) {
                    let inlineCap: String? = {
                        guard let capNode = child.firstByClass("fab__caption") else { return nil }
                        let t = extractCleanParagraphs(from: capNode).joined(separator: "\n")
                        return t.isEmpty ? nil : t
                    }()
                    blocks.append(PixivisionInterviewBlock(
                        type: "image",
                        caption: inlineCap,
                        imageUrl: resolvePixivisionURL(src)
                    ))
                }
                continue
            }

            // 13) Embedded YouTube Movie (`_feature-article-body__movie`)
            if cls.contains("__movie") || child.firstDescendant(where: { $0.tag == "iframe" && (($0.attr("src")?.contains("youtube") == true) || ($0.attr("src")?.contains("youtu.be") == true)) }) != nil {
                if let iframe = child.firstByTag("iframe"), let rawSrc = iframe.attr("src")?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSrc.isEmpty {
                    let videoId = extractYouTubeVideoId(from: rawSrc)
                    let watchUrl = videoId.map { "https://www.youtube.com/watch?v=\($0)" } ?? resolvePixivisionURL(rawSrc)
                    let thumbUrl = videoId.map { "https://img.youtube.com/vi/\($0)/hqdefault.jpg" }
                    let inlineCap: String? = {
                        guard let capNode = child.firstByClass("fab__caption") else { return nil }
                        let t = extractCleanParagraphs(from: capNode).joined(separator: "\n")
                        return t.isEmpty ? nil : t
                    }()
                    blocks.append(PixivisionInterviewBlock(
                        type: "movie",
                        title: "YouTube",
                        caption: inlineCap,
                        imageUrl: thumbUrl,
                        videoUrl: watchUrl
                    ))
                }
                continue
            }

            // 14) Standalone Adjacent Caption (`.fab__caption`) — attach to preceding image / pixiv_illust / movie
            if cls.contains("caption") || child.firstByClass("fab__caption") != nil {
                let capNode = child.firstByClass("fab__caption") ?? child
                let capText = extractCleanParagraphs(from: capNode).joined(separator: "\n")
                if !capText.isEmpty {
                    if let last = blocks.last,
                       (last.type == "image" || last.type == "pixiv_illust" || last.type == "movie"),
                       (last.caption?.isEmpty ?? true) {
                        blocks[blocks.count - 1] = blockWithCaption(last, caption: capText)
                    } else {
                        blocks.append(PixivisionInterviewBlock(type: "credit", text: capText))
                    }
                }
                continue
            }

            // 15) Related / Collection Article Card (`_feature-article-body__article_card`)
            if cls.contains("article_card") || child.firstByClass("_article-card") != nil {
                if let entry = parseCollectionCard(from: child, currentArticleId: currentArticleId, sectionHeading: nil) {
                    blocks.append(PixivisionInterviewBlock(
                        type: "article_card",
                        title: entry.title,
                        imageUrl: entry.thumbnailUrl,
                        articleId: entry.id,
                        articleUrl: entry.articleUrl,
                        publishDate: entry.publishDate,
                        category: entry.category,
                        subcategoryLabel: entry.subcategoryLabel,
                        tags: entry.tags
                    ))
                }
                continue
            }

            // 16) Body Paragraph (`_feature-article-body__paragraph` / `.fab__paragraph` / fallback prose)
            if cls.contains("paragraph") || child.tag == "p" || child.firstByClass("fab__paragraph") != nil {
                let paras = extractCleanParagraphs(from: child)
                if !paras.isEmpty {
                    let links = extractLinks(from: child)
                    let uid = links.compactMap { id -> Int? in
                        let v = extractPixivUserId(from: id.url)
                        return v > 0 ? v : nil
                    }.first
                    blocks.append(PixivisionInterviewBlock(
                        type: "paragraph",
                        text: paras.joined(separator: "\n\n"),
                        userId: uid,
                        links: links.isEmpty ? nil : links
                    ))
                }
            }
        }

        return blocks
    }

    // MARK: - Artwork Extraction (Strictly Separates Artwork Image vs Author Avatar!)

    private static func parseAllWorks(in articleEl: HTMLNode, featureBody: HTMLNode?) -> [PixivisionWork] {
        let scope = featureBody ?? articleEl
        var workNodes = scope.allByClass("am__work")
        if workNodes.isEmpty {
            workNodes = scope.elementChildren.filter {
                $0.classContains("pixiv_illust")
                    || $0.firstDescendant(where: { $0.tag == "a" && ($0.attr("href")?.contains("/artworks/") == true) }) != nil
            }
        }
        var seen = Set<Int>()
        var works: [PixivisionWork] = []
        for node in workNodes {
            guard let w = extractWork(from: node), seen.insert(w.id).inserted else { continue }
            works.append(w)
        }
        return works
    }

    private static func extractWork(from workRoot: HTMLNode) -> PixivisionWork? {
        var illustId = 0
        var authorId = 0
        var fallbackTitle: String?
        var fallbackAuthor: String?

        for a in workRoot.allByTag("a") {
            guard let href = a.attr("href"), !href.isEmpty else { continue }
            if illustId == 0 {
                let id = extractPixivArtworkId(from: href)
                if id > 0 {
                    illustId = id
                    let t = a.normalizedText
                    if !t.isEmpty { fallbackTitle = t }
                }
            }
            if authorId == 0 {
                let uid = extractPixivUserId(from: href)
                if uid > 0 {
                    authorId = uid
                    let u = a.normalizedText
                    if !u.isEmpty { fallbackAuthor = u }
                }
            }
        }
        guard illustId > 0 else { return nil }

        let titleNode = workRoot.firstByClass("am__work__title") ?? workRoot.firstByTag("h3")
        let workTitle = {
            let t = titleNode?.normalizedText ?? fallbackTitle ?? ""
            return t.isEmpty ? "#\(illustId)" : t
        }()

        let authorName: String = {
            if let userLink = workRoot.firstByClass("am__work__user-name")?.firstByTag("a") {
                let t = userLink.normalizedText
                if !t.isEmpty { return t }
            }
            if let userP = workRoot.firstByClass("am__work__user-name") ?? workRoot.firstByTag("p") {
                let t = userP.normalizedText.replacingOccurrences(of: #"^by\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
            return fallbackAuthor ?? ""
        }()

        // BUGFIX #1: Pixivision's real HTML puts `src="..."` BEFORE `class="am__work__illust"`,
        // and puts the author's avatar `<img src=".../user-profile/..." class="am__work__uesr-icon">`
        // FIRST in the DOM inside `.am__work__info`.
        // Always resolve artwork image from `img.am__work__illust` / `.am__work__main img` and NEVER
        // allow a `/user-profile/` avatar URL to be used as the artwork image!
        let illustImg = workRoot.firstDescendant { $0.tag == "img" && $0.hasClass("am__work__illust") }
            ?? workRoot.firstByClass("am__work__main")?.firstByTag("img")
            ?? workRoot.allByTag("img").first(where: { img in
                let isIconClass = img.hasClass("am__work__uesr-icon")
                    || img.hasClass("am__work__user-icon")
                    || img.hasAncestor(where: { $0.hasClass("am__work__user-icon-container") || $0.hasClass("am__work__info") })
                if isIconClass { return false }
                guard let src = imageSource(from: img) else { return false }
                return !isUserProfileAvatarURL(src)
            })

        let avatarImg = workRoot.firstDescendant {
            $0.tag == "img" && ($0.hasClass("am__work__uesr-icon") || $0.hasClass("am__work__user-icon"))
        }
            ?? workRoot.firstByClass("am__work__user-icon-container")?.firstByTag("img")
            ?? workRoot.firstByClass("am__work__info")?.firstByTag("img")
            ?? workRoot.allByTag("img").first(where: { img in
                guard let src = imageSource(from: img) else { return false }
                return isUserProfileAvatarURL(src)
            })

        let rawImageUrl = illustImg.flatMap(imageSource).flatMap { isUserProfileAvatarURL($0) ? nil : resolvePixivisionURL($0) }
        let rawAvatarUrl = avatarImg.flatMap(imageSource).map(resolvePixivisionURL)

        return PixivisionWork(
            id: illustId,
            title: workTitle,
            authorName: authorName,
            authorId: authorId,
            width: nil,
            height: nil,
            imagePath: nil,
            imageUrl: rawImageUrl,
            avatarPath: nil,
            avatarUrl: rawAvatarUrl
        )
    }

    private static func isUserProfileAvatarURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.contains("/user-profile/") || lower.contains("no_profile")
    }

    // MARK: - Collection Card Helpers

    private static func buildCollectionEntries(from blocks: [PixivisionInterviewBlock]) -> [PixivisionCollectionEntry] {
        var activeHeading: String?
        var seen = Set<Int>()
        var result: [PixivisionCollectionEntry] = []
        for blk in blocks {
            if blk.type == "heading" || blk.type == "subheading" {
                let h = blk.text?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let h, !h.isEmpty { activeHeading = h }
            } else if blk.type == "article_card",
                      let id = blk.articleId, id > 0,
                      let url = blk.articleUrl, !url.isEmpty,
                      seen.insert(id).inserted {
                result.append(PixivisionCollectionEntry(
                    id: id,
                    title: blk.title ?? "Pixivision #\(id)",
                    articleUrl: url,
                    publishDate: blk.publishDate,
                    category: blk.category ?? "spotlight",
                    subcategoryLabel: blk.subcategoryLabel,
                    thumbnailPath: blk.imagePath,
                    thumbnailUrl: blk.imageUrl,
                    sectionHeading: activeHeading,
                    tags: blk.tags
                ))
            }
        }
        return result
    }

    private static func parseFallbackCollectionEntries(in articleEl: HTMLNode, currentArticleId: Int) -> [PixivisionCollectionEntry] {
        var seen = Set<Int>()
        var entries: [PixivisionCollectionEntry] = []
        for card in articleEl.allByClass("_article-card") {
            if card.hasAncestor(where: { $0.hasClass("_related-articles") }) { continue }
            guard let entry = parseCollectionCard(from: card, currentArticleId: currentArticleId, sectionHeading: nil),
                  seen.insert(entry.id).inserted else { continue }
            entries.append(entry)
        }
        return entries
    }

    private static func parseCollectionCard(
        from root: HTMLNode,
        currentArticleId: Int,
        sectionHeading: String?
    ) -> PixivisionCollectionEntry? {
        let card = root.hasClass("_article-card") ? root : (root.firstByClass("_article-card") ?? root)

        var articleHref: String?
        var articleId = 0
        for a in card.allByTag("a") {
            guard let href = a.attr("href"), href.contains("/a/") else { continue }
            let id = extractPixivisionArticleId(from: href)
            if id > 0 {
                articleHref = resolvePixivisionURL(href)
                articleId = id
                break
            }
        }
        guard let finalUrl = articleHref, articleId > 0, articleId != currentArticleId else {
            return nil
        }

        let titleNode = card.firstByClass("arc__title")
            ?? card.firstByTag("h2")
            ?? card.firstByTag("h3")
        let titleText = titleNode?.normalizedText ?? ""
        let title = titleText.isEmpty ? "Pixivision #\(articleId)" : titleText

        var thumbUrl: String?
        if let thumbEl = card.firstByClass("_thumbnail"), let style = thumbEl.attr("style") {
            if let bg = firstCapture(style, pattern: #"url\(\s*['"]?([^'")]+)['"]?\s*\)"#) {
                thumbUrl = resolvePixivisionURL(bg)
            }
        }
        if thumbUrl == nil, let img = card.firstByTag("img"), let src = imageSource(from: img) {
            thumbUrl = resolvePixivisionURL(src)
        }

        let catNode = card.firstByClass("arc__thumbnail-label")
            ?? card.firstByClass("_category-label")
            ?? card.firstByClass("arc__category")
        let subLabel = catNode?.normalizedText
        let macroCategory: String = {
            if card.hasClass("inspiration") || (catNode?.hasClass("inspiration") == true) { return "inspiration" }
            if card.hasClass("tutorial") || (catNode?.hasClass("tutorial") == true) { return "tutorial" }
            return "spotlight"
        }()

        let timeEl = card.firstByTag("time")
        let publishDate: String? = {
            if let dt = timeEl?.attr("datetime")?.trimmingCharacters(in: .whitespacesAndNewlines), !dt.isEmpty {
                return String(dt.prefix(10))
            }
            if let raw = timeEl?.normalizedText, !raw.isEmpty {
                return raw.replacingOccurrences(of: ".", with: "-")
            }
            return nil
        }()

        var cardTags: [String] = []
        var seenCardTags = Set<String>()
        for tagNode in card.descendants(where: { $0.hasClass("tls__list-item") || ($0.tag == "a" && $0.hasAncestor(where: { $0.hasClass("_tag-list") })) }) {
            let t = tagNode.normalizedText.replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, t.count <= 40, seenCardTags.insert(t).inserted {
                cardTags.append(t)
            }
        }

        return PixivisionCollectionEntry(
            id: articleId,
            title: title,
            articleUrl: finalUrl,
            publishDate: publishDate,
            category: macroCategory,
            subcategoryLabel: (subLabel?.isEmpty == false) ? subLabel : nil,
            thumbnailPath: nil,
            thumbnailUrl: thumbUrl,
            sectionHeading: (sectionHeading?.isEmpty == false) ? sectionHeading : nil,
            tags: cardTags.isEmpty ? nil : cardTags
        )
    }

    // MARK: - DOM Extraction Utilities

    private static func metaContent(in doc: HTMLNode, property: String) -> String? {
        let lower = property.lowercased()
        return doc.firstDescendant {
            $0.tag == "meta" && $0.attr("property")?.lowercased() == lower
        }?.attr("content")?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func metaContent(in doc: HTMLNode, name: String) -> String? {
        let lower = name.lowercased()
        return doc.firstDescendant {
            $0.tag == "meta" && $0.attr("name")?.lowercased() == lower
        }?.attr("content")?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func imageSource(from img: HTMLNode) -> String? {
        let candidates = [img.attr("src"), img.attr("data-src"), img.attr("data-original")]
        for c in candidates {
            if let s = c?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, !s.hasPrefix("data:") {
                return s
            }
        }
        return nil
    }

    private static func extractCleanParagraphs(from node: HTMLNode) -> [String] {
        let inner: HTMLNode
        if node.hasClass("_medium-editor-text") || node.hasClass("fab__paragraph") || node.hasClass("answer-text") || node.hasClass("fab__quote__body") {
            inner = node
        } else {
            inner = node.firstByClass("answer-text")
                ?? node.firstByClass("fab__quote__body")
                ?? node.firstByClass("fab__paragraph")
                ?? node.firstByClass("_medium-editor-text")
                ?? node
        }

        let blockTags: Set<String> = ["p", "div", "blockquote", "li"]
        let blockChildren = inner.elementChildren.filter { blockTags.contains($0.tag) }
        var out: [String] = []
        if !blockChildren.isEmpty {
            for block in blockChildren {
                // Skip decorative quote images or empty spacer `<p><br /></p>`
                let text = block.multilineText
                if !text.isEmpty && !isPromoText(text) {
                    out.append(text)
                }
            }
        } else {
            let raw = inner.multilineText
            if !raw.isEmpty && !isPromoText(raw) {
                out.append(raw)
            }
        }
        return out
    }

    private static func extractLinks(from node: HTMLNode) -> [PixivisionInterviewLink] {
        var links: [PixivisionInterviewLink] = []
        var seen = Set<String>()
        for a in node.allByTag("a") {
            guard let rawHref = a.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawHref.isEmpty,
                  !rawHref.hasPrefix("#"),
                  !rawHref.lowercased().hasPrefix("javascript:") else { continue }
            let resolved = resolvePixivisionURL(rawHref)
            var label = a.normalizedText
            if label.isEmpty {
                label = URL(string: resolved)?.host ?? resolved
            }
            if seen.insert(resolved).inserted {
                links.append(PixivisionInterviewLink(label: label, url: resolved))
            }
        }
        return links
    }

    private static func blockWithCaption(_ block: PixivisionInterviewBlock, caption: String) -> PixivisionInterviewBlock {
        PixivisionInterviewBlock(
            type: block.type,
            text: block.text,
            title: block.title,
            caption: caption,
            imagePath: block.imagePath,
            imageUrl: block.imageUrl,
            avatarPath: block.avatarPath,
            avatarUrl: block.avatarUrl,
            speakerName: block.speakerName,
            bio: block.bio,
            userId: block.userId,
            links: block.links,
            illustId: block.illustId,
            authorName: block.authorName,
            authorId: block.authorId,
            width: block.width,
            height: block.height,
            articleId: block.articleId,
            articleUrl: block.articleUrl,
            publishDate: block.publishDate,
            category: block.category,
            subcategoryLabel: block.subcategoryLabel,
            tags: block.tags,
            videoUrl: block.videoUrl
        )
    }

    private static func resolvePixivisionURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") { return trimmed }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("/") { return "https://www.pixivision.net" + trimmed }
        return "https://www.pixivision.net/" + trimmed
    }

    private static func extractPixivisionArticleId(from href: String) -> Int {
        firstCapture(href, pattern: #"/a/(\d+)"#).flatMap(Int.init) ?? 0
    }

    private static func extractPixivArtworkId(from href: String) -> Int {
        firstCapture(href, pattern: #"(?:/artworks/|illust_id=)(\d+)"#).flatMap(Int.init) ?? 0
    }

    private static func extractPixivUserId(from href: String) -> Int {
        firstCapture(href, pattern: #"(?:/users/|member\.php\?id=)(\d+)"#).flatMap(Int.init) ?? 0
    }

    private static func extractYouTubeVideoId(from rawUrl: String) -> String? {
        if let vid = firstCapture(rawUrl, pattern: #"(?:youtube(?:-nocookie)?\.com/(?:embed/|shorts/|live/)|youtu\.be/)([A-Za-z0-9_-]{6,})"#) {
            return vid
        }
        if let comps = URLComponents(string: rawUrl),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           v.count >= 6 {
            return v
        }
        return nil
    }

    private static func isPromoText(_ text: String) -> Bool {
        promoFilterKeywords.contains { text.contains($0) }
    }

    private static func emptyFailed(nsfwMode: String) -> PixivisionArticleDetail {
        PixivisionArticleDetail(
            title: nil, publishDate: nil, category: nil, coverPath: nil, coverUrl: nil,
            description: "", tags: [], loadFailed: true, nsfwMode: nsfwMode,
            isInterview: false, interviewBlocks: [], works: [], collectionArticles: []
        )
    }

    // MARK: - Regex Helper

    static func firstCapture(_ text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

private let htmlNumericEntityRegex = try! NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#)

public func decodeHTMLEntities(_ text: String) -> String {
    guard text.contains("&") else { return text }
    var result = text
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "&#039;", with: "'")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&nbsp;", with: " ")
        .replacingOccurrences(of: "&ldquo;", with: "“")
        .replacingOccurrences(of: "&rdquo;", with: "”")
        .replacingOccurrences(of: "&lsquo;", with: "‘")
        .replacingOccurrences(of: "&rsquo;", with: "’")
        .replacingOccurrences(of: "&mdash;", with: "—")
        .replacingOccurrences(of: "&ndash;", with: "–")
        .replacingOccurrences(of: "&hellip;", with: "…")
        .replacingOccurrences(of: "&copy;", with: "©")
    if result.contains("&#") {
        let matches = htmlNumericEntityRegex.matches(in: result, range: NSRange(location: 0, length: (result as NSString).length)).reversed()
        let mutable = NSMutableString(string: result)
        for m in matches {
            let token = mutable.substring(with: m.range(at: 1))
            let codePoint: UInt32?
            if token.lowercased().hasPrefix("x") {
                codePoint = UInt32(token.dropFirst(), radix: 16)
            } else {
                codePoint = UInt32(token)
            }
            if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                mutable.replaceCharacters(in: m.range, with: String(scalar))
            }
        }
        result = String(mutable)
    }
    // Decode `&amp;` LAST so already-escaped sequences like `&amp;lt;` or `&amp;#60;` are never double-decoded.
    if result.contains("&amp;") {
        result = result.replacingOccurrences(of: "&amp;", with: "&")
    }
    return result
}
