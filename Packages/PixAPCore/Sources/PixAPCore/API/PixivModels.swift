import Foundation

// MARK: - Core Pixiv App API Models (`Codable, Sendable`)

public struct PixivImageUrls: Codable, Equatable, Sendable {
    public var squareMedium: String
    public var medium: String
    public var large: String
    public var original: String?

    enum CodingKeys: String, CodingKey {
        case squareMedium = "square_medium"
        case medium
        case large
        case original
    }

    public init(squareMedium: String, medium: String, large: String, original: String? = nil) {
        self.squareMedium = squareMedium
        self.medium = medium
        self.large = large
        self.original = original
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.squareMedium = try c.decodeIfPresent(String.self, forKey: .squareMedium) ?? ""
        self.medium = try c.decodeIfPresent(String.self, forKey: .medium) ?? self.squareMedium
        self.large = try c.decodeIfPresent(String.self, forKey: .large) ?? self.medium
        self.original = try c.decodeIfPresent(String.self, forKey: .original)
    }
}

public struct PixivProfileImageUrls: Codable, Equatable, Sendable {
    public var medium: String

    public init(medium: String) {
        self.medium = medium
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.medium = try c.decodeIfPresent(String.self, forKey: .medium) ?? ""
    }
}

public struct PixivUser: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var account: String
    public var profileImageUrls: PixivProfileImageUrls
    public var comment: String?
    public var isFollowed: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, account, comment
        case profileImageUrls = "profile_image_urls"
        case isFollowed = "is_followed"
    }

    public init(
        id: Int,
        name: String,
        account: String = "",
        profileImageUrls: PixivProfileImageUrls = PixivProfileImageUrls(medium: ""),
        comment: String? = nil,
        isFollowed: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.account = account
        self.profileImageUrls = profileImageUrls
        self.comment = comment
        self.isFollowed = isFollowed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.account = try c.decodeIfPresent(String.self, forKey: .account) ?? ""
        self.profileImageUrls = try c.decodeIfPresent(PixivProfileImageUrls.self, forKey: .profileImageUrls)
            ?? PixivProfileImageUrls(medium: "")
        self.comment = try c.decodeIfPresent(String.self, forKey: .comment)
        self.isFollowed = try c.decodeIfPresent(Bool.self, forKey: .isFollowed)
    }
}

public struct PixivTag: Codable, Equatable, Sendable {
    public var name: String
    public var translatedName: String?

    enum CodingKeys: String, CodingKey {
        case name
        case translatedName = "translated_name"
    }

    public init(name: String, translatedName: String? = nil) {
        self.name = name
        self.translatedName = translatedName
    }
}

public struct PixivMetaSinglePage: Codable, Equatable, Sendable {
    public var originalImageUrl: String?

    enum CodingKeys: String, CodingKey {
        case originalImageUrl = "original_image_url"
    }

    public init(originalImageUrl: String? = nil) {
        self.originalImageUrl = originalImageUrl
    }
}

public struct PixivMetaPage: Codable, Equatable, Sendable {
    public var imageUrls: PixivImageUrls?

    enum CodingKeys: String, CodingKey {
        case imageUrls = "image_urls"
    }

    public init(imageUrls: PixivImageUrls?) {
        self.imageUrls = imageUrls
    }
}

public struct PixivIllustSeriesSummary: Codable, Equatable, Sendable {
    public var id: Int
    public var title: String

    enum CodingKeys: String, CodingKey {
        case id, title
    }

    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = try? c.decodeIfPresent(Int.self, forKey: .id) {
            self.id = intId
        } else if let strId = try? c.decodeIfPresent(String.self, forKey: .id), let intId = Int(strId) {
            self.id = intId
        } else {
            self.id = 0
        }
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
    }
}

