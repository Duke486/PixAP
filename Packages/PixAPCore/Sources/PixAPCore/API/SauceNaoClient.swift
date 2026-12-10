import Foundation

// MARK: - Reverse Image Search Engines, Errors & Models

public enum ReverseSearchEngine: String, CaseIterable, Equatable, Sendable {
    case sauceNao = "saucenao"
    case ascii2d = "ascii2d"
    case traceMoe = "tracemoe"

    public var displayName: String {
        switch self {
        case .sauceNao: return "SauceNAO"
        case .ascii2d: return "Ascii2D"
        case .traceMoe: return "Trace.moe"
        }
    }
}

public enum ReverseSearchError: LocalizedError, Equatable, Sendable {
    case rateLimited(String)
    case invalidApiKey(String)
    case serverError(String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .rateLimited(let message),
             .invalidApiKey(let message),
             .serverError(let message),
             .invalidResponse(let message):
            return message
        }
    }
}

public struct SauceNaoMatch: Equatable, Sendable {
    public let illustId: Int
    public let similarity: String?
    public let fallbackTitle: String?
    public let fallbackAuthorName: String?
    public let fallbackAuthorId: Int?
    public let fallbackThumbnailUrl: String?

    public var similarityValue: Double? {
        SauceNaoClient.parseSimilarity(similarity)
    }

    public init(
        illustId: Int,
        similarity: String?,
        fallbackTitle: String?,
        fallbackAuthorName: String?,
        fallbackAuthorId: Int?,
        fallbackThumbnailUrl: String?
    ) {
        self.illustId = illustId
        self.similarity = similarity
        self.fallbackTitle = fallbackTitle
        self.fallbackAuthorName = fallbackAuthorName
        self.fallbackAuthorId = fallbackAuthorId
        self.fallbackThumbnailUrl = fallbackThumbnailUrl
    }
}

public struct SauceNaoResultItem: Equatable, Sendable {
    public let similarity: String?
    public let illust: PixivIllust

    public init(similarity: String?, illust: PixivIllust) {
        self.similarity = similarity
        self.illust = illust
    }
}

public struct ReverseSearchResultItem: Equatable, Sendable {
    public let engine: ReverseSearchEngine
    public let similarity: String?
    public let similarityValue: Double?
    public let title: String
    public let subtitle: String?
    public let thumbnailURL: String?
    public let externalURL: String?
    public let pixivIllustId: Int?
    public let illust: PixivIllust?

    public init(
        engine: ReverseSearchEngine,
        similarity: String?,
        similarityValue: Double? = nil,
        title: String,
        subtitle: String? = nil,
        thumbnailURL: String? = nil,
        externalURL: String? = nil,
        pixivIllustId: Int? = nil,
        illust: PixivIllust? = nil
    ) {
        self.engine = engine
        self.similarity = similarity
        self.similarityValue = similarityValue ?? SauceNaoClient.parseSimilarity(similarity)
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.externalURL = externalURL
        self.pixivIllustId = pixivIllustId
        self.illust = illust
    }
}

// MARK: - SauceNAO / Ascii2D / Trace.moe Reverse Image Search Client

public enum SauceNaoClient {
    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private static let strongSimilarityThreshold: Double = 50.0
    private static let fallbackBestSimilarityThreshold: Double = 35.0
    private static let maxPixivEnrichConcurrency = 4

    // MARK: - Public Search APIs

    /// Backward-compatible SauceNAO Pixiv search entry point.
    public static func search(
        jpegData: Data,
        apiClient: PixivAPIClient,
        isDemoMode: Bool
    ) async throws -> [SauceNaoResultItem] {
        try await search(
            jpegData: jpegData,
            apiKey: nil,
            apiClient: apiClient,
            isDemoMode: isDemoMode
        )
    }

    /// SauceNAO Pixiv search supporting an optional personal `apiKey`.
    public static func search(
        jpegData: Data,
        apiKey: String?,
        apiClient: PixivAPIClient,
        isDemoMode: Bool
    ) async throws -> [SauceNaoResultItem] {
        if isDemoMode {
            try? await Task.sleep(nanoseconds: 280_000_000)
            let matches = await apiClient.demo.demoSauceNaoMatches()
            return matches.map { SauceNaoResultItem(similarity: $0.similarity, illust: $0.illust) }
        }

        let data = try await fetchSauceNaoData(jpegData: jpegData, apiKey: apiKey)
        let rawMatches = parseRawMatches(from: data)
        let topMatches = Array(rawMatches.prefix(12))

        return await withTaskGroup(of: (Int, SauceNaoResultItem).self) { group in
            var results = Array<SauceNaoResultItem?>(repeating: nil, count: topMatches.count)
            var nextIndex = 0
            let initialCount = min(Self.maxPixivEnrichConcurrency, topMatches.count)
            while nextIndex < initialCount {
                let idx = nextIndex
                let match = topMatches[idx]
                nextIndex += 1
                group.addTask {
                    let enriched = await Self.enrichLegacyMatch(match, apiClient: apiClient)
                    return (idx, enriched)
                }
            }
            for await (idx, item) in group {
                results[idx] = item
                if nextIndex < topMatches.count {
                    let nextIdx = nextIndex
                    let match = topMatches[nextIdx]
                    nextIndex += 1
                    group.addTask {
                        let enriched = await Self.enrichLegacyMatch(match, apiClient: apiClient)
                        return (nextIdx, enriched)
                    }
                }
            }
            return results.compactMap { $0 }
        }
    }

    private static func enrichLegacyMatch(
        _ match: SauceNaoMatch,
        apiClient: PixivAPIClient
    ) async -> SauceNaoResultItem {
        if let detail = try? await apiClient.getIllustDetail(id: match.illustId, preferCache: true) {
            return SauceNaoResultItem(similarity: match.similarity, illust: detail)
        }
        let fallbackUrl = match.fallbackThumbnailUrl ?? ""
        let fallback = PixivIllust(
            id: match.illustId,
            title: match.fallbackTitle ?? "#\(match.illustId)",
            imageUrls: PixivImageUrls(squareMedium: fallbackUrl, medium: fallbackUrl, large: fallbackUrl),
            user: PixivUser(id: match.fallbackAuthorId ?? 0, name: match.fallbackAuthorName ?? "")
        )
        return SauceNaoResultItem(similarity: match.similarity, illust: fallback)
    }

