import Foundation

// MARK: - Pixiv Novel App API & Webview Models

public struct PixivNovelSeriesRef: Codable, Equatable, Sendable {
    public var id: Int?
    public var title: String?

    public init(id: Int? = nil, title: String? = nil) {
        self.id = id
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try? c.decodeIfPresent(Int.self, forKey: .id)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
    }

    public var hasValidSeries: Bool {
        guard let id, id > 0 else { return false }
        return true
    }
}

public struct PixivNovel: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var caption: String
    public var restrict: Int
    public var xRestrict: Int
    public var isOriginal: Bool
    public var imageUrls: PixivImageUrls
    public var createDate: String
    public var tags: [PixivTag]
    public var pageCount: Int
    public var textLength: Int
    public var user: PixivUser
    public var series: PixivNovelSeriesRef
    public var isBookmarked: Bool
    public var totalBookmarks: Int
    public var totalView: Int
    public var visible: Bool
    public var totalComments: Int
    public var isMuted: Bool
    public var isMypixivOnly: Bool
    public var isXRestricted: Bool
    public var novelAIType: Int

    enum CodingKeys: String, CodingKey {
        case id, title, caption, restrict, tags, user, series, visible
        case xRestrict = "x_restrict"
        case isOriginal = "is_original"
        case imageUrls = "image_urls"
        case createDate = "create_date"
        case pageCount = "page_count"
        case textLength = "text_length"
        case isBookmarked = "is_bookmarked"
        case totalBookmarks = "total_bookmarks"
        case totalView = "total_view"
        case totalComments = "total_comments"
        case isMuted = "is_muted"
        case isMypixivOnly = "is_mypixiv_only"
        case isXRestricted = "is_x_restricted"
        case novelAIType = "novel_ai_type"
    }

    public init(
        id: Int,
        title: String,
        caption: String = "",
        restrict: Int = 0,
        xRestrict: Int = 0,
        isOriginal: Bool = true,
        imageUrls: PixivImageUrls,
        createDate: String = "",
        tags: [PixivTag] = [],
        pageCount: Int = 1,
        textLength: Int = 0,
        user: PixivUser,
        series: PixivNovelSeriesRef = PixivNovelSeriesRef(),
        isBookmarked: Bool = false,
        totalBookmarks: Int = 0,
        totalView: Int = 0,
        visible: Bool = true,
        totalComments: Int = 0,
        isMuted: Bool = false,
        isMypixivOnly: Bool = false,
        isXRestricted: Bool = false,
        novelAIType: Int = 1
    ) {
        self.id = id
        self.title = title
        self.caption = caption
        self.restrict = restrict
        self.xRestrict = xRestrict
        self.isOriginal = isOriginal
        self.imageUrls = imageUrls
        self.createDate = createDate
        self.tags = tags
        self.pageCount = pageCount
        self.textLength = textLength
        self.user = user
        self.series = series
        self.isBookmarked = isBookmarked
        self.totalBookmarks = totalBookmarks
        self.totalView = totalView
        self.visible = visible
        self.totalComments = totalComments
        self.isMuted = isMuted
        self.isMypixivOnly = isMypixivOnly
        self.isXRestricted = isXRestricted
        self.novelAIType = novelAIType
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        self.restrict = try c.decodeIfPresent(Int.self, forKey: .restrict) ?? 0
        self.xRestrict = try c.decodeIfPresent(Int.self, forKey: .xRestrict) ?? 0
        self.isOriginal = try c.decodeIfPresent(Bool.self, forKey: .isOriginal) ?? false
        self.imageUrls = try c.decodeIfPresent(PixivImageUrls.self, forKey: .imageUrls)
            ?? PixivImageUrls(squareMedium: "", medium: "", large: "")
        self.createDate = try c.decodeIfPresent(String.self, forKey: .createDate) ?? ""
        self.tags = try c.decodeIfPresent([PixivTag].self, forKey: .tags) ?? []
        self.pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1
        self.textLength = try c.decodeIfPresent(Int.self, forKey: .textLength) ?? 0
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
        self.series = (try? c.decodeIfPresent(PixivNovelSeriesRef.self, forKey: .series)) ?? PixivNovelSeriesRef()
        self.isBookmarked = try c.decodeIfPresent(Bool.self, forKey: .isBookmarked) ?? false
        self.totalBookmarks = try c.decodeIfPresent(Int.self, forKey: .totalBookmarks) ?? 0
        self.totalView = try c.decodeIfPresent(Int.self, forKey: .totalView) ?? 0
        self.visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        self.totalComments = try c.decodeIfPresent(Int.self, forKey: .totalComments) ?? 0
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.isMypixivOnly = try c.decodeIfPresent(Bool.self, forKey: .isMypixivOnly) ?? false
        self.isXRestricted = try c.decodeIfPresent(Bool.self, forKey: .isXRestricted) ?? false
        self.novelAIType = try c.decodeIfPresent(Int.self, forKey: .novelAIType) ?? 0
    }

    public var isAI: Bool {
        PixivAIDetector.isAI(officialAIType: novelAIType, tags: tags)
    }
    public var isR18: Bool { xRestrict > 0 || isXRestricted || isR18Only || isR18G }

    private static let spoilerTagKeywords: [String] = [
        "ネタバレ", "剧透", "劇透", "spoiler", "스포일러",
    ]

    private static func normalizedRestrictionTag(_ raw: String) -> String {
        let folded = raw.precomposedStringWithCompatibilityMapping
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            switch scalar.value {
            case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2212, 0xFE63, 0xFF0D:
                return "-"
            default:
                return Character(scalar)
            }
        }
        var s = String(scalars).lowercased()
        while s.hasPrefix("#") {
            s.removeFirst()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isR18G: Bool {
        xRestrict >= 2 || tags.contains { tag in
            let norm = Self.normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18g") || norm.hasPrefix("r18g")
        }
    }

    public var isR18Only: Bool {
        !isR18G && (xRestrict == 1 || isXRestricted || tags.contains { tag in
            let norm = Self.normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18") || norm.hasPrefix("r18")
        })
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

    public func evaluateContentFilter(
        r18Rule: ContentFilterRule,
        r18gRule: ContentFilterRule,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        allowAI: Bool = false
    ) -> ContentFilterDecision {
        ContentFilterDecision.evaluate(
            isR18Only: isR18Only,
            isR18G: isR18G,
            isSpoiler: isSpoiler,
            isAI: isAI,
            allowAI: allowAI,
            r18Rule: r18Rule,
            r18gRule: r18gRule,
            spoilerRule: spoilerRule,
            aiRule: aiRule
        )
    }
}

public struct PixivNovelListResponse: Codable, Equatable, Sendable {
    public var novels: [PixivNovel]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case novels
        case nextUrl = "next_url"
    }

    public init(novels: [PixivNovel], nextUrl: String? = nil) {
        self.novels = novels
        self.nextUrl = nextUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.novels = (try? c.decodeIfPresent(LossyDecodableArray<PixivNovel>.self, forKey: .novels))?.elements ?? []
        self.nextUrl = try c.decodeIfPresent(String.self, forKey: .nextUrl)
    }
}