public struct PixivIllust: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var type: String
    public var imageUrls: PixivImageUrls
    public var caption: String
    public var restrict: Int
    public var user: PixivUser
    public var tags: [PixivTag]
    public var tools: [String]
    public var createDate: String
    public var pageCount: Int
    public var width: Int
    public var height: Int
    public var sanityLevel: Int
    public var xRestrict: Int
    public var series: PixivIllustSeriesSummary?
    public var metaSinglePage: PixivMetaSinglePage?
    public var metaPages: [PixivMetaPage]
    public var totalView: Int
    public var totalBookmarks: Int
    public var isBookmarked: Bool
    public var visible: Bool
    public var isMuted: Bool
    public var totalComments: Int?
    public var illustAIType: Int

    enum CodingKeys: String, CodingKey {
        case id, title, type, caption, restrict, user, tags, tools, width, height, series, visible
        case imageUrls = "image_urls"
        case createDate = "create_date"
        case pageCount = "page_count"
        case sanityLevel = "sanity_level"
        case xRestrict = "x_restrict"
        case metaSinglePage = "meta_single_page"
        case metaPages = "meta_pages"
        case totalView = "total_view"
        case totalBookmarks = "total_bookmarks"
        case isBookmarked = "is_bookmarked"
        case isMuted = "is_muted"
        case totalComments = "total_comments"
        case illustAIType = "illust_ai_type"
    }

    public init(
        id: Int,
        title: String,
        type: String = "illust",
        imageUrls: PixivImageUrls,
        caption: String = "",
        restrict: Int = 0,
        user: PixivUser,
        tags: [PixivTag] = [],
        tools: [String] = [],
        createDate: String = "",
        pageCount: Int = 1,
        width: Int = 800,
        height: Int = 1000,
        sanityLevel: Int = 2,
        xRestrict: Int = 0,
        series: PixivIllustSeriesSummary? = nil,
        metaSinglePage: PixivMetaSinglePage? = nil,
        metaPages: [PixivMetaPage] = [],
        totalView: Int = 0,
        totalBookmarks: Int = 0,
        isBookmarked: Bool = false,
        visible: Bool = true,
        isMuted: Bool = false,
        totalComments: Int? = nil,
        illustAIType: Int = 1
    ) {
        self.id = id
        self.title = title
        self.type = type
        self.imageUrls = imageUrls
        self.caption = caption
        self.restrict = restrict
        self.user = user
        self.tags = tags
        self.tools = tools
        self.createDate = createDate
        self.pageCount = pageCount
        self.width = width
        self.height = height
        self.sanityLevel = sanityLevel
        self.xRestrict = xRestrict
        self.series = series
        self.metaSinglePage = metaSinglePage
        self.metaPages = metaPages
        self.totalView = totalView
        self.totalBookmarks = totalBookmarks
        self.isBookmarked = isBookmarked
        self.visible = visible
        self.isMuted = isMuted
        self.totalComments = totalComments
        self.illustAIType = illustAIType
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(Int.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.type = try c.decodeIfPresent(String.self, forKey: .type) ?? "illust"
        self.imageUrls = try c.decodeIfPresent(PixivImageUrls.self, forKey: .imageUrls)
            ?? PixivImageUrls(squareMedium: "", medium: "", large: "")
        self.caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        self.restrict = try c.decodeIfPresent(Int.self, forKey: .restrict) ?? 0
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
        self.tags = (try? c.decodeIfPresent(LossyDecodableArray<PixivTag>.self, forKey: .tags))?.elements ?? []
        self.tools = (try? c.decodeIfPresent(LossyDecodableArray<String>.self, forKey: .tools))?.elements ?? []
        self.createDate = try c.decodeIfPresent(String.self, forKey: .createDate) ?? ""
        self.pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1
        self.width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 800
        self.height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 1000
        self.sanityLevel = try c.decodeIfPresent(Int.self, forKey: .sanityLevel) ?? 2
        self.xRestrict = try c.decodeIfPresent(Int.self, forKey: .xRestrict) ?? 0
        self.series = try? c.decodeIfPresent(PixivIllustSeriesSummary.self, forKey: .series)
        self.metaSinglePage = try? c.decodeIfPresent(PixivMetaSinglePage.self, forKey: .metaSinglePage)
        self.metaPages = (try? c.decodeIfPresent(LossyDecodableArray<PixivMetaPage>.self, forKey: .metaPages))?.elements ?? []
        self.totalView = try c.decodeIfPresent(Int.self, forKey: .totalView) ?? 0
        self.totalBookmarks = try c.decodeIfPresent(Int.self, forKey: .totalBookmarks) ?? 0
        self.isBookmarked = try c.decodeIfPresent(Bool.self, forKey: .isBookmarked) ?? false
        self.visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.totalComments = try c.decodeIfPresent(Int.self, forKey: .totalComments)
        self.illustAIType = try c.decodeIfPresent(Int.self, forKey: .illustAIType) ?? 1
    }

    // MARK: - Domain Helpers (1:1 parity with `lib/exts.dart` & `lib/models/illust.dart`)

    private static let spoilerTagKeywords: [String] = [
        "ネタバレ", "spoiler", "剧透", "劇透", "スポイラー", "스포일러", "バレ注意", "ネタバレ注意",
    ]

    private static func normalizedRestrictionTag(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(trimmed.unicodeScalars.count)
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v >= 0xFF01 && v <= 0xFF5E, let ascii = UnicodeScalar(v - 0xFEE0) {
                scalars.append(ascii)
            } else {
                scalars.append(scalar)
            }
        }
        var s = String(scalars).lowercased()
        while s.hasPrefix("#") {
            s.removeFirst()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 用户决策：R-18G 判定按规范化前缀优先匹配（兼容 R-18G1000users入り / r18g500users入り 等派生热度标签），防止滑入 R-18 绕过 R-18G 隐藏规则。
    public var isR18G: Bool {
        xRestrict >= 2 || tags.contains { tag in
            let norm = Self.normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18g") || norm.hasPrefix("r18g")
        }
    }

    public var isR18Only: Bool {
        !isR18G && (xRestrict == 1 || tags.contains { tag in
            let norm = Self.normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18") || norm.hasPrefix("r18")
        })
    }

    public var isNsfw: Bool {
        isR18Only || isR18G
    }

    public var isSpoiler: Bool {
        tags.contains { tag in
            let name = tag.name.lowercased()
            let tr = tag.translatedName?.lowercased() ?? ""
            return Self.spoilerTagKeywords.contains { kw in
                name.contains(kw) || tr.contains(kw)
            }
        }
    }

    public var isAI: Bool {
        PixivAIDetector.isAI(officialAIType: illustAIType, tags: tags, tools: tools)
    }
    public var isUgoira: Bool { type == "ugoira" }
    public var isManga: Bool { type == "manga" }

    /// Evaluates the 4-dimension content filter rules (`R-18`, `R-18G`, `Spoiler`, `AI`).
    /// Returns `.hide` to exclude from feeds, `.replace` to hide media with placeholder,
    /// `.mask` to render starry blur overlay, or `.show` to display normally.
    public func evaluateContentFilter(
        r18Rule: ContentFilterRule,
        r18gRule: ContentFilterRule,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        allowAI: Bool = false
    ) -> ContentFilterDecision {
        // 1) `.only` constraints: if any active dimension is set to `.only`, the artwork must match at least one `.only` category.
        var hasOnlyConstraint = false
        var matchesOnlyConstraint = false
        if r18Rule == .only {
            hasOnlyConstraint = true
            if isR18Only { matchesOnlyConstraint = true }
        }
        if r18gRule == .only {
            hasOnlyConstraint = true
            if isR18G { matchesOnlyConstraint = true }
        }
        if spoilerRule == .only {
            hasOnlyConstraint = true
            if isSpoiler { matchesOnlyConstraint = true }
        }
        if !allowAI && aiRule == .only {
            hasOnlyConstraint = true
            if isAI { matchesOnlyConstraint = true }
        }
        if hasOnlyConstraint && !matchesOnlyConstraint {
            return .hide
        }

        // 2) Apply per-category hide/replace/mask rules (most restrictive wins: hide > replace > mask > show)
        var decision: ContentFilterDecision = .show
        func escalate(_ rule: ContentFilterRule) {
            switch rule {
            case .hide:
                decision = .hide
            case .replace:
                if decision != .hide { decision = .replace }
            case .mask:
                if decision == .show { decision = .mask }
            case .show, .only:
                break
            }
        }
        if isR18G { escalate(r18gRule) }
        if isR18Only { escalate(r18Rule) }
        if isSpoiler { escalate(spoilerRule) }
        if isAI && !allowAI { escalate(aiRule) }
        return decision
    }

    public var shortCreateDate: String {
        createDate.count >= 10 ? String(createDate.prefix(10)) : createDate
    }

    public func originalImageURL(at pageIndex: Int) -> String? {
        if metaPages.indices.contains(pageIndex),
           let orig = metaPages[pageIndex].imageUrls?.original, !orig.isEmpty {
            return orig
        }
        if pageIndex == 0, let single = metaSinglePage?.originalImageUrl, !single.isEmpty {
            return single
        }
        return nil
    }

    public func feedPreviewURL(quality: Int) -> String {
        switch quality {
        case 1: return imageUrls.large
        case 2: return originalImageURL(at: 0) ?? imageUrls.large
        default: return imageUrls.medium
        }
    }

    /// Exact parity with `IllustsExtension.cardPreviewUrl`: ultra-tall (>3:1) uses `squareMedium`.
    public func cardPreviewURL(feedPreviewQuality: Int) -> String {
        if width > 0 && height > width * 3 {
            return imageUrls.squareMedium
        }
        return feedPreviewURL(quality: feedPreviewQuality)
    }

    public func detailURL(pageIndex: Int, quality: Int) -> String {
        if metaPages.indices.contains(pageIndex), let urls = metaPages[pageIndex].imageUrls {
            switch quality {
            case 0: return urls.medium
            case 1: return urls.large
            case 2: return urls.original ?? urls.large
            default: return urls.medium
            }
        }
        switch quality {
        case 0: return imageUrls.medium
        case 1: return imageUrls.large
        case 2: return originalImageURL(at: 0) ?? imageUrls.large
        default: return imageUrls.medium
        }
    }

    public func lowerTierDetailURL(pageIndex: Int, selectedQuality: Int) -> String? {
        guard selectedQuality > 0 else { return nil }
        if metaPages.indices.contains(pageIndex), let urls = metaPages[pageIndex].imageUrls {
            return selectedQuality >= 2 ? urls.large : urls.medium
        }
        return selectedQuality >= 2 ? imageUrls.large : imageUrls.medium
    }

    public func pageCountNormalized() -> Int {
        max(1, metaPages.isEmpty ? pageCount : metaPages.count)
    }

    public func isHiddenByMute(store: MuteStore, banAIEnabled: Bool, allowAI: Bool = false, accountEmail: String? = nil) -> Bool {
        _ = accountEmail
        return store.isMuted(
            illustId: id,
            userId: user.id,
            tags: tags.map { ($0.name, $0.translatedName) },
            isAI: isAI,
            banAIEnabled: banAIEnabled && !allowAI
        )
    }
}

// MARK: - User Detail, Previews, Comments, Spotlights, Trends, Watchlist, Series, Ugoira

public struct PixivUserProfile: Codable, Equatable, Sendable {
    public var webpage: String?
    public var region: String?
    public var totalFollowUsers: Int
    public var totalIllusts: Int
    public var totalManga: Int
    public var totalNovels: Int
    public var totalIllustBookmarksPublic: Int
    public var backgroundImageUrl: String?
    public var twitterAccount: String?
    public var twitterUrl: String?
    public var isPremium: Bool

    enum CodingKeys: String, CodingKey {
        case webpage, region
        case totalFollowUsers = "total_follow_users"
        case totalIllusts = "total_illusts"
        case totalManga = "total_manga"
        case totalNovels = "total_novels"
        case totalIllustBookmarksPublic = "total_illust_bookmarks_public"
        case backgroundImageUrl = "background_image_url"
        case twitterAccount = "twitter_account"
        case twitterUrl = "twitter_url"
        case isPremium = "is_premium"
    }

    public init(
        webpage: String? = nil,
        region: String? = nil,
        totalFollowUsers: Int = 0,
        totalIllusts: Int = 0,
        totalManga: Int = 0,
        totalNovels: Int = 0,
        totalIllustBookmarksPublic: Int = 0,
        backgroundImageUrl: String? = nil,
        twitterAccount: String? = nil,
        twitterUrl: String? = nil,
        isPremium: Bool = false
    ) {
        self.webpage = webpage
        self.region = region
        self.totalFollowUsers = totalFollowUsers
        self.totalIllusts = totalIllusts
        self.totalManga = totalManga
        self.totalNovels = totalNovels
        self.totalIllustBookmarksPublic = totalIllustBookmarksPublic
        self.backgroundImageUrl = backgroundImageUrl
        self.twitterAccount = twitterAccount
        self.twitterUrl = twitterUrl
        self.isPremium = isPremium
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.webpage = try c.decodeIfPresent(String.self, forKey: .webpage)
        self.region = try c.decodeIfPresent(String.self, forKey: .region)
        self.totalFollowUsers = try c.decodeIfPresent(Int.self, forKey: .totalFollowUsers) ?? 0
        self.totalIllusts = try c.decodeIfPresent(Int.self, forKey: .totalIllusts) ?? 0
        self.totalManga = try c.decodeIfPresent(Int.self, forKey: .totalManga) ?? 0
        self.totalNovels = try c.decodeIfPresent(Int.self, forKey: .totalNovels) ?? 0
        self.totalIllustBookmarksPublic = try c.decodeIfPresent(Int.self, forKey: .totalIllustBookmarksPublic) ?? 0
        self.backgroundImageUrl = try c.decodeIfPresent(String.self, forKey: .backgroundImageUrl)
        self.twitterAccount = try c.decodeIfPresent(String.self, forKey: .twitterAccount)
        self.twitterUrl = try c.decodeIfPresent(String.self, forKey: .twitterUrl)
        self.isPremium = try c.decodeIfPresent(Bool.self, forKey: .isPremium) ?? false
    }
}

public struct PixivUserDetailResponse: Codable, Equatable, Sendable {
    public var user: PixivUser
    public var profile: PixivUserProfile

    public init(user: PixivUser, profile: PixivUserProfile) {
        self.user = user
        self.profile = profile
    }
}

public struct PixivUserPreview: Codable, Equatable, Sendable {
    public var user: PixivUser
    public var illusts: [PixivIllust]
    public var isMuted: Bool

    enum CodingKeys: String, CodingKey {
        case user, illusts
        case isMuted = "is_muted"
    }

    public init(user: PixivUser, illusts: [PixivIllust], isMuted: Bool = false) {
        self.user = user
        self.illusts = illusts
        self.isMuted = isMuted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.user = try c.decode(PixivUser.self, forKey: .user)
        self.illusts = (try? c.decodeIfPresent(LossyDecodableArray<PixivIllust>.self, forKey: .illusts))?.elements ?? []
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
    }
}

public struct PixivCommentStamp: Codable, Equatable, Sendable {
    public var stampId: Int?
    public var stampUrl: String?

    enum CodingKeys: String, CodingKey {
        case stampId = "stamp_id"
        case stampUrl = "stamp_url"
    }
}

public struct PixivComment: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var comment: String
    public var date: String
    public var user: PixivUser
    public var hasReplies: Bool
    public var stamp: PixivCommentStamp?

    enum CodingKeys: String, CodingKey {
        case id, comment, date, user, stamp
        case hasReplies = "has_replies"
    }

    public init(
        id: Int,
        comment: String,
        date: String,
        user: PixivUser,
        hasReplies: Bool = false,
        stamp: PixivCommentStamp? = nil
    ) {
        self.id = id
        self.comment = comment
        self.date = date
        self.user = user
        self.hasReplies = hasReplies
        self.stamp = stamp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(Int.self, forKey: .id)
        self.comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
        self.date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
        self.hasReplies = try c.decodeIfPresent(Bool.self, forKey: .hasReplies) ?? false
        self.stamp = try c.decodeIfPresent(PixivCommentStamp.self, forKey: .stamp)
    }

    public var shortDate: String {
        date.count >= 10 ? String(date.prefix(10)) : date
    }
}

