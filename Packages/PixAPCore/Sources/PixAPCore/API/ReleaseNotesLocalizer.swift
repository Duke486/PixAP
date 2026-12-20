import Foundation

// MARK: - Release History Entry

public struct ReleaseHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public let tagName: String
    public let version: String
    public let htmlURL: String
    public let releaseNotes: String
    public let localizedReleaseNotes: [String: String]
    public let publishedAt: Date?
    public let hasPlatformSpecificNotes: Bool

    public var id: String { tagName }

    public init(
        tagName: String,
        version: String,
        htmlURL: String,
        releaseNotes: String,
        localizedReleaseNotes: [String: String] = [:],
        publishedAt: Date? = nil,
        hasPlatformSpecificNotes: Bool = false
    ) {
        self.tagName = tagName
        self.version = version
        self.htmlURL = htmlURL
        self.releaseNotes = releaseNotes
        self.localizedReleaseNotes = localizedReleaseNotes
        self.publishedAt = publishedAt
        self.hasPlatformSpecificNotes = hasPlatformSpecificNotes
    }

    private enum CodingKeys: String, CodingKey {
        case tagName, version, htmlURL, releaseNotes, localizedReleaseNotes, publishedAt, hasPlatformSpecificNotes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        version = try c.decode(String.self, forKey: .version)
        htmlURL = try c.decode(String.self, forKey: .htmlURL)
        releaseNotes = try c.decode(String.self, forKey: .releaseNotes)
        localizedReleaseNotes = try c.decodeIfPresent([String: String].self, forKey: .localizedReleaseNotes) ?? [:]
        publishedAt = try c.decodeIfPresent(Date.self, forKey: .publishedAt)
        hasPlatformSpecificNotes = try c.decodeIfPresent(Bool.self, forKey: .hasPlatformSpecificNotes) ?? false
    }

    public var hasUsableReleaseNotes: Bool {
        if !releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return localizedReleaseNotes.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func resolvedReleaseNotes(for language: AppLanguage, platform: UpdatePlatform = .current) -> String {
        ReleaseNotesLocalizer.resolve(
            language: language,
            localizedNotes: localizedReleaseNotes,
            fallbackBody: releaseNotes,
            includeMacNotices: platform.includeMacReleaseNotices
        )
    }

    func mergingLocalizedReleaseNotes(
        _ extra: [String: String],
        hasPlatformSpecificNotes extraHasPlatformSpecific: Bool = false
    ) -> ReleaseHistoryEntry {
        guard !extra.isEmpty || (extraHasPlatformSpecific && !hasPlatformSpecificNotes) else { return self }
        var merged = localizedReleaseNotes
        for (k, v) in extra where !v.isEmpty {
            merged[k] = v
        }
        return ReleaseHistoryEntry(
            tagName: tagName,
            version: version,
            htmlURL: htmlURL,
            releaseNotes: releaseNotes,
            localizedReleaseNotes: merged,
            publishedAt: publishedAt,
            hasPlatformSpecificNotes: hasPlatformSpecificNotes || extraHasPlatformSpecific
        )
    }
}

// MARK: - ReleaseUpdateInfo Extensions

public extension ReleaseUpdateInfo {
    var asHistoryEntry: ReleaseHistoryEntry {
        ReleaseHistoryEntry(
            tagName: tagName,
            version: version,
            htmlURL: htmlURL,
            releaseNotes: releaseNotes,
            localizedReleaseNotes: localizedReleaseNotes,
            publishedAt: publishedAt,
            hasPlatformSpecificNotes: hasPlatformSpecificNotes
        )
    }