public struct PixivNovelDetailEnvelope: Codable, Equatable, Sendable {
    public var novel: PixivNovel
}

public struct PixivNovelTrendTag: Codable, Equatable, Sendable {
    public var tag: String
    public var translatedName: String?
    public var coverURL: String?

    enum CodingKeys: String, CodingKey {
        case tag
        case translatedName = "translated_name"
        case novel
        case illust
    }

    public init(tag: String, translatedName: String? = nil, coverURL: String? = nil) {
        self.tag = tag
        self.translatedName = translatedName
        self.coverURL = coverURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? ""
        self.translatedName = try c.decodeIfPresent(String.self, forKey: .translatedName)
        if let novel = try? c.decodeIfPresent(PixivNovel.self, forKey: .novel) {
            self.coverURL = novel.imageUrls.medium
        } else if let illust = try? c.decodeIfPresent(PixivIllust.self, forKey: .illust) {
            self.coverURL = illust.imageUrls.medium
        } else {
            self.coverURL = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tag, forKey: .tag)
        try c.encodeIfPresent(translatedName, forKey: .translatedName)
    }
}

public struct PixivNovelTrendTagsResponse: Codable, Equatable, Sendable {
    public var trendTags: [PixivNovelTrendTag]

    enum CodingKeys: String, CodingKey {
        case trendTags = "trend_tags"
    }

