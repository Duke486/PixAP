import Foundation

// MARK: - Subscription Feed Mixing Engine (Rate-Limited, Viewport-Locked, Dual-Mode)

public enum SubscriptionFeedSourceKey: Hashable, Sendable {
    case tag(String)
    case creator(Int)
}

public enum SubscriptionFeedSource: Equatable, Hashable, Sendable {
    case tag(SubscriptionTagItem)
    case creator(SubscriptionCreatorItem)

    public var key: SubscriptionFeedSourceKey {
        switch self {
        case .tag(let item): return .tag(item.id)
        case .creator(let item): return .creator(item.userId)
        }
    }
}

public struct SubscriptionFeedPageResult<Item: Sendable>: Sendable {
    public let items: [Item]
    public let nextURL: String?

    public init(items: [Item], nextURL: String?) {
        self.items = items
        self.nextURL = nextURL
    }
}

/// Abstract data source so `SubscriptionFeedEngine` runs identically against `PixivAPIClient` in
/// production and deterministic fake sources in unit tests.
public protocol SubscriptionFeedDataSource: Sendable {
    func fetchIllustTagPage(
        tag: SubscriptionTagItem,
        filter: SubscriptionFilterConfig,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivIllust>

    func fetchIllustCreatorPage(
        creator: SubscriptionCreatorItem,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivIllust>

    func fetchNovelTagPage(
        tag: SubscriptionTagItem,
        filter: SubscriptionFilterConfig,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivNovel>

    func fetchNovelCreatorPage(
        creator: SubscriptionCreatorItem,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivNovel>
}

/// Thread-safe short-TTL per-source page cache shared across `SubscriptionFeedEngine` runs
/// (list switching, preview, and filter tweaks reuse already-fetched source pages without re-hitting Pixiv).
public actor SubscriptionSourcePageCache {
    public static let shared = SubscriptionSourcePageCache()

    private struct IllustEntry {
        let result: SubscriptionFeedPageResult<PixivIllust>
        let storedAt: Date
    }

    private struct NovelEntry {
        let result: SubscriptionFeedPageResult<PixivNovel>
        let storedAt: Date
    }

    public struct FetchToken: Sendable {
        public let epoch: UInt64
        public let version: UInt64
    }

    private let ttl: TimeInterval = 300 // 5 minutes
    private let maxEntries = 180
    private var invalidationEpoch: UInt64 = 0
    private var keyVersions: [String: UInt64] = [:]
    private var illustPages: [String: IllustEntry] = [:]
    private var novelPages: [String: NovelEntry] = [:]

    /// Captures the current epoch & advances per-key version so an older in-flight fetch can never
    /// overwrite a newer forced-refresh result or backfill after invalidation.
    public func beginFetch(forKey key: String) -> FetchToken {
        let nextVer = (keyVersions[key] ?? 0) &+ 1
        keyVersions[key] = nextVer
        return FetchToken(epoch: invalidationEpoch, version: nextVer)
    }

    public func illustPage(forKey key: String) -> SubscriptionFeedPageResult<PixivIllust>? {
        guard let entry = illustPages[key] else { return nil }
        if Date().timeIntervalSince(entry.storedAt) > ttl {
            illustPages.removeValue(forKey: key)
            return nil
        }
        return entry.result
    }

    public func storeIllustPage(_ result: SubscriptionFeedPageResult<PixivIllust>, forKey key: String, token: FetchToken) {
        guard !Task.isCancelled, token.epoch == invalidationEpoch else { return }
        if let latest = keyVersions[key], token.version < latest { return }
        if illustPages.count >= maxEntries {
            let now = Date()
            illustPages = illustPages.filter { now.timeIntervalSince($0.value.storedAt) <= ttl }
            if illustPages.count >= maxEntries {
                illustPages.removeAll(keepingCapacity: true)
            }
        }
        illustPages[key] = IllustEntry(result: result, storedAt: Date())
    }

    public func novelPage(forKey key: String) -> SubscriptionFeedPageResult<PixivNovel>? {
        guard let entry = novelPages[key] else { return nil }
        if Date().timeIntervalSince(entry.storedAt) > ttl {
            novelPages.removeValue(forKey: key)
            return nil
        }
        return entry.result
    }

    public func storeNovelPage(_ result: SubscriptionFeedPageResult<PixivNovel>, forKey key: String, token: FetchToken) {
        guard !Task.isCancelled, token.epoch == invalidationEpoch else { return }
        if let latest = keyVersions[key], token.version < latest { return }
        if novelPages.count >= maxEntries {
            let now = Date()
            novelPages = novelPages.filter { now.timeIntervalSince($0.value.storedAt) <= ttl }
            if novelPages.count >= maxEntries {
                novelPages.removeAll(keepingCapacity: true)
            }
        }
        novelPages[key] = NovelEntry(result: result, storedAt: Date())
    }

    public func invalidateAll() {
        invalidationEpoch &+= 1
        keyVersions.removeAll()
        illustPages.removeAll()
        novelPages.removeAll()
    }

    public func invalidate(accountKey: String) {
        invalidationEpoch &+= 1
        let livePrefix = "live|\(accountKey)|"
        let demoPrefix = "demo|\(accountKey)|"
        let legacyPrefix = "\(accountKey)|"
        let shouldDrop: (String) -> Bool = { key in
            key.hasPrefix(livePrefix) || key.hasPrefix(demoPrefix) || key.hasPrefix(legacyPrefix)
        }
        keyVersions = keyVersions.filter { !shouldDrop($0.key) }
        illustPages = illustPages.filter { !shouldDrop($0.key) }
        novelPages = novelPages.filter { !shouldDrop($0.key) }
    }
}

/// Memory + disk cache for Subscription Pickers (`热门标签` & `已关注作者`) strictly isolated
/// by `isDemo` (live vs demo) and `accountKey`, with monotonic invalidation epochs.
public actor SubscriptionPickerCache {
    public static let shared = SubscriptionPickerCache()

    public struct CachedFollowedCreators: Codable, Sendable {
        public let creators: [SubscriptionCreatorItem]
        public let publicNextURL: String?
        public let privateNextURL: String?
        public let savedAt: Date

        public init(
            creators: [SubscriptionCreatorItem],
            publicNextURL: String?,
            privateNextURL: String?,
            savedAt: Date = Date()
        ) {
            self.creators = creators
            self.publicNextURL = publicNextURL
            self.privateNextURL = privateNextURL
            self.savedAt = savedAt
        }
    }

    private struct CachedTrendTags: Codable, Sendable {
        let tags: [SubscriptionTagItem]
        let savedAt: Date
    }

    private let trendTTL: TimeInterval = 20 * 60
    private let followTTL: TimeInterval = 15 * 60
    private var invalidationEpoch: UInt64 = 0
    private var trendMemory: [String: CachedTrendTags] = [:]
    private var followMemory: [String: CachedFollowedCreators] = [:]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public func currentEpoch() -> UInt64 { invalidationEpoch }

    private func cacheDirectory(isDemo: Bool) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches
            .appendingPathComponent("PixAPSubscriptionPickerCache", isDirectory: true)
            .appendingPathComponent(isDemo ? "demo" : "live", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func safeFilename(_ key: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = key.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        return "\(cleaned).json"
    }

    private func scopedKey(_ raw: String, isDemo: Bool) -> String {
        "\(isDemo ? "demo" : "live")|\(raw)"
    }

    public func loadTrendTags(
        accountKey: String,
        mode: SubscriptionListMode,
        language: AppLanguage = .enUS,
        isDemo: Bool
    ) -> (tags: [SubscriptionTagItem], isFresh: Bool)? {
        let fileKey = "trend_\(accountKey)_\(mode.rawValue)_\(language.rawValue)"
        let memKey = scopedKey(fileKey, isDemo: isDemo)
        if let mem = trendMemory[memKey] {
            return (mem.tags, Date().timeIntervalSince(mem.savedAt) <= trendTTL)
        }
        guard let url = cacheDirectory(isDemo: isDemo)?.appendingPathComponent(safeFilename(fileKey)),
              let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(CachedTrendTags.self, from: data) else {
            return nil
        }
        trendMemory[memKey] = decoded
        return (decoded.tags, Date().timeIntervalSince(decoded.savedAt) <= trendTTL)
    }

    public func saveTrendTags(
        _ tags: [SubscriptionTagItem],
        accountKey: String,
        mode: SubscriptionListMode,
        language: AppLanguage = .enUS,
        isDemo: Bool,
        expectedEpoch: UInt64? = nil
    ) {
        guard !tags.isEmpty else { return }
        if let expectedEpoch, expectedEpoch != invalidationEpoch { return }
        let fileKey = "trend_\(accountKey)_\(mode.rawValue)_\(language.rawValue)"
        let memKey = scopedKey(fileKey, isDemo: isDemo)
        let entry = CachedTrendTags(tags: tags, savedAt: Date())
        trendMemory[memKey] = entry
        if let url = cacheDirectory(isDemo: isDemo)?.appendingPathComponent(safeFilename(fileKey)),
           let data = try? encoder.encode(entry) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func loadFollowedCreators(accountKey: String, isDemo: Bool) -> (entry: CachedFollowedCreators, isFresh: Bool)? {
        let fileKey = "follow_\(accountKey)"
        let memKey = scopedKey(fileKey, isDemo: isDemo)
        if let mem = followMemory[memKey] {
            return (mem, Date().timeIntervalSince(mem.savedAt) <= followTTL)
        }
        guard let url = cacheDirectory(isDemo: isDemo)?.appendingPathComponent(safeFilename(fileKey)),
              let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(CachedFollowedCreators.self, from: data) else {
            return nil
        }
        followMemory[memKey] = decoded
        return (decoded, Date().timeIntervalSince(decoded.savedAt) <= followTTL)
    }

    public func saveFollowedCreators(
        _ creators: [SubscriptionCreatorItem],
        publicNextURL: String?,
        privateNextURL: String?,
        accountKey: String,
        isDemo: Bool,
        expectedEpoch: UInt64? = nil
    ) {
        if let expectedEpoch, expectedEpoch != invalidationEpoch { return }
        let fileKey = "follow_\(accountKey)"
        let memKey = scopedKey(fileKey, isDemo: isDemo)
        let entry = CachedFollowedCreators(
            creators: creators,
            publicNextURL: publicNextURL,
            privateNextURL: privateNextURL,
            savedAt: Date()
        )
        followMemory[memKey] = entry
        if let url = cacheDirectory(isDemo: isDemo)?.appendingPathComponent(safeFilename(fileKey)),
           let data = try? encoder.encode(entry) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func invalidateAll() {
        invalidationEpoch &+= 1
        trendMemory.removeAll()
        followMemory.removeAll()
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let root = caches.appendingPathComponent("PixAPSubscriptionPickerCache", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
        }
    }

    public func invalidateFollowedCreators(accountKey: String, isDemo: Bool) {
        invalidationEpoch &+= 1
        let fileKey = "follow_\(accountKey)"
        let memKey = scopedKey(fileKey, isDemo: isDemo)
        followMemory.removeValue(forKey: memKey)
        if let url = cacheDirectory(isDemo: isDemo)?.appendingPathComponent(safeFilename(fileKey)) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func invalidateAllFollowedCreators(isDemo: Bool) {
        invalidationEpoch &+= 1
        let prefix = "\(isDemo ? "demo" : "live")|follow_"
        followMemory = followMemory.filter { !$0.key.hasPrefix(prefix) }
        if let dir = cacheDirectory(isDemo: isDemo),
           let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix("follow_") {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

/// Production `PixivAPIClient` adapter with epoch-guarded short-TTL per-source page caching.
public struct PixivSubscriptionFeedDataSource: SubscriptionFeedDataSource {
    private let api: PixivAPIClient
    private let accountKey: String
    private let isDemo: Bool
    private let bypassCache: Bool

    public init(api: PixivAPIClient, accountKey: String = "default", isDemo: Bool = false, bypassCache: Bool = false) {
        self.api = api
        self.accountKey = accountKey
        self.isDemo = isDemo
        self.bypassCache = bypassCache
    }

    private var modePrefix: String { isDemo ? "demo" : "live" }

    private func filterCacheFragment(_ filter: SubscriptionFilterConfig) -> String {
        let mustKey = filter.mustIncludeKeywords.map(SubscriptionTagItem.canonicalKey).joined(separator: ",")
        return "\(filter.tagMatchMode.rawValue)|\(mustKey)|\(filter.searchTarget)|\(filter.minBookmarks)|\(filter.aiFilterType)|\(filter.dateRange.rawValue)"
    }

    public func fetchIllustTagPage(
        tag: SubscriptionTagItem,
        filter: SubscriptionFilterConfig,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivIllust> {
        let cacheKey = "\(modePrefix)|\(accountKey)|it|\(tag.id)|\(filterCacheFragment(filter))|\(nextURL ?? "")"
        if !bypassCache, let cached = await SubscriptionSourcePageCache.shared.illustPage(forKey: cacheKey) {
            return cached
        }
        let token = await SubscriptionSourcePageCache.shared.beginFetch(forKey: cacheKey)
        let query = SearchIllustQuery(
            word: tag.rawName,
            sort: "date_desc",
            searchTarget: filter.searchTarget,
            starValue: filter.minBookmarks,
            searchAIType: filter.aiFilterType,
            startDate: filter.dateRange.startDate(),
            endDate: nil,
            nextUrl: nextURL
        )
        let resp = try await api.searchIllusts(query)
        let result = SubscriptionFeedPageResult(items: resp.illusts, nextURL: resp.nextUrl)
        await SubscriptionSourcePageCache.shared.storeIllustPage(result, forKey: cacheKey, token: token)
        return result
    }

    public func fetchIllustCreatorPage(
        creator: SubscriptionCreatorItem,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivIllust> {
        let cacheKey = "\(modePrefix)|\(accountKey)|ic|\(creator.userId)|\(nextURL ?? "")"
        if !bypassCache, let cached = await SubscriptionSourcePageCache.shared.illustPage(forKey: cacheKey) {
            return cached
        }
        let token = await SubscriptionSourcePageCache.shared.beginFetch(forKey: cacheKey)
        let resp = try await api.getUserIllusts(userId: creator.userId, type: "illust", nextURL: nextURL)
        let result = SubscriptionFeedPageResult(items: resp.illusts, nextURL: resp.nextUrl)
        await SubscriptionSourcePageCache.shared.storeIllustPage(result, forKey: cacheKey, token: token)
        return result
    }

    public func fetchNovelTagPage(
        tag: SubscriptionTagItem,
        filter: SubscriptionFilterConfig,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivNovel> {
        let cacheKey = "\(modePrefix)|\(accountKey)|nt|\(tag.id)|\(filterCacheFragment(filter))|\(nextURL ?? "")"
        if !bypassCache, let cached = await SubscriptionSourcePageCache.shared.novelPage(forKey: cacheKey) {
            return cached
        }
        let token = await SubscriptionSourcePageCache.shared.beginFetch(forKey: cacheKey)
        let effectiveWord = filter.minBookmarks > 0 ? "\(tag.rawName) \(filter.minBookmarks)users入り" : tag.rawName
        // Pixiv `/v1/search/novel` rejects `"title_and_caption"` with HTTP 400 and expects `"keyword"`.
        let novelTarget = filter.searchTarget == "title_and_caption" ? "keyword" : filter.searchTarget
        let resp = try await api.searchNovels(
            word: effectiveWord,
            sort: "date_desc",
            searchTarget: novelTarget,
            searchAIType: filter.aiFilterType,
            startDate: filter.dateRange.startDate(),
            endDate: nil,
            nextURL: nextURL
        )
        let result = SubscriptionFeedPageResult(items: resp.novels, nextURL: resp.nextUrl)
        await SubscriptionSourcePageCache.shared.storeNovelPage(result, forKey: cacheKey, token: token)
        return result
    }

    public func fetchNovelCreatorPage(
        creator: SubscriptionCreatorItem,
        nextURL: String?
    ) async throws -> SubscriptionFeedPageResult<PixivNovel> {
        let cacheKey = "\(modePrefix)|\(accountKey)|nc|\(creator.userId)|\(nextURL ?? "")"
        if !bypassCache, let cached = await SubscriptionSourcePageCache.shared.novelPage(forKey: cacheKey) {
            return cached
        }
        let token = await SubscriptionSourcePageCache.shared.beginFetch(forKey: cacheKey)
        let resp = try await api.getUserNovels(userId: creator.userId, nextURL: nextURL)
        let result = SubscriptionFeedPageResult(items: resp.novels, nextURL: resp.nextUrl)
        await SubscriptionSourcePageCache.shared.storeNovelPage(result, forKey: cacheKey, token: token)
        return result
    }
}

public struct SubscriptionFeedSnapshot: Equatable, Sendable {
    public let sessionEpoch: UInt64
    public let listId: UUID
    public let mode: SubscriptionListMode
    public let illusts: [PixivIllust]
    public let novels: [PixivNovel]
    /// Number of leading items strictly frozen so already-rendered viewports never shift or reorder.
    public let lockedPrefixCount: Int
    /// True while initial wave or load-more fetches are actively running (drives endless horizontal progress bar).
    public let isPreparingContent: Bool
    /// True when at least one source still has unfetched pages or unfetched initial wave.
    public let hasMore: Bool
    /// True when Pixiv returned HTTP 429 and the engine is cooling down.
    public let isRateLimited: Bool
    /// Absolute cooldown deadline when `isRateLimited == true`, allowing cached UI sessions to auto-recover.
    public let rateLimitedUntil: Date?
    public let completedSourcesCount: Int
    public let totalSourcesCount: Int
    /// Up to 4 safe remote thumbnail URLs extracted from the freshest displayed works for cautious cover caching.
    public let coverCandidateURLs: [String]
    public let lastErrorMessage: String?

    public init(
        sessionEpoch: UInt64,
        listId: UUID,
        mode: SubscriptionListMode,
        illusts: [PixivIllust],
        novels: [PixivNovel],
        lockedPrefixCount: Int,
        isPreparingContent: Bool,
        hasMore: Bool,
        isRateLimited: Bool,
        rateLimitedUntil: Date? = nil,
        completedSourcesCount: Int,
        totalSourcesCount: Int,
        coverCandidateURLs: [String],
        lastErrorMessage: String?
    ) {
        self.sessionEpoch = sessionEpoch
        self.listId = listId
        self.mode = mode
        self.illusts = illusts
        self.novels = novels
        self.lockedPrefixCount = lockedPrefixCount
        self.isPreparingContent = isPreparingContent
        self.hasMore = hasMore
        self.isRateLimited = isRateLimited
        self.rateLimitedUntil = rateLimitedUntil
        self.completedSourcesCount = completedSourcesCount
        self.totalSourcesCount = totalSourcesCount
        self.coverCandidateURLs = coverCandidateURLs
        self.lastErrorMessage = lastErrorMessage
    }

    public var itemCount: Int {
        mode == .illust ? illusts.count : novels.count
    }
}

/// Pure-Swift post-filtering & time-weighted micro-random mixing helper (exposed for deterministic unit tests).
public enum SubscriptionFeedFilterAndMixer {
    private static let isoFormatterWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoLock = NSLock()

    public static func parseCreateDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return isoLock.withLock {
            isoFormatterStandard.date(from: trimmed) ?? isoFormatterWithFraction.date(from: trimmed)
        }
    }

    private static func normalizedSearchableTokens(
        title: String,
        caption: String,
        tags: [PixivTag],
        includeCaption: Bool
    ) -> (title: String, caption: String, tags: [String]) {
        let normTitle = SubscriptionTagItem.canonicalKey(title)
        let normCaption = includeCaption
            ? SubscriptionTagItem.canonicalKey(NovelCaptionPlainText.stripHTML(caption))
            : ""
        var normTags: [String] = []
        normTags.reserveCapacity(tags.count * 2)
        for tag in tags {
            let n = SubscriptionTagItem.canonicalKey(tag.name)
            if !n.isEmpty { normTags.append(n) }
            if let tr = tag.translatedName {
                let nt = SubscriptionTagItem.canonicalKey(tr)
                if !nt.isEmpty { normTags.append(nt) }
            }
        }
        return (normTitle, normCaption, normTags)
    }

    private static func matchesKeyword(
        _ keyword: String,
        in searchable: (title: String, caption: String, tags: [String])
    ) -> Bool {
        let needle = SubscriptionTagItem.canonicalKey(keyword)
        guard !needle.isEmpty else { return false }
        if searchable.title.contains(needle) { return true }
        if !searchable.caption.isEmpty && searchable.caption.contains(needle) { return true }
        return searchable.tags.contains { $0.contains(needle) }
    }

    private static func matchesTag(
        _ tag: SubscriptionTagItem,
        in searchable: (title: String, caption: String, tags: [String])
    ) -> Bool {
        if matchesKeyword(tag.rawName, in: searchable) { return true }
        if let display = tag.displayName, !display.isEmpty, matchesKeyword(display, in: searchable) {
            return true
        }
        return false
    }

    /// Combines primary search tokens with `mustIncludeKeywords` into a deduplicated space-separated Pixiv AND query.
    public static func combinedSearchWord(primaryTokens: [String], mustIncludeKeywords: [String]) -> String {
        var seen = Set<String>()
        var tokens: [String] = []
        for raw in primaryTokens + mustIncludeKeywords {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = SubscriptionTagItem.canonicalKey(trimmed)
            if seen.insert(key).inserted {
                tokens.append(trimmed)
            }
        }
        return tokens.joined(separator: " ")
    }

    public static func shouldIncludeIllust(
        _ illust: PixivIllust,
        list: SubscriptionList,
        muteSnapshot: MuteFilterSnapshot?,
        isTagSource: Bool = true,
        now: Date = Date()
    ) -> Bool {
        if illust.isMuted { return false }
        let allowAI = list.filter.aiFilterType == 2
        if let muteSnapshot, muteSnapshot.isMuted(illust, allowAI: allowAI) {
            return false
        }
        if list.filter.aiFilterType == 1 && illust.isAI { return false }
        if list.filter.aiFilterType == 2 && !illust.isAI { return false }
        if list.filter.minBookmarks > 0 && illust.totalBookmarks < list.filter.minBookmarks {
            return false
        }
        if let cutoff = list.filter.dateRange.startDate(relativeTo: now),
           let created = parseCreateDate(illust.createDate),
           created < cutoff {
            return false
        }
        let includeCaption = (list.filter.searchTarget == "title_and_caption")
        let searchable = normalizedSearchableTokens(
            title: illust.title,
            caption: illust.caption,
            tags: illust.tags,
            includeCaption: includeCaption
        )
        for blocked in list.blockedKeywords where matchesKeyword(blocked, in: searchable) {
            return false
        }
        if isTagSource && list.filter.tagMatchMode == .all {
            for tag in list.tags where !matchesTag(tag, in: searchable) {
                return false
            }
        }
        for required in list.filter.mustIncludeKeywords where !matchesKeyword(required, in: searchable) {
            return false
        }
        return true
    }

    public static func shouldIncludeNovel(
        _ novel: PixivNovel,
        list: SubscriptionList,
        muteSnapshot: MuteFilterSnapshot?,
        isTagSource: Bool = true,
        now: Date = Date()
    ) -> Bool {
        let allowAI = list.filter.aiFilterType == 2
        if let muteSnapshot, muteSnapshot.isMuted(novel, allowAI: allowAI) {
            return false
        }
        if novel.isMuted { return false }
        if list.filter.aiFilterType == 1 && novel.isAI { return false }
        if list.filter.aiFilterType == 2 && !novel.isAI { return false }
        if list.filter.minBookmarks > 0 && novel.totalBookmarks < list.filter.minBookmarks {
            return false
        }
        if let cutoff = list.filter.dateRange.startDate(relativeTo: now),
           let created = parseCreateDate(novel.createDate),
           created < cutoff {
            return false
        }
        let includeCaption = (list.filter.searchTarget == "title_and_caption")
        let searchable = normalizedSearchableTokens(
            title: novel.title,
            caption: novel.caption,
            tags: novel.tags,
            includeCaption: includeCaption
        )
        for blocked in list.blockedKeywords where matchesKeyword(blocked, in: searchable) {
            return false
        }
        if isTagSource && list.filter.tagMatchMode == .all {
            for tag in list.tags where !matchesTag(tag, in: searchable) {
                return false
            }
        }
        for required in list.filter.mustIncludeKeywords where !matchesKeyword(required, in: searchable) {
            return false
        }
        return true
    }

    /// Time-weighted, gently randomized, source-diversified mixer for the UNLOCKED tail buffer.
    /// Newer works trend toward the front, while avoiding any single prolific source flooding consecutive slots.
    public struct MixEntry<Item: Sendable>: Sendable {
        public let item: Item
        public let workId: Int
        public let authorId: Int
        public let sourceKey: SubscriptionFeedSourceKey
        public let timestamp: TimeInterval
        public let jitter: Double

        public init(
            item: Item,
            workId: Int,
            authorId: Int,
            sourceKey: SubscriptionFeedSourceKey,
            timestamp: TimeInterval,
            jitter: Double
        ) {
            self.item = item
            self.workId = workId
            self.authorId = authorId
            self.sourceKey = sourceKey
            self.timestamp = timestamp
            self.jitter = jitter
        }
    }

    public static func mixUnlockedTail<Item: Sendable>(
        _ entries: [MixEntry<Item>],
        previousSourceKey: SubscriptionFeedSourceKey? = nil,
        previousAuthorId: Int? = nil,
        now: Date = Date()
    ) -> [MixEntry<Item>] {
        guard entries.count > 1 else { return entries }
        let nowTs = now.timeIntervalSince1970

        func baseScore(_ entry: MixEntry<Item>) -> Double {
            let ageDays = max(0.0, (nowTs - entry.timestamp) / 86_400.0)
            let recency = 1.0 / (1.0 + log2(1.0 + ageDays / 7.0))
            return recency + entry.jitter * 0.11
        }

        var sorted = entries.map { (entry: $0, score: baseScore($0)) }
        sorted.sort { $0.score > $1.score }

        // O(n log n) fixed-window mixer: maintains a small sliding candidate window (<= 10)
        // filled from a forward read cursor instead of O(n^2) `Array.remove(at:)` shifting.
        let windowCapacity = 10
        var window: [(entry: MixEntry<Item>, score: Double)] = []
        window.reserveCapacity(windowCapacity)
        var readCursor = 0
        while readCursor < sorted.count && window.count < windowCapacity {
            window.append(sorted[readCursor])
            readCursor += 1
        }

        var result: [MixEntry<Item>] = []
        result.reserveCapacity(entries.count)
        var lastSource = previousSourceKey
        var lastAuthor = previousAuthorId
        var sourceRunCount = 0

        while !window.isEmpty {
            var bestIdx = 0
            var bestEffective = -Double.greatestFiniteMagnitude
            for idx in 0..<window.count {
                let cand = window[idx]
                var penalty = 0.0
                if let lastSource, cand.entry.sourceKey == lastSource {
                    penalty += 0.16 * Double(min(sourceRunCount + 1, 3))
                }
                if let lastAuthor, cand.entry.authorId == lastAuthor {
                    penalty += 0.22
                }
                let effective = cand.score - penalty
                if effective > bestEffective {
                    bestEffective = effective
                    bestIdx = idx
                }
            }
            let picked = window.remove(at: bestIdx).entry
            if readCursor < sorted.count {
                window.append(sorted[readCursor])
                readCursor += 1
            }
            if picked.sourceKey == lastSource {
                sourceRunCount += 1
            } else {
                sourceRunCount = 1
                lastSource = picked.sourceKey
            }
            lastAuthor = picked.authorId
            result.append(picked)
        }
        return result
    }
}

/// Stateful, cancellation-safe, rate-limited feed engine for a single active Subscription List.
/// Guarantees:
/// 1. Random 2–3 source fast first-screen start.
/// 2. Strict concurrency cap (2–3) + inter-request spacing + 429 exponential backoff (with generation guard).
/// 3. Already-viewed prefix (`0..<lockedPrefixCount`) is NEVER reordered or mutated.
/// 4. Unviewed tail (`lockedPrefixCount...`) smoothly remixes as in-flight sources arrive.
/// 5. Strict empty-result auto-backfill ceiling prevents API storms under tight filters.
public actor SubscriptionFeedEngine {
    public struct Configuration: Sendable {
        public var maxConcurrency: Int
        public var interRequestThrottleNs: UInt64
        public var initialWaveMinSources: Int
        public var initialWaveMaxSources: Int
        public var firstScreenMaxItems: Int
        public var maxAutoBackfillRequests: Int
        public var baseBackoffSeconds: TimeInterval

        public init(
            maxConcurrency: Int = SubscriptionListLimits.maxConcurrentSourceRequests,
            interRequestThrottleNs: UInt64 = SubscriptionListLimits.interRequestThrottleNanoseconds,
            initialWaveMinSources: Int = SubscriptionListLimits.initialWaveMinSources,
            initialWaveMaxSources: Int = SubscriptionListLimits.initialWaveMaxSources,
            firstScreenMaxItems: Int = SubscriptionListLimits.firstScreenMaxItems,
            maxAutoBackfillRequests: Int = 4,
            baseBackoffSeconds: TimeInterval = 2.0
        ) {
            self.maxConcurrency = max(1, min(maxConcurrency, 4))
            self.interRequestThrottleNs = interRequestThrottleNs
            self.initialWaveMinSources = max(1, initialWaveMinSources)
            self.initialWaveMaxSources = max(self.initialWaveMinSources, initialWaveMaxSources)
            self.firstScreenMaxItems = max(4, firstScreenMaxItems)
            self.maxAutoBackfillRequests = max(0, maxAutoBackfillRequests)
            self.baseBackoffSeconds = max(0.1, baseBackoffSeconds)
        }
    }

    private struct SourceRuntimeState {
        let source: SubscriptionFeedSource
        var nextURL: String?
        var hasFetchedInitial: Bool = false
        var isExhausted: Bool = false
        var activeTaskId: UUID?
        var failureCount: Int = 0
        var backoffUntil: Date?

        var inFlight: Bool { activeTaskId != nil }
    }

    private let dataSource: any SubscriptionFeedDataSource
    private let config: Configuration

    private var sessionEpoch: UInt64 = 0
    private var activeList: SubscriptionList?
    private var muteSnapshot: MuteFilterSnapshot?
    private var sourceStates: [SourceRuntimeState] = []
    private var roundRobinIndex: Int = 0
    private var initialWaveTarget: Int = 0
    private var autoBackfillUsed: Int = 0
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var rateLimitWakeTask: Task<Void, Never>?
    private var sourceBackoffWakeTask: Task<Void, Never>?
    private var lastRequestDispatchedAt: Date = .distantPast
    private var globalBackoffUntil: Date?
    private var consecutiveRateLimits: Int = 0
    private var rateLimitGeneration: UInt64 = 0

    private var seenWorkIds = Set<Int>()
    private var illustEntries: [SubscriptionFeedFilterAndMixer.MixEntry<PixivIllust>] = []
    private var novelEntries: [SubscriptionFeedFilterAndMixer.MixEntry<PixivNovel>] = []
    private var lockedPrefixCount: Int = 0
    private var lastErrorMessage: String?

    private var onUpdate: (@Sendable (SubscriptionFeedSnapshot) -> Void)?

    public init(
        dataSource: any SubscriptionFeedDataSource,
        configuration: Configuration = Configuration()
    ) {
        self.dataSource = dataSource
        self.config = configuration
    }

    public func setUpdateHandler(_ handler: (@Sendable (SubscriptionFeedSnapshot) -> Void)?) {
        self.onUpdate = handler
    }

    private static func buildSources(for list: SubscriptionList, shuffle: Bool) -> [SubscriptionFeedSource] {
        let cleanTags = SubscriptionList.deduplicatedTags(list.tags)
        let cleanCreators = SubscriptionList.deduplicatedCreators(list.creators)
        let mustInclude = list.filter.mustIncludeKeywords

        var tagSources: [SubscriptionFeedSource] = []
        if !cleanTags.isEmpty {
            switch list.filter.tagMatchMode {
            case .all:
                // All tags + mustIncludeKeywords share identical AND semantics -> one combined Pixiv AND query.
                let combinedWord = SubscriptionFeedFilterAndMixer.combinedSearchWord(
                    primaryTokens: cleanTags.map(\.rawName),
                    mustIncludeKeywords: mustInclude
                )
                if !combinedWord.isEmpty {
                    tagSources.append(.tag(SubscriptionTagItem(rawName: combinedWord)))
                }
            case .any:
                // AND-first then OR: push `mustIncludeKeywords` into each tag query so Pixiv returns matching works directly.
                var seenQueryKeys = Set<String>()
                for tag in cleanTags {
                    let combinedWord = SubscriptionFeedFilterAndMixer.combinedSearchWord(
                        primaryTokens: [tag.rawName],
                        mustIncludeKeywords: mustInclude
                    )
                    guard !combinedWord.isEmpty else { continue }
                    let queryItem = SubscriptionTagItem(
                        rawName: combinedWord,
                        displayName: mustInclude.isEmpty ? tag.displayName : nil
                    )
                    if seenQueryKeys.insert(queryItem.id).inserted {
                        tagSources.append(.tag(queryItem))
                    }
                }
            }
        }

        var sources: [SubscriptionFeedSource] = tagSources + cleanCreators.map { .creator($0) }
        if shuffle && sources.count > 1 {
            sources.shuffle()
        }
        return sources
    }

    /// Starts (or restarts) a session for the given subscription list.
    /// Immediately cancels all previous in-flight work and launches a random 2–3 source first wave.
    @discardableResult
    public func start(
        list: SubscriptionList,
        muteSnapshot: MuteFilterSnapshot?,
        shuffleSources: Bool = true
    ) -> SubscriptionFeedSnapshot {
        cancelAllTasks()
        sessionEpoch &+= 1
        activeList = list
        self.muteSnapshot = muteSnapshot
        seenWorkIds.removeAll()
        illustEntries.removeAll()
        novelEntries.removeAll()
        lockedPrefixCount = 0
        roundRobinIndex = 0
        autoBackfillUsed = 0
        lastErrorMessage = nil
        globalBackoffUntil = nil
        consecutiveRateLimits = 0
        lastRequestDispatchedAt = min(lastRequestDispatchedAt, Date())

        let sources = Self.buildSources(for: list, shuffle: shuffleSources)
        sourceStates = sources.map { SourceRuntimeState(source: $0) }

        if !sourceStates.isEmpty {
            let waveTarget = min(
                sourceStates.count,
                config.initialWaveMinSources == config.initialWaveMaxSources
                    ? config.initialWaveMinSources
                    : Int.random(in: config.initialWaveMinSources...config.initialWaveMaxSources)
            )
            initialWaveTarget = waveTarget
            scheduleFetches(
                upToCount: waveTarget,
                expectedEpoch: sessionEpoch,
                onlyUnfetchedInitial: true
            )
        } else {
            initialWaveTarget = 0
        }

        let snap = buildSnapshot()
        if snap.isPreparingContent {
            emit(snap)
        }
        return snap
    }

    /// Resumes pagination smoothly from immutable cached items (e.g. after switching lists A -> B -> A
    /// or across Dynamic <-> Preview) while strictly locking the already-displayed prefix and owning a
    /// dedicated fresh engine instance (zero cross-controller engine sharing or stale generation capture).
    @discardableResult
    public func resumeFromCachedItems(
        list: SubscriptionList,
        muteSnapshot: MuteFilterSnapshot?,
        cachedIllusts: [PixivIllust] = [],
        cachedNovels: [PixivNovel] = [],
        shuffleSources: Bool = true
    ) -> SubscriptionFeedSnapshot {
        cancelAllTasks()
        sessionEpoch &+= 1
        activeList = list
        self.muteSnapshot = muteSnapshot
        seenWorkIds.removeAll()
        illustEntries.removeAll()
        novelEntries.removeAll()
        roundRobinIndex = 0
        autoBackfillUsed = 0
        lastErrorMessage = nil
        globalBackoffUntil = nil
        consecutiveRateLimits = 0
        lastRequestDispatchedAt = min(lastRequestDispatchedAt, Date())

        let placeholderSource: SubscriptionFeedSourceKey = .tag("__cached__")
        if list.mode == .illust {
            for item in cachedIllusts where seenWorkIds.insert(item.id).inserted {
                let ts = SubscriptionFeedFilterAndMixer.parseCreateDate(item.createDate)?.timeIntervalSince1970 ?? 0
                illustEntries.append(
                    SubscriptionFeedFilterAndMixer.MixEntry(
                        item: item,
                        workId: item.id,
                        authorId: item.user.id,
                        sourceKey: placeholderSource,
                        timestamp: ts,
                        jitter: 0
                    )
                )
            }
            lockedPrefixCount = illustEntries.count
        } else {
            for item in cachedNovels where seenWorkIds.insert(item.id).inserted {
                let ts = SubscriptionFeedFilterAndMixer.parseCreateDate(item.createDate)?.timeIntervalSince1970 ?? 0
                novelEntries.append(
                    SubscriptionFeedFilterAndMixer.MixEntry(
                        item: item,
                        workId: item.id,
                        authorId: item.user.id,
                        sourceKey: placeholderSource,
                        timestamp: ts,
                        jitter: 0
                    )
                )
            }
            lockedPrefixCount = novelEntries.count
        }

        let sources = Self.buildSources(for: list, shuffle: shuffleSources)
        sourceStates = sources.map { SourceRuntimeState(source: $0) }
        initialWaveTarget = 0

        if !sourceStates.isEmpty {
            scheduleFetches(
                upToCount: config.maxConcurrency,
                expectedEpoch: sessionEpoch,
                onlyUnfetchedInitial: false,
                preferUnfetchedInitial: true
            )
        }

        let snap = buildSnapshot()
        if snap.isPreparingContent {
            emit(snap)
        }
        return snap
    }

    /// Cancels all in-flight work, clears the update closure (breaking any accidental reference cycles),
    /// and freezes the engine.
    public func cancel() {
        cancelAllTasks()
        sessionEpoch &+= 1
        onUpdate = nil
    }

    /// Advances the frozen viewport prefix monotonically as the user scrolls.
    /// Items at indices `0..<lockedPrefixCount` will NEVER be reordered or replaced.
    public func markVisibleMaxIndex(_ maxVisibleIndex: Int) {
        guard maxVisibleIndex >= 0 else { return }
        let total = currentItemCount
        let target = min(total, maxVisibleIndex + 1)
        if target > lockedPrefixCount {
            lockedPrefixCount = target
        }
    }

    /// Requests more content when the user approaches the bottom of the feed.
    /// Respects active global 429 backoff; lazily activates unfetched sources first, then round-robins `nextURL`.
    @discardableResult
    public func loadMore() -> SubscriptionFeedSnapshot {
        guard activeList != nil, !sourceStates.isEmpty else {
            return buildSnapshot()
        }
        // Strict single-wave discipline: never pile extra concurrent requests while a wave is already in flight.
        guard activeTasks.isEmpty else {
            return buildSnapshot()
        }
        let hasUnfetched = sourceStates.contains { !$0.hasFetchedInitial && !$0.inFlight && !$0.isExhausted }
        scheduleFetches(
            upToCount: config.maxConcurrency,
            expectedEpoch: sessionEpoch,
            onlyUnfetchedInitial: false,
            preferUnfetchedInitial: hasUnfetched
        )
        let snap = buildSnapshot()
        if snap.isPreparingContent {
            emit(snap)
        }
        return snap
    }

    public func currentSnapshot() -> SubscriptionFeedSnapshot {
        buildSnapshot()
    }

    /// Waits for all currently active in-flight tasks in the current session to settle (helpful for deterministic tests).
    public func waitForIdle() async {
        while !activeTasks.isEmpty {
            let tasks = Array(activeTasks.values)
            for t in tasks {
                await t.value
            }
        }
    }

    // MARK: - Scheduling & Rate Limiting

    private var currentItemCount: Int {
        guard let list = activeList else { return 0 }
        return list.mode == .illust ? illustEntries.count : novelEntries.count
    }

    private func cancelAllTasks() {
        rateLimitWakeTask?.cancel()
        rateLimitWakeTask = nil
        sourceBackoffWakeTask?.cancel()
        sourceBackoffWakeTask = nil
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
        for idx in sourceStates.indices {
            sourceStates[idx].activeTaskId = nil
        }
        lastRequestDispatchedAt = min(lastRequestDispatchedAt, Date())
    }

    private func scheduleRateLimitWakeup(after delay: TimeInterval, expectedEpoch: UInt64, expectedRateLimitGen: UInt64) {
        rateLimitWakeTask?.cancel()
        let sleepNs = UInt64(max(0.05, delay) * 1_000_000_000.0)
        rateLimitWakeTask = Task<Void, Never> { [weak self] in
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled else { return }
            await self?.handleRateLimitCooldownElapsed(expectedEpoch: expectedEpoch, expectedRateLimitGen: expectedRateLimitGen)
        }
    }

    private func handleRateLimitCooldownElapsed(expectedEpoch: UInt64, expectedRateLimitGen: UInt64) {
        guard expectedEpoch == sessionEpoch, expectedRateLimitGen == rateLimitGeneration else { return }
        rateLimitWakeTask = nil
        if let until = globalBackoffUntil {
            let remaining = until.timeIntervalSince(Date())
            if remaining > 0.01 {
                scheduleRateLimitWakeup(
                    after: remaining,
                    expectedEpoch: expectedEpoch,
                    expectedRateLimitGen: expectedRateLimitGen
                )
                return
            }
            globalBackoffUntil = nil
        }
        // Emit fresh snapshot with `isRateLimited == false` so UI immediately unlocks pagination.
        emit(buildSnapshot())
    }

    private func scheduleSourceBackoffWakeup(after delay: TimeInterval, expectedEpoch: UInt64) {
        sourceBackoffWakeTask?.cancel()
        let sleepNs = UInt64(max(0.05, delay) * 1_000_000_000.0)
        sourceBackoffWakeTask = Task<Void, Never> { [weak self] in
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled else { return }
            await self?.handleSourceBackoffCooldownElapsed(expectedEpoch: expectedEpoch)
        }
    }

    private func handleSourceBackoffCooldownElapsed(expectedEpoch: UInt64) {
        guard expectedEpoch == sessionEpoch else { return }
        sourceBackoffWakeTask = nil
        let now = Date()
        var nextRemaining: TimeInterval?
        for idx in sourceStates.indices {
            if let until = sourceStates[idx].backoffUntil {
                let rem = until.timeIntervalSince(now)
                if rem <= 0.01 {
                    sourceStates[idx].backoffUntil = nil
                } else {
                    nextRemaining = nextRemaining.map { min($0, rem) } ?? rem
                }
            }
        }
        if let nextRemaining {
            scheduleSourceBackoffWakeup(after: nextRemaining, expectedEpoch: expectedEpoch)
            return
        }
        emit(buildSnapshot())
    }

    private func isInGlobalBackoff(now: Date = Date()) -> Bool {
        if let globalBackoffUntil, globalBackoffUntil > now {
            return true
        }
        return false
    }

    private func scheduleFetches(
        upToCount desired: Int,
        expectedEpoch: UInt64,
        onlyUnfetchedInitial: Bool,
        preferUnfetchedInitial: Bool = true
    ) {
        guard expectedEpoch == sessionEpoch, let list = activeList else { return }
        let now = Date()
        guard !isInGlobalBackoff(now: now) else { return }

        let availableSlots = max(0, config.maxConcurrency - activeTasks.count)
        let budget = min(desired, availableSlots)
        guard budget > 0 else { return }

        var pickedIndices: [Int] = []
        pickedIndices.reserveCapacity(budget)

        func isEligible(_ state: SourceRuntimeState) -> Bool {
            guard !state.inFlight, !state.isExhausted else { return false }
            if let until = state.backoffUntil, until > now { return false }
            return true
        }

        if onlyUnfetchedInitial || preferUnfetchedInitial {
            for idx in sourceStates.indices where pickedIndices.count < budget {
                if !sourceStates[idx].hasFetchedInitial && isEligible(sourceStates[idx]) {
                    pickedIndices.append(idx)
                }
            }
        }

        if !onlyUnfetchedInitial && pickedIndices.count < budget && !sourceStates.isEmpty {
            let count = sourceStates.count
            for step in 0..<count where pickedIndices.count < budget {
                let idx = (roundRobinIndex + step) % count
                if !pickedIndices.contains(idx) && isEligible(sourceStates[idx]) {
                    pickedIndices.append(idx)
                }
            }
            roundRobinIndex = (roundRobinIndex + max(1, pickedIndices.count)) % count
        }

        for idx in pickedIndices {
            let taskId = UUID()
            sourceStates[idx].activeTaskId = taskId
            let source = sourceStates[idx].source
            let nextURL = sourceStates[idx].nextURL
            let task = Task<Void, Never> { [weak self] in
                await self?.runSourceFetch(
                    taskId: taskId,
                    sourceIndex: idx,
                    source: source,
                    list: list,
                    nextURL: nextURL,
                    expectedEpoch: expectedEpoch
                )
            }
            activeTasks[taskId] = task
        }
    }

    /// Waits for spacing throttle, aborts immediately if a 429 cooldown begins before dispatch,
    /// and returns the captured `rateLimitGeneration` so stale 200s can never wipe a newer 429 backoff.
    private func acquireThrottleSlot(expectedEpoch: UInt64) async -> UInt64? {
        while true {
            guard expectedEpoch == sessionEpoch, !Task.isCancelled else { return nil }
            let now = Date()
            if isInGlobalBackoff(now: now) {
                return nil
            }
            let minSpacing = TimeInterval(config.interRequestThrottleNs) / 1_000_000_000.0
            let sinceLast = now.timeIntervalSince(lastRequestDispatchedAt)
            if sinceLast >= minSpacing {
                lastRequestDispatchedAt = now
                return rateLimitGeneration
            }
            let waitSeconds = minSpacing - sinceLast
            lastRequestDispatchedAt = now.addingTimeInterval(waitSeconds)
            let ns = UInt64(max(0, waitSeconds) * 1_000_000_000.0)
            do {
                try await Task.sleep(nanoseconds: ns)
            } catch {
                return nil
            }
            // Re-verify epoch, cancellation, and that no 429 fired while sleeping!
            guard expectedEpoch == sessionEpoch, !Task.isCancelled else { return nil }
            if isInGlobalBackoff(now: Date()) {
                return nil
            }
            return rateLimitGeneration
        }
    }

    private func finishTaskBookkeeping(taskId: UUID, sourceIndex: Int, expectedEpoch: UInt64) {
        guard expectedEpoch == sessionEpoch else { return }
        activeTasks.removeValue(forKey: taskId)
        if sourceStates.indices.contains(sourceIndex), sourceStates[sourceIndex].activeTaskId == taskId {
            sourceStates[sourceIndex].activeTaskId = nil
        }
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlErr = error as? URLError, urlErr.code == .cancelled { return true }
        let nsErr = error as NSError
        return nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled
    }

    private func runSourceFetch(
        taskId: UUID,
        sourceIndex: Int,
        source: SubscriptionFeedSource,
        list: SubscriptionList,
        nextURL: String?,
        expectedEpoch: UInt64
    ) async {
        defer {
            finishTaskBookkeeping(taskId: taskId, sourceIndex: sourceIndex, expectedEpoch: expectedEpoch)
        }

        guard let dispatchedRateLimitGen = await acquireThrottleSlot(expectedEpoch: expectedEpoch) else {
            finishTaskBookkeeping(taskId: taskId, sourceIndex: sourceIndex, expectedEpoch: expectedEpoch)
            if expectedEpoch == sessionEpoch {
                emit(buildSnapshot())
            }
            return
        }

        do {
            switch list.mode {
            case .illust:
                let page: SubscriptionFeedPageResult<PixivIllust>
                switch source {
                case .tag(let tag):
                    page = try await dataSource.fetchIllustTagPage(tag: tag, filter: list.filter, nextURL: nextURL)
                case .creator(let creator):
                    page = try await dataSource.fetchIllustCreatorPage(creator: creator, nextURL: nextURL)
                }
                guard expectedEpoch == sessionEpoch, !Task.isCancelled else { return }
                handleIllustSuccess(
                    sourceIndex: sourceIndex,
                    source: source,
                    page: page,
                    dispatchedRateLimitGen: dispatchedRateLimitGen
                )

            case .novel:
                let page: SubscriptionFeedPageResult<PixivNovel>
                switch source {
                case .tag(let tag):
                    page = try await dataSource.fetchNovelTagPage(tag: tag, filter: list.filter, nextURL: nextURL)
                case .creator(let creator):
                    page = try await dataSource.fetchNovelCreatorPage(creator: creator, nextURL: nextURL)
                }
                guard expectedEpoch == sessionEpoch, !Task.isCancelled else { return }
                handleNovelSuccess(
                    sourceIndex: sourceIndex,
                    source: source,
                    page: page,
                    dispatchedRateLimitGen: dispatchedRateLimitGen
                )
            }

            // Release this task's slot BEFORE scheduling follow-up wave & emitting snapshot.
            // Because `finishTaskBookkeeping` checks `activeTaskId == taskId`, the `defer` is a safe no-op.
            finishTaskBookkeeping(taskId: taskId, sourceIndex: sourceIndex, expectedEpoch: expectedEpoch)
            scheduleFollowUpIfNeeded(expectedEpoch: expectedEpoch)
            emit(buildSnapshot())
        } catch {
            if Self.isCancellationError(error) {
                finishTaskBookkeeping(taskId: taskId, sourceIndex: sourceIndex, expectedEpoch: expectedEpoch)
                if expectedEpoch == sessionEpoch && !Task.isCancelled {
                    emit(buildSnapshot())
                }
                return
            }
            guard expectedEpoch == sessionEpoch, !Task.isCancelled else { return }
            handleSourceFailure(sourceIndex: sourceIndex, error: error)
            finishTaskBookkeeping(taskId: taskId, sourceIndex: sourceIndex, expectedEpoch: expectedEpoch)
            scheduleFollowUpIfNeeded(expectedEpoch: expectedEpoch)
            emit(buildSnapshot())
        }
    }

    private func scheduleFollowUpIfNeeded(expectedEpoch: UInt64) {
        guard expectedEpoch == sessionEpoch, !isInGlobalBackoff() else { return }
        let completedInitial = sourceStates.filter(\.hasFetchedInitial).count
        let activeInitial = sourceStates.filter { !$0.hasFetchedInitial && $0.inFlight }.count
        if completedInitial + activeInitial < initialWaveTarget {
            scheduleFetches(
                upToCount: initialWaveTarget - (completedInitial + activeInitial),
                expectedEpoch: expectedEpoch,
                onlyUnfetchedInitial: true
            )
            return
        }
        // Bounded empty-result auto-backfill: only try unfetched initial sources up to `maxAutoBackfillRequests`,
        // NEVER infinitely paging `nextURL` when tight user filters drop every item.
        if currentItemCount == 0 && autoBackfillUsed < config.maxAutoBackfillRequests {
            let hasUnfetched = sourceStates.contains { !$0.hasFetchedInitial && !$0.inFlight && !$0.isExhausted }
            if hasUnfetched {
                autoBackfillUsed += 1
                scheduleFetches(
                    upToCount: 1,
                    expectedEpoch: expectedEpoch,
                    onlyUnfetchedInitial: true
                )
            }
        }
    }

    private func handleIllustSuccess(
        sourceIndex: Int,
        source: SubscriptionFeedSource,
        page: SubscriptionFeedPageResult<PixivIllust>,
        dispatchedRateLimitGen: UInt64
    ) {
        guard let list = activeList, sourceStates.indices.contains(sourceIndex) else { return }
        if dispatchedRateLimitGen == rateLimitGeneration {
            consecutiveRateLimits = 0
            globalBackoffUntil = nil
        }
        sourceStates[sourceIndex].hasFetchedInitial = true
        sourceStates[sourceIndex].failureCount = 0
        sourceStates[sourceIndex].backoffUntil = nil
        sourceStates[sourceIndex].nextURL = page.nextURL
        if page.nextURL == nil || page.nextURL?.isEmpty == true || page.items.isEmpty {
            sourceStates[sourceIndex].isExhausted = true
        }

        let isTagSource: Bool
        if case .tag = source { isTagSource = true } else { isTagSource = false }
        let now = Date()
        var incoming: [SubscriptionFeedFilterAndMixer.MixEntry<PixivIllust>] = []
        for illust in page.items {
            guard !seenWorkIds.contains(illust.id) else { continue }
            guard SubscriptionFeedFilterAndMixer.shouldIncludeIllust(
                illust,
                list: list,
                muteSnapshot: muteSnapshot,
                isTagSource: isTagSource,
                now: now
            ) else { continue }
            seenWorkIds.insert(illust.id)
            let ts = SubscriptionFeedFilterAndMixer.parseCreateDate(illust.createDate)?.timeIntervalSince1970 ?? 0
            let jitter = Double.random(in: -1.0...1.0)
            incoming.append(
                SubscriptionFeedFilterAndMixer.MixEntry(
                    item: illust,
                    workId: illust.id,
                    authorId: illust.user.id,
                    sourceKey: source.key,
                    timestamp: ts,
                    jitter: jitter
                )
            )
        }

        guard !incoming.isEmpty else { return }
        mergeIntoIllustBuffer(incoming, now: now)
    }

    private func handleNovelSuccess(
        sourceIndex: Int,
        source: SubscriptionFeedSource,
        page: SubscriptionFeedPageResult<PixivNovel>,
        dispatchedRateLimitGen: UInt64
    ) {
        guard let list = activeList, sourceStates.indices.contains(sourceIndex) else { return }
        if dispatchedRateLimitGen == rateLimitGeneration {
            consecutiveRateLimits = 0
            globalBackoffUntil = nil
        }
        sourceStates[sourceIndex].hasFetchedInitial = true
        sourceStates[sourceIndex].failureCount = 0
        sourceStates[sourceIndex].backoffUntil = nil
        sourceStates[sourceIndex].nextURL = page.nextURL
        if page.nextURL == nil || page.nextURL?.isEmpty == true || page.items.isEmpty {
            sourceStates[sourceIndex].isExhausted = true
        }

        let isTagSource: Bool
        if case .tag = source { isTagSource = true } else { isTagSource = false }
        let now = Date()
        var incoming: [SubscriptionFeedFilterAndMixer.MixEntry<PixivNovel>] = []
        for novel in page.items {
            guard !seenWorkIds.contains(novel.id) else { continue }
            guard SubscriptionFeedFilterAndMixer.shouldIncludeNovel(
                novel,
                list: list,
                muteSnapshot: muteSnapshot,
                isTagSource: isTagSource,
                now: now
            ) else { continue }
            seenWorkIds.insert(novel.id)
            let ts = SubscriptionFeedFilterAndMixer.parseCreateDate(novel.createDate)?.timeIntervalSince1970 ?? 0
            let jitter = Double.random(in: -1.0...1.0)
            incoming.append(
                SubscriptionFeedFilterAndMixer.MixEntry(
                    item: novel,
                    workId: novel.id,
                    authorId: novel.user.id,
                    sourceKey: source.key,
                    timestamp: ts,
                    jitter: jitter
                )
            )
        }

        guard !incoming.isEmpty else { return }
        mergeIntoNovelBuffer(incoming, now: now)
    }

    private func mergeIntoIllustBuffer(
        _ incoming: [SubscriptionFeedFilterAndMixer.MixEntry<PixivIllust>],
        now: Date
    ) {
        let lockCount = min(lockedPrefixCount, illustEntries.count)
        let frozenPrefix = Array(illustEntries.prefix(lockCount))
        let existingUnlocked = Array(illustEntries.dropFirst(lockCount))
        let mixedTail = SubscriptionFeedFilterAndMixer.mixUnlockedTail(
            existingUnlocked + incoming,
            previousSourceKey: frozenPrefix.last?.sourceKey,
            previousAuthorId: frozenPrefix.last?.authorId,
            now: now
        )
        illustEntries = frozenPrefix + mixedTail
        if lockedPrefixCount == 0 && !illustEntries.isEmpty {
            lockedPrefixCount = min(illustEntries.count, config.firstScreenMaxItems)
        }
    }

    private func mergeIntoNovelBuffer(
        _ incoming: [SubscriptionFeedFilterAndMixer.MixEntry<PixivNovel>],
        now: Date
    ) {
        let lockCount = min(lockedPrefixCount, novelEntries.count)
        let frozenPrefix = Array(novelEntries.prefix(lockCount))
        let existingUnlocked = Array(novelEntries.dropFirst(lockCount))
        let mixedTail = SubscriptionFeedFilterAndMixer.mixUnlockedTail(
            existingUnlocked + incoming,
            previousSourceKey: frozenPrefix.last?.sourceKey,
            previousAuthorId: frozenPrefix.last?.authorId,
            now: now
        )
        novelEntries = frozenPrefix + mixedTail
        if lockedPrefixCount == 0 && !novelEntries.isEmpty {
            lockedPrefixCount = min(novelEntries.count, config.firstScreenMaxItems)
        }
    }

    private func handleSourceFailure(sourceIndex: Int, error: Error) {
        guard sourceStates.indices.contains(sourceIndex) else { return }
        sourceStates[sourceIndex].failureCount += 1
        lastErrorMessage = error.localizedDescription

        let is429: Bool
        if let apiErr = error as? PixivAPIError, case .apiError(let code, _) = apiErr, code == 429 {
            is429 = true
        } else {
            is429 = false
        }

        if is429 {
            rateLimitGeneration &+= 1
            let capturedRLGen = rateLimitGeneration
            let capturedEpoch = sessionEpoch
            consecutiveRateLimits += 1
            let delay = min(30.0, config.baseBackoffSeconds * pow(2.0, Double(consecutiveRateLimits - 1)))
            let until = Date().addingTimeInterval(delay)
            globalBackoffUntil = until
            sourceStates[sourceIndex].backoffUntil = until
            scheduleRateLimitWakeup(after: delay, expectedEpoch: capturedEpoch, expectedRateLimitGen: capturedRLGen)
        } else if sourceStates[sourceIndex].failureCount >= 2 {
            sourceStates[sourceIndex].isExhausted = true
        } else {
            sourceStates[sourceIndex].backoffUntil = Date().addingTimeInterval(config.baseBackoffSeconds)
            scheduleSourceBackoffWakeup(after: config.baseBackoffSeconds, expectedEpoch: sessionEpoch)
        }
    }

    // MARK: - Snapshot Construction

    private func buildSnapshot() -> SubscriptionFeedSnapshot {
        let list = activeList
        let mode = list?.mode ?? .illust
        let allowAI = (list?.filter.aiFilterType ?? 0) == 2
        let illusts = illustEntries.map(\.item)
        let novels = novelEntries.map(\.item)
        let isPreparing = !activeTasks.isEmpty
        let hasMore = sourceStates.contains { !$0.isExhausted }
        let completed = sourceStates.filter(\.hasFetchedInitial).count
        let rateLimited = isInGlobalBackoff()

        // Early-exit scan: stop as soon as 4 visible (`.show` under user's content filter) remote cover URLs are gathered.
        var coverCandidates: [String] = []
        coverCandidates.reserveCapacity(SubscriptionListLimits.maxCoverURLs)
        var seenCovers = Set<String>()
        if mode == .illust {
            for item in illusts {
                if let muteSnapshot {
                    if muteSnapshot.evaluateContentFilter(for: item, allowAI: allowAI) != .show {
                        continue
                    }
                } else if item.xRestrict > 0 || item.isR18Only || item.isR18G {
                    continue
                }
                let raw = item.imageUrls.squareMedium.isEmpty ? item.imageUrls.medium : item.imageUrls.squareMedium
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed),
                      seenCovers.insert(trimmed).inserted else { continue }
                coverCandidates.append(trimmed)
                if coverCandidates.count >= SubscriptionListLimits.maxCoverURLs { break }
            }
        } else {
            for item in novels {
                if let muteSnapshot {
                    if muteSnapshot.evaluateContentFilter(for: item, allowAI: allowAI) != .show {
                        continue
                    }
                } else if item.xRestrict > 0 || item.isXRestricted || item.isR18Only || item.isR18G {
                    continue
                }
                let raw = item.imageUrls.medium.isEmpty ? item.imageUrls.squareMedium : item.imageUrls.medium
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed),
                      seenCovers.insert(trimmed).inserted else { continue }
                coverCandidates.append(trimmed)
                if coverCandidates.count >= SubscriptionListLimits.maxCoverURLs { break }
            }
        }

        return SubscriptionFeedSnapshot(
            sessionEpoch: sessionEpoch,
            listId: list?.id ?? UUID(),
            mode: mode,
            illusts: illusts,
            novels: novels,
            lockedPrefixCount: min(lockedPrefixCount, mode == .illust ? illusts.count : novels.count),
            isPreparingContent: isPreparing,
            hasMore: hasMore,
            isRateLimited: rateLimited,
            rateLimitedUntil: rateLimited ? globalBackoffUntil : nil,
            completedSourcesCount: completed,
            totalSourcesCount: sourceStates.count,
            coverCandidateURLs: coverCandidates,
            lastErrorMessage: lastErrorMessage
        )
    }

    private func emit(_ snapshot: SubscriptionFeedSnapshot) {
        onUpdate?(snapshot)
    }
}