    var hasUsableReleaseNotes: Bool {
        if !releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return localizedReleaseNotes.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Backfills missing release notes, localized bodies, or publish date from a richer history entry of the same tag.
    func mergingNotes(from entry: ReleaseHistoryEntry) -> ReleaseUpdateInfo {
        guard entry.tagName == tagName else { return self }
        var mergedLocalized = localizedReleaseNotes
        for (k, v) in entry.localizedReleaseNotes where !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if mergedLocalized[k]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                mergedLocalized[k] = v
            }
        }
        let mergedBody = releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? entry.releaseNotes
            : releaseNotes
        let mergedDate = publishedAt ?? entry.publishedAt
        let mergedPlatformNotes = hasPlatformSpecificNotes || entry.hasPlatformSpecificNotes
        let updatedRecent = recentReleases.map { item in
            item.tagName == tagName
                ? ReleaseHistoryEntry(
                    tagName: item.tagName,
                    version: item.version,
                    htmlURL: item.htmlURL,
                    releaseNotes: item.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? mergedBody : item.releaseNotes,
                    localizedReleaseNotes: item.localizedReleaseNotes.merging(mergedLocalized) { current, incoming in
                        current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? incoming : current
                    },
                    publishedAt: item.publishedAt ?? mergedDate,
                    hasPlatformSpecificNotes: item.hasPlatformSpecificNotes || mergedPlatformNotes
                )
                : item
        }
        return ReleaseUpdateInfo(
            tagName: tagName,
            version: version,
            htmlURL: htmlURL,
            releaseNotes: mergedBody,
            localizedReleaseNotes: mergedLocalized,
            recentReleases: updatedRecent,
            publishedAt: mergedDate,
            hasUpdate: hasUpdate,
            macDownloadURL: macDownloadURL,
            macAssetName: macAssetName,
            iosDownloadURL: iosDownloadURL,
            iosAssetName: iosAssetName,
            resolvedPlatform: resolvedPlatform,
            hasPlatformSpecificNotes: mergedPlatformNotes
        )
    }

    // 用户决策：根据客户端当前语言优先展示对应语言的更新日志，缺失时按语言回退链降级至默认 Release 正文。
    func resolvedReleaseNotes(for language: AppLanguage) -> String {
        ReleaseNotesLocalizer.resolve(
            language: language,
            localizedNotes: localizedReleaseNotes,
            fallbackBody: releaseNotes,
            includeMacNotices: resolvedPlatform.includeMacReleaseNotices
        )
    }

    // 用户决策：更新详情页在当前版本日志下方展示最近 5 个版本的更新日志；关于页更新日志直接展示最近 5 个版本。
    func recentHistoryReleases(excludingLatest: Bool = true, limit: Int = ReleaseNotesLocalizer.defaultRecentLimit) -> [ReleaseHistoryEntry] {
        let base = recentReleases.isEmpty ? [asHistoryEntry] : recentReleases
        let filtered = excludingLatest ? base.filter { $0.tagName != tagName } : base
        return Array(filtered.prefix(max(0, limit)))
    }

    internal func mergingLocalizedReleaseNotes(
        _ extra: [String: String],
        hasPlatformSpecificNotes extraHasPlatformSpecific: Bool = false
    ) -> ReleaseUpdateInfo {
        guard !extra.isEmpty || (extraHasPlatformSpecific && !hasPlatformSpecificNotes) else { return self }
        var merged = localizedReleaseNotes
        for (k, v) in extra where !v.isEmpty {
            merged[k] = v
        }
        let mergedPlatformNotes = hasPlatformSpecificNotes || extraHasPlatformSpecific
        let updatedRecent = recentReleases.map { entry in
            entry.tagName == tagName
                ? entry.mergingLocalizedReleaseNotes(extra, hasPlatformSpecificNotes: mergedPlatformNotes)
                : entry
        }
        return ReleaseUpdateInfo(
            tagName: tagName,
            version: version,
            htmlURL: htmlURL,
            releaseNotes: releaseNotes,
            localizedReleaseNotes: merged,
            recentReleases: updatedRecent,
            publishedAt: publishedAt,
            hasUpdate: hasUpdate,
            macDownloadURL: macDownloadURL,
            macAssetName: macAssetName,
            iosDownloadURL: iosDownloadURL,
            iosAssetName: iosAssetName,
            resolvedPlatform: resolvedPlatform,
            hasPlatformSpecificNotes: mergedPlatformNotes
        )
    }
}

// MARK: - Multilingual Release Notes Resolver

// 用户决策：检查更新支持按客户端语言展示对应语言的更新日志；优先读取 Worker 内联的 `localized_bodies` 或 Release 附件 `release-notes.json`，
// 其次兼容解析 Release `body` 中的 Markdown 多语言分节，最终按语言回退链安全降级至默认正文，且不向服务端上传用户语言偏好。
public enum ReleaseNotesLocalizer {
    public static let assetFileName = "release-notes.json"
    public static let maxAssetBytes = 128 * 1024
    public static let defaultRecentLimit = 5
    public static let releasesListAPI = URL(string: "https://api.github.com/repos/Duke486/PixAP/releases?per_page=15")!
    private static let repoPrefixLowercased = "/duke486/pixap/releases/download/"