    public init(trendTags: [PixivNovelTrendTag]) {
        self.trendTags = trendTags
    }
}

// MARK: - Novel WebView Text & Embedded Media Response

public struct PixivNovelRating: Codable, Equatable, Sendable {
    public var like: Int
    public var bookmark: Int
    public var view: Int

    public init(like: Int = 0, bookmark: Int = 0, view: Int = 0) {
        self.like = like
        self.bookmark = bookmark
        self.view = view
    }
}

public struct PixivNovelNavLink: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var viewable: Bool
    public var contentOrder: String
    public var title: String?
    public var coverUrl: String?

    public init(
        id: Int,
        viewable: Bool = true,
        contentOrder: String = "",
        title: String? = nil,
        coverUrl: String? = nil
    ) {
        self.id = id
        self.viewable = viewable
        self.contentOrder = contentOrder
        self.title = title
        self.coverUrl = coverUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = try? c.decode(Int.self, forKey: .id) {
            self.id = intId
        } else if let strId = try? c.decode(String.self, forKey: .id), let parsed = Int(strId) {
            self.id = parsed
        } else {
            self.id = 0
        }
        self.viewable = (try? c.decodeIfPresent(Bool.self, forKey: .viewable)) ?? true
        if let strOrder = try? c.decode(String.self, forKey: .contentOrder) {
            self.contentOrder = strOrder
        } else if let intOrder = try? c.decode(Int.self, forKey: .contentOrder) {
            self.contentOrder = String(intOrder)
        } else {
            self.contentOrder = ""
        }
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.coverUrl = try? c.decodeIfPresent(String.self, forKey: .coverUrl)
    }
}

public struct PixivNovelSeriesNavigation: Codable, Equatable, Sendable {
    public var prevNovel: PixivNovelNavLink?
    public var nextNovel: PixivNovelNavLink?

    enum CodingKeys: String, CodingKey {
        case prevNovel
        case nextNovel
    }

    public init(prevNovel: PixivNovelNavLink? = nil, nextNovel: PixivNovelNavLink? = nil) {
        self.prevNovel = prevNovel.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
        self.nextNovel = nextNovel.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawPrev = try? c.decodeIfPresent(PixivNovelNavLink.self, forKey: .prevNovel)
        let rawNext = try? c.decodeIfPresent(PixivNovelNavLink.self, forKey: .nextNovel)
        self.prevNovel = rawPrev.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
        self.nextNovel = rawNext.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
    }
}

public struct PixivNovelUploadedImageURLs: Codable, Equatable, Sendable {
    public var w240: String?
    public var w480: String?
    public var x1200: String?
    public var x128: String?
    public var original: String?

    enum CodingKeys: String, CodingKey {
        case w240 = "240mw"
        case w480 = "480mw"
        case x1200 = "1200x1200"
        case x128 = "128x128"
        case original
    }

    public init(
        w240: String? = nil,
        w480: String? = nil,
        x1200: String? = nil,
        x128: String? = nil,
        original: String? = nil
    ) {
        self.w240 = w240
        self.w480 = w480
        self.x1200 = x1200
        self.x128 = x128
        self.original = original
    }

    public var preferredURL: String? {
        x1200 ?? original ?? w480 ?? w240 ?? x128
    }
}

public struct PixivNovelUploadedImage: Codable, Equatable, Sendable {
    public var novelImageId: String?
    public var urls: PixivNovelUploadedImageURLs

