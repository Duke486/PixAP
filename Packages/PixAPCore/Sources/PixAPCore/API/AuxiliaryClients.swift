import Foundation

// MARK: - Board Notices Client

public struct BoardNotice: Codable, Equatable, Sendable {
    public let title: String
    public let content: String
    public let startDate: String?
    public let endDate: String?

    public init(title: String, content: String, startDate: String? = nil, endDate: String? = nil) {
        self.title = title
        self.content = content
        self.startDate = startDate
        self.endDate = endDate
    }
}

public actor BoardClient {
    private static let boardURL = URL(string: "https://raw.githubusercontent.com/Notsfsssf/pixez-flutter/refs/heads/master/.github/board/ios.json")!
    private var cached: [BoardNotice]?
    private let settings: AppSettingsStore

    public init(settings: AppSettingsStore) {
        self.settings = settings
    }

    public func fetchNotices(forceRefresh: Bool = false) async -> (failed: Bool, items: [BoardNotice]) {
        if settings.isDemoMode {
            return (false, [BoardNotice(title: "演示公告", content: "本地演示画廊已就绪。", startDate: "2026-04-18", endDate: nil)])
        }
        if !forceRefresh, let cached {
            return (false, cached)
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: Self.boardURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return (true, [])
            }
            let items = try JSONDecoder().decode([BoardNotice].self, from: data)
            cached = items
            return (false, items)
        } catch {
            return (true, [])
        }
    }
}

// MARK: - GitHub Release Update Checker

public struct ReleaseUpdateInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let htmlURL: String
    public let releaseNotes: String
    public let hasUpdate: Bool
}

public enum UpdateClient {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Duke486/PixAP/releases/latest")!
    public static let latestReleaseWebURL = "https://github.com/Duke486/PixAP/releases/latest"

    public static func check(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: latestReleaseAPI, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        let htmlUrl = (json["html_url"] as? String) ?? latestReleaseWebURL
        let notes = (json["body"] as? String) ?? ""
        let cleanRemote = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(tagName: tag, version: cleanRemote, htmlURL: htmlUrl, releaseNotes: notes, hasUpdate: hasUpdate)
    }

    public static func compareSemver(_ remote: String, isNewerThan local: String) -> Bool {
        let r = parseSemver(remote)
        let l = parseSemver(local)
        for i in 0..<3 {
            if r[i] != l[i] { return r[i] > l[i] }
        }
        return false
    }

    private static func parseSemver(_ s: String) -> [Int] {
        let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            .split(separator: "+").first.map(String.init) ?? ""
        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        return [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
    }
}

// MARK: - SauceNAO Reverse Image Search Client

public struct SauceNaoMatch: Equatable, Sendable {
    public let illustId: Int
    public let similarity: String?
    public let fallbackTitle: String?
    public let fallbackAuthorName: String?
    public let fallbackAuthorId: Int?
    public let fallbackThumbnailUrl: String?
}

public struct SauceNaoResultItem: Equatable, Sendable {
    public let similarity: String?
    public let illust: PixivIllust
}

public enum SauceNaoClient {
    private static let endpoint = URL(string: "https://saucenao.com/search.php")!

    public static func search(
        jpegData: Data,
        apiClient: PixivAPIClient,
        isDemoMode: Bool
    ) async throws -> [SauceNaoResultItem] {
        if isDemoMode {
            try? await Task.sleep(nanoseconds: 320_000_000)
            let matches = await apiClient.demo.demoSauceNaoMatches()
            return matches.map { SauceNaoResultItem(similarity: $0.similarity, illust: $0.illust) }
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpegData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: endpoint, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        }

        let rawMatches = parseRawMatches(from: data)
        let topMatches = Array(rawMatches.prefix(12))

        // Enrich top 12 matches in parallel via `apiClient.getIllustDetail`
        return await withTaskGroup(of: (Int, SauceNaoResultItem?).self) { group in
            for (idx, match) in topMatches.enumerated() {
                group.addTask {
                    if let detail = try? await apiClient.getIllustDetail(id: match.illustId) {
                        return (idx, SauceNaoResultItem(similarity: match.similarity, illust: detail))
                    }
                    let fallbackUrl = match.fallbackThumbnailUrl ?? ""
                    let fallback = PixivIllust(
                        id: match.illustId,
                        title: match.fallbackTitle ?? "#\(match.illustId)",
                        imageUrls: PixivImageUrls(squareMedium: fallbackUrl, medium: fallbackUrl, large: fallbackUrl),
                        user: PixivUser(id: match.fallbackAuthorId ?? 0, name: match.fallbackAuthorName ?? "")
                    )
                    return (idx, SauceNaoResultItem(similarity: match.similarity, illust: fallback))
                }
            }
            var ordered: [(Int, SauceNaoResultItem)] = []
            for await (idx, item) in group {
                if let item { ordered.append((idx, item)) }
            }
            return ordered.sorted(by: { $0.0 < $1.0 }).map(\.1)
        }
    }