public struct PixivSpotlightArticle: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var pureTitle: String?
    public var thumbnail: String
    public var articleUrl: String
    public var publishDate: String
    public var category: String?
    public var subcategoryLabel: String?

    enum CodingKeys: String, CodingKey {
        case id, title, thumbnail, category
        case pureTitle = "pure_title"
        case articleUrl = "article_url"
        case publishDate = "publish_date"
        case subcategoryLabel = "subcategory_label"
    }

    public init(
        id: Int,
        title: String,
        pureTitle: String? = nil,
        thumbnail: String,
        articleUrl: String,
        publishDate: String,
        category: String? = nil,
        subcategoryLabel: String? = nil
    ) {
        self.id = id
        self.title = title
        self.pureTitle = pureTitle
        self.thumbnail = thumbnail
        self.articleUrl = articleUrl
        self.publishDate = publishDate
        self.category = category
        self.subcategoryLabel = subcategoryLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(Int.self, forKey: .id)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.pureTitle = try? c.decodeIfPresent(String.self, forKey: .pureTitle)
        self.thumbnail = (try? c.decodeIfPresent(String.self, forKey: .thumbnail)) ?? ""
        self.articleUrl = (try? c.decodeIfPresent(String.self, forKey: .articleUrl)) ?? ""
        self.publishDate = (try? c.decodeIfPresent(String.self, forKey: .publishDate)) ?? ""
        self.category = try? c.decodeIfPresent(String.self, forKey: .category)
        self.subcategoryLabel = try? c.decodeIfPresent(String.self, forKey: .subcategoryLabel)
    }

    public var shortPublishDate: String {
        publishDate.count >= 10 ? String(publishDate.prefix(10)) : publishDate
    }
}

public struct PixivTrendTag: Codable, Equatable, Sendable {
    public var tag: String
    public var translatedName: String?
    public var illust: PixivIllust?

    enum CodingKeys: String, CodingKey {
        case tag, illust
        case translatedName = "translated_name"
    }

    public init(tag: String, translatedName: String? = nil, illust: PixivIllust? = nil) {
        self.tag = tag
        self.translatedName = translatedName
        self.illust = illust
    }
}

public struct PixivBookmarkTag: Codable, Equatable, Sendable {
    public var name: String
    public var count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct PixivWatchlistMangaSeries: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var url: String?
    public var maskText: String?
    public var publishedContentCount: Int
    public var lastPublishedContentTimestamp: String
    public var latestContentId: Int
    public var user: PixivUser

    enum CodingKeys: String, CodingKey {
        case id, title, url, user
        case maskText = "mask_text"
        case publishedContentCount = "published_content_count"
        case lastPublishedContentTimestamp = "last_published_content_timestamp"
        case latestContentId = "latest_content_id"
    }

    public init(
        id: Int,
        title: String,
        url: String? = nil,
        maskText: String? = nil,
        publishedContentCount: Int = 0,
        lastPublishedContentTimestamp: String = "",
        latestContentId: Int = 0,
        user: PixivUser
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.maskText = maskText
        self.publishedContentCount = publishedContentCount
        self.lastPublishedContentTimestamp = lastPublishedContentTimestamp
        self.latestContentId = latestContentId
        self.user = user
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(Int.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.url = try c.decodeIfPresent(String.self, forKey: .url)
        self.maskText = try c.decodeIfPresent(String.self, forKey: .maskText)
        self.publishedContentCount = try c.decodeIfPresent(Int.self, forKey: .publishedContentCount) ?? 0
        self.lastPublishedContentTimestamp = try c.decodeIfPresent(String.self, forKey: .lastPublishedContentTimestamp) ?? ""
        self.latestContentId = try c.decodeIfPresent(Int.self, forKey: .latestContentId) ?? 0
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
    }
}

public struct PixivIllustSeriesDetail: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var caption: String
    public var watchlistAdded: Bool
    public var user: PixivUser

    enum CodingKeys: String, CodingKey {
        case id, title, caption, user
        case watchlistAdded = "watchlist_added"
    }

    public init(id: Int, title: String, caption: String = "", watchlistAdded: Bool = false, user: PixivUser) {
        self.id = id
        self.title = title
        self.caption = caption
        self.watchlistAdded = watchlistAdded
        self.user = user
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        self.watchlistAdded = try c.decodeIfPresent(Bool.self, forKey: .watchlistAdded) ?? false
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
    }
}

public struct PixivUgoiraFrame: Codable, Equatable, Sendable {
    public var file: String
    public var delay: Int

    public init(file: String, delay: Int) {
        self.file = file
        self.delay = delay
    }
}

public struct PixivUgoiraZipUrls: Codable, Equatable, Sendable {
    public var medium: String

    public init(medium: String) {
        self.medium = medium
    }
}

public struct PixivUgoiraMetadata: Codable, Equatable, Sendable {
    public var zipUrls: PixivUgoiraZipUrls
    public var frames: [PixivUgoiraFrame]