    public init(novelImageId: String? = nil, urls: PixivNovelUploadedImageURLs) {
        self.novelImageId = novelImageId
        self.urls = urls
    }
}

public struct PixivNovelEmbeddedIllustImages: Codable, Equatable, Sendable {
    public var small: String?
    public var medium: String?
    public var original: String?

    public init(small: String? = nil, medium: String? = nil, original: String? = nil) {
        self.small = small
        self.medium = medium
        self.original = original
    }

    public var preferredURL: String? {
        medium ?? original ?? small
    }
}

public struct PixivNovelEmbeddedIllustContainer: Codable, Equatable, Sendable {
    public struct Inner: Codable, Equatable, Sendable {
        public var images: PixivNovelEmbeddedIllustImages
        public init(images: PixivNovelEmbeddedIllustImages) {
            self.images = images
        }
    }

    public var illust: Inner?
    public init(illust: Inner?) {
        self.illust = illust
    }
}

public struct PixivNovelWebResponse: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var seriesId: Int?
    public var seriesTitle: String?
    public var seriesIsWatched: Bool?
    public var userId: String
    public var coverUrl: String
    public var tags: [String]
    public var caption: String
    public var cdate: String
    public var rating: PixivNovelRating
    public var text: String
    public var seriesNavigation: PixivNovelSeriesNavigation?
    public var images: [String: PixivNovelUploadedImage]
    public var illusts: [String: PixivNovelEmbeddedIllustContainer]
    public var aiType: Int?
    public var isOriginal: Bool?

    enum CodingKeys: String, CodingKey {
        case id, title, seriesId, seriesTitle, seriesIsWatched, userId, coverUrl
        case tags, caption, cdate, rating, text, seriesNavigation, images, illusts
        case aiType, isOriginal
    }

    public init(
        id: String,
        title: String,
        seriesId: Int? = nil,
        seriesTitle: String? = nil,
        seriesIsWatched: Bool? = nil,
        userId: String = "",
        coverUrl: String = "",
        tags: [String] = [],
        caption: String = "",
        cdate: String = "",
        rating: PixivNovelRating = PixivNovelRating(),
        text: String,
        seriesNavigation: PixivNovelSeriesNavigation? = nil,
        images: [String: PixivNovelUploadedImage] = [:],
        illusts: [String: PixivNovelEmbeddedIllustContainer] = [:],
        aiType: Int? = nil,
        isOriginal: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.seriesId = seriesId
        self.seriesTitle = seriesTitle
        self.seriesIsWatched = seriesIsWatched
        self.userId = userId
        self.coverUrl = coverUrl
        self.tags = tags
        self.caption = caption
        self.cdate = cdate
        self.rating = rating
        self.text = text
        self.seriesNavigation = seriesNavigation
        self.images = images
        self.illusts = illusts
        self.aiType = aiType
        self.isOriginal = isOriginal
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let str = try? c.decode(String.self, forKey: .id) {
            self.id = str
        } else if let num = try? c.decode(Int.self, forKey: .id) {
            self.id = String(num)
        } else {
            self.id = ""
        }
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        if let sid = try? c.decodeIfPresent(Int.self, forKey: .seriesId) {
            self.seriesId = sid
        } else if let sidStr = try? c.decodeIfPresent(String.self, forKey: .seriesId), let sid = Int(sidStr) {
            self.seriesId = sid
        } else {
            self.seriesId = nil
        }
        self.seriesTitle = try? c.decodeIfPresent(String.self, forKey: .seriesTitle)
        self.seriesIsWatched = try? c.decodeIfPresent(Bool.self, forKey: .seriesIsWatched)
        if let uid = try? c.decode(String.self, forKey: .userId) {
            self.userId = uid
        } else if let uidInt = try? c.decode(Int.self, forKey: .userId) {
            self.userId = String(uidInt)
        } else {
            self.userId = ""
        }
        self.coverUrl = (try? c.decodeIfPresent(String.self, forKey: .coverUrl)) ?? ""
        self.tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        self.caption = (try? c.decodeIfPresent(String.self, forKey: .caption)) ?? ""
        self.cdate = (try? c.decodeIfPresent(String.self, forKey: .cdate)) ?? ""
        self.rating = (try? c.decodeIfPresent(PixivNovelRating.self, forKey: .rating)) ?? PixivNovelRating()
        self.text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        self.seriesNavigation = try? c.decodeIfPresent(PixivNovelSeriesNavigation.self, forKey: .seriesNavigation)
        self.images = (try? c.decodeIfPresent([String: PixivNovelUploadedImage].self, forKey: .images)) ?? [:]
        if let rawIllusts = try? c.decodeIfPresent([String: PixivNovelEmbeddedIllustContainer?].self, forKey: .illusts) {
            var filtered: [String: PixivNovelEmbeddedIllustContainer] = [:]
            for (k, v) in rawIllusts {
                if let v, v.illust != nil {
                    filtered[k] = v
                }
            }
            self.illusts = filtered
        } else {
            self.illusts = [:]
        }
        self.aiType = try? c.decodeIfPresent(Int.self, forKey: .aiType)
        self.isOriginal = try? c.decodeIfPresent(Bool.self, forKey: .isOriginal)
    }
}