    public static func parseRawMatches(from data: Data) -> [SauceNaoMatch] {
        var seen = Set<Int>()
        var matches: [SauceNaoMatch] = []

        // 1) Try JSON format first
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = json["results"] as? [[String: Any]] {
            for entry in results {
                let header = entry["header"] as? [String: Any]
                let d = entry["data"] as? [String: Any]
                var illustId: Int? = d?["pixiv_id"] as? Int
                if illustId == nil, let str = d?["pixiv_id"] as? String { illustId = Int(str) }
                if illustId == nil, let extUrls = d?["ext_urls"] as? [String] {
                    for u in extUrls {
                        if let id = extractPixivIllustId(from: u) { illustId = id; break }
                    }
                }
                guard let id = illustId, id > 0, !seen.contains(id) else { continue }
                seen.insert(id)
                let sim = (header?["similarity"] as? String).map { $0.hasSuffix("%") ? $0 : "\($0)%" }
                let thumb = header?["thumbnail"] as? String
                let title = d?["title"] as? String
                let author = (d?["member_name"] as? String) ?? (d?["author_name"] as? String) ?? (d?["author"] as? String)
                let authorId = (d?["member_id"] as? Int) ?? (d?["member_id"] as? String).flatMap(Int.init)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: sim,
                    fallbackTitle: title,
                    fallbackAuthorName: author,
                    fallbackAuthorId: authorId,
                    fallbackThumbnailUrl: thumb
                ))
            }
            if !matches.isEmpty { return matches }
        }

