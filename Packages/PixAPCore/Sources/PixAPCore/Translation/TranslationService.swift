import CoreGraphics
import Foundation

/// Pure-Swift main-actor facade consumed by all native iPhone / iPad / Mac screens
/// (artwork feeds, detail, comments, profiles, spotlights, search, and novels).
/// Handles debouncing, Japanese-locale disabling, progressive long-text chunking,
/// cancellation, cache management, and single-shot circuit-breaker notifications.
@MainActor
public final class TranslationService {
    public static let shared = TranslationService()

    public let settings: TranslationSettingsStore
    public let usage: TranslationUsageTracker
    /// Injectable platform UI hook invoked on `@MainActor` with a user-facing warning message
    /// when a 401/402 error trips the shared translation circuit breaker.
    @MainActor public var onCircuitBreakNotice: ((String) -> Void)?

    private let scheduler: TranslationScheduler
    private let cache: TranslationCacheStore
    private let client: OpenAICompatibleClient
    private var stateObserver: NSObjectProtocol?

    public init(
        settings: TranslationSettingsStore? = nil,
        usage: TranslationUsageTracker? = nil,
        scheduler: TranslationScheduler = .shared,
        cache: TranslationCacheStore = .shared,
        client: OpenAICompatibleClient = .shared
    ) {
        let resolvedSettings = settings ?? .shared
        let resolvedUsage = usage ?? .shared
        self.settings = resolvedSettings
        self.usage = resolvedUsage
        self.scheduler = scheduler
        self.cache = cache
        self.client = client

        Task { [weak self] in
            await scheduler.setCallbacks(
                onUsageRecorded: { metrics in
                    Task { @MainActor in
                        resolvedUsage.recordAPIUsage(
                            prompt: metrics.promptTokens,
                            cacheHit: metrics.promptCacheHitTokens,
                            completion: metrics.completionTokens
                        )
                    }
                },
                onLocalCacheHit: {
                    Task { @MainActor in
                        resolvedUsage.recordLocalCacheHit()
                    }
                },
                onCircuitBroken: { [weak self] message in
                    Task { @MainActor in
                        self?.handleCircuitBreakNotice(message: message)
                    }
                }
            )
        }

        stateObserver = NotificationCenter.default.addObserver(
            forName: .pixapTranslationStateDidChange,
            object: resolvedSettings,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSettingsChanged()
            }
        }
    }

    deinit {
        if let stateObserver {
            NotificationCenter.default.removeObserver(stateObserver)
        }
    }

    public var isFeatureAvailable: Bool {
        settings.isFeatureAvailable
    }

    public var canTranslate: Bool {
        settings.snapshot.canTranslate
    }

    public var canTranslateComments: Bool {
        let snap = settings.snapshot
        return snap.canTranslate && snap.translateComments
    }

    public var isImageTranslationEnabled: Bool {
        let snap = settings.snapshot
        // 用户决策：图片翻译必须配置 VLM 且已通过图片支持确认（DS 官方 Flash 默认支持），并开启「翻译图片」开关。
        let hasVLM = snap.hasAPIKey || snap.isDemoMode
        return snap.isFeatureAvailable
            && snap.isEnabled
            && snap.translateImages
            && hasVLM
            && settings.effectiveVisionSupportStatus == .supported
    }

    /// Requests translation of a short/medium text (title, tag, comment, search trend/suggestion).
    /// Supports optional viewport dwell `debounceMs` (e.g. 200ms for waterfall feeds) and immediate
    /// cancellation when the caller scrolls off-screen or reuses a cell.
    @discardableResult
    public func translate(
        text: String,
        priority: TranslationPriority,
        context: TranslationContext = .none,
        debounceMs: Int = 0,
        completion: @escaping @MainActor (TranslationResult) -> Void
    ) -> TranslationHandle {
        let config = settings.snapshot
        guard config.canTranslate else {
            completion(.skipped)
            return .noop
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
            completion(.skipped)
            return .noop
        }

        let sourceTier = config.preferredSourceTier
        let key = TranslationCacheStore.cacheKey(
            text: trimmed,
            targetLanguage: config.targetLanguage,
            sourceTier: sourceTier
        )

        // Ultra-fast synchronous L1 memory path: 0ms, zero Task allocation, zero actor hop!
        switch cache.lookupMemorySync(key: key) {
        case .positive(let cached):
            usage.recordLocalCacheHit()
            let sanitized = OpenAICompatibleClient.sanitizeTranslatedOutput(cached, original: trimmed)
            completion(.translated(text: sanitized, fromCache: true))
            return .noop
        case .negative:
            completion(.fallbackOriginal)
            return .noop
        case .miss:
            break
        }

        let subscriberID = UUID()
        let handle = TranslationHandle()
        // Cap viewport dwell delay to <= 40ms so opening a screen dispatches near-instantly
        // while fast-flinging cells still cancel cleanly before the HTTP request launches.
        let effectiveDebounceMs = debounceMs > 0 ? min(debounceMs, 40) : 0

        let task = Task { [weak self, weak handle] in
            guard let self else { return }

            // Check L2 SQLite BEFORE waiting for dwell delay so cached items render immediately.
            // DemoMode mock translations never read or write the persistent SQLite disk cache.
            switch await self.cache.lookup(key: key, includeDisk: !config.usesDemoMock) {
            case .positive(let cached):
                guard !(handle?.isCancelled ?? true), !Task.isCancelled else { return }
                self.usage.recordLocalCacheHit()
                let sanitized = OpenAICompatibleClient.sanitizeTranslatedOutput(cached, original: trimmed)
                completion(.translated(text: sanitized, fromCache: true))
                return
            case .negative:
                guard !(handle?.isCancelled ?? true), !Task.isCancelled else { return }
                completion(.fallbackOriginal)
                return
            case .miss:
                break
            }

            if effectiveDebounceMs > 0 {
                try? await Task.sleep(nanoseconds: UInt64(effectiveDebounceMs) * 1_000_000)
                guard !(handle?.isCancelled ?? true), !Task.isCancelled else { return }
            }

            await self.scheduler.enqueue(
                text: trimmed,
                priority: priority,
                context: context,
                config: config,
                subscriberID: subscriberID,
                skipCacheCheck: true
            ) { result in
                Task { @MainActor in
                    guard !(handle?.isCancelled ?? true) else { return }
                    completion(result)
                }
            }
        }

        handle.setCancelAction { [weak self] in
            task.cancel()
            guard let self else { return }
            Task {
                await self.scheduler.cancel(subscriberID: subscriberID)
            }
        }
        return handle
    }

    /// Progressively translates long text (artwork caption, artist bio, Pixivision description).
    /// Chunk 0 runs at P0 (`critical`) for instant first reveal; subsequent chunks run concurrently at P1 (`high`).
    /// Calls `onUpdate(reassembledText, fromCache, isFinal)` whenever a chunk arrives.
    @discardableResult
    public func translateLongText(
        text: String,
        context: TranslationContext = .none,
        onUpdate: @escaping @MainActor (_ text: String, _ fromCache: Bool, _ isFinal: Bool) -> Void
    ) -> TranslationHandle {
        let config = settings.snapshot
        guard config.canTranslate else { return .noop }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
            return .noop
        }

        let chunks = TranslationChunker.split(trimmed)
        if chunks.count <= 1 {
            return translate(text: trimmed, priority: .critical, context: context) { result in
                if case .translated(let out, let fromCache) = result {
                    onUpdate(out, fromCache, true)
                }
            }
        }

        let compositeHandle = TranslationHandle()
        var childHandles: [TranslationHandle] = []
        var translatedByIndex: [Int: String] = [:]
        var completedCount = 0
        var allFromCache = true
        var anyTranslated = false
        let total = chunks.count

        for chunk in chunks {
            let chunkPriority: TranslationPriority = chunk.index == 0 ? .critical : .high
            let child = translate(
                text: chunk.text,
                priority: chunkPriority,
                context: context
            ) { [weak compositeHandle] result in
                guard !(compositeHandle?.isCancelled ?? true) else { return }
                completedCount += 1
                switch result {
                case .translated(let out, let fromCache):
                    translatedByIndex[chunk.index] = out
                    anyTranslated = true
                    if !fromCache { allFromCache = false }
                case .skipped, .fallbackOriginal:
                    translatedByIndex[chunk.index] = chunk.text
                }

                let isFinal = completedCount >= total
                if anyTranslated {
                    let assembled = TranslationChunker.reassemble(
                        chunks: chunks,
                        translatedByIndex: translatedByIndex
                    )
                    onUpdate(assembled, allFromCache && isFinal, isFinal)
                }
            }
            childHandles.append(child)
        }

        compositeHandle.setCancelAction {
            for h in childHandles { h.cancel() }
        }
        return compositeHandle
    }

    /// Touches the per-work Story Bible sliding expiration clock when a novel is opened,
    /// resetting its TTL (e.g. 14 days) and lazily pruning any expired novel memories.
    public func touchNovelMemory(novelId: Int, seriesId: Int?) {
        let config = settings.snapshot
        guard config.isFeatureAvailable, config.novelAdvancedTranslationEnabled else { return }
        let scopeKey = NovelMemoryStore.scopeKey(
            novelId: novelId,
            seriesId: seriesId,
            targetLanguage: config.targetLanguage
        )
        let days = config.novelMemoryRetentionDays
        Task {
            await NovelMemoryStore.shared.touch(scopeKey: scopeKey, retentionDays: days)
        }
    }

    /// Result of local-cache-only novel hydration (L1 memory / L2 SQLite, zero network calls).
    public struct CachedNovelTranslationHydration: Sendable {
        public let advancedMode: Bool
        public let targetLanguage: Int
        public var translatedTitle: String?
        public var translatedSeriesTitle: String?
        public var translatedChapters: [Int: String] = [:]
        public var translatedBlocks: [Int: String] = [:]

        public init(
            advancedMode: Bool,
            targetLanguage: Int,
            translatedTitle: String? = nil,
            translatedSeriesTitle: String? = nil,
            translatedChapters: [Int: String] = [:],
            translatedBlocks: [Int: String] = [:]
        ) {
            self.advancedMode = advancedMode
            self.targetLanguage = targetLanguage
            self.translatedTitle = translatedTitle
            self.translatedSeriesTitle = translatedSeriesTitle
            self.translatedChapters = translatedChapters
            self.translatedBlocks = translatedBlocks
        }

        public var hasAny: Bool {
            translatedTitle != nil
                || translatedSeriesTitle != nil
                || !translatedChapters.isEmpty
                || !translatedBlocks.isEmpty
        }
    }

    /// Zero-hop synchronous L1 memory lookup for an entire novel episode's title, chapters, and prose blocks.
    /// Safe to call directly on MainActor before initial pagination so already-cached episodes render
    /// 100% translated on frame 0 without Japanese flash or mid-curl repagination.
    public func lookupCachedNovelTranslationsSync(
        title: String?,
        seriesTitle: String?,
        chapters: [(id: Int, title: String)],
        proseBlocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata
    ) -> CachedNovelTranslationHydration? {
        let config = settings.snapshot
        guard config.canTranslate else { return nil }

        let targetLang = config.targetLanguage
        let sourceTier = config.preferredSourceTier
        let isAdvanced = config.novelAdvancedTranslationEnabled
        let scopeKey = NovelMemoryStore.scopeKey(
            novelId: metadata.novelId,
            seriesId: metadata.seriesId,
            targetLanguage: targetLang
        )
        let proseFingerprint = isAdvanced ? "novel_adv|\(scopeKey)" : ""
        let maxChunkChars = isAdvanced ? 780 : 750

        var result = CachedNovelTranslationHydration(
            advancedMode: isAdvanced,
            targetLanguage: targetLang.rawValue
        )

        if let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTitle.isEmpty,
           LocalTextFilter.shouldTranslate(rawTitle, targetLanguage: targetLang) {
            let key = TranslationCacheStore.cacheKey(text: rawTitle, targetLanguage: targetLang, sourceTier: sourceTier)
            if case let .positive(cached) = cache.lookupMemorySync(key: key) {
                result.translatedTitle = cached
            }
        }

        if let rawSeries = seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSeries.isEmpty,
           LocalTextFilter.shouldTranslate(rawSeries, targetLanguage: targetLang) {
            let key = TranslationCacheStore.cacheKey(text: rawSeries, targetLanguage: targetLang, sourceTier: sourceTier)
            if case let .positive(cached) = cache.lookupMemorySync(key: key) {
                result.translatedSeriesTitle = cached
            }
        }

        for (id, rawChapter) in chapters {
            let trimmed = rawChapter.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, LocalTextFilter.shouldTranslate(trimmed, targetLanguage: targetLang) else {
                continue
            }
            let key = TranslationCacheStore.cacheKey(text: trimmed, targetLanguage: targetLang, sourceTier: sourceTier)
            if case let .positive(cached) = cache.lookupMemorySync(key: key) {
                result.translatedChapters[id] = cached
            }
        }

        for (id, rawText) in proseBlocks {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, LocalTextFilter.shouldTranslate(trimmed, targetLanguage: targetLang) else {
                continue
            }
            let chunks = TranslationChunker.split(trimmed, maxChunkChars: maxChunkChars)
            guard !chunks.isEmpty else { continue }
            var translatedByIndex: [Int: String] = [:]
            var allHit = true
            for chunk in chunks {
                let key = TranslationCacheStore.cacheKey(
                    text: chunk.text,
                    targetLanguage: targetLang,
                    contextFingerprint: proseFingerprint,
                    sourceTier: sourceTier
                )
                if case let .positive(cached) = cache.lookupMemorySync(key: key) {
                    translatedByIndex[chunk.index] = cached
                } else {
                    allHit = false
                    break
                }
            }
            if allHit {
                result.translatedBlocks[id] = TranslationChunker.reassemble(
                    chunks: chunks,
                    translatedByIndex: translatedByIndex
                )
            }
        }

        return result.hasAny ? result : nil
    }

    /// Fast local-cache-only batch lookup (L1 memory + L2 SQLite, zero network requests) for an entire episode.
    /// Pre-hydrates all cached blocks before initial pagination so opening or switching episodes never flashes
    /// untranslated source text or triggers cascading backward-turn repagination.
    public func lookupCachedNovelTranslations(
        title: String?,
        seriesTitle: String?,
        chapters: [(id: Int, title: String)],
        proseBlocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata
    ) async -> CachedNovelTranslationHydration? {
        let config = settings.snapshot
        guard config.canTranslate else { return nil }

        let targetLang = config.targetLanguage
        let sourceTier = config.preferredSourceTier
        let includeDisk = !config.usesDemoMock
        let isAdvanced = config.novelAdvancedTranslationEnabled
        let scopeKey = NovelMemoryStore.scopeKey(
            novelId: metadata.novelId,
            seriesId: metadata.seriesId,
            targetLanguage: targetLang
        )
        let proseFingerprint = isAdvanced ? "novel_adv|\(scopeKey)" : ""
        let maxChunkChars = isAdvanced ? 780 : 750
        let cache = self.cache

        struct PreparedProseKeyPlan: Sendable {
            let blockID: Int
            let chunks: [TranslationChunker.Chunk]
            let keys: [String]
        }
        struct PreparedNovelCachePlan: Sendable {
            let titleKey: String?
            let seriesKey: String?
            let chapterKeys: [(id: Int, key: String)]
            let prosePlans: [PreparedProseKeyPlan]
            let uniqueKeys: [String]
        }

        // Offload all regex filtering, chunk splitting, and SHA-256 hashing off `@MainActor`,
        // forwarding structured cancellation immediately into the detached worker.
        let planTask = Task.detached(priority: .userInitiated) { () -> PreparedNovelCachePlan in
            var uniqueSet = Set<String>()
            var uniqueKeys: [String] = []
            func register(_ key: String) {
                if uniqueSet.insert(key).inserted {
                    uniqueKeys.append(key)
                }
            }

            var titleKey: String?
            if let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTitle.isEmpty,
               LocalTextFilter.shouldTranslate(rawTitle, targetLanguage: targetLang) {
                let k = TranslationCacheStore.cacheKey(text: rawTitle, targetLanguage: targetLang, sourceTier: sourceTier)
                titleKey = k
                register(k)
            }

            var seriesKey: String?
            if let rawSeries = seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawSeries.isEmpty,
               LocalTextFilter.shouldTranslate(rawSeries, targetLanguage: targetLang) {
                let k = TranslationCacheStore.cacheKey(text: rawSeries, targetLanguage: targetLang, sourceTier: sourceTier)
                seriesKey = k
                register(k)
            }

            var chapterKeys: [(id: Int, key: String)] = []
            chapterKeys.reserveCapacity(chapters.count)
            for (id, rawChapter) in chapters {
                if Task.isCancelled { break }
                let trimmed = rawChapter.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, LocalTextFilter.shouldTranslate(trimmed, targetLanguage: targetLang) else {
                    continue
                }
                let k = TranslationCacheStore.cacheKey(text: trimmed, targetLanguage: targetLang, sourceTier: sourceTier)
                chapterKeys.append((id: id, key: k))
                register(k)
            }

            var prosePlans: [PreparedProseKeyPlan] = []
            prosePlans.reserveCapacity(proseBlocks.count)
            for (id, rawText) in proseBlocks {
                if Task.isCancelled { break }
                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, LocalTextFilter.shouldTranslate(trimmed, targetLanguage: targetLang) else {
                    continue
                }
                let chunks = TranslationChunker.split(trimmed, maxChunkChars: maxChunkChars)
                guard !chunks.isEmpty else { continue }
                var chunkKeys: [String] = []
                chunkKeys.reserveCapacity(chunks.count)
                for chunk in chunks {
                    let k = TranslationCacheStore.cacheKey(
                        text: chunk.text,
                        targetLanguage: targetLang,
                        contextFingerprint: proseFingerprint,
                        sourceTier: sourceTier
                    )
                    chunkKeys.append(k)
                    register(k)
                }
                prosePlans.append(PreparedProseKeyPlan(blockID: id, chunks: chunks, keys: chunkKeys))
            }

            return PreparedNovelCachePlan(
                titleKey: titleKey,
                seriesKey: seriesKey,
                chapterKeys: chapterKeys,
                prosePlans: prosePlans,
                uniqueKeys: uniqueKeys
            )
        }
        let plan = await withTaskCancellationHandler {
            await planTask.value
        } onCancel: {
            planTask.cancel()
        }

        if Task.isCancelled || plan.uniqueKeys.isEmpty { return nil }

        // Single batched SQLite + L1 resolution instead of 100–240 sequential actor hops.
        let hits = await cache.lookupPositiveBatch(keys: plan.uniqueKeys, includeDisk: includeDisk)
        if Task.isCancelled || hits.isEmpty { return nil }

        let reassembleTask = Task.detached(priority: .userInitiated) { () -> CachedNovelTranslationHydration in
            var out = CachedNovelTranslationHydration(
                advancedMode: isAdvanced,
                targetLanguage: targetLang.rawValue
            )
            if let k = plan.titleKey, let v = hits[k] {
                out.translatedTitle = v
            }
            if let k = plan.seriesKey, let v = hits[k] {
                out.translatedSeriesTitle = v
            }
            for item in plan.chapterKeys {
                if Task.isCancelled { break }
                if let v = hits[item.key] {
                    out.translatedChapters[item.id] = v
                }
            }
            for item in plan.prosePlans {
                if Task.isCancelled { break }
                var translatedByIndex: [Int: String] = [:]
                var allHit = true
                for (idx, chunk) in item.chunks.enumerated() {
                    if let cached = hits[item.keys[idx]] {
                        translatedByIndex[chunk.index] = cached
                    } else {
                        allHit = false
                        break
                    }
                }
                if allHit {
                    out.translatedBlocks[item.blockID] = TranslationChunker.reassemble(
                        chunks: item.chunks,
                        translatedByIndex: translatedByIndex
                    )
                }
            }
            return out
        }
        let result = await withTaskCancellationHandler {
            await reassembleTask.value
        } onCancel: {
            reassembleTask.cancel()
        }

        guard !Task.isCancelled else { return nil }
        return result.hasAny ? result : nil
    }

    /// Batch-resolves locally cached translations (L1 memory + L2 SQLite, zero network) for a list of
    /// titles/texts so local History search can match translated titles alongside original titles.
    public func lookupCachedTranslationsBatch(for texts: [String]) async -> [String: String] {
        let config = settings.snapshot
        guard config.isEnabled, !texts.isEmpty else { return [:] }
        let targetLang = config.targetLanguage
        let includeDisk = !config.usesDemoMock
        let tiers: [TranslationSourceTier]
        if config.usesDemoMock {
            tiers = [.demoMemory]
        } else {
            var ordered: [TranslationSourceTier] = [config.preferredSourceTier]
            for fallback: TranslationSourceTier in [.ai, .appleOffline, .legacy] where !ordered.contains(fallback) {
                ordered.append(fallback)
            }
            tiers = ordered
        }

        let planTask = Task.detached(priority: .userInitiated) { () -> ([(text: String, keys: [String])], [String]) in
            var seenText = Set<String>()
            var uniqueKeysSet = Set<String>()
            var uniqueKeys: [String] = []
            var pairs: [(text: String, keys: [String])] = []
            for raw in texts {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seenText.insert(trimmed).inserted else { continue }
                var keys: [String] = []
                keys.reserveCapacity(tiers.count)
                for tier in tiers {
                    let key = TranslationCacheStore.cacheKey(text: trimmed, targetLanguage: targetLang, sourceTier: tier)
                    keys.append(key)
                    if uniqueKeysSet.insert(key).inserted {
                        uniqueKeys.append(key)
                    }
                }
                pairs.append((trimmed, keys))
            }
            return (pairs, uniqueKeys)
        }
        let (pairs, uniqueKeys) = await withTaskCancellationHandler {
            await planTask.value
        } onCancel: {
            planTask.cancel()
        }
        if Task.isCancelled || uniqueKeys.isEmpty { return [:] }

        let hits = await cache.lookupPositiveBatch(keys: uniqueKeys, includeDisk: includeDisk)
        if Task.isCancelled || hits.isEmpty { return [:] }

        var resolved: [String: String] = [:]
        resolved.reserveCapacity(hits.count)
        for pair in pairs {
            for key in pair.keys {
                if let translated = hits[key], !translated.isEmpty {
                    let sanitized = OpenAICompatibleClient.sanitizeTranslatedOutput(translated, original: pair.text)
                    if !sanitized.isEmpty {
                        resolved[pair.text] = sanitized
                    }
                    break
                }
            }
        }
        return resolved
    }

    /// Translates novel prose blocks using either fast concurrent streaming (standard) or
    /// the sequential compact Story-Bible pipeline ("小说高级翻译") based on user settings.
    @discardableResult
    public func translateNovelBlocks(
        _ blocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        forceRefresh: Bool = false,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void,
        onAllFinished: @escaping @MainActor () -> Void
    ) -> TranslationHandle {
        let config = settings.snapshot
        guard config.canTranslate else {
            onAllFinished()
            return .noop
        }
        return NovelTranslationEngine.shared.translateBlocks(
            blocks,
            metadata: metadata,
            config: config,
            forceRefresh: forceRefresh,
            onUsage: { [usage] metrics in
                Task { @MainActor in
                    usage.recordAPIUsage(
                        prompt: metrics.promptTokens,
                        cacheHit: metrics.promptCacheHitTokens,
                        completion: metrics.completionTokens
                    )
                }
            },
            onLocalCacheHit: { [usage] in
                Task { @MainActor in
                    usage.recordLocalCacheHit()
                }
            },
            onCircuitBroken: { [weak self] message in
                Task { @MainActor in
                    self?.handleCircuitBreakNotice(message: message)
                }
            },
            onBlockUpdate: onBlockUpdate,
            onAllFinished: onAllFinished
        )
    }

    public func cancelAll() {
        Task {
            await scheduler.cancelAll()
        }
    }

    public func clearCache() async {
        await cache.clearAll()
        await NovelMemoryStore.shared.clearAll()
        NotificationCenter.default.postOnMain(name: .pixapTranslationCacheDidClear, object: self)
    }

    public func cacheEntryCount() async -> Int {
        await cache.entryCount()
    }

    public func testConnection() async throws -> TranslationConnectionTestResult {
        let config = settings.snapshot
        let forceProbe = settings.debugPretendUnknownDSVisionOnce
        let result = try await client.testConnection(config: config, forceVisionProbe: forceProbe)
        settings.circuitBrokenMessage = nil
        await scheduler.resetCircuitBreaker()
        if forceProbe {
            settings.consumeDebugPretendUnknownDSVisionOnce()
        }
        if result.visionSupport != .unknown {
            settings.recordVisionSupportStatus(result.visionSupport, baseURL: config.baseURL, model: config.model)
        }
        return result
    }

    public func testVisionSupport() async throws -> VisionSupportStatus {
        let config = settings.snapshot
        defer {
            settings.consumeDebugPretendUnknownDSVisionOnce()
        }
        let status = try await client.testVisionSupport(config: config)
        settings.recordVisionSupportStatus(status, baseURL: config.baseURL, model: config.model)
        return status
    }

    public func translateImage(
        _ image: CGImage,
        context: TranslationContext,
        anchors: [ImageTextAnchor] = []
    ) async throws -> (blocks: [ImageTranslationBlock], usage: TranslationUsageMetrics) {
        let config = settings.snapshot
        guard config.isFeatureAvailable, config.isEnabled, config.translateImages,
              settings.effectiveVisionSupportStatus == .supported else {
            throw TranslationClientError.invalidConfiguration("未开启图片翻译")
        }
        guard config.hasAPIKey || config.isDemoMode else {
            throw TranslationClientError.invalidConfiguration("请先配置支持图片的 AI 模型")
        }
        let providerSlot: TranslationProviderSlot = {
            if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                return .secondary
            }
            return .primary
        }()
        if !config.usesDemoMock && TranslationCircuitBreaker.shared.isBroken(for: providerSlot) {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "Circuit breaker open")
        }
        let targetLang = config.targetLanguage.isJapanese ? .zhCN : config.targetLanguage
        do {
            let res = try await client.translateImageBlocks(
                image: image,
                targetLanguage: targetLang,
                context: context,
                anchors: anchors,
                config: config
            )
            if res.usage.promptTokens > 0 || res.usage.completionTokens > 0 {
                usage.recordAPIUsage(
                    prompt: res.usage.promptTokens,
                    cacheHit: res.usage.promptCacheHitTokens,
                    completion: res.usage.completionTokens
                )
            }
            return res
        } catch let err as TranslationClientError {
            if case .visionUnsupported = err {
                if providerSlot == .secondary {
                    settings.recordVisionSupportStatus(
                        .unsupported,
                        baseURL: config.secondaryBaseURL,
                        model: config.secondaryModel
                    )
                } else {
                    settings.recordVisionSupportStatus(.unsupported, baseURL: config.baseURL, model: config.model)
                }
            } else if case .unauthorized(_, let msg) = err {
                if providerSlot == .secondary {
                    _ = TranslationCircuitBreaker.shared.trip(message: msg, for: .secondary)
                } else if TranslationCircuitBreaker.shared.trip(message: msg, for: .primary) {
                    handleCircuitBreakNotice(message: msg)
                }
            }
            throw err
        }
    }

    public func handleCircuitBreakNotice(message: String) {
        let hasAppleOffline = settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack
        let friendly = hasAppleOffline
            ? "AI API 鉴权异常，已自动切换为 Apple 系统离线翻译"
            : "AI 翻译暂停：API Key 无效或余额不足，请在设置中检查"
        settings.circuitBrokenMessage = message.isEmpty ? friendly : message
        onCircuitBreakNotice?(friendly)
    }

    private func handleSettingsChanged() {
        let snap = settings.snapshot
        if !snap.isFeatureAvailable || !snap.isEnabled {
            Task { await scheduler.cancelAll() }
            return
        }
        Task {
            await scheduler.updateMaxConcurrency(snap.maxConcurrency)
            if settings.circuitBrokenMessage == nil {
                await scheduler.resetCircuitBreaker()
            }
        }
    }
}