public struct PixivNovelTextFallbackResponse: Codable, Equatable, Sendable {
    public var novelText: String
    public var seriesPrev: PixivNovel?
    public var seriesNext: PixivNovel?

    enum CodingKeys: String, CodingKey {
        case novelText = "novel_text"
        case seriesPrev = "series_prev"
        case seriesNext = "series_next"
    }

    public init(novelText: String, seriesPrev: PixivNovel? = nil, seriesNext: PixivNovel? = nil) {
        self.novelText = novelText
        self.seriesPrev = seriesPrev.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
        self.seriesNext = seriesNext.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.novelText = try c.decodeIfPresent(String.self, forKey: .novelText) ?? ""
        let rawPrev = try? c.decodeIfPresent(PixivNovel.self, forKey: .seriesPrev)
        let rawNext = try? c.decodeIfPresent(PixivNovel.self, forKey: .seriesNext)
        self.seriesPrev = rawPrev.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
        self.seriesNext = rawNext.flatMap {
            guard $0.id > 0 else { return nil }
            return $0
        }
    }
}

// MARK: - Novel Series & Watchlist Models

public struct PixivNovelSeriesDetail: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var caption: String
    public var isOriginal: Bool
    public var isConcluded: Bool
    public var contentCount: Int
    public var totalCharacterCount: Int
    public var user: PixivUser
    public var displayText: String
    public var novelAIType: Int
    public var watchlistAdded: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, caption, user
        case isOriginal = "is_original"
        case isConcluded = "is_concluded"
        case contentCount = "content_count"
        case totalCharacterCount = "total_character_count"
        case displayText = "display_text"
        case novelAIType = "novel_ai_type"
        case watchlistAdded = "watchlist_added"
    }

    public init(
        id: Int,
        title: String,
        caption: String = "",
        isOriginal: Bool = true,
        isConcluded: Bool = false,
        contentCount: Int = 0,
        totalCharacterCount: Int = 0,
        user: PixivUser,
        displayText: String = "",
        novelAIType: Int = 1,
        watchlistAdded: Bool = false
    ) {
        self.id = id
        self.title = title
        self.caption = caption
        self.isOriginal = isOriginal
        self.isConcluded = isConcluded
        self.contentCount = contentCount
        self.totalCharacterCount = totalCharacterCount
        self.user = user
        self.displayText = displayText
        self.novelAIType = novelAIType
        self.watchlistAdded = watchlistAdded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        self.isOriginal = try c.decodeIfPresent(Bool.self, forKey: .isOriginal) ?? false
        self.isConcluded = try c.decodeIfPresent(Bool.self, forKey: .isConcluded) ?? false
        self.contentCount = try c.decodeIfPresent(Int.self, forKey: .contentCount) ?? 0
        self.totalCharacterCount = try c.decodeIfPresent(Int.self, forKey: .totalCharacterCount) ?? 0
        self.user = try c.decodeIfPresent(PixivUser.self, forKey: .user) ?? PixivUser(id: 0, name: "")
        self.displayText = try c.decodeIfPresent(String.self, forKey: .displayText) ?? ""
        self.novelAIType = try c.decodeIfPresent(Int.self, forKey: .novelAIType) ?? 0
        self.watchlistAdded = try c.decodeIfPresent(Bool.self, forKey: .watchlistAdded) ?? false
    }
}