    enum CodingKeys: String, CodingKey {
        case zipUrls = "zip_urls"
        case frames
    }

    public init(zipUrls: PixivUgoiraZipUrls, frames: [PixivUgoiraFrame]) {
        self.zipUrls = zipUrls
        self.frames = frames
    }
}

// MARK: - API Response Envelopes

public struct PixivIllustsResponse: Codable, Sendable {
    public var illusts: [PixivIllust]
    public var nextUrl: String?
    public var rankingIllusts: [PixivIllust]?

    enum CodingKeys: String, CodingKey {
        case illusts
        case nextUrl = "next_url"
        case rankingIllusts = "ranking_illusts"
    }

    public init(illusts: [PixivIllust], nextUrl: String? = nil, rankingIllusts: [PixivIllust]? = nil) {
        self.illusts = illusts
        self.nextUrl = nextUrl
        self.rankingIllusts = rankingIllusts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.illusts = (try? c.decodeIfPresent(LossyDecodableArray<PixivIllust>.self, forKey: .illusts))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
        self.rankingIllusts = (try? c.decodeIfPresent(LossyDecodableArray<PixivIllust>.self, forKey: .rankingIllusts))?.elements
    }
}

public struct PixivIllustDetailResponse: Codable, Sendable {
    public var illust: PixivIllust
}