        // 2) Fallback: HTML scraping of `.result` blocks
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let resultBlocks = html.components(separatedBy: "class=\"result\"")
        if resultBlocks.count > 1 {
            for block in resultBlocks.dropFirst() {
                guard let id = extractPixivIllustId(from: block), !seen.contains(id) else { continue }
                seen.insert(id)
                let sim = firstMatch(in: block, pattern: #"class="resultsimilarityinfo"[^>]*>([^<]+)<"#)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = firstMatch(in: block, pattern: #"class="resulttitle"[^>]*>(.*?)</div"#)
                    .map(stripHTMLTags)
                let thumb = firstMatch(in: block, pattern: #"class="resultimage"[\s\S]*?<img[^>]+(?:data-src|src)="([^"]+)""#)
                let authorId = firstMatch(in: block, pattern: #"(?:member\.php\?id=|pixiv\.net/(?:[a-z]{2}/)?users/)(\d+)"#)
                    .flatMap(Int.init)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: sim,
                    fallbackTitle: title,
                    fallbackAuthorName: nil,
                    fallbackAuthorId: authorId,
                    fallbackThumbnailUrl: thumb
                ))
            }
        }
        if !matches.isEmpty { return matches }

        // 3) Final fallback: scan all pixiv artwork URLs in HTML
        let regex = try? NSRegularExpression(pattern: #"(?:illust_id=|pixiv\.net/(?:[a-z]{2}/)?artworks/)(\d+)"#)
        let ns = html as NSString
        for m in regex?.matches(in: html, range: NSRange(location: 0, length: ns.length)) ?? [] {
            if let id = Int(ns.substring(with: m.range(at: 1))), id > 0, !seen.contains(id) {
                seen.insert(id)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: nil,
                    fallbackTitle: nil,
                    fallbackAuthorName: nil,
                    fallbackAuthorId: nil,
                    fallbackThumbnailUrl: nil
                ))
            }
        }
        return matches
    }

    public static func extractPixivIllustId(from text: String) -> Int? {
        firstMatch(in: text, pattern: #"(?:illust_id=|pixiv\.net/(?:[a-z]{2}/)?artworks/)(\d+)"#).flatMap(Int.init)
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func stripHTMLTags(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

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
        "立刻注册pixiv", "立即注册pixiv", "pixivに無料登録", "Sign up for pixiv",
        "pixivに登録", "無料で登録", "免費註冊pixiv", "무료로 pixiv",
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
        guard let url = URL(string: localizedURLString) else {
            return emptyFailed(nsfwMode: nsfw)
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(settings.language.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.pixivision.net/", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                return emptyFailed(nsfwMode: nsfw)
            }
            return parseHTML(html, nsfwMode: nsfw)
        } catch {
            return emptyFailed(nsfwMode: nsfw)
        }
    }

    public static func localizeArticleURL(_ urlString: String, language: AppLanguage) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"https?://www\.pixivision\.net/(?:[a-z]{2}(?:-[a-z]{2})?/)?a/(\d+)"#, options: .caseInsensitive) else {
            return urlString
        }
        let ns = urlString as NSString
        guard let m = regex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else {
            return urlString
        }
        let articleId = ns.substring(with: m.range(at: 1))
        return "https://www.pixivision.net/\(language.pixivisionPathSegment)/a/\(articleId)"
    }

    /// Pure-Swift HTML parser supporting all 3 Pixivision article layouts:
    /// 1) Standard artwork feature (`.am__work`)
    /// 2) Collection roundup (`article._article-card`)
    /// 3) Artist interview (`.making-profile` / `.fab__paragraph`)
    public static func parseHTML(_ html: String, nsfwMode: String) -> PixivisionArticleDetail {
        let title = firstCapture(html, pattern: #"<h1[^>]*class="[^"]*arc__title[^"]*"[^>]*>([\s\S]*?)</h1>"#)
            .map(cleanText)
            ?? firstCapture(html, pattern: #"<meta[^>]+property="og:title"[^>]+content="([^"]+)""#).map(decodeHTMLEntities)
        let publishDate = firstCapture(html, pattern: #"<time[^>]*datetime="([^"]+)""#).map { String($0.prefix(10)) }
        let category = firstCapture(html, pattern: #"class="[^"]*arc__category[^"]*"[^>]*>([\s\S]*?)</"#).map(cleanText)
        let coverUrl = firstCapture(html, pattern: #"<meta[^>]+property="og:image"[^>]+content="([^"]+)""#).map(decodeHTMLEntities)
            ?? firstCapture(html, pattern: #"class="[^"]*aie__image[^"]*"[^>]+src="([^"]+)""#)

        let description = firstCapture(html, pattern: #"class="[^"]*am__description[^"]*"[^>]*>([\s\S]*?)</div>"#)
            .map(cleanText)
            ?? firstCapture(html, pattern: #"<meta[^>]+property="og:description"[^>]+content="([^"]+)""#).map(decodeHTMLEntities)
            ?? ""

        // Extract tags
        var tags: [String] = []
        let tagMatches = allCaptures(html, pattern: #"class="[^"]*tls__list-item-tag[^"]*"[^>]*>([\s\S]*?)</a>"#)
        for rawTag in tagMatches {
            let t = cleanText(rawTag).replacingOccurrences(of: "^#", with: "", options: .regularExpression)
            if !t.isEmpty && !tags.contains(t) { tags.append(t) }
        }

        // Detect interview layout
        let isInterview = html.contains("making-profile")
            || html.contains("fab__paragraph question")
            || html.contains("answer fab__paragraph")

        if isInterview {
            let blocks = parseInterviewBlocks(html)
            let works = parseStandardWorks(html)
            return PixivisionArticleDetail(
                title: title,
                publishDate: publishDate,
                category: category ?? "interview",
                coverPath: nil,
                coverUrl: coverUrl,
                description: description,
                tags: tags,
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: works,
                collectionArticles: []
            )
        }

        let works = parseStandardWorks(html)
        let collection = works.isEmpty ? parseCollectionEntries(html) : []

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
            collectionArticles: collection
        )
    }

    private static func parseStandardWorks(_ html: String) -> [PixivisionWork] {
        guard let blockRe = try? NSRegularExpression(pattern: #"class="[^"]*\bam__work\b[^"]*""#) else {
            return []
        }
        let ns = html as NSString
        let matches = blockRe.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        var seen = Set<Int>()
        var works: [PixivisionWork] = []

        for idx in matches.indices {
            let start = matches[idx].range.location
            let end = (idx + 1 < matches.count) ? matches[idx + 1].range.location : min(ns.length, start + 6000)
            let slice = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
            guard let idStr = firstCapture(slice, pattern: #"pixiv\.net/(?:[a-z]{2}/)?artworks/(\d+)"#),
                  let id = Int(idStr), id > 0, !seen.contains(id) else { continue }
            seen.insert(id)

            let workTitle = firstCapture(slice, pattern: #"class="[^"]*am__work__title[^"]*"[^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)</a>"#)
                .map(cleanText) ?? "#\(id)"
            let authorName = firstCapture(slice, pattern: #"class="[^"]*am__work__user-name[^"]*"[^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)</a>"#)
                .map(cleanText) ?? ""
            let authorId = firstCapture(slice, pattern: #"pixiv\.net/(?:[a-z]{2}/)?users/(\d+)"#).flatMap(Int.init) ?? 0
            let imageUrl = firstCapture(slice, pattern: #"class="[^"]*am__work__illust[^"]*"[^>]+src="([^"]+)""#)
                ?? firstCapture(slice, pattern: #"<img[^>]+src="(https://i\.pximg\.net/[^"]+)""#)
            let avatarUrl = firstCapture(slice, pattern: #"class="[^"]*am__work__uesr-icon[^"]*"[^>]+src="([^"]+)""#)
                ?? firstCapture(slice, pattern: #"class="[^"]*am__work__user-icon[^"]*"[^>]+src="([^"]+)""#)

            works.append(PixivisionWork(
                id: id,
                title: workTitle,
                authorName: authorName,
                authorId: authorId,
                width: nil,
                height: nil,
                imagePath: nil,
                imageUrl: imageUrl,
                avatarPath: nil,
                avatarUrl: avatarUrl
            ))
        }
        return works
    }

    private static func parseCollectionEntries(_ html: String) -> [PixivisionCollectionEntry] {
        let chunks = html.components(separatedBy: "_article-card")
        guard chunks.count > 1 else { return [] }
        var seen = Set<Int>()
        var entries: [PixivisionCollectionEntry] = []

        for chunk in chunks.dropFirst() {
            let slice = String(chunk.prefix(2500))
            guard let path = firstCapture(slice, pattern: #"href="(/(?:[a-z]{2}(?:-[a-z]{2})?/)?a/(\d+))""#) else {
                continue
            }
            guard let idStr = firstCapture(path, pattern: #"/a/(\d+)"#),
                  let id = Int(idStr), !seen.contains(id) else { continue }
            seen.insert(id)
            let articleUrl = "https://www.pixivision.net" + path
            let title = firstCapture(slice, pattern: #"class="[^"]*arc__title[^"]*"[^>]*>([\s\S]*?)</"#).map(cleanText)
                ?? firstCapture(slice, pattern: #"title="([^"]+)""#).map(decodeHTMLEntities)
                ?? "Pixivision #\(id)"
            let thumb = firstCapture(slice, pattern: #"background-image:\s*url\(['"]?([^'")]+)['"]?\)"#)
                ?? firstCapture(slice, pattern: #"<img[^>]+src="([^"]+)""#)
            let pub = firstCapture(slice, pattern: #"<time[^>]*datetime="([^"]+)""#).map { String($0.prefix(10)) }
            let sub = firstCapture(slice, pattern: #"class="[^"]*arc__category[^"]*"[^>]*>([\s\S]*?)</"#).map(cleanText)

            entries.append(PixivisionCollectionEntry(
                id: id,
                title: title,
                articleUrl: articleUrl,
                publishDate: pub,
                category: "spotlight",
                subcategoryLabel: sub,
                thumbnailPath: nil,
                thumbnailUrl: thumb,
                sectionHeading: nil,
                tags: nil
            ))
        }
        return entries
    }

    private static func parseInterviewBlocks(_ html: String) -> [PixivisionInterviewBlock] {
        var blocks: [PixivisionInterviewBlock] = []
        // Extract speaker profile if present
        if let profileHtml = firstCapture(html, pattern: #"class="[^"]*making-profile[^"]*"[^>]*>([\s\S]*?)</div>\s*</div>"#) {
            let name = firstCapture(profileHtml, pattern: #"class="[^"]*name[^"]*"[^>]*>([\s\S]*?)</"#).map(cleanText)
            let bio = firstCapture(profileHtml, pattern: #"<p[^>]*>([\s\S]*?)</p>"#).map(cleanText)
            let avatar = firstCapture(profileHtml, pattern: #"<img[^>]+src="([^"]+)""#)
            let uid = firstCapture(profileHtml, pattern: #"pixiv\.net/(?:[a-z]{2}/)?users/(\d+)"#).flatMap(Int.init)
            if name != nil || bio != nil {
                blocks.append(PixivisionInterviewBlock(
                    type: "profile",
                    avatarUrl: avatar,
                    speakerName: name,
                    bio: bio,
                    userId: uid
                ))
            }
        }

        // Scan sequential headings, questions, answers, paragraphs, images, YouTube embeds
        let tokenPattern = #"<(h2|h3|p|div|iframe)([^>]*)>([\s\S]*?)</\1>"#
        guard let re = try? NSRegularExpression(pattern: tokenPattern, options: [.caseInsensitive]) else {
            return blocks
        }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range(at: 1)).lowercased()
            let attrs = ns.substring(with: m.range(at: 2))
            let inner = ns.substring(with: m.range(at: 3))

            if tag == "iframe", let src = firstCapture(attrs, pattern: #"src="([^"]*youtube[^"]*)""#) {
                if let vid = firstCapture(src, pattern: #"/embed/([A-Za-z0-9_-]+)"#) {
                    blocks.append(PixivisionInterviewBlock(
                        type: "movie",
                        imageUrl: "https://img.youtube.com/vi/\(vid)/hqdefault.jpg",
                        videoUrl: "https://www.youtube.com/watch?v=\(vid)"
                    ))
                }
                continue
            }

            let text = cleanText(inner)
            guard !text.isEmpty, !isPromoText(text) else { continue }

            if tag == "h2" && (attrs.contains("fab__") || attrs.contains("heading") || attrs.contains("title")) {
                blocks.append(PixivisionInterviewBlock(type: "heading", text: text))
            } else if tag == "h3" && (attrs.contains("fab__") || attrs.contains("heading")) {
                blocks.append(PixivisionInterviewBlock(type: "subheading", text: text))
            } else if attrs.contains("question") && attrs.contains("fab__paragraph") {
                blocks.append(PixivisionInterviewBlock(type: "question", text: text))
            } else if attrs.contains("answer") && attrs.contains("fab__paragraph") {
                blocks.append(PixivisionInterviewBlock(type: "answer", text: text))
            } else if tag == "p" && attrs.contains("fab__paragraph") {
                blocks.append(PixivisionInterviewBlock(type: "paragraph", text: text))
            }
        }
        return blocks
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

    // MARK: - Rich Demo Articles (matching `SoupStore.fetch` DemoMode 1:1)

    private static func buildDemoArticle(
        urlString: String,
        nsfwMode: String,
        demo: DemoCatalog
    ) async -> PixivisionArticleDetail {
        let articleId = firstCapture(urlString, pattern: #"/a/(\d+)"#).flatMap(Int.init) ?? 1

        if articleId == 12176 {
            let ill1 = await demo.buildIllust(id: 1)
            let ill2 = await demo.buildIllust(id: 4)
            let blocks: [PixivisionInterviewBlock] = [
                PixivisionInterviewBlock(
                    type: "profile",
                    avatarPath: DemoAssetBundle.canonicalAssetPath(index: 32),
                    speakerName: "晴川 (Harukawa)",
                    bio: "擅长捕捉海岸晴空与微风瞬间的新锐插画师，代表作《四季手记》《午后港湾》。",
                    userId: 1,
                    links: [
                        PixivisionInterviewLink(label: "Pixiv 主页", url: "https://www.pixiv.net/users/1"),
                        PixivisionInterviewLink(label: "作品集", url: "https://example.invalid/studio1"),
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
                    caption: "画室窗边的色彩速写草稿与水彩试色记录",
                    imagePath: DemoAssetBundle.canonicalAssetPath(index: 12)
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
                    title: "晴川海边写生过程延时录像",
                    imagePath: DemoAssetBundle.canonicalAssetPath(index: 15),
                    videoUrl: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
                ),
                PixivisionInterviewBlock(
                    type: "article_card",
                    title: "小心大灰狼！ - 小红帽插画特辑 -",
                    imagePath: DemoAssetBundle.canonicalAssetPath(index: 1),
                    articleId: 1,
                    articleUrl: "https://www.pixivision.net/zh/a/1",
                    publishDate: "2026-12-01",
                    category: "spotlight",
                    subcategoryLabel: "插画特辑",
                    tags: ["风景", "日常"]
                ),
            ]
            return PixivisionArticleDetail(
                title: "【Artist's Spotlight】画师晴川专访：用光影定格海风与午后",
                publishDate: "2026-11-20",
                category: "interview",
                coverPath: DemoAssetBundle.canonicalAssetPath(index: 9),
                coverUrl: nil,
                description: "本期 Artist's Spotlight 邀请到人气风景画师晴川，聊一聊海风、云海与透明感配色的创作故事。",
                tags: ["专访", "风景", "光影", "水彩"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: true,
                interviewBlocks: blocks,
                works: [],
                collectionArticles: []
            )
        }

        if articleId == 12288 {
            let entries: [PixivisionCollectionEntry] = (1...6).map { i in
                PixivisionCollectionEntry(
                    id: i,
                    title: "年度精选插画特辑 · 第\(i)期",
                    articleUrl: "https://www.pixivision.net/zh/a/\(i)",
                    publishDate: "2026-11-\(String(format: "%02d", 28 - i))",
                    category: "spotlight",
                    subcategoryLabel: "插画特辑",
                    thumbnailPath: DemoAssetBundle.canonicalAssetPath(index: i + 2),
                    thumbnailUrl: nil,
                    sectionHeading: i <= 3 ? "人气插画特辑" : "编辑精选特辑",
                    tags: ["风景", "治愈"]
                )
            }
            return PixivisionArticleDetail(
                title: "2026 年度治愈系风景插画特辑合集",
                publishDate: "2026-11-28",
                category: "spotlight",
                coverPath: DemoAssetBundle.canonicalAssetPath(index: 5),
                coverUrl: nil,
                description: "精选 2026 年最受读者喜爱的 6 组治愈系风景与日常插画特辑，一次看个够。",
                tags: ["特辑合集", "风景", "治愈"],
                loadFailed: false,
                nsfwMode: nsfwMode,
                isInterview: false,
                interviewBlocks: [],
                works: [],
                collectionArticles: entries
            )
        }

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
        return PixivisionArticleDetail(
            title: articleId == 1 ? "小心大灰狼！ - 小红帽插画特辑 -" : "季节光影与日常 - 插画特辑 #\(articleId) -",
            publishDate: "2026-12-01",
            category: "spotlight",
            coverPath: DemoAssetBundle.canonicalAssetPath(index: articleId % 32),
            coverUrl: nil,
            description: "收集那些在阳光与微风中闪耀的温柔画面，一起走进色彩斑斓的插画世界吧。",
            tags: ["插画特辑", "风景", "日常", "光影", "治愈"],
            loadFailed: false,
            nsfwMode: nsfwMode,
            isInterview: false,
            interviewBlocks: [],
            works: works,
            collectionArticles: []
        )
    }

    // MARK: - Regex / Entity Helpers

    private static func firstCapture(_ text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func allCaptures(_ text: String, pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : nil
        }
    }

    private static func cleanText(_ raw: String) -> String {
        let withNewlines = raw.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        let stripped = withNewlines.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(stripped)
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public func decodeHTMLEntities(_ text: String) -> String {
    var result = text
        .replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&nbsp;", with: " ")
    if let numRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#) {
        let matches = numRegex.matches(in: result, range: NSRange(location: 0, length: (result as NSString).length)).reversed()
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
    return result
}