public struct PixivNovelSeriesResponse: Codable, Equatable, Sendable {
    public var novelSeriesDetail: PixivNovelSeriesDetail
    public var novels: [PixivNovel]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case novelSeriesDetail = "novel_series_detail"
        case novels
        case nextUrl = "next_url"
    }

    public init(novelSeriesDetail: PixivNovelSeriesDetail, novels: [PixivNovel], nextUrl: String? = nil) {
        self.novelSeriesDetail = novelSeriesDetail
        self.novels = novels
        self.nextUrl = nextUrl
    }
}

public struct PixivNovelWatchlistItem: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var url: String?
    public var maskText: String?
    public var publishedContentCount: Int
    public var lastPublishedContentDatetime: String
    public var latestContentId: Int
    public var user: PixivUser?

    enum CodingKeys: String, CodingKey {
        case id, title, url, user
        case maskText = "mask_text"
        case publishedContentCount = "published_content_count"
        case lastPublishedContentDatetime = "last_published_content_datetime"
        case latestContentId = "latest_content_id"
    }

    public init(
        id: Int,
        title: String,
        url: String? = nil,
        maskText: String? = nil,
        publishedContentCount: Int = 0,
        lastPublishedContentDatetime: String = "",
        latestContentId: Int = 0,
        user: PixivUser? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.maskText = maskText
        self.publishedContentCount = publishedContentCount
        self.lastPublishedContentDatetime = lastPublishedContentDatetime
        self.latestContentId = latestContentId
        self.user = user
    }
}

public struct PixivNovelWatchlistResponse: Codable, Equatable, Sendable {
    public var series: [PixivNovelWatchlistItem]
    public var nextUrl: String?

    enum CodingKeys: String, CodingKey {
        case series
        case nextUrl = "next_url"
    }

    public init(series: [PixivNovelWatchlistItem], nextUrl: String? = nil) {
        self.series = series
        self.nextUrl = nextUrl
    }
}

// MARK: - Pixiv Novel HTML Extractor & Markup Parser

public enum NovelParsedSegment: Equatable, Sendable {
    case text(String)
    case chapter(title: String)
    case newPage
    case ruby(base: String, reading: String)
    case link(title: String, url: String)
    case pageJump(pageNumber: Int)
    case pixivImage(illustId: Int, pageIndex: Int, previewURL: String?)
    case uploadedImage(imageId: String, url: String)
}

public struct NovelChapterAnchor: Equatable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let pageIndex: Int
    public let segmentIndex: Int

    public init(id: Int, title: String, pageIndex: Int, segmentIndex: Int) {
        self.id = id
        self.title = title
        self.pageIndex = pageIndex
        self.segmentIndex = segmentIndex
    }
}

public enum NovelMarkupParser {
    /// Extracts the balanced `novel: { ... }` JSON object embedded inside Pixiv's
    /// `/webview/v2/novel?id=...` HTML response.
    public static func extractNovelWebJSON(fromHTML html: String) -> String? {
        let ns = html as NSString
        var searchRange = NSRange(location: 0, length: ns.length)

        while searchRange.length > 0 {
            let markerRange = ns.range(of: "novel:", options: [], range: searchRange)
            guard markerRange.location != NSNotFound else { return nil }

            let afterMarker = markerRange.location + markerRange.length
            let braceRange = ns.range(
                of: "{",
                options: [],
                range: NSRange(location: afterMarker, length: ns.length - afterMarker)
            )
            guard braceRange.location != NSNotFound else { return nil }

            if let candidate = readBalancedJSONObject(in: html, startUTF16Offset: braceRange.location),
               candidate.contains("\"text\"") {
                return candidate
            }

            let nextStart = afterMarker
            searchRange = NSRange(location: nextStart, length: ns.length - nextStart)
        }
        return nil
    }