public struct PixivUserPreviewsResponse: Codable, Sendable {
    public var userPreviews: [PixivUserPreview]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case userPreviews = "user_previews"
        case nextUrl = "next_url"
    }

    public init(userPreviews: [PixivUserPreview], nextUrl: String? = nil) {
        self.userPreviews = userPreviews
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userPreviews = (try? c.decodeIfPresent(LossyDecodableArray<PixivUserPreview>.self, forKey: .userPreviews))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivCommentsResponse: Codable, Sendable {
    public var comments: [PixivComment]
    public var nextUrl: String?
    public var totalComments: Int?

    enum CodingKeys: String, CodingKey {
        case comments
        case nextUrl = "next_url"
        case totalComments = "total_comments"
    }

    public init(comments: [PixivComment], nextUrl: String? = nil, totalComments: Int? = nil) {
        self.comments = comments
        self.nextUrl = nextUrl
        self.totalComments = totalComments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.comments = (try? c.decodeIfPresent(LossyDecodableArray<PixivComment>.self, forKey: .comments))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
        self.totalComments = try c.decodeIfPresent(Int.self, forKey: .totalComments)
    }
}

public struct PixivSpotlightResponse: Codable, Sendable {
    public var spotlightArticles: [PixivSpotlightArticle]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case spotlightArticles = "spotlight_articles"
        case nextUrl = "next_url"
    }

    public init(spotlightArticles: [PixivSpotlightArticle], nextUrl: String? = nil) {
        self.spotlightArticles = spotlightArticles
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.spotlightArticles = (try? c.decodeIfPresent(LossyDecodableArray<PixivSpotlightArticle>.self, forKey: .spotlightArticles))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivTrendTagsResponse: Codable, Sendable {
    public var trendTags: [PixivTrendTag]

    enum CodingKeys: String, CodingKey {
        case trendTags = "trend_tags"
    }

    public init(trendTags: [PixivTrendTag]) {
        self.trendTags = trendTags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.trendTags = (try? c.decodeIfPresent(LossyDecodableArray<PixivTrendTag>.self, forKey: .trendTags))?.elements ?? []
    }
}

public struct PixivAutocompleteResponse: Codable, Sendable {
    public var tags: [PixivTag]

    enum CodingKeys: String, CodingKey {
        case tags
    }

    public init(tags: [PixivTag]) {
        self.tags = tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.tags = (try? c.decodeIfPresent(LossyDecodableArray<PixivTag>.self, forKey: .tags))?.elements ?? []
    }
}

public struct PixivBookmarkTagsResponse: Codable, Sendable {
    public var bookmarkTags: [PixivBookmarkTag]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case bookmarkTags = "bookmark_tags"
        case nextUrl = "next_url"
    }

    public init(bookmarkTags: [PixivBookmarkTag], nextUrl: String? = nil) {
        self.bookmarkTags = bookmarkTags
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bookmarkTags = (try? c.decodeIfPresent(LossyDecodableArray<PixivBookmarkTag>.self, forKey: .bookmarkTags))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivWatchlistMangaResponse: Codable, Sendable {
    public var series: [PixivWatchlistMangaSeries]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case series
        case nextUrl = "next_url"
    }

    public init(series: [PixivWatchlistMangaSeries], nextUrl: String? = nil) {
        self.series = series
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.series = (try? c.decodeIfPresent(LossyDecodableArray<PixivWatchlistMangaSeries>.self, forKey: .series))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivIllustSeriesResponse: Codable, Sendable {
    public var illustSeriesDetail: PixivIllustSeriesDetail
    public var illusts: [PixivIllust]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case illustSeriesDetail = "illust_series_detail"
        case illusts
        case nextUrl = "next_url"
    }

    public init(illustSeriesDetail: PixivIllustSeriesDetail, illusts: [PixivIllust], nextUrl: String? = nil) {
        self.illustSeriesDetail = illustSeriesDetail
        self.illusts = illusts
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.illustSeriesDetail = try c.decode(PixivIllustSeriesDetail.self, forKey: .illustSeriesDetail)
        self.illusts = (try? c.decodeIfPresent(LossyDecodableArray<PixivIllust>.self, forKey: .illusts))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivUgoiraMetadataResponse: Codable, Sendable {
    public var ugoiraMetadata: PixivUgoiraMetadata

    enum CodingKeys: String, CodingKey {
        case ugoiraMetadata = "ugoira_metadata"
    }
}

// MARK: - Bookmark Detail (Tag Editor), Official Mute List, Novel Markers & Comment Stamps

public struct PixivBookmarkDetailTag: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var isRegistered: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case isRegistered = "is_registered"
    }

    public init(name: String, isRegistered: Bool) {
        self.name = name
        self.isRegistered = isRegistered
    }
}

public struct PixivBookmarkDetail: Codable, Equatable, Sendable {
    public var isBookmarked: Bool
    public var tags: [PixivBookmarkDetailTag]
    public var restrict: String

    enum CodingKeys: String, CodingKey {
        case isBookmarked = "is_bookmarked"
        case tags
        case restrict
    }

    public init(isBookmarked: Bool, tags: [PixivBookmarkDetailTag], restrict: String = "public") {
        self.isBookmarked = isBookmarked
        self.tags = tags
        self.restrict = restrict
    }
}

public struct PixivBookmarkDetailResponse: Codable, Sendable {
    public var bookmarkDetail: PixivBookmarkDetail

    enum CodingKeys: String, CodingKey {
        case bookmarkDetail = "bookmark_detail"
    }

    public init(bookmarkDetail: PixivBookmarkDetail) {
        self.bookmarkDetail = bookmarkDetail
    }
}

public struct PixivMutedTag: Codable, Equatable, Sendable {
    public var name: String

    public init(name: String) {
        self.name = name
    }
}

public struct PixivMutedUser: Codable, Equatable, Sendable {
    public var user: PixivUser

    public init(user: PixivUser) {
        self.user = user
    }
}

public struct PixivMuteListResponse: Codable, Equatable, Sendable {
    public var mutedTags: [PixivMutedTag]
    public var mutedUsers: [PixivMutedUser]
    public var mutedTagsCount: Int
    public var mutedUsersCount: Int

    enum CodingKeys: String, CodingKey {
        case mutedTags = "muted_tags"
        case mutedUsers = "muted_users"
        case mutedTagsCount = "muted_tags_count"
        case mutedUsersCount = "muted_users_count"
    }

    public init(
        mutedTags: [PixivMutedTag] = [],
        mutedUsers: [PixivMutedUser] = [],
        mutedTagsCount: Int? = nil,
        mutedUsersCount: Int? = nil
    ) {
        self.mutedTags = mutedTags
        self.mutedUsers = mutedUsers
        self.mutedTagsCount = mutedTagsCount ?? mutedTags.count
        self.mutedUsersCount = mutedUsersCount ?? mutedUsers.count
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mutedTags = (try? c.decodeIfPresent(LossyDecodableArray<PixivMutedTag>.self, forKey: .mutedTags))?.elements ?? []
        self.mutedUsers = (try? c.decodeIfPresent(LossyDecodableArray<PixivMutedUser>.self, forKey: .mutedUsers))?.elements ?? []
        self.mutedTagsCount = try c.decodeIfPresent(Int.self, forKey: .mutedTagsCount) ?? self.mutedTags.count
        self.mutedUsersCount = try c.decodeIfPresent(Int.self, forKey: .mutedUsersCount) ?? self.mutedUsers.count
    }
}

public struct PixivNovelMarkerInfo: Codable, Equatable, Sendable {
    public var page: Int

    public init(page: Int) {
        self.page = page
    }
}

public struct PixivMarkedNovel: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { novel.id }
    public var novel: PixivNovel
    public var novelMarker: PixivNovelMarkerInfo

    enum CodingKeys: String, CodingKey {
        case novel
        case novelMarker = "novel_marker"
    }

    public init(novel: PixivNovel, novelMarker: PixivNovelMarkerInfo) {
        self.novel = novel
        self.novelMarker = novelMarker
    }
}

public struct PixivNovelMarkersResponse: Codable, Sendable {
    public var markedNovels: [PixivMarkedNovel]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case markedNovels = "marked_novels"
        case nextUrl = "next_url"
    }

    public init(markedNovels: [PixivMarkedNovel] = [], nextUrl: String? = nil) {
        self.markedNovels = markedNovels
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.markedNovels = (try? c.decodeIfPresent(LossyDecodableArray<PixivMarkedNovel>.self, forKey: .markedNovels))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

/// Official Pixiv comment stamp definitions (`stamp_id` 301...310, 401...410).
public struct PixivOfficialStamp: Equatable, Sendable, Identifiable {
    public let id: Int
    public let label: String
    public var urlString: String {
        "https://s.pximg.net/common/images/stamp/generated-stamps/\(id)_s.jpg"
    }

    public init(id: Int, label: String) {
        self.id = id
        self.label = label
    }

    public static let catalog: [PixivOfficialStamp] = [
        PixivOfficialStamp(id: 301, label: "👍"),
        PixivOfficialStamp(id: 302, label: "❤️"),
        PixivOfficialStamp(id: 303, label: "✨"),
        PixivOfficialStamp(id: 304, label: "😊"),
        PixivOfficialStamp(id: 305, label: "😭"),
        PixivOfficialStamp(id: 306, label: "😮"),
        PixivOfficialStamp(id: 307, label: "🎉"),
        PixivOfficialStamp(id: 308, label: "🔥"),
        PixivOfficialStamp(id: 309, label: "👏"),
        PixivOfficialStamp(id: 310, label: "🙏"),
        PixivOfficialStamp(id: 401, label: "🌸"),
        PixivOfficialStamp(id: 402, label: "⭐"),
        PixivOfficialStamp(id: 403, label: "💕"),
        PixivOfficialStamp(id: 404, label: "😆"),
        PixivOfficialStamp(id: 405, label: "😳"),
        PixivOfficialStamp(id: 406, label: "😍"),
        PixivOfficialStamp(id: 407, label: "🎵"),
        PixivOfficialStamp(id: 408, label: "🌟"),
        PixivOfficialStamp(id: 409, label: "💫"),
        PixivOfficialStamp(id: 410, label: "🙌"),
    ]
}

// MARK: - Universal Pixiv & Pixivision Link Parser

public enum PixivLinkTarget: Equatable, Sendable {
    case artwork(id: Int)
    case user(id: Int)
    case novel(id: Int, rawURL: String)
    case novelSeries(id: Int, rawURL: String)
    case illustSeries(userId: Int, seriesId: Int)
    case spotlight(articleId: Int, rawURL: String)
    case tag(name: String)
}

public enum PixivLinkParser {
    private static let trailingTrimChars = CharacterSet(charactersIn: ".,;}。，、》〉】」』\"'")

    private static let schemeRegex = try? NSRegularExpression(
        pattern: #"(?:(?:pixap|pixiv|pixez)://[^\s<>\"'」】）]+|https?://(?:(?:[a-z0-9-]+\.)?(?:pixiv\.net|pixivision\.net|pixiv\.me)|i\.pximg\.net)(?:[/?#][^\s<>\"'」】）]*)?)"#,
        options: [.caseInsensitive]
    )
    private static let bareRegex = try? NSRegularExpression(
        pattern: #"(?<![a-z0-9@./-])(?:(?:(?:www|touch|m)\.)?(?:pixiv\.net|pixivision\.net|pixiv\.me)|i\.pximg\.net)/[^\s<>\"'」】）]+"#,
        options: [.caseInsensitive]
    )
    private static let pixivisionArticleRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?a/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )
    private static let pximgArtworkRegex = try? NSRegularExpression(
        pattern: #"/(\d+)_(?:p\d+|ugoira\d*(?:x\d+)?)(?:[._]|$)"#,
        options: [.caseInsensitive]
    )
    private static let illustSeriesRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?users?/(\d+)/series/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )
    private static let novelSeriesRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?novel/series/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )
    private static let novelPathRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:novels|n)/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )
    private static let artworkPathRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:artworks|i)/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )
    private static let userPathRegex = try? NSRegularExpression(
        pattern: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:users|u)/(\d+)(?:/|$)"#,
        options: [.caseInsensitive]
    )

    /// Extracts the first Pixiv / Pixivision / `i.pximg.net` / `pixap://` / `pixiv://` / `pixez://` URL candidate from raw input
    /// (including share-sheet text such as `"作品名 | 画师 #pixiv https://www.pixiv.net/artworks/123456"`).
    public static func extractCandidateURLString(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let ns = trimmed as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        // 1) Explicit scheme URLs (`https://...pixiv.net...`, `https://i.pximg.net/...`, `pixap://...`, `pixiv://...`, `pixez://...`)
        if let match = firstRange(in: trimmed, range: fullRange, regex: Self.schemeRegex) {
            return cleanExtractedURL(ns.substring(with: match), addHTTPSIfMissing: false)
        }

        // 2) Scheme-less Pixiv / Pixivision / i.pximg.net URLs (`pixiv.net/artworks/123`, `www.pixivision.net/zh/a/123`)
        if let match = firstRange(in: trimmed, range: fullRange, regex: Self.bareRegex) {
            return cleanExtractedURL(ns.substring(with: match), addHTTPSIfMissing: true)
        }

        return nil
    }

    /// Parses any supported Pixiv / Pixivision / `i.pximg.net` URL (or share text containing one) into a typed `PixivLinkTarget`.
    /// Returns `nil` for plain keywords, numeric IDs without a URL, non-Pixiv domains, and OAuth callbacks.
    public static func parse(_ input: String) -> PixivLinkTarget? {
        guard let candidate = extractCandidateURLString(from: input),
              let url = safeURL(from: candidate) else {
            return nil
        }
        return parse(url: url, rawURLOverride: candidate)
    }

    /// Parses a `URL` directly into a typed `PixivLinkTarget`.
    public static func parse(url: URL) -> PixivLinkTarget? {
        parse(url: url, rawURLOverride: url.absoluteString)
    }

    private static func parse(url: URL, rawURLOverride: String) -> PixivLinkTarget? {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let path = url.path
        let lowerPath = path.lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []

        func queryInt(_ name: String) -> Int? {
            guard let raw = queryItems.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value,
                  let val = Int(raw), val > 0 else { return nil }
            return val
        }

        // 1) Custom URL schemes: `pixap://...` / `pixiv://...` / `pixez://...`
        let isCustomWebHost: Bool
        if scheme == "pixap" || scheme == "pixiv" || scheme == "pixez" {
            // Leave OAuth PKCE callback (`pixiv://account/login?code=...`) untouched.
            if host == "account" { return nil }

            let segments = path.split(separator: "/").map(String.init)
            switch host {
            case "illusts", "artworks":
                if let id = segments.first.flatMap(Int.init) ?? queryInt("id"), id > 0 {
                    return .artwork(id: id)
                }
            case "users":
                if let id = segments.first.flatMap(Int.init) ?? queryInt("id"), id > 0 {
                    return .user(id: id)
                }
            case "novels":
                if let id = segments.first.flatMap(Int.init) ?? queryInt("id"), id > 0 {
                    return .novel(id: id, rawURL: rawURLOverride)
                }
            case "novel":
                if segments.count >= 2,
                   segments[0].caseInsensitiveCompare("series") == .orderedSame,
                   let id = Int(segments[1]), id > 0 {
                    return .novelSeries(id: id, rawURL: rawURLOverride)
                }
                if let id = segments.first.flatMap(Int.init) ?? queryInt("id"), id > 0 {
                    return .novel(id: id, rawURL: rawURLOverride)
                }
            default:
                break
            }

            // Allow `pixap://pixiv.net/artworks/<id>` (widget), `pixez://...`, `pixiv://...`,
            // `pixap://pixivision.net/...`, and `pixap://i.pximg.net/...` to fall through into web path parsing.
            isCustomWebHost = host == "pixiv.net"
                || host.hasSuffix(".pixiv.net")
                || host == "pixivision.net"
                || host.hasSuffix(".pixivision.net")
                || host == "i.pximg.net"
            if !isCustomWebHost {
                return nil
            }
        } else {
            isCustomWebHost = false
        }

        guard isCustomWebHost || scheme == "http" || scheme == "https" else { return nil }

        let webRawURL: String
        if isCustomWebHost, let sep = rawURLOverride.range(of: "://") {
            webRawURL = "https://" + rawURLOverride[sep.upperBound...]
        } else {
            webRawURL = rawURLOverride
        }

        // 2) Pixivision (`https://www.pixivision.net/<locale>/a/<id>`)
        if host == "pixivision.net" || host.hasSuffix(".pixivision.net") {
            if let articleId = firstIntMatch(in: lowerPath, regex: Self.pixivisionArticleRegex),
               articleId > 0 {
                return .spotlight(articleId: articleId, rawURL: webRawURL)
            }
            return nil
        }

        // 2b) Pixiv image CDN direct link (`https://i.pximg.net/img-original/.../115000000_p0.png`)
        if host == "i.pximg.net" {
            if let illustId = firstIntMatch(in: lowerPath, regex: Self.pximgArtworkRegex),
               illustId > 0 {
                return .artwork(id: illustId)
            }
            return nil
        }

        // 3) Pixiv (`pixiv.net`, `www.pixiv.net`, `touch.pixiv.net`, etc.)
        guard host == "pixiv.net" || host.hasSuffix(".pixiv.net") else { return nil }

        // 3a) Illust / Manga Series: `/user/<uid>/series/<sid>` (check BEFORE `/users/<uid>`)
        if let pair = firstTwoIntMatches(in: lowerPath, regex: Self.illustSeriesRegex),
           pair.0 > 0, pair.1 > 0 {
            return .illustSeries(userId: pair.0, seriesId: pair.1)
        }

        // 3b) Novel Series: `/novel/series/<id>`
        if let seriesId = firstIntMatch(in: lowerPath, regex: Self.novelSeriesRegex),
           seriesId > 0 {
            return .novelSeries(id: seriesId, rawURL: webRawURL)
        }

        // 3c) Novel: `/novel/show.php?id=<id>` or `/novels/<id>` or `/n/<id>`
        if lowerPath.hasSuffix("/novel/show.php"), let novelId = queryInt("id") {
            return .novel(id: novelId, rawURL: webRawURL)
        }
        if let novelId = firstIntMatch(in: lowerPath, regex: Self.novelPathRegex),
           novelId > 0 {
            return .novel(id: novelId, rawURL: webRawURL)
        }

        // 3d) Artwork: `/artworks/<id>`, `/i/<id>`, `/member_illust.php?...&illust_id=<id>`
        if let illustId = firstIntMatch(in: lowerPath, regex: Self.artworkPathRegex),
           illustId > 0 {
            return .artwork(id: illustId)
        }
        if lowerPath.hasSuffix("/member_illust.php"), let illustId = queryInt("illust_id") {
            return .artwork(id: illustId)
        }

        // 3e) User Profile: `/users/<id>(/illustrations|/manga|/novels|/bookmarks)?`, `/u/<id>`, `/member.php?id=<id>`
        if let userId = firstIntMatch(in: lowerPath, regex: Self.userPathRegex),
           userId > 0 {
            return .user(id: userId)
        }
        if lowerPath.hasSuffix("/member.php") || lowerPath.hasSuffix("/member_illust.php"),
           let userId = queryInt("id") {
            return .user(id: userId)
        }

        // 3f) Tag: `/tags/<tag>(/artworks|/illustrations|/manga|/novels)?`
        let encodedPath = comps?.percentEncodedPath ?? path
        let rawSegments = encodedPath.split(separator: "/").map(String.init)
        if let tagsIdx = rawSegments.firstIndex(where: { $0.caseInsensitiveCompare("tags") == .orderedSame }),
           rawSegments.indices.contains(tagsIdx + 1) {
            let rawTag = rawSegments[tagsIdx + 1]
            let decoded = (rawTag.removingPercentEncoding ?? rawTag)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty {
                return .tag(name: decoded)
            }
        }

        return nil
    }

    private static func cleanExtractedURL(_ raw: String, addHTTPSIfMissing: Bool) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = cleaned.unicodeScalars.last {
            if trailingTrimChars.contains(last) {
                cleaned.unicodeScalars.removeLast()
            } else if last == ")" {
                let openCount = cleaned.unicodeScalars.filter { $0 == "(" }.count
                let closeCount = cleaned.unicodeScalars.filter { $0 == ")" }.count
                if closeCount > openCount {
                    cleaned.unicodeScalars.removeLast()
                } else {
                    break
                }
            } else if last == "]" {
                let openCount = cleaned.unicodeScalars.filter { $0 == "[" }.count
                let closeCount = cleaned.unicodeScalars.filter { $0 == "]" }.count
                if closeCount > openCount {
                    cleaned.unicodeScalars.removeLast()
                } else {
                    break
                }
            } else {
                break
            }
        }
        guard !cleaned.isEmpty else { return nil }
        if addHTTPSIfMissing {
            return "https://\(cleaned)"
        }
        return cleaned
    }

    private static func safeURL(from raw: String) -> URL? {
        if let url = URL(string: raw) { return url }
        var encoded = ""
        encoded.reserveCapacity(raw.utf8.count)
        for scalar in raw.unicodeScalars {
            if scalar.isASCII {
                encoded.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 {
                    encoded += String(format: "%%%02X", byte)
                }
            }
        }
        return URL(string: encoded)
    }

    private static func firstRange(in text: String, range: NSRange, regex: NSRegularExpression?) -> NSRange? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: range) else { return nil }
        return match.range
    }

    private static func firstIntMatch(in text: String, regex: NSRegularExpression?) -> Int? {
        guard let regex else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }

    private static func firstTwoIntMatches(in text: String, regex: NSRegularExpression?) -> (Int, Int)? {
        guard let regex else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 2,
              let first = Int(ns.substring(with: m.range(at: 1))),
              let second = Int(ns.substring(with: m.range(at: 2))) else { return nil }
        return (first, second)
    }
}