    /// Unified multi-engine reverse image search supporting SauceNAO, Ascii2D, and Trace.moe.
    public static func searchReverseImage(
        jpegData: Data,
        engine: ReverseSearchEngine,
        apiKey: String? = nil,
        apiClient: PixivAPIClient,
        isDemoMode: Bool
    ) async throws -> [ReverseSearchResultItem] {
        if isDemoMode {
            try? await Task.sleep(nanoseconds: 260_000_000)
            return await demoResults(for: engine, apiClient: apiClient)
        }

        switch engine {
        case .sauceNao:
            let data = try await fetchSauceNaoData(jpegData: jpegData, apiKey: apiKey)
            let rawItems = Array(parseSauceNaoUnifiedItems(from: data).prefix(16))
            return await enrichPixivItems(rawItems, apiClient: apiClient)

        case .ascii2d:
            let rawItems = try await searchAscii2D(jpegData: jpegData)
            return await enrichPixivItems(Array(rawItems.prefix(16)), apiClient: apiClient)

        case .traceMoe:
            return try await searchTraceMoe(jpegData: jpegData)
        }
    }

    // MARK: - SauceNAO Transport

    public static func sauceNaoEndpointURL(outputType: Int? = 2, apiKey: String? = nil) -> URL {
        var components = URLComponents(string: "https://saucenao.com/search.php")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "db", value: "999"),
            URLQueryItem(name: "hide", value: "0"),
            URLQueryItem(name: "numres", value: "16"),
        ]
        if let outputType {
            items.append(URLQueryItem(name: "output_type", value: String(outputType)))
        }
        if let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            items.append(URLQueryItem(name: "api_key", value: trimmed))
        }
        components.queryItems = items
        return components.url!
    }

    /// Builds multipart POST form fields for SauceNAO requests so `api_key` is transmitted in the
    /// POST body rather than exposed in URL query strings, error descriptions, or proxy logs.
    public static func sauceNaoMultipartFormFields(apiKey: String?) -> [String: String] {
        guard let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return [:]
        }
        return ["api_key": trimmed]
    }

    private static func fetchSauceNaoData(jpegData: Data, apiKey: String?) async throws -> Data {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasApiKey = !trimmedKey.isEmpty
        let secrets = hasApiKey ? [trimmedKey] : []

        // Keep `api_key` out of the request URL; pass it strictly inside the multipart POST body.
        let primaryURL = sauceNaoEndpointURL(outputType: 2, apiKey: nil)
        let formFields = sauceNaoMultipartFormFields(apiKey: hasApiKey ? trimmedKey : nil)
        let (data, http) = try await uploadMultipartImage(
            to: primaryURL,
            jpegData: jpegData,
            fieldName: "file",
            formFields: formFields,
            accept: "application/json, text/html;q=0.9, */*;q=0.8",
            timeout: 25,
            secretsToRedact: secrets
        )

        if let err = extractSauceNaoError(from: data, statusCode: http.statusCode, hasApiKey: hasApiKey) {
            // If anonymous JSON endpoint hits 403 without an explicit quota error in JSON,
            // fall back transparently to HTML search with `db=999` before surfacing an error.
            if http.statusCode == 403 && !hasApiKey {
                let fallbackURL = sauceNaoEndpointURL(outputType: nil, apiKey: nil)
                let (htmlData, fallbackHttp) = try await uploadMultipartImage(
                    to: fallbackURL,
                    jpegData: jpegData,
                    fieldName: "file",
                    accept: "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
                    timeout: 25
                )
                if let fallbackErr = extractSauceNaoError(from: htmlData, statusCode: fallbackHttp.statusCode, hasApiKey: false) {
                    throw fallbackErr
                }
                guard (200..<300).contains(fallbackHttp.statusCode) else {
                    throw ReverseSearchError.serverError("SauceNAO 服务暂时不可用（HTTP \(fallbackHttp.statusCode)），请稍后重试或切换 Ascii2D。")
                }
                return htmlData
            }
            throw redactError(err, secrets: secrets)
        }

        if (200..<300).contains(http.statusCode) {
            return data
        }
        throw ReverseSearchError.serverError("SauceNAO 服务返回异常状态码（HTTP \(http.statusCode)），请稍后重试或切换 Ascii2D。")
    }

    /// Inspects HTTP status code and SauceNAO JSON/HTML body for actionable quota, key, or server errors.
    public static func extractSauceNaoError(
        from data: Data,
        statusCode: Int,
        hasApiKey: Bool
    ) -> ReverseSearchError? {
        if statusCode == 429 {
            return .rateLimited(rateLimitMessage(hasApiKey: hasApiKey))
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let header = json["header"] as? [String: Any] {
            let status: Int? = (header["status"] as? Int)
                ?? (header["status"] as? NSNumber)?.intValue
                ?? (header["status"] as? String).flatMap(Int.init)
            let rawMessage = (header["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lower = rawMessage.lowercased()

            if let status, status < 0 {
                if lower.contains("api key") || lower.contains("invalid key") || lower.contains("account type") {
                    return hasApiKey
                        ? .invalidApiKey("SauceNAO 个人 API Key 无效或已停用，请核对后重新填写。")
                        : .rateLimited(rateLimitMessage(hasApiKey: false))
                }
                if status == -2
                    || lower.contains("limit")
                    || lower.contains("exceeded")
                    || lower.contains("30 second")
                    || lower.contains("daily")
                    || lower.contains("too many")
                    || lower.contains("rate") {
                    return .rateLimited(rateLimitMessage(hasApiKey: hasApiKey))
                }
                let detail = rawMessage.isEmpty ? "错误码 \(status)" : rawMessage
                return .serverError("SauceNAO 搜图失败：\(detail)")
            }
        }

        if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            let lower = text.lowercased()
            if lower.contains("daily search limit exceeded")
                || lower.contains("search rate too high")
                || lower.contains("you have reached your daily")
                || lower.contains("exceeded your search limit")
                || lower.contains("too many requests") {
                return .rateLimited(rateLimitMessage(hasApiKey: hasApiKey))
            }
            if lower.contains("invalid api key") || lower.contains("api key is not valid") {
                return .invalidApiKey("SauceNAO 个人 API Key 无效，请检查后重试。")
            }
        }

        if statusCode == 403 {
            return hasApiKey
                ? .invalidApiKey("SauceNAO 拒绝访问（HTTP 403），请检查个人 API Key 或切换 Ascii2D。")
                : .rateLimited(rateLimitMessage(hasApiKey: false))
        }

        return nil
    }

    private static func rateLimitMessage(hasApiKey: Bool) -> String {
        if hasApiKey {
            return "SauceNAO 请求频控或每日配额已达上限，请稍后重试或切换 Ascii2D 搜图"
        }
        return "SauceNAO 今日匿名配额已用尽，可填写个人 API Key 或切换 Ascii2D 搜图"
    }

    // MARK: - SauceNAO Parsers (JSON + Strict HTML)

    /// Parses SauceNAO JSON (`output_type=2`) or HTML responses into Pixiv matches,
    /// strictly stripping `result-hidden` low-similarity junk, filtering by similarity threshold,
    /// and sorting by numeric similarity descending.
    public static func parseRawMatches(from data: Data) -> [SauceNaoMatch] {
        // 1) Preferred JSON (`output_type=2`) format
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = json["results"] as? [[String: Any]] {
            var bestById: [Int: (match: SauceNaoMatch, sim: Double, order: Int)] = [:]
            for (idx, entry) in results.enumerated() {
                let header = entry["header"] as? [String: Any]
                let d = entry["data"] as? [String: Any]
                var illustId: Int? = (d?["pixiv_id"] as? Int) ?? (d?["pixiv_id"] as? NSNumber)?.intValue
                if illustId == nil, let str = d?["pixiv_id"] as? String { illustId = Int(str) }
                if illustId == nil, let extUrls = d?["ext_urls"] as? [String] {
                    for u in extUrls {
                        if let id = extractPixivIllustId(from: u) { illustId = id; break }
                    }
                }
                guard let id = illustId, id > 0 else { continue }

                let simValue = parseJSONSimilarity(header?["similarity"])
                let simText = formatSimilarity(simValue, rawFallback: header?["similarity"] as? String)
                let thumb = header?["thumbnail"] as? String
                let title = (d?["title"] as? String) ?? (d?["source"] as? String)
                let author = extractJSONAuthor(from: d)
                let authorId = (d?["member_id"] as? Int)
                    ?? (d?["member_id"] as? NSNumber)?.intValue
                    ?? (d?["member_id"] as? String).flatMap(Int.init)

                let candidate = SauceNaoMatch(
                    illustId: id,
                    similarity: simText,
                    fallbackTitle: title,
                    fallbackAuthorName: author,
                    fallbackAuthorId: authorId,
                    fallbackThumbnailUrl: thumb
                )
                let score = simValue ?? -1.0
                if let existing = bestById[id] {
                    if score > existing.sim {
                        bestById[id] = (candidate, score, existing.order)
                    }
                } else {
                    bestById[id] = (candidate, score, idx)
                }
            }
            let deduped = bestById.values.sorted(by: { $0.order < $1.order }).map(\.match)
            return filterAndSortBySimilarity(deduped, similarity: \.similarityValue)
        }

        // 2) Strict HTML fallback: strip `result-hidden` completely and never blind-scan raw page links
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let visibleHTML = stripSauceNaoHiddenSection(from: html)
        let blocks = extractSauceNaoVisibleResultBlocks(from: visibleHTML)

        var bestById: [Int: (match: SauceNaoMatch, sim: Double, order: Int)] = [:]
        for (idx, block) in blocks.enumerated() {
            guard let id = extractPixivIllustId(from: block), id > 0 else { continue }
            let rawSim = firstMatch(in: block, pattern: #"class="resultsimilarityinfo"[^>]*>([^<]+)<"#)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let simValue = parseSimilarity(rawSim)
            let simText = formatSimilarity(simValue, rawFallback: rawSim)
            let title = firstMatch(in: block, pattern: #"class="resulttitle"[^>]*>([\s\S]*?)</div>"#)
                .map(stripHTMLTags)
                .flatMap { $0.isEmpty ? nil : $0 }
            let thumb = firstMatch(in: block, pattern: #"class="resultimage"[\s\S]*?<img[^>]+(?:data-src|src)="([^"]+)""#)
            let authorId = firstMatch(in: block, pattern: #"(?:member\.php\?id=|pixiv\.net/(?:[a-z]{2}/)?users/)(\d+)"#)
                .flatMap(Int.init)
            let authorName = firstMatch(
                in: block,
                pattern: #"(?:member\.php\?id=\d+|pixiv\.net/(?:[a-z]{2}/)?users/\d+)[^>]*>([^<]+)<"#
            ).map(stripHTMLTags).flatMap { $0.isEmpty ? nil : $0 }

            let candidate = SauceNaoMatch(
                illustId: id,
                similarity: simText,
                fallbackTitle: title,
                fallbackAuthorName: authorName,
                fallbackAuthorId: authorId,
                fallbackThumbnailUrl: thumb
            )
            let score = simValue ?? -1.0
            if let existing = bestById[id] {
                if score > existing.sim {
                    bestById[id] = (candidate, score, existing.order)
                }
            } else {
                bestById[id] = (candidate, score, idx)
            }
        }

        let deduped = bestById.values.sorted(by: { $0.order < $1.order }).map(\.match)
        return filterAndSortBySimilarity(deduped, similarity: \.similarityValue)
    }

    /// Parses SauceNAO JSON or HTML into unified results (preserving both Pixiv matches and
    /// high-similarity non-Pixiv matches such as Twitter/Danbooru/Yande.re).
    public static func parseSauceNaoUnifiedItems(from data: Data) -> [ReverseSearchResultItem] {
        // 1) JSON (`output_type=2`)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = json["results"] as? [[String: Any]] {
            var bestByKey: [String: (item: ReverseSearchResultItem, sim: Double, order: Int)] = [:]
            for (idx, entry) in results.enumerated() {
                let header = entry["header"] as? [String: Any]
                let d = entry["data"] as? [String: Any]
                let extUrls = (d?["ext_urls"] as? [String]) ?? []

                var pixivId: Int? = (d?["pixiv_id"] as? Int) ?? (d?["pixiv_id"] as? NSNumber)?.intValue
                if pixivId == nil, let str = d?["pixiv_id"] as? String { pixivId = Int(str) }
                if pixivId == nil {
                    for u in extUrls {
                        if let id = extractPixivIllustId(from: u) { pixivId = id; break }
                    }
                }

                let externalURL: String? = pixivId.map { "https://www.pixiv.net/artworks/\($0)" }
                    ?? extUrls.first(where: { $0.hasPrefix("http://") || $0.hasPrefix("https://") })

                guard pixivId != nil || externalURL != nil else { continue }

                let simValue = parseJSONSimilarity(header?["similarity"])
                let simText = formatSimilarity(simValue, rawFallback: header?["similarity"] as? String)
                let thumb = header?["thumbnail"] as? String
                let indexLabel = cleanSauceNaoIndexName(header?["index_name"] as? String)
                let rawTitle = (d?["title"] as? String)
                    ?? (d?["jp_name"] as? String)
                    ?? (d?["eng_name"] as? String)
                    ?? (d?["source"] as? String)
                    ?? (d?["material"] as? String)
                let title: String
                if let rawTitle, !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if let pixivId {
                    title = "Pixiv #\(pixivId)"
                } else {
                    title = indexLabel ?? "站外来源"
                }

                let author = extractJSONAuthor(from: d)
                let subtitleParts = [author, indexLabel].compactMap { val -> String? in
                    guard let val, !val.isEmpty else { return nil }
                    return val
                }
                let subtitle = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")

                let item = ReverseSearchResultItem(
                    engine: .sauceNao,
                    similarity: simText,
                    similarityValue: simValue,
                    title: title,
                    subtitle: subtitle,
                    thumbnailURL: thumb,
                    externalURL: externalURL,
                    pixivIllustId: pixivId,
                    illust: nil
                )
                let dedupeKey = pixivId.map { "pixiv:\($0)" } ?? "url:\(externalURL ?? title)"
                let score = simValue ?? -1.0
                if let existing = bestByKey[dedupeKey] {
                    if score > existing.sim {
                        bestByKey[dedupeKey] = (item, score, existing.order)
                    }
                } else {
                    bestByKey[dedupeKey] = (item, score, idx)
                }
            }
            let deduped = bestByKey.values.sorted(by: { $0.order < $1.order }).map(\.item)
            return filterAndSortBySimilarity(deduped, similarity: \.similarityValue)
        }

        // 2) Strict HTML fallback
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let visibleHTML = stripSauceNaoHiddenSection(from: html)
        let blocks = extractSauceNaoVisibleResultBlocks(from: visibleHTML)

        var bestByKey: [String: (item: ReverseSearchResultItem, sim: Double, order: Int)] = [:]
        for (idx, block) in blocks.enumerated() {
            let pixivId = extractPixivIllustId(from: block)
            let firstExternal = firstMatch(in: block, pattern: #"href="(https?://[^"]+)""#)
            let externalURL = pixivId.map { "https://www.pixiv.net/artworks/\($0)" } ?? firstExternal
            guard pixivId != nil || externalURL != nil else { continue }

            let rawSim = firstMatch(in: block, pattern: #"class="resultsimilarityinfo"[^>]*>([^<]+)<"#)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let simValue = parseSimilarity(rawSim)
            let simText = formatSimilarity(simValue, rawFallback: rawSim)
            let title = firstMatch(in: block, pattern: #"class="resulttitle"[^>]*>([\s\S]*?)</div>"#)
                .map(stripHTMLTags)
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? (pixivId.map { "Pixiv #\($0)" } ?? "SauceNAO 匹配")
            let thumb = firstMatch(in: block, pattern: #"class="resultimage"[\s\S]*?<img[^>]+(?:data-src|src)="([^"]+)""#)
            let authorName = firstMatch(
                in: block,
                pattern: #"(?:member\.php\?id=\d+|pixiv\.net/(?:[a-z]{2}/)?users/\d+)[^>]*>([^<]+)<"#
            ).map(stripHTMLTags).flatMap { $0.isEmpty ? nil : $0 }

            let item = ReverseSearchResultItem(
                engine: .sauceNao,
                similarity: simText,
                similarityValue: simValue,
                title: title,
                subtitle: authorName,
                thumbnailURL: thumb,
                externalURL: externalURL,
                pixivIllustId: pixivId,
                illust: nil
            )
            let dedupeKey = pixivId.map { "pixiv:\($0)" } ?? "url:\(externalURL ?? title)"
            let score = simValue ?? -1.0
            if let existing = bestByKey[dedupeKey] {
                if score > existing.sim {
                    bestByKey[dedupeKey] = (item, score, existing.order)
                }
            } else {
                bestByKey[dedupeKey] = (item, score, idx)
            }
        }
        let deduped = bestByKey.values.sorted(by: { $0.order < $1.order }).map(\.item)
        return filterAndSortBySimilarity(deduped, similarity: \.similarityValue)
    }

    // MARK: - Ascii2D Engine

    private static func searchAscii2D(jpegData: Data) async throws -> [ReverseSearchResultItem] {
        let uploadURL = URL(string: "https://ascii2d.net/search/file")!
        let (data, http) = try await uploadMultipartImage(
            to: uploadURL,
            jpegData: jpegData,
            fieldName: "file",
            accept: "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
            timeout: 25
        )
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        if http.statusCode == 403 || http.statusCode == 429 || http.statusCode == 503
            || isCloudflareChallenge(html) {
            throw ReverseSearchError.rateLimited("Ascii2D 当前触发验证或访问受限，请稍后重试或切换 SauceNAO")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ReverseSearchError.serverError("Ascii2D 服务返回异常（HTTP \(http.statusCode)），请稍后重试")
        }

        let baseURL = http.url ?? URL(string: "https://ascii2d.net")!
        let colorResults = parseAscii2DHTML(html, baseURL: baseURL)
        if !colorResults.isEmpty {
            return colorResults
        }

        // If color search returned no cards and we landed on `/search/color/<hash>`,
        // automatically follow up with feature search (`/search/bovw/<hash>`).
        if let currentStr = http.url?.absoluteString, currentStr.contains("/search/color/"),
           let bovwURL = URL(string: currentStr.replacingOccurrences(of: "/search/color/", with: "/search/bovw/")) {
            var req = URLRequest(url: bovwURL, timeoutInterval: 20)
            req.httpMethod = "GET"
            req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            if let (bovwData, bovwResp) = try? await URLSession.shared.data(for: req),
               let bovwHttp = bovwResp as? HTTPURLResponse,
               (200..<300).contains(bovwHttp.statusCode),
               let bovwHTML = String(data: bovwData, encoding: .utf8) ?? String(data: bovwData, encoding: .isoLatin1) {
                return parseAscii2DHTML(bovwHTML, baseURL: bovwHttp.url ?? baseURL)
            }
        }

        return []
    }

    public static func parseAscii2DHTML(
        _ html: String,
        baseURL: URL? = URL(string: "https://ascii2d.net")
    ) -> [ReverseSearchResultItem] {
        guard let boxRegex = try? NSRegularExpression(
            pattern: #"<div[^>]+class="[^"]*\bitem-box\b[^"]*"[^>]*>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }

        let ns = html as NSString
        let matches = boxRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var results: [ReverseSearchResultItem] = []
        var seen = Set<String>()

        for i in 0..<matches.count {
            let start = matches[i].range.location
            let end = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
            let block = ns.substring(with: NSRange(location: start, length: end - start))

            // Skip the query preview header box which has no `detail-box` or external links
            guard block.range(of: "detail-box", options: .caseInsensitive) != nil else { continue }

            let rawThumb = firstMatch(
                in: block,
                pattern: #"<img[^>]+(?:data-src|src)="([^"]+)""#
            )
            let thumbnailURL = resolveURL(rawThumb, baseURL: baseURL)

            let detailScope: String
            if let range = block.range(of: "detail-box", options: .caseInsensitive) {
                detailScope = String(block[range.lowerBound...])
            } else {
                detailScope = block
            }

            let links = extractLinks(from: detailScope)
            let externalLinks = links.filter { link in
                let lower = link.href.lowercased()
                return (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
                    && !lower.contains("ascii2d.net/")
            }
            guard !externalLinks.isEmpty else { continue }

            var pixivId: Int?
            var workLink: (href: String, text: String)?
            var authorLink: (href: String, text: String)?

            for link in externalLinks {
                if pixivId == nil, let id = extractPixivIllustId(from: link.href) {
                    pixivId = id
                    workLink = link
                    continue
                }
                let lower = link.href.lowercased()
                if authorLink == nil && (
                    lower.contains("pixiv.net/users/")
                    || lower.contains("pixiv.net/member.php")
                    || (workLink != nil && !link.text.isEmpty)
                ) {
                    authorLink = link
                }
                if workLink == nil {
                    workLink = link
                }
            }

            let resolvedExternalURL = pixivId.map { "https://www.pixiv.net/artworks/\($0)" } ?? workLink?.href
            guard let finalExternalURL = resolvedExternalURL else { continue }

            let dedupeKey = pixivId.map { "pixiv:\($0)" } ?? "url:\(finalExternalURL)"
            guard seen.insert(dedupeKey).inserted else { continue }

            let siteLabel = firstMatch(in: detailScope, pattern: #"<small[^>]*>([\s\S]*?)</small>"#)
                .map(stripHTMLTags)
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? hostLabel(from: finalExternalURL)

            let titleText: String
            if let workText = workLink?.text, !workText.isEmpty {
                titleText = workText
            } else if let pixivId {
                titleText = "Pixiv #\(pixivId)"
            } else {
                titleText = siteLabel ?? "Ascii2D 匹配"
            }

            let subtitleParts = [authorLink?.text, siteLabel].compactMap { val -> String? in
                guard let val, !val.isEmpty else { return nil }
                return val
            }
            let subtitle = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")

            results.append(ReverseSearchResultItem(
                engine: .ascii2d,
                similarity: nil,
                similarityValue: nil,
                title: titleText,
                subtitle: subtitle,
                thumbnailURL: thumbnailURL,
                externalURL: finalExternalURL,
                pixivIllustId: pixivId,
                illust: nil
            ))
        }

        return results
    }

    // MARK: - Trace.moe Engine

    private static func searchTraceMoe(jpegData: Data) async throws -> [ReverseSearchResultItem] {
        let endpoint = URL(string: "https://api.trace.moe/search?anilistInfo")!
        var req = URLRequest(url: endpoint, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP/2.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = jpegData

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ReverseSearchError.invalidResponse("Trace.moe 响应异常，请稍后重试")
        }
        switch http.statusCode {
        case 200..<300:
            return try parseTraceMoeJSON(data)
        case 429:
            throw ReverseSearchError.rateLimited("Trace.moe 请求过于频繁，请稍后重试")
        case 402:
            throw ReverseSearchError.rateLimited("Trace.moe 当前配额已用尽，请稍后重试")
        case 400:
            throw ReverseSearchError.invalidResponse("Trace.moe 无法解析该图片，请更换清晰的番剧截图")
        default:
            throw ReverseSearchError.serverError("Trace.moe 服务返回异常（HTTP \(http.statusCode)）")
        }
    }

    public static func parseTraceMoeJSON(_ data: Data) throws -> [ReverseSearchResultItem] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReverseSearchError.invalidResponse("Trace.moe 返回的数据格式无效")
        }
        if let err = json["error"] as? String {
            let trimmed = err.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                throw ReverseSearchError.serverError("Trace.moe 错误：\(trimmed)")
            }
        }
        guard let rawResults = json["result"] as? [[String: Any]] else {
            return []
        }

        var items: [ReverseSearchResultItem] = []
        var seenFrames = Set<String>()

        for entry in rawResults {
            let rawSimCandidate: Double? = (entry["similarity"] as? Double)
                ?? (entry["similarity"] as? NSNumber)?.doubleValue
                ?? (entry["similarity"] as? String).flatMap(Double.init)
            let rawSim = rawSimCandidate.flatMap { $0.isFinite ? $0 : nil }
            let pct: Double? = rawSim.map { $0 <= 1.0 ? ($0 * 100.0) : $0 }
            let simText = formatSimilarity(pct, rawFallback: nil)

            var anilistId: Int?
            var animeTitle: String?
            if let anilist = entry["anilist"] as? [String: Any] {
                anilistId = (anilist["id"] as? Int) ?? (anilist["id"] as? NSNumber)?.intValue
                if let titles = anilist["title"] as? [String: Any] {
                    let candidates = [
                        titles["native"] as? String,
                        titles["romaji"] as? String,
                        titles["english"] as? String,
                    ]
                    animeTitle = candidates
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first(where: { !$0.isEmpty })
                }
            } else if let intId = (entry["anilist"] as? Int) ?? (entry["anilist"] as? NSNumber)?.intValue {
                anilistId = intId
            }

            let filename = (entry["filename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = animeTitle ?? (filename?.isEmpty == false ? filename! : "未知番剧")

            let episodeLabel: String?
            if let epInt = entry["episode"] as? Int {
                episodeLabel = "第 \(epInt) 集"
            } else if let epNum = entry["episode"] as? NSNumber {
                episodeLabel = "第 \(epNum.intValue) 集"
            } else if let epStr = (entry["episode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !epStr.isEmpty {
                episodeLabel = Int(epStr) != nil ? "第 \(epStr) 集" : epStr
            } else {
                episodeLabel = nil
            }

            let rawFromSec = (entry["from"] as? Double) ?? (entry["from"] as? NSNumber)?.doubleValue
            let rawToSec = (entry["to"] as? Double) ?? (entry["to"] as? NSNumber)?.doubleValue
            let fromSec = rawFromSec.flatMap { $0.isFinite ? $0 : nil }
            let toSec = rawToSec.flatMap { $0.isFinite ? $0 : nil }
            let timeRange: String?
            if let fromSec, let toSec {
                let startStr = formatTimestamp(fromSec)
                let endStr = formatTimestamp(toSec)
                timeRange = startStr == endStr ? startStr : "\(startStr) - \(endStr)"
            } else if let fromSec {
                timeRange = formatTimestamp(fromSec)
            } else {
                timeRange = nil
            }

            let subtitleParts = [episodeLabel, timeRange].compactMap { $0 }
            let subtitle = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")

            let previewImage = entry["image"] as? String
            let externalURL = anilistId.flatMap { $0 > 0 ? "https://anilist.co/anime/\($0)" : nil }

            let bucket = safeRoundedInt((fromSec ?? 0) / 2.0, min: 0, max: 1_000_000)
            let dedupeKey = "\(anilistId ?? 0)|\(resolvedTitle)|\(episodeLabel ?? "")|\(bucket)"
            guard seenFrames.insert(dedupeKey).inserted else { continue }

            items.append(ReverseSearchResultItem(
                engine: .traceMoe,
                similarity: simText,
                similarityValue: pct,
                title: resolvedTitle,
                subtitle: subtitle,
                thumbnailURL: previewImage,
                externalURL: externalURL,
                pixivIllustId: nil,
                illust: nil
            ))
        }

        return filterAndSortBySimilarity(items, similarity: \.similarityValue)
    }

    // MARK: - Pixiv Enrichment & Demo Fixtures

    private static func enrichPixivItems(
        _ items: [ReverseSearchResultItem],
        apiClient: PixivAPIClient
    ) async -> [ReverseSearchResultItem] {
        guard !items.isEmpty else { return [] }
        var results = Array<ReverseSearchResultItem?>(repeating: nil, count: items.count)
        var pixivJobs: [(idx: Int, item: ReverseSearchResultItem, pixivId: Int)] = []
        for (idx, item) in items.enumerated() {
            if let pixivId = item.pixivIllustId, pixivId > 0 {
                pixivJobs.append((idx, item, pixivId))
            } else {
                results[idx] = item
            }
        }
        guard !pixivJobs.isEmpty else {
            return items
        }

        await withTaskGroup(of: (Int, ReverseSearchResultItem).self) { group in
            var nextJob = 0
            let initialCount = min(Self.maxPixivEnrichConcurrency, pixivJobs.count)
            while nextJob < initialCount {
                let job = pixivJobs[nextJob]
                nextJob += 1
                group.addTask {
                    let enriched = await Self.enrichSinglePixivItem(job.item, pixivId: job.pixivId, apiClient: apiClient)
                    return (job.idx, enriched)
                }
            }
            for await (idx, enriched) in group {
                results[idx] = enriched
                if nextJob < pixivJobs.count {
                    let job = pixivJobs[nextJob]
                    nextJob += 1
                    group.addTask {
                        let enriched = await Self.enrichSinglePixivItem(job.item, pixivId: job.pixivId, apiClient: apiClient)
                        return (job.idx, enriched)
                    }
                }
            }
        }
        return results.enumerated().map { idx, item in
            item ?? items[idx]
        }
    }

    private static func enrichSinglePixivItem(
        _ item: ReverseSearchResultItem,
        pixivId: Int,
        apiClient: PixivAPIClient
    ) async -> ReverseSearchResultItem {
        if let detail = try? await apiClient.getIllustDetail(id: pixivId, preferCache: true) {
            return ReverseSearchResultItem(
                engine: item.engine,
                similarity: item.similarity,
                similarityValue: item.similarityValue,
                title: detail.title.isEmpty ? item.title : detail.title,
                subtitle: detail.user.name.isEmpty ? item.subtitle : "\(detail.user.name) · #\(detail.id)",
                thumbnailURL: item.thumbnailURL,
                externalURL: item.externalURL ?? "https://www.pixiv.net/artworks/\(detail.id)",
                pixivIllustId: detail.id,
                illust: detail
            )
        }
        let fallbackUrl = item.thumbnailURL ?? ""
        let fallback = PixivIllust(
            id: pixivId,
            title: item.title,
            imageUrls: PixivImageUrls(squareMedium: fallbackUrl, medium: fallbackUrl, large: fallbackUrl),
            user: PixivUser(id: 0, name: item.subtitle ?? "")
        )
        return ReverseSearchResultItem(
            engine: item.engine,
            similarity: item.similarity,
            similarityValue: item.similarityValue,
            title: item.title,
            subtitle: item.subtitle,
            thumbnailURL: item.thumbnailURL,
            externalURL: item.externalURL ?? "https://www.pixiv.net/artworks/\(pixivId)",
            pixivIllustId: pixivId,
            illust: fallback
        )
    }

    private static func demoResults(
        for engine: ReverseSearchEngine,
        apiClient: PixivAPIClient
    ) async -> [ReverseSearchResultItem] {
        let baseMatches = await apiClient.demo.demoSauceNaoMatches()
        switch engine {
        case .sauceNao:
            return baseMatches.map { pair in
                ReverseSearchResultItem(
                    engine: .sauceNao,
                    similarity: pair.similarity,
                    title: pair.illust.title,
                    subtitle: "\(pair.illust.user.name) · #\(pair.illust.id)",
                    thumbnailURL: pair.illust.imageUrls.medium,
                    externalURL: "https://www.pixiv.net/artworks/\(pair.illust.id)",
                    pixivIllustId: pair.illust.id,
                    illust: pair.illust
                )
            }

        case .ascii2d:
            var list: [ReverseSearchResultItem] = baseMatches.prefix(3).map { pair in
                ReverseSearchResultItem(
                    engine: .ascii2d,
                    similarity: nil,
                    title: pair.illust.title,
                    subtitle: "\(pair.illust.user.name) · Pixiv",
                    thumbnailURL: pair.illust.imageUrls.medium,
                    externalURL: "https://www.pixiv.net/artworks/\(pair.illust.id)",
                    pixivIllustId: pair.illust.id,
                    illust: pair.illust
                )
            }
            list.append(ReverseSearchResultItem(
                engine: .ascii2d,
                similarity: nil,
                title: "夕暮れの海辺スケッチ（站外示例）",
                subtitle: "@demo_sketch · X / Twitter",
                thumbnailURL: DemoGalleryCatalog.artworks[6].primaryURLString,
                externalURL: "https://ascii2d.net",
                pixivIllustId: nil,
                illust: nil
            ))
            return list

        case .traceMoe:
            return [
                ReverseSearchResultItem(
                    engine: .traceMoe,
                    similarity: "96.2%",
                    similarityValue: 96.2,
                    title: "星降る山の小さな天文台",
                    subtitle: "第 4 集 · 08:21 - 08:24",
                    thumbnailURL: DemoGalleryCatalog.artworks[0].primaryURLString,
                    externalURL: "https://anilist.co",
                    pixivIllustId: nil,
                    illust: nil
                ),
                ReverseSearchResultItem(
                    engine: .traceMoe,
                    similarity: "89.4%",
                    similarityValue: 89.4,
                    title: "潮風の喫茶店と夏の記録",
                    subtitle: "第 11 集 · 14:05 - 14:08",
                    thumbnailURL: DemoGalleryCatalog.artworks[4].primaryURLString,
                    externalURL: "https://anilist.co",
                    pixivIllustId: nil,
                    illust: nil
                ),
            ]
        }
    }

    // MARK: - Shared Parsing & Filtering Utilities

    public static func extractPixivIllustId(from text: String) -> Int? {
        firstMatch(in: text, pattern: #"(?:illust_id=|pixiv\.net/(?:[a-z]{2}/)?artworks/)(\d+)"#).flatMap(Int.init)
    }

    public static func parseSimilarity(_ text: String?) -> Double? {
        guard let text else { return nil }
        guard let numStr = firstMatch(in: text, pattern: #"(\d+(?:\.\d+)?)"#),
              let value = Double(numStr),
              value.isFinite else { return nil }
        return value
    }

    public static func formatTimestamp(_ seconds: Double) -> String {
        let clamped = safeRoundedInt(seconds, min: 0, max: 359_999)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private static func safeRoundedInt(_ value: Double, min lowerBound: Int, max upperBound: Int) -> Int {
        guard value.isFinite else { return lowerBound }
        let clampedDouble = Swift.min(Swift.max(value, Double(lowerBound)), Double(upperBound))
        return Int(clampedDouble.rounded())
    }

    private static func filterAndSortBySimilarity<T>(
        _ items: [T],
        similarity: (T) -> Double?
    ) -> [T] {
        let indexed = items.enumerated().map { (idx: $0.offset, item: $0.element, sim: similarity($0.element)) }
        let sorted = indexed.sorted { lhs, rhs in
            let l = lhs.sim ?? -1.0
            let r = rhs.sim ?? -1.0
            if l != r { return l > r }
            return lhs.idx < rhs.idx
        }
        let strong = sorted.filter { ($0.sim ?? 0) >= strongSimilarityThreshold }
        if !strong.isEmpty {
            return strong.map(\.item)
        }
        if let best = sorted.first, (best.sim ?? 0) >= fallbackBestSimilarityThreshold {
            return [best.item]
        }
        return []
    }

    private static func stripSauceNaoHiddenSection(from html: String) -> String {
        // SauceNAO wraps low-similarity unrelated matches inside `<div id="result-hidden">` or
        // after `<div id="result-hidden-notification">`. Cut strictly before that marker.
        guard let re = try? NSRegularExpression(
            pattern: #"<div[^>]*\bid=["']result-hidden(?:-notification)?["'][^>]*>"#,
            options: [.caseInsensitive]
        ) else {
            return html
        }
        let ns = html as NSString
        if let match = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(to: match.range.location)
        }
        return html
    }

    private static func extractSauceNaoVisibleResultBlocks(from html: String) -> [String] {
        guard let re = try? NSRegularExpression(
            pattern: #"<div[^>]*\bclass="([^"]*\bresult\b[^"]*)"[^>]*>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = html as NSString
        let matches = re.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var blocks: [String] = []
        for i in 0..<matches.count {
            let classAttr = ns.substring(with: matches[i].range(at: 1)).lowercased()
            if classAttr.contains("hidden") { continue }
            let start = matches[i].range.location
            let end = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
            let block = ns.substring(with: NSRange(location: start, length: end - start))
            // Only accept actual match cards containing `resultsimilarityinfo`
            if block.range(of: "resultsimilarityinfo", options: .caseInsensitive) != nil {
                blocks.append(block)
            }
        }
        return blocks
    }

    private static func parseJSONSimilarity(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d.isFinite ? d : nil }
        if let n = raw as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = raw as? String { return parseSimilarity(s) }
        return nil
    }

    private static func formatSimilarity(_ value: Double?, rawFallback: String?) -> String? {
        if let value {
            return String(format: "%.1f%%", value)
        }
        guard let rawFallback else { return nil }
        let trimmed = rawFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasSuffix("%") ? trimmed : "\(trimmed)%"
    }

    private static func extractJSONAuthor(from dict: [String: Any]?) -> String? {
        guard let dict else { return nil }
        for key in ["member_name", "author_name", "author", "twitter_user_handle"] {
            if let s = dict[key] as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return key == "twitter_user_handle" && !trimmed.hasPrefix("@") ? "@\(trimmed)" : trimmed
                }
            }
        }
        if let creator = dict["creator"] as? String {
            let trimmed = creator.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        } else if let creators = dict["creator"] as? [String], let first = creators.first {
            let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private static func cleanSauceNaoIndexName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // e.g. "Index #5: Pixiv Images - 12345_p0.jpg" -> "Pixiv Images"
        let withoutPrefix = trimmed.replacingOccurrences(
            of: #"^Index\s*#\d+\s*:\s*"#,
            with: "",
            options: .regularExpression
        )
        let sitePart = withoutPrefix.components(separatedBy: " - ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (sitePart?.isEmpty == false) ? sitePart : withoutPrefix
    }

    private static func uploadMultipartImage(
        to url: URL,
        jpegData: Data,
        fieldName: String,
        formFields: [String: String] = [:],
        accept: String,
        timeout: TimeInterval,
        secretsToRedact: [String] = []
    ) async throws -> (Data, HTTPURLResponse) {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in formFields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data(value.utf8))
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"image.jpg\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpegData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            if error is CancellationError {
                throw error
            }
            if let urlError = error as? URLError, urlError.code == .cancelled {
                throw error
            }
            let sanitized = sanitizeErrorText(error.localizedDescription, secrets: secretsToRedact)
            throw ReverseSearchError.serverError(sanitized)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ReverseSearchError.invalidResponse("服务器返回了无效响应")
        }
        return (data, http)
    }

    private static func redactError(_ error: ReverseSearchError, secrets: [String]) -> ReverseSearchError {
        guard !secrets.isEmpty else { return error }
        switch error {
        case .rateLimited(let msg):
            return .rateLimited(sanitizeErrorText(msg, secrets: secrets))
        case .invalidApiKey(let msg):
            return .invalidApiKey(sanitizeErrorText(msg, secrets: secrets))
        case .serverError(let msg):
            return .serverError(sanitizeErrorText(msg, secrets: secrets))
        case .invalidResponse(let msg):
            return .invalidResponse(sanitizeErrorText(msg, secrets: secrets))
        }
    }

    public static func sanitizeErrorText(_ raw: String, secrets: [String] = []) -> String {
        var result = raw.replacingOccurrences(
            of: #"(?i)(api_key=)[^&\s\"']+"#,
            with: "$1***",
            options: .regularExpression
        )
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: "***")
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               encoded != secret {
                result = result.replacingOccurrences(of: encoded, with: "***")
            }
        }
        return result
    }

    private static func isCloudflareChallenge(_ html: String) -> Bool {
        let lower = html.lowercased()
        return lower.contains("cf-browser-verification")
            || lower.contains("just a moment...")
            || lower.contains("checking your browser")
            || lower.contains("cf-challenge")
    }

    private static func extractLinks(from html: String) -> [(href: String, text: String)] {
        guard let re = try? NSRegularExpression(
            pattern: #"<a[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { m in
            let href = decodeHTMLEntities(ns.substring(with: m.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            let text = stripHTMLTags(ns.substring(with: m.range(at: 2)))
            return (href, text)
        }
    }

    private static func resolveURL(_ raw: String?, baseURL: URL?) -> String? {
        guard let raw else { return nil }
        let trimmed = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("data:") else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        if trimmed.hasPrefix("//") {
            return "https:\(trimmed)"
        }
        if let baseURL, let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteString {
            return resolved
        }
        return trimmed
    }

    private static func hostLabel(from urlString: String) -> String? {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return nil }
        if host.contains("pixiv.net") { return "Pixiv" }
        if host.contains("twitter.com") || host.contains("x.com") { return "X / Twitter" }
        if host.contains("danbooru") { return "Danbooru" }
        if host.contains("gelbooru") { return "Gelbooru" }
        if host.contains("yande.re") { return "Yande.re" }
        if host.contains("nicovideo") || host.contains("seiga") { return "NicoNico" }
        return host.replacingOccurrences(of: "www.", with: "")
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