    private static func readBalancedJSONObject(in source: String, startUTF16Offset: Int) -> String? {
        let utf16 = source.utf16
        guard let startIndex = utf16.index(utf16.startIndex, offsetBy: startUTF16Offset, limitedBy: utf16.endIndex) else {
            return nil
        }

        var depth = 0
        var inString = false
        var escaped = false
        var idx = startIndex

        while idx < utf16.endIndex {
            let unit = utf16[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if unit == 0x5C { // '\'
                    escaped = true
                } else if unit == 0x22 { // '"'
                    inString = false
                }
            } else {
                if unit == 0x22 { // '"'
                    inString = true
                } else if unit == 0x7B { // '{'
                    depth += 1
                } else if unit == 0x7D { // '}'
                    depth -= 1
                    if depth == 0 {
                        let end = utf16.index(after: idx)
                        return String(source[startIndex..<end])
                    }
                }
            }
            idx = utf16.index(after: idx)
        }
        return nil
    }

    /// Parses Pixiv novel text markup (`[newpage]`, `[chapter:...]`, `[pixivimage:...]`,
    /// `[uploadedimage:...]`, `[[rb:base > reading]]`, `[[jumpuri:title > url]]`, `[jump:N]`)
    /// into structured segments ready for TextKit 2 rendering and pagination.
    public static func parseSegments(from response: PixivNovelWebResponse) -> [NovelParsedSegment] {
        parseSegments(text: response.text, images: response.images, illusts: response.illusts)
    }

    public static func parseSegments(
        text: String,
        images: [String: PixivNovelUploadedImage] = [:],
        illusts: [String: PixivNovelEmbeddedIllustContainer] = [:]
    ) -> [NovelParsedSegment] {
        let chars = Array(text)
        let n = chars.count
        var i = 0
        var plainBuffer = ""
        var result: [NovelParsedSegment] = []

        func flushPlain() {
            guard !plainBuffer.isEmpty else { return }
            result.append(.text(plainBuffer))
            plainBuffer.removeAll(keepingCapacity: true)
        }

        while i < n {
            if chars[i] == "[" {
                // Double bracket tags: [[rb:...]] or [[jumpuri:...]]
                if i + 1 < n && chars[i + 1] == "[" {
                    if let close = findDoubleBracketClose(in: chars, from: i + 2) {
                        let inner = String(chars[(i + 2)..<close])
                        if let parsed = parseDoubleBracketTag(inner) {
                            flushPlain()
                            result.append(parsed)
                            i = close + 2
                            continue
                        }
                    }
                } else if let close = findSingleBracketClose(in: chars, from: i + 1) {
                    let inner = String(chars[(i + 1)..<close])
                    if let parsed = parseSingleBracketTag(inner, images: images, illusts: illusts) {
                        flushPlain()
                        result.append(parsed)
                        i = close + 1
                        continue
                    }
                }
            }
            plainBuffer.append(chars[i])
            i += 1
        }
        flushPlain()
        return result
    }

    /// Splits parsed segments into pages delimited by `[newpage]`.
    public static func splitPages(from segments: [NovelParsedSegment]) -> [[NovelParsedSegment]] {
        var pages: [[NovelParsedSegment]] = [[]]
        for seg in segments {
            if case .newPage = seg {
                pages.append([])
            } else {
                pages[pages.count - 1].append(seg)
            }
        }
        let nonEmpty = pages.filter { page in
            page.contains { seg in
                if case let .text(t) = seg {
                    return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                return true
            }
        }
        return nonEmpty.isEmpty ? [segments] : nonEmpty
    }

    /// Extracts Table of Contents entries from `[chapter:...]` segments (or page numbers if none).
    public static func extractChapters(from segments: [NovelParsedSegment]) -> [NovelChapterAnchor] {
        var anchors: [NovelChapterAnchor] = []
        var pageIndex = 0
        for (idx, seg) in segments.enumerated() {
            switch seg {
            case .newPage:
                pageIndex += 1
            case let .chapter(title):
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    anchors.append(
                        NovelChapterAnchor(
                            id: anchors.count,
                            title: clean,
                            pageIndex: pageIndex,
                            segmentIndex: idx
                        )
                    )
                }
            default:
                break
            }
        }
        return anchors
    }