// MARK: - Multi-Dimensional AI Work Detector (Official Metadata + Tools + Tags)

/// Classifies whether a Pixiv illust, manga, or novel is AI-generated across three independent signals:
/// 1. Official Pixiv metadata (`illust_ai_type == 2` / `novel_ai_type == 2`)
/// 2. Creation `tools` metadata (e.g. NovelAI, Stable Diffusion, Midjourney, ComfyUI, Flux)
/// 3. Tags and translated tags (exact matches & safe prefixes/suffixes, guarded against anti-AI tags
///    and English/Japanese substrings like `maid`, `rain`, `kawaii`, `isekai`, `PaintTool SAI`, `アイ`).
// 用户决策：AI 作品多维判定结合官方元数据、tools 与低误杀 Tag/译名；短词 ai/nai/lora 仅匹配原始 tag.name（防止日文角色名「アイ」译为 "Ai" 误杀手绘作品），反 AI 标记须为明确短语（防止「AIイラスト無断転載禁止」误放行）。
public enum PixivAIDetector {
    private static let antiAIMarkers: [String] = [
        "ai禁止", "ai学習禁止", "ai学习禁止", "ai學習禁止", "ai使用禁止",
        "ai生成禁止", "生成ai禁止", "ai読み込み禁止", "ai読込禁止",
        "ai利用禁止", "ai取り込み禁止", "ai取込禁止", "aiイラスト禁止",
        "ai画像禁止", "ai素材禁止", "ai編集禁止", "ai加工禁止",
        "aiトレーニング禁止", "ai訓練禁止", "ai训练禁止",
        "禁止ai", "禁止ai学习", "禁止ai學習", "禁止ai训练", "禁止ai訓練", "禁止ai生成", "禁止ai使用",
        "反ai", "抵制ai", "拒绝ai", "拒絕ai",
        "ai不使用", "不使用ai", "ai未使用", "未使用ai",
        "aiお断り", "ai学習お断り", "ai生成お断り", "生成aiお断り",
        "ai反対", "生成ai反対", "ai学習反対",
        "ai拒否", "ai学習拒否", "ai生成拒否",
        "ai不可", "ai学習不可", "ai使用不可", "ai利用不可", "ai生成不可",
        "aiダメ", "ai学習ダメ", "aiだめ", "ai学習だめ",
        "aiではない", "ai生成ではない", "aiイラストではない", "ai絵ではない", "生成aiではない",
        "aiじゃない", "ai生成じゃない", "aiイラストじゃない", "生成aiじゃない",
        "aiなし", "ai無し", "無ai", "无ai",
        "非ai", "非生成ai", "非ai生成", "不是ai",
        "noai", "no_ai", "no-ai", "no ai",
        "notai", "not_ai", "not-ai", "not ai",
        "nonai", "non_ai", "non-ai", "non ai",
        "anti-ai", "anti_ai", "antiai", "anti ai",
        "without ai", "zero ai", "human made", "human-made", "human drawn",
        "手描き", "手绘", "手繪",
    ]