    /// Normalizes common BCP-47 tags and localized section headings into PixAP's 5 canonical `acceptLanguage` keys.
    public static func normalizeLanguageKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip optional trailing parenthetical tag like "简体中文 (zh-CN)" or "English（en-US）".
        let baseHeading: String = {
            if let parenIdx = trimmed.firstIndex(where: { $0 == "(" || $0 == "（" }) {
                let prefix = trimmed[..<parenIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty {
                    return prefix
                }
            }
            return trimmed
        }()

        for candidate in [trimmed, baseHeading] {
            let cleaned = candidate
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "_", with: "-")
            switch cleaned {
            case "en", "en-us", "en-gb", "english":
                return AppLanguage.enUS.acceptLanguage
            case "zh", "zh-cn", "zh-hans", "zh-sg", "简体中文", "中文", "中文（简体）", "中文(简体)":
                return AppLanguage.zhCN.acceptLanguage
            case "zh-tw", "zh-hant", "zh-hk", "zh-mo", "繁體中文", "繁体中文", "中文（繁體）", "中文(繁體)":
                return AppLanguage.zhTW.acceptLanguage
            case "ja", "ja-jp", "jp", "japanese", "日本語", "日文":
                return AppLanguage.ja.acceptLanguage
            case "ko", "ko-kr", "kr", "korean", "한국어", "韩文", "韓文":
                return AppLanguage.ko.acceptLanguage
            default:
                continue
            }
        }
        return nil
    }

    public static func fallbackKeys(for language: AppLanguage) -> [String] {
        switch language {
        case .enUS:
            return [AppLanguage.enUS.acceptLanguage]
        case .zhCN:
            return [AppLanguage.zhCN.acceptLanguage, AppLanguage.zhTW.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .zhTW:
            return [AppLanguage.zhTW.acceptLanguage, AppLanguage.zhCN.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .ja:
            return [AppLanguage.ja.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .ko:
            return [AppLanguage.ko.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        }
    }

    /// Parses a `release-notes.json` payload (top-level map, nested `localized_bodies`/`notes`,
    /// or with optional per-platform overrides under `"platforms"`).
    public static func parseLocalizedJSON(_ data: Data, platform: UpdatePlatform = .current) -> [String: String] {
        parsePlatformReleaseNotesJSON(data, for: platform).notes
    }

    public static func parseLocalizedJSONDictionary(_ raw: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in raw {
            guard let text = value as? String,
                  let normalizedKey = normalizeLanguageKey(key) else {
                continue
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result[normalizedKey] = trimmed
            }
        }
        return result
    }

    /// Extracts localized Markdown sections separated by top-level `#` or `##` language headings
    /// (e.g. `## English`, `## 简体中文`, `## 日本語`). Requires at least 2 distinct language sections
    /// so single-language release notes are never accidentally truncated.
    public static func extractLocalizedSections(fromMarkdown markdown: String) -> [String: String] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var sections: [(key: String, lines: [String])] = []
        var activeFence: Character?
        var currentKey: String?
        var currentLines: [String] = []

        func flushCurrent() {
            guard let key = currentKey else { return }
            sections.append((key: key, lines: currentLines))
            currentKey = nil
            currentLines.removeAll()
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let fenceChar = detectFenceCharacter(trimmed) {
                if activeFence == nil {
                    activeFence = fenceChar
                } else if activeFence == fenceChar {
                    activeFence = nil
                }
                if currentKey != nil {
                    currentLines.append(rawLine)
                }
                continue
            }

            if activeFence == nil, let headingKey = parseLanguageSectionHeading(trimmed) {
                flushCurrent()
                currentKey = headingKey
                continue
            }

            if currentKey != nil {
                currentLines.append(rawLine)
            }
        }
        flushCurrent()

        var map: [String: String] = [:]
        for section in sections {
            let cleaned = trimSectionBody(section.lines)
            if !cleaned.isEmpty, map[section.key] == nil {
                map[section.key] = cleaned
            }
        }
        return map.count >= 2 ? map : [:]
    }

    /// Resolves the best release notes string for the requested `AppLanguage`.
    /// Merges Markdown multi-language sections from `fallbackBody` with explicit `localizedNotes`
    /// (explicit entries override same-language Markdown sections), so a bilingual Release body
    /// (`zh-CN` + `en-US`) can work standalone or be complemented by `release-notes.json`.
    public static func resolve(
        language: AppLanguage,
        localizedNotes: [String: String],
        fallbackBody: String,
        includeMacNotices: Bool = defaultIncludeMacNotices
    ) -> String {
        var combined = extractLocalizedSections(fromMarkdown: fallbackBody)
        for (key, value) in normalizeLocalizedMap(localizedNotes) {
            combined[key] = value
        }

        let resolved: String
        if !combined.isEmpty {
            if let hit = fallbackKeys(for: language).compactMap({ combined[$0] }).first(where: { !$0.isEmpty }) {
                resolved = hit
            } else if let anyMatched = combined.values.first(where: { !$0.isEmpty }) {
                resolved = anyMatched
            } else {
                resolved = fallbackBody.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            resolved = fallbackBody.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return stripMacLimitedSupportNotices(from: resolved, includeMacNotices: includeMacNotices)
    }

    /// Strictly validates a GitHub Release download URL pointing to `https://github.com/Duke486/PixAP/releases/download/...`.
    public static func sanitizeAssetDownloadURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\\"),
              let url = URL(string: trimmed),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              url.scheme?.lowercased() == "https",
              components.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              components.host?.lowercased() == "github.com",
              url.user == nil,
              components.user == nil,
              url.password == nil,
              components.password == nil,
              (url.port == nil || url.port == 443),
              (components.port == nil || components.port == 443) else {
            return nil
        }
        let segments = components.path.split(separator: "/")
        if segments.contains("..") || segments.contains(".") {
            return nil
        }
        guard components.path.lowercased().hasPrefix(repoPrefixLowercased) else {
            return nil
        }
        return url
    }

    public static func releaseNotesAssetURLs(
        fromGitHubReleaseJSON json: [String: Any],
        platform: UpdatePlatform = .current
    ) -> (shared: URL?, dedicated: URL?) {
        guard let assets = json["assets"] as? [[String: Any]] else { return (nil, nil) }
        var sharedURL: URL?
        var bestDedicated: (priority: Int, url: URL)?
        let dedicatedNames = platform.dedicatedNotesAssetNames
        for asset in assets {
            guard let rawName = asset["name"] as? String,
                  let url = sanitizeAssetDownloadURL(asset["browser_download_url"] as? String) else {
                continue
            }
            let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == assetFileName, sharedURL == nil {
                sharedURL = url
            } else if let idx = dedicatedNames.firstIndex(of: lower) {
                if bestDedicated == nil || idx < bestDedicated!.priority {
                    bestDedicated = (idx, url)
                }
            }
        }
        return (sharedURL, bestDedicated?.url)
    }

    public static func releaseNotesAssetURL(
        fromGitHubReleaseJSON json: [String: Any],
        platform: UpdatePlatform = .current
    ) -> URL? {
        let urls = releaseNotesAssetURLs(fromGitHubReleaseJSON: json, platform: platform)
        return urls.dedicated ?? urls.shared
    }

    public static func defaultAssetURL(forTag tag: String) -> URL? {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("..") else { return nil }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmed
        return sanitizeAssetDownloadURL("https://github.com/Duke486/PixAP/releases/download/\(encoded)/\(assetFileName)")
    }

    public static func fetchLocalizedNotes(
        from url: URL,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async -> [String: String] {
        await fetchLocalizedNotesWithMeta(from: url, platform: platform, session: session).notes
    }

    private static func fetchLocalizedNotesWithMeta(
        from url: URL,
        platform: UpdatePlatform,
        session: URLSession
    ) async -> (notes: [String: String], hasPlatformSpecific: Bool) {
        guard sanitizeAssetDownloadURL(url.absoluteString) != nil else { return ([:], false) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= maxAssetBytes else {
                return ([:], false)
            }
            return parsePlatformReleaseNotesJSON(data, for: platform)
        } catch {
            return ([:], false)
        }
    }

    static func enrichFromGitHubPayload(
        _ info: ReleaseUpdateInfo,
        payloadData: Data,
        platform: UpdatePlatform = .current,
        session: URLSession
    ) async -> ReleaseUpdateInfo {
        guard info.localizedReleaseNotes.isEmpty,
              (info.hasUpdate || !info.hasUsableReleaseNotes),
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return info
        }
        let urls = releaseNotesAssetURLs(fromGitHubReleaseJSON: json, platform: platform)
        guard urls.shared != nil || urls.dedicated != nil else { return info }
        var merged: [String: String] = [:]
        var hasPlatformSpecific = info.hasPlatformSpecificNotes
        if let sharedURL = urls.shared {
            let result = await fetchLocalizedNotesWithMeta(from: sharedURL, platform: platform, session: session)
            merged.merge(result.notes) { _, incoming in incoming }
            if result.hasPlatformSpecific { hasPlatformSpecific = true }
        }
        if let dedicatedURL = urls.dedicated {
            let result = await fetchLocalizedNotesWithMeta(from: dedicatedURL, platform: platform, session: session)
            if !result.notes.isEmpty {
                merged.merge(result.notes) { _, incoming in incoming }
                hasPlatformSpecific = true
            }
        }
        return info.mergingLocalizedReleaseNotes(merged, hasPlatformSpecificNotes: hasPlatformSpecific)
    }

    static func enrichFromDefaultAsset(
        _ info: ReleaseUpdateInfo,
        platform: UpdatePlatform = .current,
        session: URLSession
    ) async -> ReleaseUpdateInfo {
        guard info.localizedReleaseNotes.isEmpty,
              (info.hasUpdate || !info.hasUsableReleaseNotes),
              let assetURL = defaultAssetURL(forTag: info.tagName) else {
            return info
        }
        let result = await fetchLocalizedNotesWithMeta(from: assetURL, platform: platform, session: session)
        return info.mergingLocalizedReleaseNotes(result.notes, hasPlatformSpecificNotes: result.hasPlatformSpecific)
    }

    static func parseRecentReleasesArray(
        _ rawList: Any?,
        limit: Int = 6,
        platform: UpdatePlatform = .current
    ) -> [ReleaseHistoryEntry] {
        guard let list = rawList as? [[String: Any]] else { return [] }
        var entries: [ReleaseHistoryEntry] = []
        var seenTags = Set<String>()
        for item in list {
            guard let rawTag = item["tag_name"] as? String else { continue }
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { continue }
            if (item["draft"] as? Bool) == true || (item["prerelease"] as? Bool) == true || UpdateClient.isPrereleaseTag(tag) {
                continue
            }
            guard UpdateClient.isReleaseJSONEligible(item, for: platform) else { continue }
            guard seenTags.insert(tag).inserted else { continue }
            let htmlURL = UpdateClient.sanitizeReleaseURL(item["html_url"] as? String)
            let body = (item["body"] as? String) ?? ""
            let localized = (item["localized_bodies"] as? [String: Any]).map(parseLocalizedJSONDictionary) ?? [:]
            let publishedRaw = (item["published_at"] as? String) ?? (item["created_at"] as? String)
            let publishedAt = publishedRaw.flatMap(UpdateClient.parseISO8601Date(_:))
            let cleanVersion = UpdateClient.stripLeadingV(tag)
            let hasPlatformNotes = (item["has_platform_notes"] as? Bool) ?? false
            entries.append(
                ReleaseHistoryEntry(
                    tagName: tag,
                    version: cleanVersion,
                    htmlURL: htmlURL,
                    releaseNotes: body,
                    localizedReleaseNotes: localized,
                    publishedAt: publishedAt,
                    hasPlatformSpecificNotes: hasPlatformNotes
                )
            )
            if entries.count >= max(1, limit) { break }
        }
        return entries
    }

    public static func parseGitHubReleasesList(
        _ data: Data,
        limit: Int = 6,
        platform: UpdatePlatform = .current
    ) throws -> [ReleaseHistoryEntry] {
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let array = obj as? [[String: Any]] else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub releases list payload")
        }
        return parseRecentReleasesArray(array, limit: limit, platform: platform)
    }

    /// Fetches up to `limit` recent stable releases (with localized release notes) for the
    /// About Changelog view and Update Detail history section. Never sends `?f=` active counting flags.
    public static func fetchRecentReleases(
        allowAnonymousEndpoint: Bool = true,
        anonymousEndpointOverride: URL? = nil,
        limit: Int = defaultRecentLimit,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> [ReleaseHistoryEntry] {
        let targetCount = max(1, limit)
        var lastError: Error?
        var degradedAnonymousFallback: [ReleaseHistoryEntry] = []

        if allowAnonymousEndpoint, let endpoint = anonymousEndpointOverride ?? UpdateClient.anonymousUpdateEndpoint {
            do {
                let req = UpdateClient.buildAnonymousUpdateRequest(endpoint: endpoint, pendingPeriod: [], etag: nil)
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                   let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let platformRecent: [ReleaseHistoryEntry] = UpdateClient.extractPlatformPayload(from: json, for: platform)
                        .map { parseRecentReleasesArray($0["recent_releases"], limit: targetCount, platform: platform) } ?? []
                    let recent = !platformRecent.isEmpty
                        ? platformRecent
                        : parseRecentReleasesArray(json["recent_releases"], limit: targetCount, platform: platform)
                    if !recent.isEmpty {
                        if recent.first?.hasUsableReleaseNotes == true {
                            return recent
                        }
                        degradedAnonymousFallback = recent
                    } else if let single = try? UpdateClient.parseReleasePayload(data, currentVersion: "0.0.0", platform: platform) {
                        let entry = single.asHistoryEntry
                        if entry.hasUsableReleaseNotes {
                            return [entry]
                        }
                        degradedAnonymousFallback = [entry]
                    }
                }
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                lastError = error
            }
        }

        // Fallback 1: GitHub Releases List API (enriches any release that carries `release-notes.json` or dedicated platform notes).
        do {
            var req = URLRequest(url: releasesListAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            req.httpShouldHandleCookies = false
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub releases list HTTP status")
            }
            let rawArray = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
            let entries = try parseGitHubReleasesList(data, limit: targetCount, platform: platform)
            if !entries.isEmpty {
                var assetURLsByTag: [String: (shared: URL?, dedicated: URL?)] = [:]
                for item in rawArray {
                    if let rawTag = item["tag_name"] as? String {
                        let urls = releaseNotesAssetURLs(fromGitHubReleaseJSON: item, platform: platform)
                        if urls.shared != nil || urls.dedicated != nil {
                            assetURLsByTag[rawTag.trimmingCharacters(in: .whitespacesAndNewlines)] = urls
                        }
                    }
                }
                return await enrichHistoryEntries(entries, assetURLsByTag: assetURLsByTag, probeDefaultAsset: false, platform: platform, session: session)
            }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            lastError = error
        }

        // Fallback 2: GitHub releases.atom feed.
        do {
            var req = URLRequest(url: UpdateClient.releasesAtomURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            req.httpShouldHandleCookies = false
            req.setValue("application/atom+xml, application/xml, text/xml;q=0.9", forHTTPHeaderField: "Accept")
            req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub Atom feed HTTP status")
            }
            let info = try UpdateClient.parseAtomFeed(data, currentVersion: "0.0.0", platform: platform)
            let entries = Array(info.recentReleases.prefix(targetCount))
            if !entries.isEmpty {
                return await enrichHistoryEntries(entries, assetURLsByTag: [:], probeDefaultAsset: true, platform: platform, session: session)
            }
            return [info.asHistoryEntry]
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            if !degradedAnonymousFallback.isEmpty {
                return await enrichHistoryEntries(
                    degradedAnonymousFallback,
                    assetURLsByTag: [:],
                    probeDefaultAsset: true,
                    platform: platform,
                    session: session
                )
            }
            throw lastError ?? error
        }
    }

    private static func enrichHistoryEntries(
        _ entries: [ReleaseHistoryEntry],
        assetURLsByTag: [String: (shared: URL?, dedicated: URL?)],
        probeDefaultAsset: Bool,
        platform: UpdatePlatform,
        session: URLSession
    ) async -> [ReleaseHistoryEntry] {
        await withTaskGroup(of: (Int, ReleaseHistoryEntry).self) { group in
            for (idx, entry) in entries.enumerated() {
                group.addTask {
                    guard entry.localizedReleaseNotes.isEmpty else { return (idx, entry) }
                    let urls = assetURLsByTag[entry.tagName]
                        ?? (probeDefaultAsset ? (defaultAssetURL(forTag: entry.tagName), nil) : (nil, nil))
                    guard urls.shared != nil || urls.dedicated != nil else { return (idx, entry) }
                    var merged: [String: String] = [:]
                    var hasPlatformSpecific = entry.hasPlatformSpecificNotes
                    if let sharedURL = urls.shared {
                        let result = await fetchLocalizedNotesWithMeta(from: sharedURL, platform: platform, session: session)
                        merged.merge(result.notes) { _, incoming in incoming }
                        if result.hasPlatformSpecific { hasPlatformSpecific = true }
                    }
                    if let dedicatedURL = urls.dedicated {
                        let result = await fetchLocalizedNotesWithMeta(from: dedicatedURL, platform: platform, session: session)
                        if !result.notes.isEmpty {
                            merged.merge(result.notes) { _, incoming in incoming }
                            hasPlatformSpecific = true
                        }
                    }
                    return (idx, entry.mergingLocalizedReleaseNotes(merged, hasPlatformSpecificNotes: hasPlatformSpecific))
                }
            }
            var ordered = entries
            for await (idx, updated) in group {
                ordered[idx] = updated
            }
            return ordered
        }
    }

    /// Deterministic 5-version sample changelog for DemoMode & Debug Menu preview.
    public static func simulatedRecentReleases(
        latestVersion: String,
        latestDate: Date = Date(),
        count: Int = 6
    ) -> [ReleaseHistoryEntry] {
        let parts = latestVersion.split(separator: ".").compactMap { Int($0) }
        let major = parts.indices.contains(0) ? parts[0] : 2
        let minor = parts.indices.contains(1) ? parts[1] : 5
        let patch = parts.indices.contains(2) ? parts[2] : 0

        let templates: [(zhCN: String, zhTW: String, enUS: String, ja: String, ko: String)] = [
            (
                zhCN: "- 支持按客户端语言展示多语言更新日志。\n- 关于页新增「更新日志」，随时回顾近期版本变更。",
                zhTW: "- 支援依用戶端語言顯示多語言更新日誌。\n- 關於頁新增「更新日誌」，隨時回顧近期版本變更。",
                enUS: "- Added localized release notes matching your app language.\n- Added a Changelog entry in About to browse recent releases anytime.",
                ja: "- アプリ言語に応じた多言語リリースノート表示に対応しました。\n- 「このアプリについて」に更新履歴を追加しました。",
                ko: "- 앱 언어에 맞춘 다국어 업데이트 기록 표시를 지원합니다.\n- 정보 화면에 업데이트 기록 항목을 추가했습니다."
            ),
            (
                zhCN: "- 优化画师主页滚动布局与头像封面自适应约束。\n- 改进评论区翻译切换按钮的图标留白。",
                zhTW: "- 最佳化畫師主頁捲動版面與頭像封面自適應約束。\n- 改進評論區翻譯切換按鈕的圖示留白。",
                enUS: "- Improved artist profile scrolling stability and responsive header sizing.\n- Refined translate toggle spacing in artwork comments.",
                ja: "- 作者プロフィールのスクロール安定性とヘッダー幅制御を改善しました。\n- コメント欄の翻訳切替アイコン余白を調整しました。",
                ko: "- 작가 프로필 스크롤 안정성과 헤더 반응형 레이아웃을 개선했습니다.\n- 댓글 번역 전환 아이콘 여백을 다듬었습니다."
            ),
            (
                zhCN: "- 新增精细冷启动页面设置，支持直达首页或速览指定分栏。\n- 优化离线翻译包下载进度提示与错误恢复。",
                zhTW: "- 新增精細冷啟動頁面設定，支援直達首頁或速覽指定分欄。\n- 最佳化離線翻譯包下載進度提示與錯誤恢復。",
                enUS: "- Added fine-grained launch tab selection across Home and QuickView.\n- Improved offline translation pack download progress and retry recovery.",
                ja: "- 起動時に開くホームやクイックビューのタブを細かく指定できるようになりました。\n- オフライン翻訳パックの進捗表示を改善しました。",
                ko: "- 실행 시 열 홈 및 퀵뷰 하위 탭을 세밀하게 지정할 수 있습니다.\n- 오프라인 번역 팩 다운로드 진행 표시를 개선했습니다."
            ),
            (
                zhCN: "- 精简网络连接模式，移除已失效的旧版连接选项。\n- 改进 SideStore / AltStore 更新引导体验。",
                zhTW: "- 精簡網路連線模式，移除已失效的舊版連線選項。\n- 改進 SideStore / AltStore 更新引導體驗。",
                enUS: "- Streamlined network connection modes and removed deprecated legacy routes.\n- Improved one-tap update handoff for SideStore and AltStore.",
                ja: "- ネットワーク接続モードを整理し、非推奨ルートを削除しました。\n- SideStore / AltStore への更新連携を改善しました。",
                ko: "- 네트워크 연결 모드를 간소화하고 구식 경로를 제거했습니다.\n- SideStore / AltStore 업데이트 연동을 개선했습니다."
            ),
            (
                zhCN: "- 新增纯本地浏览统计与年度回忆海报工坊。\n- 完善完整设置与数据备份导出及导入适配。",
                zhTW: "- 新增純本地瀏覽統計與年度回憶海報工坊。\n- 完善完整設定與資料備份匯出及匯入適配。",
                enUS: "- Added 100% local browsing stats and shareable recap posters.\n- Enhanced full settings and local data backup export/import.",
                ja: "- 完全ローカルの閲覧統計とリキャップポスター作成機能を追加しました。\n- 設定とローカルデータの一括バックアップ機能を強化しました。",
                ko: "- 100% 기기 내 열람 통계와 공유용 리캡 포스터 기능을 추가했습니다.\n- 설정 및 로컬 데이터 통합 백업/복원을 강화했습니다."
            ),
        ]

        var results: [ReleaseHistoryEntry] = []
        let total = max(1, count)
        for i in 0..<total {
            let v: String
            if i == 0 {
                v = latestVersion
            } else if patch >= i {
                v = "\(major).\(minor).\(patch - i)"
            } else {
                let backMinor = max(0, minor - (i - patch))
                v = "\(major).\(backMinor).0"
            }
            let tag = "v\(v)"
            let date = Calendar.current.date(byAdding: .day, value: -(i * 9), to: latestDate) ?? latestDate
            let localized: [String: String]
            if i == 0 {
                localized = simulatedLocalizedNotes(tag: tag)
            } else {
                let tpl = templates[(i - 1) % templates.count]
                localized = [
                    AppLanguage.zhCN.acceptLanguage: tpl.zhCN,
                    AppLanguage.zhTW.acceptLanguage: tpl.zhTW,
                    AppLanguage.enUS.acceptLanguage: tpl.enUS,
                    AppLanguage.ja.acceptLanguage: tpl.ja,
                    AppLanguage.ko.acceptLanguage: tpl.ko,
                ]
            }
            results.append(
                ReleaseHistoryEntry(
                    tagName: tag,
                    version: v,
                    htmlURL: UpdateClient.latestReleaseWebURL,
                    releaseNotes: localized[AppLanguage.enUS.acceptLanguage] ?? "",
                    localizedReleaseNotes: localized,
                    publishedAt: date
                )
            )
        }
        return results
    }

    /// Deterministic multi-language preview notes for Debug Menu simulation and DemoMode UI verification.
    public static func simulatedLocalizedNotes(tag: String) -> [String: String] {
        [
            AppLanguage.enUS.acceptLanguage: """
            ## Simulated Update Preview (\(tag))

            ### Formatting Sample
            - **Sample Item 1**: Placeholder text used to verify *emphasis*, **bold**, and `inline code` layout.
            - **Sample Item 2**: Not an actual release note — generated locally for debug UI inspection only.

            > Debug preview only. Real updates will display the official GitHub Release notes here.
            """,
            AppLanguage.zhCN.acceptLanguage: """
            ## 模拟更新预览（\(tag)）

            ### 排版测试示例
            - **示例条目一**：用于检查标题、列表、**加粗**与`行内代码`的排版效果。
            - **示例条目二**：此处仅为本地生成的调试占位文字，不代表实际版本的更新内容。

            > 仅供调试预览使用；实际检测到新版本时，此处会展示正式的发行说明。
            """,
            AppLanguage.zhTW.acceptLanguage: """
            ## 模擬更新預覽（\(tag)）

            ### 排版範例
            - **範例項目一**：用於確認標題、清單、**粗體**與`行內程式碼`的顯示效果。
            - **範例項目二**：此處僅為本地產生的測試佔位文字，並非實際版本更新紀錄。

            > 僅供除錯介面預覽使用；正式檢查到新版本時，這裡會顯示真實的發行說明。
            """,
            AppLanguage.ja.acceptLanguage: """
            ## テスト用アップデート表示（\(tag)）

            ### 表示サンプル
            - **サンプル項目 1**：見出し・箇条書き・**太字**・`インラインコード` の表示確認用テキストです。
            - **サンプル項目 2**：実際の変更内容ではなく、デバッグ表示専用のダミー文言です。

            > これは UI 確認用のダミー表示です。実際の更新時には公式リリースノートが表示されます。
            """,
            AppLanguage.ko.acceptLanguage: """
            ## 모의 업데이트 미리보기 (\(tag))

            ### 서식 테스트 예시
            - **예시 항목 1**: 제목, 목록, **굵게**, `인라인 코드` 표시를 확인하기 위한 테스트 문구입니다.
            - **예시 항목 2**: 실제 변경 사항이 아닌 디버그 미리보기 전용 임시 텍스트입니다.

            > 디버그 화면 확인용 예시입니다. 실제 업데이트 시 공식 릴리스 노트가 표시됩니다.
            """,
        ]
    }

    private static func normalizeLocalizedMap(_ raw: [String: String]) -> [String: String] {
        guard !raw.isEmpty else { return [:] }
        var normalized: [String: String] = [:]
        for (key, value) in raw {
            guard let canonical = normalizeLanguageKey(key) else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                normalized[canonical] = trimmed
            }
        }
        return normalized
    }

    private static func detectFenceCharacter(_ trimmed: String) -> Character? {
        if trimmed.hasPrefix("```") { return "`" }
        if trimmed.hasPrefix("~~~") { return "~" }
        return nil
    }

    private static func parseLanguageSectionHeading(_ trimmed: String) -> String? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard hashes == 1 || hashes == 2 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizeLanguageKey(title)
    }

    private static func trimSectionBody(_ rawLines: [String]) -> String {
        var lines = rawLines
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isHorizontalRule(trimmed) {
                lines.removeLast()
            } else {
                break
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }
}

public extension UpdateClient {
    // 用户决策：调试菜单「假装有新版本」默认把获取到的当前最新版本作为新版来假装；若无法获取最新发行版（含离线或演示模式），再回退展示本地纯示例性排版占位文案。
    static func simulatedRelease(
        fromLatest latest: ReleaseUpdateInfo?,
        currentVersion: String,
        language: AppLanguage = .zhCN,
        publishedAt: Date = Date()
    ) -> ReleaseUpdateInfo {
        if let latest {
            return latest.asSimulatedUpdate()
        }
        return simulatedRelease(
            currentVersion: currentVersion,
            language: language,
            publishedAt: publishedAt
        )
    }

    /// Generates a deterministic, harmless local Release payload for Debug Menu simulation
    /// and DemoMode preview testing (supports simple Markdown formatting).
    static func simulatedRelease(
        currentVersion: String,
        language: AppLanguage = .zhCN,
        publishedAt: Date = Date()
    ) -> ReleaseUpdateInfo {
        let parsed = parseSemver(currentVersion)
        let nextVersion = "\(parsed[0]).\(parsed[1] + 1).0"
        let tag = "v\(nextVersion)"
        let localizedNotes = ReleaseNotesLocalizer.simulatedLocalizedNotes(tag: tag)
        let fallback = localizedNotes[language.acceptLanguage] ?? localizedNotes[AppLanguage.enUS.acceptLanguage] ?? ""
        let recent = ReleaseNotesLocalizer.simulatedRecentReleases(latestVersion: nextVersion, latestDate: publishedAt, count: 6)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: nextVersion,
            htmlURL: latestReleaseWebURL,
            releaseNotes: fallback,
            localizedReleaseNotes: localizedNotes,
            recentReleases: recent,
            publishedAt: publishedAt,
            hasUpdate: true
        )
    }
}