    private static func findDoubleBracketClose(in chars: [Character], from start: Int) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "\n" { return nil }
            if chars[j] == "]" && chars[j + 1] == "]" { return j }
            j += 1
        }
        return nil
    }

    private static func findSingleBracketClose(in chars: [Character], from start: Int) -> Int? {
        var j = start
        while j < chars.count {
            if chars[j] == "\n" || chars[j] == "[" { return nil }
            if chars[j] == "]" { return j }
            j += 1
        }
        return nil
    }

    private static func parseDoubleBracketTag(_ inner: String) -> NovelParsedSegment? {
        if inner.hasPrefix("rb:") {
            let body = String(inner.dropFirst(3))
            let parts = splitSeparator(body)
            if parts.count >= 2 {
                let base = parts[0].trimmingCharacters(in: .whitespaces)
                let reading = parts[1].trimmingCharacters(in: .whitespaces)
                if !base.isEmpty {
                    return .ruby(base: base, reading: reading)
                }
            }
            return nil
        }
        if inner.hasPrefix("jumpuri:") {
            let body = String(inner.dropFirst(8))
            let parts = splitSeparator(body)
            if parts.count >= 2 {
                let title = parts[0].trimmingCharacters(in: .whitespaces)
                let url = parts[1].trimmingCharacters(in: .whitespaces)
                if !url.isEmpty {
                    return .link(title: title.isEmpty ? url : title, url: url)
                }
            }
            return nil
        }
        return nil
    }

    private static func parseSingleBracketTag(
        _ inner: String,
        images: [String: PixivNovelUploadedImage],
        illusts: [String: PixivNovelEmbeddedIllustContainer]
    ) -> NovelParsedSegment? {
        if inner == "newpage" {
            return .newPage
        }
        if inner.hasPrefix("chapter:") {
            let title = String(inner.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
            return .chapter(title: title)
        }
        if inner.hasPrefix("jump:") {
            let raw = String(inner.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if let page = Int(raw), page > 0 {
                return .pageJump(pageNumber: page)
            }
            return nil
        }
        if inner.hasPrefix("pixivimage:") {
            let raw = String(inner.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            let parts = raw.split(separator: "-")
            guard let first = parts.first, let illustId = Int(first), illustId > 0 else { return nil }
            let pageIndex: Int
            if parts.count >= 2, let pageNum = Int(parts[1]), pageNum > 0 {
                pageIndex = pageNum - 1
            } else {
                pageIndex = 0
            }
            let previewURL = illusts[raw]?.illust?.images.preferredURL
                ?? illusts[String(illustId)]?.illust?.images.preferredURL
            return .pixivImage(illustId: illustId, pageIndex: pageIndex, previewURL: previewURL)
        }
        if inner.hasPrefix("uploadedimage:") {
            let raw = String(inner.dropFirst(14)).trimmingCharacters(in: .whitespaces)
            if let url = images[raw]?.urls.preferredURL, !url.isEmpty {
                return .uploadedImage(imageId: raw, url: url)
            }
            return nil
        }
        return nil
    }

    private static func splitSeparator(_ text: String) -> [String] {
        if let range = text.range(of: ">") {
            return [String(text[..<range.lowerBound]), String(text[range.upperBound...])]
        }
        if let range = text.range(of: "＞") {
            return [String(text[..<range.lowerBound]), String(text[range.upperBound...])]
        }
        return [text]
    }
}