    /// Short ambiguous tokens that are safe as exact original tags (e.g. `#AI`, `#LoRA`),
    /// but must NOT trigger on `translatedName` alone (e.g. character name `アイ` -> `"Ai"`, `ローラ` -> `"Lora"`).
    private static let ambiguousTranslatedExactTags: Set<String> = [
        "ai", "nai", "lora",
    ]

    private static let aiToolExactNames: Set<String> = [
        "ai", "nai", "nai3", "nai4", "sdxl", "sd3", "flux",
    ]

    private static let aiToolSubstrings: [String] = [
        "novelai", "novel ai", "novel_ai", "novel-ai",
        "naidiffusion", "nai diffusion", "nai v3", "nai v4",
        "stablediffusion", "stable diffusion", "stable_diffusion", "stable-diffusion",
        "sd1.5", "sd 1.5", "sdxl", "automatic1111", "a1111", "sd webui", "forge webui", "webui forge",
        "midjourney", "nijijourney", "niji journey", "niji_journey", "niji-journey",
        "dall-e", "dall·e", "dall・e", "dalle",
        "comfyui", "comfy ui", "comfy_ui",
        "pixai", "seaart", "civitai", "tensorart", "tensor.art",
        "waifudiffusion", "waifu diffusion", "waifu_diffusion",
        "animagine", "ponyxl", "pony diffusion", "illustriousxl", "illustrious-xl", "noobai",
        "flux.1", "flux1", "flux dev", "flux schnell", "flux pro", "black forest labs",
        "controlnet", "fooocus", "invokeai", "invoke ai",
        "bing image creator", "copilot designer", "leonardo.ai", "leonardo ai",
        "ideogram", "recraft", "adobe firefly", "firefly",
        "ai生成", "生成ai", "画像生成ai", "aiイラスト",
    ]

    private static let aiExactTags: Set<String> = [
        "ai",
        "ai生成", "aiイラスト", "aiイラスト生成", "ai絵", "ai画", "aiアート", "ai作品",
        "aiグラビア", "ai術師", "ai絵画", "ai绘画", "ai绘图", "ai作画",
        "ai生成作品", "ai生成イラスト", "aiイラスト部", "ai美少女", "ai美女", "ai風景",
        "ai漫画", "aiマンガ", "ai画像", "ai画像生成", "ai生成画像", "ai生成絵", "ai生成画", "ai生成アート",
        "ai小説", "ai小说", "ai文章", "ai執筆", "ai生成小説", "ai生成小说",
        "ai_generated", "ai-generated", "aigenerated", "ai generated",
        "ai_generated_work", "ai-generated work", "ai generated work", "ai-generated artwork",
        "ai art", "ai_art", "ai-art", "aiart",
        "ai illustration", "ai_illustration", "ai-illustration", "aiillustration",
        "ai image", "ai_image", "ai-image",
        "ai drawing", "ai_drawing", "ai-drawing",
        "ai painting", "ai_painting", "ai-painting",
        "ai anime", "ai_anime", "ai-anime",
        "ai girl", "ai_girl", "ai-girl",
        "ai assisted", "ai_assisted", "ai-assisted",
        "ai novel", "ai_novel", "ai-novel", "ainovel",
        "ai writing", "ai_writing", "ai-writing",
        "generated by ai", "made with ai",
        "novelai", "novelaidiffusion", "novel ai", "novel_ai", "novel-ai",
        "stablediffusion", "stable diffusion", "stable_diffusion", "stable-diffusion",
        "sdxl", "sd1.5", "sd3",
        "midjourney", "nijijourney", "niji journey", "niji_journey", "niji-journey",
        "dall-e", "dalle", "dall·e", "dall・e", "dall e", "dall-e 2", "dall-e 3", "dalle3",
        "comfyui", "comfy ui", "comfy_ui",
        "pixai", "pixai.art",
        "seaart", "seaart.ai",
        "civitai", "tensorart", "tensor.art",
        "waifudiffusion", "waifu diffusion", "waifu_diffusion",
        "anythingv3", "anythingv4", "anythingv5", "anything v3", "anything v4", "anything v5",
        "nai", "nai3", "nai4", "naiv3", "naiv4", "naidiffusion", "nai diffusion", "nai_diffusion",
        "animagine", "animaginexl", "animagine xl", "animagine_xl",
        "ponyxl", "pony xl", "pony_xl", "ponydiffusion", "pony diffusion",
        "illustriousxl", "illustrious xl", "illustrious-xl", "illustrious_xl",
        "noobai", "noobai-xl",
        "flux.1", "flux1", "flux dev", "flux ai", "flux_ai", "flux-ai",
        "img2img", "txt2img", "controlnet", "lora",
        "生成ai", "画像生成ai", "文章生成ai", "自動生成ai",
        "chatgpt小説", "chatgpt小说",
        "bing image creator", "bingimagecreator", "adobe firefly",
        "leonardo.ai", "leonardoai", "ideogram", "fooocus", "automatic1111", "a1111",
    ]

    private static let aiTagPrefixes: [String] = [
        "ai生成", "aiイラスト", "ai画像", "ai絵", "ai絵画", "ai绘画", "ai绘图", "ai作画",
        "aiアート", "ai作品", "aiグラビア", "ai術師",
        "ai小説", "ai小说", "ai文章", "ai執筆",
        "ai-generated", "ai_generated", "ai generated", "aigenerated",
        "aiart", "ai_art", "ai-art", "ai art",
        "ai_illustration", "ai-illustration", "ai illustration",
        "ai_novel", "ai-novel", "ai novel",
        "生成ai", "画像生成ai", "文章生成ai",
        "novelai", "novel ai", "novel_ai", "novel-ai",
        "naidiffusion", "nai diffusion",
        "stablediffusion", "stable diffusion", "stable_diffusion", "stable-diffusion",
        "midjourney", "nijijourney", "niji journey",
        "dall-e", "dall·e", "dall・e", "dalle",
        "comfyui", "pixai", "seaart", "civitai", "tensorart",
        "waifudiffusion", "waifu diffusion",
        "animagine", "ponyxl", "illustriousxl", "noobai",
        "controlnet", "img2img", "txt2img", "sdxl",
    ]

    private static let aiTagSuffixes: [String] = [
        "aiイラスト", "ai生成", "生成ai", "画像生成ai", "文章生成ai",
        "ai小説", "ai小说", "ai絵画", "ai绘画", "ai绘图",
        "ai生成イラスト", "ai生成作品", "ai生成小説", "ai生成小说",
        "ai-generated", "ai_generated", "ai generated",
        "(ai)", "(ai生成)", "(aiイラスト)", "_ai生成", "-ai生成",
    ]

    private static let aiTagPrefixesByFirstChar: [Character: [String]] = {
        Dictionary(grouping: aiTagPrefixes, by: { $0.first! })
    }()

    private static let aiTagSuffixesByLastChar: [Character: [String]] = {
        Dictionary(grouping: aiTagSuffixes, by: { $0.last! })
    }()

    /// Evaluates official AI flag, creation tools, and tags/translated tags.
    public static func isAI(officialAIType: Int, tags: [PixivTag], tools: [String] = []) -> Bool {
        if officialAIType == 2 {
            return true
        }
        if !tools.isEmpty, tools.contains(where: isAITool(_:)) {
            return true
        }
        for tag in tags {
            let normalizedName = normalize(tag.name)
            if !normalizedName.isEmpty && matchesAIPattern(normalizedName, isTranslated: false) {
                if !containsAntiAIMarker(normalizedName) {
                    return true
                }
                continue
            }
            if let translated = tag.translatedName, !translated.isEmpty {
                let normalizedTranslated = normalize(translated)
                if !normalizedTranslated.isEmpty && matchesAIPattern(normalizedTranslated, isTranslated: true) {
                    if !normalizedName.isEmpty && containsAntiAIMarker(normalizedName) {
                        continue
                    }
                    if !containsAntiAIMarker(normalizedTranslated) {
                        return true
                    }
                }
            }
        }
        return false
    }

    public static func isAITool(_ rawTool: String) -> Bool {
        let norm = normalize(rawTool)
        guard !norm.isEmpty else { return false }
        if aiToolExactNames.contains(norm) || aiToolSubstrings.contains(where: { norm.contains($0) }) {
            return !containsAntiAIMarker(norm)
        }
        return false
    }

    public static func isAITag(_ rawTag: String) -> Bool {
        isAITag(rawTag, isTranslated: false)
    }

    public static func isAITag(_ rawTag: String, isTranslated: Bool) -> Bool {
        let norm = normalize(rawTag)
        guard !norm.isEmpty else { return false }
        guard matchesAIPattern(norm, isTranslated: isTranslated) else { return false }
        return !containsAntiAIMarker(norm)
    }

    private static func matchesAIPattern(_ norm: String, isTranslated: Bool) -> Bool {
        if aiExactTags.contains(norm) {
            if isTranslated && ambiguousTranslatedExactTags.contains(norm) {
                return false
            }
            return true
        }
        if let first = norm.first,
           let prefixes = aiTagPrefixesByFirstChar[first],
           prefixes.contains(where: { norm.hasPrefix($0) }) {
            return true
        }
        if let last = norm.last,
           let suffixes = aiTagSuffixesByLastChar[last],
           suffixes.contains(where: { norm.hasSuffix($0) }) {
            return true
        }
        return false
    }

    private static func containsAntiAIMarker(_ normalized: String) -> Bool {
        antiAIMarkers.contains { normalized.contains($0) }
    }

    /// Converts fullwidth ASCII (`U+FF01...U+FF5E`) and all Unicode whitespace to ASCII,
    /// strips leading `#`, lowercases, and collapses runs of whitespace — while preserving
    /// Japanese Katakana/Hiragana/Kanji untouched.
    internal static func normalize(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        // Fast path: already normalized string (no leading/trailing whitespace, no leading `#`,
        // no uppercase/titlecase scalars that change on lowercasing, no fullwidth ASCII,
        // no non-ASCII whitespace, and no consecutive ASCII spaces).
        var needsSlowPath = false
        var prevWasSpace = false
        var idx = 0
        let scalars = raw.unicodeScalars
        let total = scalars.count
        for scalar in scalars {
            let v = scalar.value
            if v < 0x80 {
                if (idx == 0 && (v == 0x23 || v == 0x20))
                    || (idx == total - 1 && v == 0x20)
                    || (v >= 0x41 && v <= 0x5A) // ASCII A-Z
                    || (v >= 0x09 && v <= 0x0D) // ASCII control whitespace (\t, \n, \v, \f, \r)
                    || (v == 0x20 && prevWasSpace) {
                    needsSlowPath = true
                    break
                }
                prevWasSpace = (v == 0x20)
            } else {
                if (v >= 0xFF01 && v <= 0xFF5E) // Fullwidth ASCII
                    || scalar.properties.isWhitespace // All Unicode whitespace (NBSP, U+2000...U+200A, U+2028/29, U+202F, U+205F, U+3000, etc.)
                    || scalar.properties.changesWhenLowercased {
                    needsSlowPath = true
                    break
                }
                prevWasSpace = false
            }
            idx += 1
        }
        if !needsSlowPath {
            return raw
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var converted = String.UnicodeScalarView()
        converted.reserveCapacity(trimmed.unicodeScalars.count)
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v >= 0xFF01 && v <= 0xFF5E, let ascii = UnicodeScalar(v - 0xFEE0) {
                converted.append(ascii)
            } else if scalar.properties.isWhitespace {
                converted.append(Unicode.Scalar(UInt8(0x20)))
            } else {
                converted.append(scalar)
            }
        }

        var s = String(converted).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("#") {
            s.removeFirst()
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("  ") {
            s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return s
    }
}

// MARK: - Tolerant Lossy Collection Decoding

/// Decodes a JSON array element-by-element, safely discarding `null` or malformed elements
/// (using `AnyJSONDiscard` with strict forward-index progress guard) so a single corrupt item
/// never breaks an entire API response page.
public struct LossyDecodableArray<Element: Decodable>: Decodable {
    public let elements: [Element]

    public init(elements: [Element] = []) {
        self.elements = elements
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var parsed: [Element] = []
        while !container.isAtEnd {
            let indexBefore = container.currentIndex
            if (try? container.decodeNil()) == true {
                if container.currentIndex <= indexBefore { break }
                continue
            }
            if let element = try? container.decode(Element.self) {
                parsed.append(element)
            } else {
                _ = try? container.decode(AnyJSONDiscard.self)
            }
            if container.currentIndex <= indexBefore {
                break
            }
        }
        self.elements = parsed
    }
}

public extension PixivNovelWatchlistItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(Int.self, forKey: .id)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.maskText = try? c.decodeIfPresent(String.self, forKey: .maskText)
        self.publishedContentCount = (try? c.decodeIfPresent(Int.self, forKey: .publishedContentCount)) ?? 0
        self.lastPublishedContentDatetime = (try? c.decodeIfPresent(String.self, forKey: .lastPublishedContentDatetime)) ?? ""
        self.latestContentId = (try? c.decodeIfPresent(Int.self, forKey: .latestContentId)) ?? 0
        self.user = try? c.decodeIfPresent(PixivUser.self, forKey: .user)
    }
}

public extension PixivNovelWatchlistResponse {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.series = (try? c.decodeIfPresent(LossyDecodableArray<PixivNovelWatchlistItem>.self, forKey: .series))?.elements ?? []
        self.nextUrl = try? c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public extension PixivNovelEmbeddedIllustContainer {
    private enum LossyCodingKeys: String, CodingKey {
        case illust
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LossyCodingKeys.self)
        self.illust = try? c.decodeIfPresent(Inner.self, forKey: .illust)
    }
}

public extension PixivNovelUploadedImage {
    private enum LossyCodingKeys: String, CodingKey {
        case novelImageId
        case urls
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LossyCodingKeys.self)
        self.novelImageId = try? c.decodeIfPresent(String.self, forKey: .novelImageId)
        self.urls = (try? c.decodeIfPresent(PixivNovelUploadedImageURLs.self, forKey: .urls)) ?? PixivNovelUploadedImageURLs()
    }
}

private struct AnyJSONDiscard: Decodable {
    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }
        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() { return }
            if (try? single.decode(Bool.self)) != nil { return }
            if (try? single.decode(Int64.self)) != nil { return }
            if (try? single.decode(UInt64.self)) != nil { return }
            if (try? single.decode(Double.self)) != nil { return }
            if (try? single.decode(String.self)) != nil { return }
        }
        if var unkeyed = try? decoder.unkeyedContainer() {
            while !unkeyed.isAtEnd {
                let idxBefore = unkeyed.currentIndex
                if (try? unkeyed.decodeNil()) == true {
                    if unkeyed.currentIndex <= idxBefore { break }
                    continue
                }
                _ = try? unkeyed.decode(AnyJSONDiscard.self)
                if unkeyed.currentIndex <= idxBefore { break }
            }
            return
        }
        if let keyed = try? decoder.container(keyedBy: DynamicKey.self) {
            for key in keyed.allKeys {
                _ = try? keyed.decode(AnyJSONDiscard.self, forKey: key)
            }
            return
        }
    }
}
