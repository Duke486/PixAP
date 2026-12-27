import Foundation

// MARK: - Novel Literary Translation Engine (Standard Streaming + Advanced Story-Bible Pipeline)

public struct NovelTranslationMetadata: Sendable {
    public let novelId: Int
    public let seriesId: Int?
    public let seriesTitle: String?
    public let title: String
    public let caption: String
    public let tags: [String]
    public let isR18: Bool

    public init(
        novelId: Int,
        seriesId: Int?,
        seriesTitle: String?,
        title: String,
        caption: String,
        tags: [String],
        isR18: Bool
    ) {
        self.novelId = novelId
        self.seriesId = seriesId
        self.seriesTitle = seriesTitle
        self.title = title
        self.caption = caption
        self.tags = tags
        self.isR18 = isR18
    }
}

/// Dedicated literary translation engine for Pixiv novels:
/// - **Standard Mode**: High-speed concurrent SSE streaming over literary chunks (~750 chars),
///   preserving dialogue flow, paragraph spacing, and ACGN terminology.
/// - **Advanced Mode ("小说高级翻译")**: Sequential reading-order translation with a compact,
///   anti-bloat per-work/per-series `NovelStoryBible` + 2-sentence sliding `[PrevTail]`.
///   Uses a single-pass structured tail (`⟦MEM⟧...⟦/MEM⟧`) at 0 extra RTT: prose streams live
///   to the reader while any newly learned setting/names are merged & locked by first occurrence.
public final class NovelTranslationEngine: Sendable {
    public static let shared = NovelTranslationEngine()

    private static let memOpenMarker = "⟦MEM⟧"
    private static let memCloseMarker = "⟦/MEM⟧"

    /// Static byte-identical system prompt for Standard Novel Translation (high Prefix Cache hit).
    private static let standardNovelSystemPrompt = """
    You are a seasoned literary translator specializing in Japanese light novels, Pixiv fanfiction, and ACGN fiction.
    Translate the novel excerpt into fluid, evocative, expressive target-language literary prose.
    Rules:
    1. Preserve narrative voice, character speech nuances, dialogue quotation style, emotional pacing, and original paragraph breaks faithfully.
    2. Use canonical localized names for established anime/game/Vocaloid franchises and characters. Keep OC names natural and consistent.
    3. Preserve placeholders (⟦U0⟧), URLs, and emphasis formatting.
    4. When the excerpt contains numbered paragraph markers (⟦P1⟧, ⟦P2⟧, ...), output EVERY numbered marker verbatim in the exact same order, each immediately followed by that paragraph's translation. NEVER merge, split, renumber, or omit any ⟦Pk⟧ marker.
    5. Output ONLY the translated prose with zero notes, commentary, or markdown code fences.
    """

    /// Static byte-identical system prompt for Advanced Novel Translation with compact single-pass Story Bible delta.
    private static let advancedNovelSystemPrompt = """
    You are a master literary translator specializing in Japanese light novels, Pixiv fanfiction, and ACGN fiction.
    Translate the excerpt into cohesive, natural, expressive target-language literary prose.
    Rules:
    1. STRICT CONSISTENCY: Always obey every locked name/term in `[Story Bible]` verbatim—NEVER change an already-established character name or term translation. Use `[PrevTail]` solely for pronoun and flow continuity (do NOT re-translate `[PrevTail]`).
    2. Preserve character voice, dialogue rhythm, honorific nuance, and original paragraph breaks.
    3. When the excerpt contains numbered paragraph markers (⟦P1⟧, ⟦P2⟧, ...), output EVERY numbered marker verbatim in the exact same order, each immediately followed by that paragraph's translation. NEVER merge, split, renumber, or omit any ⟦Pk⟧ marker.
    4. Output ONLY the translated prose first, with zero commentary or code fences.
    5. MEMORY DELTA (OPTIONAL, STRICTLY COMPACT): At the very end AFTER the translated prose, ONLY IF this excerpt introduces important NEW recurring character names, key locations, specialized world terms, or needs initial/updated premise summary, append ONE single-line block:
       ⟦MEM⟧{"summary":"<=160 chars condensed premise (omit if unchanged)","voice":"<=40 chars prose tone (omit if already set)","add":[{"s":"original term","t":"first translation","k":"char|place|term|title","n":"<=12 chars role note"}]}⟦/MEM⟧
       - NEVER repeat terms already in `[Story Bible]`.
       - NEVER record ordinary dictionary words, verbs, or sentences—ONLY key recurring names & proper nouns.
       - If nothing genuinely new was learned, OMIT `⟦MEM⟧...⟦/MEM⟧` completely.
    """

    private let client: OpenAICompatibleClient
    private let cache: TranslationCacheStore
    private let memoryStore: NovelMemoryStore
    private let circuitBreaker: TranslationCircuitBreaker

    public init(
        client: OpenAICompatibleClient = .shared,
        cache: TranslationCacheStore = .shared,
        memoryStore: NovelMemoryStore = .shared,
        circuitBreaker: TranslationCircuitBreaker = .shared
    ) {
        self.client = client
        self.cache = cache
        self.memoryStore = memoryStore
        self.circuitBreaker = circuitBreaker
    }

    /// Translates an ordered sequence of novel prose blocks `(blockID, plainText)`.
    /// Streams progressive block updates onto `@MainActor` via `onBlockUpdate(blockID, text, isFinal)`.
    /// When `forceRefresh == true`, bypasses local cache lookup and overwrites cached output on completion.
    public func translateBlocks(
        _ blocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool = false,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void,
        onAllFinished: @escaping @MainActor () -> Void
    ) -> TranslationHandle {
        guard config.canTranslate, !blocks.isEmpty else {
            Task { @MainActor in onAllFinished() }
            return .noop
        }

        let handle = TranslationHandle()
        let task = Task { [weak self, weak handle] in
            defer {
                Task { @MainActor in
                    if !(handle?.isCancelled ?? true) {
                        onAllFinished()
                    }
                }
            }
            guard let self else { return }

            let scopeKey = NovelMemoryStore.scopeKey(
                novelId: metadata.novelId,
                seriesId: metadata.seriesId,
                targetLanguage: config.targetLanguage
            )
            await self.memoryStore.touch(scopeKey: scopeKey, retentionDays: config.novelMemoryRetentionDays)

            if config.novelAdvancedTranslationEnabled {
                await self.runAdvancedSequentialPipeline(
                    blocks: blocks,
                    metadata: metadata,
                    scopeKey: scopeKey,
                    config: config,
                    forceRefresh: forceRefresh,
                    handle: handle,
                    onUsage: onUsage,
                    onLocalCacheHit: onLocalCacheHit,
                    onCircuitBroken: onCircuitBroken,
                    onBlockUpdate: onBlockUpdate
                )
            } else {
                await self.runStandardConcurrentPipeline(
                    blocks: blocks,
                    metadata: metadata,
                    scopeKey: scopeKey,
                    config: config,
                    forceRefresh: forceRefresh,
                    handle: handle,
                    onUsage: onUsage,
                    onLocalCacheHit: onLocalCacheHit,
                    onCircuitBroken: onCircuitBroken,
                    onBlockUpdate: onBlockUpdate
                )
            }
        }

        handle.setCancelAction {
            task.cancel()
        }
        return handle
    }

    // MARK: - Tier-Isolated Cache & Apple Offline Fallback Helpers

    private func storeChunkPositive(
        chunkText: String,
        translatedText: String,
        targetLanguage: AppLanguagePolicy,
        contextFingerprint: String,
        config: TranslationConfigSnapshot,
        usedAppleOffline: Bool
    ) async {
        let trimmed = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if config.usesDemoMock {
            let demoKey = TranslationCacheStore.cacheKey(
                text: chunkText,
                targetLanguage: targetLanguage,
                contextFingerprint: contextFingerprint,
                sourceTier: .demoMemory
            )
            await cache.storePositive(key: demoKey, translatedText: trimmed, persistToDisk: false)
            return
        }
        let tier: TranslationSourceTier = (usedAppleOffline || config.usesAppleNativeOnly) ? .appleOffline : .ai
        let key = TranslationCacheStore.cacheKey(
            text: chunkText,
            targetLanguage: targetLanguage,
            contextFingerprint: contextFingerprint,
            sourceTier: tier
        )
        await cache.storePositive(key: key, translatedText: trimmed, persistToDisk: true)
    }

    private func translateChunkWithAppleOffline(
        chunkText: String,
        protected: LocalTextFilter.ProtectedText,
        targetLanguage: AppLanguagePolicy,
        contextFingerprint: String,
        forceRefresh: Bool,
        onLocalCacheHit: @escaping @Sendable () -> Void
    ) async -> String? {
        let appleKey = TranslationCacheStore.cacheKey(
            text: chunkText,
            targetLanguage: targetLanguage,
            contextFingerprint: contextFingerprint,
            sourceTier: .appleOffline
        )
        if !forceRefresh, case let .positive(cached) = await cache.lookup(key: appleKey, includeDisk: true) {
            onLocalCacheHit()
            return cached
        }
        guard let local = await Self.translateChunkPreservingParagraphsWithApple(
            protected.masked,
            targetLanguage: targetLanguage
        ) else {
            return nil
        }
        let localRestored = protected.restore(local).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localRestored.isEmpty else { return nil }
        await cache.storePositive(key: appleKey, translatedText: localRestored, persistToDisk: true)
        return localRestored
    }

    private static func normalizeParagraphText(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Translates a batch of paragraphs via Apple's on-device `Translation` engine by exact ID
    /// (preserving URL placeholders and never passing `⟦Pk⟧` protocol markers through Apple offline).
    private func translateBatchWithAppleOffline(
        items: [(id: Int, text: String)],
        contextFingerprint: String,
        config: TranslationConfigSnapshot,
        handle: TranslationHandle?,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async -> [Int: String] {
        guard !items.isEmpty else { return [:] }
        let protectedList = items.map { (id: $0.id, original: $0.text, protected: LocalTextFilter.protectLinks(in: $0.text)) }
        let maskedItems = protectedList.map { (id: $0.id, text: $0.protected.masked) }
        let translatedMap = await AppleNativeTranslationEngine.shared.translateBatch(
            items: maskedItems,
            targetLanguage: config.targetLanguage
        )
        var results: [Int: String] = [:]
        for entry in protectedList {
            if Task.isCancelled || (handle?.isCancelled ?? true) { break }
            guard let raw = translatedMap[entry.id] else { continue }
            let restored = entry.protected.restore(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !restored.isEmpty else { continue }
            await storeChunkPositive(
                chunkText: entry.original,
                translatedText: restored,
                targetLanguage: config.targetLanguage,
                contextFingerprint: contextFingerprint,
                config: config,
                usedAppleOffline: true
            )
            results[entry.id] = restored
            await MainActor.run {
                if !(handle?.isCancelled ?? true) {
                    onBlockUpdate(entry.id, restored, true)
                }
            }
        }
        return results
    }

    // MARK: - Advanced Sequential Pipeline (Story Bible + Sliding Tail + Single-Pass Delta)

    private func runAdvancedSequentialPipeline(
        blocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        scopeKey: String,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool = false,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async {
        var bible = await memoryStore.load(
            scopeKey: scopeKey,
            retentionDays: config.novelMemoryRetentionDays
        ) ?? NovelStoryBible.empty(
            scopeKey: scopeKey,
            targetLanguageCode: config.targetLanguage.code
        )
        var prevTail = ""
        let contextFingerprint = "novel_adv|\(scopeKey)"
        let primaryTier = config.preferredSourceTier
        let includeDisk = !config.usesDemoMock

        // Resolve cache hits strictly in reading order so contiguous uncached runs never
        // inherit a future paragraph's `prevTail`.
        var uncachedRun: [(id: Int, text: String)] = []

        func flushUncachedRun() async -> Bool {
            guard !uncachedRun.isEmpty else { return false }
            let runItems = uncachedRun
            uncachedRun.removeAll(keepingCapacity: true)
            let batches = NovelBatchParagraphProtocol.packBatches(runItems)
            for batch in batches {
                if Task.isCancelled || (handle?.isCancelled ?? true) { return true }
                if batch.count >= 2 {
                    let outcome = await translateParagraphBatchAdvanced(
                        batch: batch,
                        metadata: metadata,
                        contextFingerprint: contextFingerprint,
                        config: config,
                        forceRefresh: forceRefresh,
                        bible: &bible,
                        prevTail: &prevTail,
                        handle: handle,
                        onUsage: onUsage,
                        onLocalCacheHit: onLocalCacheHit,
                        onCircuitBroken: onCircuitBroken,
                        onBlockUpdate: onBlockUpdate
                    )
                    if outcome.shouldAbortPipeline { return true }
                    if !outcome.missedItems.isEmpty {
                        let tailAfterBatch = outcome.lastTranslatedInOrder
                        for (blockID, rawText) in outcome.missedItems {
                            if Task.isCancelled || (handle?.isCancelled ?? true) { return true }
                            let aborted = await translateSingleBlockAdvanced(
                                blockID: blockID,
                                rawText: rawText,
                                metadata: metadata,
                                contextFingerprint: contextFingerprint,
                                primaryTier: primaryTier,
                                includeDisk: includeDisk,
                                config: config,
                                forceRefresh: forceRefresh,
                                bible: &bible,
                                prevTail: &prevTail,
                                handle: handle,
                                onUsage: onUsage,
                                onLocalCacheHit: onLocalCacheHit,
                                onCircuitBroken: onCircuitBroken,
                                onBlockUpdate: onBlockUpdate
                            )
                            if aborted { return true }
                        }
                        let missedLastItem = batch.last.map { last in
                            outcome.missedItems.contains(where: { $0.0 == last.0 })
                        } ?? false
                        if !missedLastItem, let tailAfterBatch, !tailAfterBatch.isEmpty {
                            prevTail = Self.extractSlidingTail(from: tailAfterBatch)
                        }
                    }
                } else if let (blockID, rawText) = batch.first {
                    let aborted = await translateSingleBlockAdvanced(
                        blockID: blockID,
                        rawText: rawText,
                        metadata: metadata,
                        contextFingerprint: contextFingerprint,
                        primaryTier: primaryTier,
                        includeDisk: includeDisk,
                        config: config,
                        forceRefresh: forceRefresh,
                        bible: &bible,
                        prevTail: &prevTail,
                        handle: handle,
                        onUsage: onUsage,
                        onLocalCacheHit: onLocalCacheHit,
                        onCircuitBroken: onCircuitBroken,
                        onBlockUpdate: onBlockUpdate
                    )
                    if aborted { return true }
                }
            }
            return false
        }

        for (blockID, rawText) in blocks {
            if Task.isCancelled || (handle?.isCancelled ?? true) { return }
            let normalized = Self.normalizeParagraphText(rawText)
            guard !normalized.isEmpty,
                  LocalTextFilter.shouldTranslate(normalized, targetLanguage: config.targetLanguage) else {
                continue
            }
            if !forceRefresh {
                let key = TranslationCacheStore.cacheKey(
                    text: normalized,
                    targetLanguage: config.targetLanguage,
                    contextFingerprint: contextFingerprint,
                    sourceTier: primaryTier
                )
                switch await cache.lookup(key: key, includeDisk: includeDisk) {
                case .positive(let cached):
                    if await flushUncachedRun() { return }
                    onLocalCacheHit()
                    prevTail = Self.extractSlidingTail(from: cached)
                    bible.touchReferencedTerms(sourceText: normalized, translatedText: cached, advanceSeq: true)
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, cached, true)
                        }
                    }
                    continue
                case .negative:
                    continue
                case .miss:
                    break
                }
            }
            uncachedRun.append((id: blockID, text: normalized))
        }
        _ = await flushUncachedRun()
    }

    private func translateParagraphBatchAdvanced(
        batch: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        contextFingerprint: String,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool,
        bible: inout NovelStoryBible,
        prevTail: inout String,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async -> (missedItems: [(id: Int, text: String)], shouldAbortPipeline: Bool, lastTranslatedInOrder: String?) {
        let uncached = batch
        guard !uncached.isEmpty else { return ([], false, nil) }
        if uncached.count == 1 {
            return (uncached, false, nil)
        }

        let route = config.routeDecision(isSensitive: metadata.isR18)
        let providerSlot: TranslationProviderSlot = {
            if case .useSecondary = route { return .secondary }
            return .primary
        }()
        let routeBlockedByPolicy: Bool = {
            switch route {
            case .blockedByPolicy, .secondaryNotConfigured: return true
            case .usePrimary, .useSecondary: return false
            }
        }()

        // Apple Native offline mode, sensitive-blocked route, or tripped circuit breaker for THIS provider slot:
        // NEVER feed `⟦P1⟧..⟦Pk⟧` markers into Apple `translateText` — translate 1:1 by exact ID.
        if config.usesAppleNativeOnly || routeBlockedByPolicy || (!config.usesDemoMock && circuitBreaker.isBroken(for: providerSlot)) {
            let canUseApple = config.usesAppleNativeOnly
                || (config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack)
            if canUseApple {
                let translatedMap = await translateBatchWithAppleOffline(
                    items: uncached,
                    contextFingerprint: contextFingerprint,
                    config: config,
                    handle: handle,
                    onBlockUpdate: onBlockUpdate
                )
                let lastTranslated = uncached.reversed().compactMap { translatedMap[$0.id] }.first
                if let lastTranslated {
                    prevTail = Self.extractSlidingTail(from: lastTranslated)
                }
                let aborted = translatedMap.isEmpty && !config.usesAppleNativeOnly && circuitBreaker.isBroken(for: providerSlot)
                return ([], aborted, lastTranslated)
            }
            return ([], !routeBlockedByPolicy, nil)
        }

        let protectedItems = uncached.map { (id: $0.id, original: $0.text, protected: LocalTextFilter.protectLinks(in: $0.text)) }
        let formattedExcerpt = NovelBatchParagraphProtocol.formatBatchInput(
            protectedItems.map { (id: $0.id, text: $0.protected.masked) }
        )
        let userPrompt = buildNovelUserPrompt(
            excerpt: formattedExcerpt,
            metadata: metadata,
            targetLanguage: config.targetLanguage,
            bible: bible,
            prevTail: prevTail,
            isFirstChunkOfNovel: bible.processedChunkCount == 0
        )

        do {
            let finalRaw: String
            let usage: TranslationUsageMetrics
            if config.usesDemoMock {
                let mock = try await DemoMockTranslator.mockNovelBatch(
                    items: protectedItems.map { (id: $0.id, text: $0.protected.masked) },
                    targetLanguage: config.targetLanguage,
                    advanced: true
                )
                if let mem = mock.memoryJSON {
                    finalRaw = mock.formatted + "\n\(Self.memOpenMarker)\(mem)\(Self.memCloseMarker)"
                } else {
                    finalRaw = mock.formatted
                }
                usage = mock.usage
            } else {
                let streamed = try await client.streamCompletion(
                    systemPrompt: Self.advancedNovelSystemPrompt,
                    userPrompt: userPrompt,
                    config: config,
                    temperature: forceRefresh ? 0.45 : 0.25,
                    isSensitive: metadata.isR18,
                    allowAppleFallback: false
                ) { _ in }
                finalRaw = streamed.content
                usage = streamed.usage
            }

            try Task.checkCancellation()
            onUsage(usage)

            let (cleanProse, memJSON) = Self.splitProseAndMemory(from: finalRaw)
            let parsed = NovelBatchParagraphProtocol.parseBatchOutput(cleanProse, expectedCount: protectedItems.count)

            var missed: [(id: Int, text: String)] = []
            var combinedSource = ""
            var combinedTranslated = ""
            var lastTranslatedInOrder: String?

            for (idx, entry) in protectedItems.enumerated() {
                guard let rawPiece = parsed[idx + 1] else {
                    missed.append((id: entry.id, text: entry.original))
                    continue
                }
                let restored = entry.protected.restore(rawPiece).trimmingCharacters(in: .whitespacesAndNewlines)
                if restored.isEmpty || TranslationRefusalDetector.looksLikeRefusal(original: entry.original, output: restored) {
                    missed.append((id: entry.id, text: entry.original))
                    continue
                }
                await storeChunkPositive(
                    chunkText: entry.original,
                    translatedText: restored,
                    targetLanguage: config.targetLanguage,
                    contextFingerprint: contextFingerprint,
                    config: config,
                    usedAppleOffline: false
                )
                lastTranslatedInOrder = restored
                prevTail = Self.extractSlidingTail(from: restored)
                combinedSource += (combinedSource.isEmpty ? "" : "\n") + entry.original
                combinedTranslated += (combinedTranslated.isEmpty ? "" : "\n") + restored
                await MainActor.run {
                    if !(handle?.isCancelled ?? true) {
                        onBlockUpdate(entry.id, restored, true)
                    }
                }
            }

            if !combinedTranslated.isEmpty {
                if let memJSON {
                    if bible.mergeDelta(jsonString: memJSON, sourceText: combinedSource, translatedText: combinedTranslated) {
                        await memoryStore.save(bible, retentionDays: config.novelMemoryRetentionDays)
                    }
                } else {
                    let touched = bible.touchReferencedTerms(
                        sourceText: combinedSource,
                        translatedText: combinedTranslated,
                        advanceSeq: true
                    )
                    if touched || bible.processedChunkCount == 1 {
                        await memoryStore.save(bible, retentionDays: config.novelMemoryRetentionDays)
                    }
                }
            }

            return (missed, false, lastTranslatedInOrder)
        } catch is CancellationError {
            return ([], true, nil)
        } catch TranslationClientError.unauthorized(_, let msg) {
            if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                _ = circuitBreaker.trip(message: msg, for: .secondary)
            } else if circuitBreaker.trip(message: msg, for: .primary) {
                onCircuitBroken(msg)
            }
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack {
                let translatedMap = await translateBatchWithAppleOffline(
                    items: uncached,
                    contextFingerprint: contextFingerprint,
                    config: config,
                    handle: handle,
                    onBlockUpdate: onBlockUpdate
                )
                let lastTranslated = uncached.reversed().compactMap { translatedMap[$0.id] }.first
                if let lastTranslated {
                    prevTail = Self.extractSlidingTail(from: lastTranslated)
                }
                return ([], translatedMap.isEmpty, lastTranslated)
            }
            return ([], true, nil)
        } catch {
            // Fall back to single-item handling (which includes Apple offline fallback & R18 negative cache).
            return (uncached, false, nil)
        }
    }

    private func translateSingleBlockAdvanced(
        blockID: Int,
        rawText: String,
        metadata: NovelTranslationMetadata,
        contextFingerprint: String,
        primaryTier: TranslationSourceTier,
        includeDisk: Bool,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool,
        bible: inout NovelStoryBible,
        prevTail: inout String,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async -> Bool {
        if Task.isCancelled || (handle?.isCancelled ?? true) { return true }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
            return false
        }

        let chunks = TranslationChunker.split(trimmed, maxChunkChars: 780)
        var translatedByIndex: [Int: String] = [:]
        var hasAnyTranslatedChunk = false
        var didEmitFinalForBlock = false
        var shouldAbortPipeline = false

        for chunk in chunks {
            if Task.isCancelled || (handle?.isCancelled ?? true) { return true }
                let cacheKey = TranslationCacheStore.cacheKey(
                    text: chunk.text,
                    targetLanguage: config.targetLanguage,
                    contextFingerprint: contextFingerprint,
                    sourceTier: primaryTier
                )

                // Fast local cache check (bypassed on explicit single-paragraph re-translation)
                if !forceRefresh {
                    switch await cache.lookup(key: cacheKey, includeDisk: includeDisk) {
                    case .positive(let cached):
                        onLocalCacheHit()
                        translatedByIndex[chunk.index] = cached
                        hasAnyTranslatedChunk = true
                        prevTail = Self.extractSlidingTail(from: cached)
                        bible.touchReferencedTerms(sourceText: chunk.text, translatedText: cached, advanceSeq: true)
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                        continue
                    case .negative:
                        translatedByIndex[chunk.index] = chunk.text
                        continue
                    case .miss:
                        break
                    }
                }

                let protected = LocalTextFilter.protectLinks(in: chunk.text)

                // Provider-scoped circuit breaker: zero further failing 401/402 network requests for this provider slot.
                let chunkProviderSlot: TranslationProviderSlot = {
                    if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                        return .secondary
                    }
                    return .primary
                }()
                if !config.usesDemoMock && !config.usesAppleNativeOnly && circuitBreaker.isBroken(for: chunkProviderSlot) {
                    if config.appleNativeFallbackEnabled,
                       let localRestored = await translateChunkWithAppleOffline(
                           chunkText: chunk.text,
                           protected: protected,
                           targetLanguage: config.targetLanguage,
                           contextFingerprint: contextFingerprint,
                           forceRefresh: forceRefresh,
                           onLocalCacheHit: onLocalCacheHit
                       ) {
                        translatedByIndex[chunk.index] = localRestored
                        hasAnyTranslatedChunk = true
                        prevTail = Self.extractSlidingTail(from: localRestored)
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                        continue
                    }
                    translatedByIndex[chunk.index] = chunk.text
                    shouldAbortPipeline = true
                    break
                }

                let userPrompt = buildNovelUserPrompt(
                    excerpt: protected.masked,
                    metadata: metadata,
                    targetLanguage: config.targetLanguage,
                    bible: bible,
                    prevTail: prevTail,
                    isFirstChunkOfNovel: bible.processedChunkCount == 0
                )

                let throttle = StreamUIThrottle()
                let streamBuffer = StreamTextBuffer()
                let baseTranslated = translatedByIndex

                do {
                    let finalRaw: String
                    let usage: TranslationUsageMetrics
                    var usedAppleOffline = false
                    if config.usesDemoMock {
                        let mock = try await DemoMockTranslator.mockNovelStream(
                            text: protected.masked,
                            targetLanguage: config.targetLanguage,
                            advanced: true
                        ) { delta in
                            let accumulated = streamBuffer.append(delta)
                            let visible = Self.visibleProsePrefix(from: accumulated)
                            if !visible.isEmpty, throttle.shouldEmit() {
                                let restored = protected.restore(visible)
                                var previewMap = baseTranslated
                                previewMap[chunk.index] = restored
                                let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: previewMap)
                                Task { @MainActor in
                                    if !(handle?.isCancelled ?? true) {
                                        onBlockUpdate(blockID, assembled, false)
                                    }
                                }
                            }
                        }
                        if let mem = mock.memoryJSON {
                            finalRaw = mock.prose + "\n\(Self.memOpenMarker)\(mem)\(Self.memCloseMarker)"
                        } else {
                            finalRaw = mock.prose
                        }
                        usage = mock.usage
                    } else if config.usesAppleNativeOnly {
                        if let local = await Self.translateChunkPreservingParagraphsWithApple(
                            protected.masked,
                            targetLanguage: config.targetLanguage
                        ) {
                            finalRaw = local
                            usage = .zero
                            usedAppleOffline = true
                        } else {
                            translatedByIndex[chunk.index] = chunk.text
                            continue
                        }
                    } else {
                        let streamed = try await client.streamCompletion(
                            systemPrompt: Self.advancedNovelSystemPrompt,
                            userPrompt: userPrompt,
                            config: config,
                            temperature: forceRefresh ? 0.45 : 0.25, isSensitive: metadata.isR18
                        ) { delta in
                            let accumulated = streamBuffer.append(delta)
                            let visible = Self.visibleProsePrefix(from: accumulated)
                            if !visible.isEmpty, throttle.shouldEmit() {
                                let restored = protected.restore(visible)
                                var previewMap = baseTranslated
                                previewMap[chunk.index] = restored
                                let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: previewMap)
                                Task { @MainActor in
                                    if !(handle?.isCancelled ?? true) {
                                        onBlockUpdate(blockID, assembled, false)
                                    }
                                }
                            }
                        }
                        finalRaw = streamed.content
                        usage = streamed.usage
                        usedAppleOffline = streamed.usedAppleOffline
                    }

                    try Task.checkCancellation()
                    if !usedAppleOffline {
                        onUsage(usage)
                    }

                    let (cleanProse, memJSON) = Self.splitProseAndMemory(from: finalRaw)
                    let restored = protected.restore(cleanProse).trimmingCharacters(in: .whitespacesAndNewlines)
                    var chunkProducedTranslation = false

                    if !usedAppleOffline && TranslationRefusalDetector.looksLikeRefusal(original: chunk.text, output: restored) {
                        if config.appleNativeFallbackEnabled,
                           let localRestored = await translateChunkWithAppleOffline(
                               chunkText: chunk.text,
                               protected: protected,
                               targetLanguage: config.targetLanguage,
                               contextFingerprint: contextFingerprint,
                               forceRefresh: forceRefresh,
                               onLocalCacheHit: onLocalCacheHit
                           ) {
                            translatedByIndex[chunk.index] = localRestored
                            prevTail = Self.extractSlidingTail(from: localRestored)
                            hasAnyTranslatedChunk = true
                            chunkProducedTranslation = true
                        } else {
                            if metadata.isR18 {
                                await cache.storeNegative(
                                    key: cacheKey,
                                    reason: "r18_refused",
                                    ttl: TranslationCacheStore.r18NegativeTTL,
                                    persistToDisk: !config.usesDemoMock
                                )
                            }
                            translatedByIndex[chunk.index] = chunk.text
                        }
                    } else if !restored.isEmpty {
                        await storeChunkPositive(
                            chunkText: chunk.text,
                            translatedText: restored,
                            targetLanguage: config.targetLanguage,
                            contextFingerprint: contextFingerprint,
                            config: config,
                            usedAppleOffline: usedAppleOffline
                        )
                        translatedByIndex[chunk.index] = restored
                        prevTail = Self.extractSlidingTail(from: restored)
                        hasAnyTranslatedChunk = true
                        chunkProducedTranslation = true

                        if !usedAppleOffline {
                            if let memJSON {
                                if bible.mergeDelta(
                                    jsonString: memJSON,
                                    sourceText: chunk.text,
                                    translatedText: restored
                                ) {
                                    await memoryStore.save(bible, retentionDays: config.novelMemoryRetentionDays)
                                }
                            } else {
                                let touched = bible.touchReferencedTerms(
                                    sourceText: chunk.text,
                                    translatedText: restored,
                                    advanceSeq: true
                                )
                                if touched || bible.processedChunkCount == 1 {
                                    await memoryStore.save(bible, retentionDays: config.novelMemoryRetentionDays)
                                }
                            }
                        }
                    } else {
                        translatedByIndex[chunk.index] = chunk.text
                    }

                    if chunkProducedTranslation {
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                    }
                } catch is CancellationError {
                    return true
                } catch TranslationClientError.unauthorized(_, let msg) {
                    if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                        _ = circuitBreaker.trip(message: msg, for: .secondary)
                    } else if circuitBreaker.trip(message: msg, for: .primary) {
                        onCircuitBroken(msg)
                    }
                    if config.appleNativeFallbackEnabled,
                       let localRestored = await translateChunkWithAppleOffline(
                           chunkText: chunk.text,
                           protected: protected,
                           targetLanguage: config.targetLanguage,
                           contextFingerprint: contextFingerprint,
                           forceRefresh: forceRefresh,
                           onLocalCacheHit: onLocalCacheHit
                       ) {
                        translatedByIndex[chunk.index] = localRestored
                        hasAnyTranslatedChunk = true
                        prevTail = Self.extractSlidingTail(from: localRestored)
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                        continue
                    }
                    translatedByIndex[chunk.index] = chunk.text
                    shouldAbortPipeline = true
                    break
                } catch TranslationClientError.contentFiltered {
                    if config.appleNativeFallbackEnabled,
                       let localRestored = await translateChunkWithAppleOffline(
                           chunkText: chunk.text,
                           protected: protected,
                           targetLanguage: config.targetLanguage,
                           contextFingerprint: contextFingerprint,
                           forceRefresh: forceRefresh,
                           onLocalCacheHit: onLocalCacheHit
                       ) {
                        translatedByIndex[chunk.index] = localRestored
                        hasAnyTranslatedChunk = true
                        prevTail = Self.extractSlidingTail(from: localRestored)
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                        continue
                    }
                    if metadata.isR18 {
                        await cache.storeNegative(
                            key: cacheKey,
                            reason: "r18_content_filter",
                            ttl: TranslationCacheStore.r18NegativeTTL,
                            persistToDisk: !config.usesDemoMock
                        )
                    }
                    translatedByIndex[chunk.index] = chunk.text
                } catch {
                    if config.appleNativeFallbackEnabled,
                       let localRestored = await translateChunkWithAppleOffline(
                           chunkText: chunk.text,
                           protected: protected,
                           targetLanguage: config.targetLanguage,
                           contextFingerprint: contextFingerprint,
                           forceRefresh: forceRefresh,
                           onLocalCacheHit: onLocalCacheHit
                       ) {
                        translatedByIndex[chunk.index] = localRestored
                        hasAnyTranslatedChunk = true
                        prevTail = Self.extractSlidingTail(from: localRestored)
                        let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                        let isBlockFinal = chunk.index == chunks.count - 1
                        if isBlockFinal { didEmitFinalForBlock = true }
                        await MainActor.run {
                            if !(handle?.isCancelled ?? true) {
                                onBlockUpdate(blockID, assembled, isBlockFinal)
                            }
                        }
                        continue
                    }
                    translatedByIndex[chunk.index] = chunk.text
                }
            }

            // Guarantee multi-chunk blocks never get stuck in half-streamed limbo when a tail chunk
            // skips/fails after earlier chunks emitted `isFinal: false`.
        if !Task.isCancelled && !(handle?.isCancelled ?? true) && !didEmitFinalForBlock && hasAnyTranslatedChunk {
            let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
            await MainActor.run {
                if !(handle?.isCancelled ?? true) {
                    onBlockUpdate(blockID, assembled, true)
                }
            }
        }

        return shouldAbortPipeline
    }

    // MARK: - Standard High-Speed Concurrent Batch Pipeline

    private func runStandardConcurrentPipeline(
        blocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        scopeKey: String,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool = false,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async {
        // Bound concurrent novel batch requests cleanly while respecting user's configured maxConcurrency
        let maxConcurrent = min(max(2, config.maxConcurrency), 6)
        let batches = NovelBatchParagraphProtocol.packBatches(blocks)

        await withTaskGroup(of: Void.self) { group in
            var active = 0
            for batch in batches {
                if Task.isCancelled || (handle?.isCancelled ?? true) { break }
                if active >= maxConcurrent {
                    await group.next()
                    active -= 1
                }
                active += 1
                group.addTask { [weak self] in
                    guard let self else { return }
                    if batch.count >= 2 {
                        let missed = await self.translateParagraphBatchStandard(
                            batch: batch,
                            metadata: metadata,
                            config: config,
                            forceRefresh: forceRefresh,
                            handle: handle,
                            onUsage: onUsage,
                            onLocalCacheHit: onLocalCacheHit,
                            onCircuitBroken: onCircuitBroken,
                            onBlockUpdate: onBlockUpdate
                        )
                        for (blockID, rawText) in missed {
                            if Task.isCancelled || (handle?.isCancelled ?? true) { break }
                            await self.translateSingleBlockStandard(
                                blockID: blockID,
                                rawText: rawText,
                                metadata: metadata,
                                scopeKey: scopeKey,
                                config: config,
                                forceRefresh: forceRefresh,
                                handle: handle,
                                onUsage: onUsage,
                                onLocalCacheHit: onLocalCacheHit,
                                onCircuitBroken: onCircuitBroken,
                                onBlockUpdate: onBlockUpdate
                            )
                        }
                    } else if let (blockID, rawText) = batch.first {
                        await self.translateSingleBlockStandard(
                            blockID: blockID,
                            rawText: rawText,
                            metadata: metadata,
                            scopeKey: scopeKey,
                            config: config,
                            forceRefresh: forceRefresh,
                            handle: handle,
                            onUsage: onUsage,
                            onLocalCacheHit: onLocalCacheHit,
                            onCircuitBroken: onCircuitBroken,
                            onBlockUpdate: onBlockUpdate
                        )
                    }
                }
            }
            await group.waitForAll()
        }
    }

    private func translateParagraphBatchStandard(
        batch: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async -> [(id: Int, text: String)] {
        let primaryTier = config.preferredSourceTier
        let includeDisk = !config.usesDemoMock
        var uncached: [(id: Int, text: String)] = []

        for item in batch {
            if Task.isCancelled || (handle?.isCancelled ?? true) { return [] }
            let normalized = Self.normalizeParagraphText(item.text)
            guard !normalized.isEmpty,
                  LocalTextFilter.shouldTranslate(normalized, targetLanguage: config.targetLanguage) else {
                continue
            }
            if !forceRefresh {
                let key = TranslationCacheStore.cacheKey(
                    text: normalized,
                    targetLanguage: config.targetLanguage,
                    sourceTier: primaryTier
                )
                switch await cache.lookup(key: key, includeDisk: includeDisk) {
                case .positive(let cached):
                    onLocalCacheHit()
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(item.id, cached, true)
                        }
                    }
                    continue
                case .negative:
                    continue
                case .miss:
                    break
                }
            }
            uncached.append((id: item.id, text: normalized))
        }

        guard !uncached.isEmpty else { return [] }
        if uncached.count == 1 { return uncached }

        let route = config.routeDecision(isSensitive: metadata.isR18)
        let standardProviderSlot: TranslationProviderSlot = {
            if case .useSecondary = route { return .secondary }
            return .primary
        }()
        let routeBlockedByPolicy: Bool = {
            switch route {
            case .blockedByPolicy, .secondaryNotConfigured: return true
            case .usePrimary, .useSecondary: return false
            }
        }()

        if config.usesAppleNativeOnly || routeBlockedByPolicy || (!config.usesDemoMock && circuitBreaker.isBroken(for: standardProviderSlot)) {
            let canUseApple = config.usesAppleNativeOnly
                || (config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack)
            if canUseApple {
                _ = await translateBatchWithAppleOffline(
                    items: uncached,
                    contextFingerprint: "",
                    config: config,
                    handle: handle,
                    onBlockUpdate: onBlockUpdate
                )
            }
            return []
        }

        let protectedItems = uncached.map { (id: $0.id, original: $0.text, protected: LocalTextFilter.protectLinks(in: $0.text)) }
        let formattedExcerpt = NovelBatchParagraphProtocol.formatBatchInput(
            protectedItems.map { (id: $0.id, text: $0.protected.masked) }
        )
        let userPrompt = buildNovelUserPrompt(
            excerpt: formattedExcerpt,
            metadata: metadata,
            targetLanguage: config.targetLanguage,
            bible: nil,
            prevTail: "",
            isFirstChunkOfNovel: false
        )

        do {
            let finalText: String
            let usage: TranslationUsageMetrics
            if config.usesDemoMock {
                let mock = try await DemoMockTranslator.mockNovelBatch(
                    items: protectedItems.map { (id: $0.id, text: $0.protected.masked) },
                    targetLanguage: config.targetLanguage,
                    advanced: false
                )
                finalText = mock.formatted
                usage = mock.usage
            } else {
                let streamed = try await client.streamCompletion(
                    systemPrompt: Self.standardNovelSystemPrompt,
                    userPrompt: userPrompt,
                    config: config,
                    temperature: forceRefresh ? 0.45 : 0.25,
                    isSensitive: metadata.isR18,
                    allowAppleFallback: false
                ) { _ in }
                finalText = streamed.content
                usage = streamed.usage
            }

            try Task.checkCancellation()
            onUsage(usage)

            let parsed = NovelBatchParagraphProtocol.parseBatchOutput(finalText, expectedCount: protectedItems.count)
            var missed: [(id: Int, text: String)] = []

            for (idx, entry) in protectedItems.enumerated() {
                guard let rawPiece = parsed[idx + 1] else {
                    missed.append((id: entry.id, text: entry.original))
                    continue
                }
                let restored = entry.protected.restore(rawPiece).trimmingCharacters(in: .whitespacesAndNewlines)
                if restored.isEmpty || TranslationRefusalDetector.looksLikeRefusal(original: entry.original, output: restored) {
                    missed.append((id: entry.id, text: entry.original))
                    continue
                }
                await storeChunkPositive(
                    chunkText: entry.original,
                    translatedText: restored,
                    targetLanguage: config.targetLanguage,
                    contextFingerprint: "",
                    config: config,
                    usedAppleOffline: false
                )
                await MainActor.run {
                    if !(handle?.isCancelled ?? true) {
                        onBlockUpdate(entry.id, restored, true)
                    }
                }
            }
            return missed
        } catch is CancellationError {
            return []
        } catch TranslationClientError.unauthorized(_, let msg) {
            if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                _ = circuitBreaker.trip(message: msg, for: .secondary)
            } else if circuitBreaker.trip(message: msg, for: .primary) {
                onCircuitBroken(msg)
            }
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack {
                _ = await translateBatchWithAppleOffline(
                    items: uncached,
                    contextFingerprint: "",
                    config: config,
                    handle: handle,
                    onBlockUpdate: onBlockUpdate
                )
            }
            return []
        } catch {
            return uncached
        }
    }

    private func translateSingleBlockStandard(
        blockID: Int,
        rawText: String,
        metadata: NovelTranslationMetadata,
        scopeKey: String,
        config: TranslationConfigSnapshot,
        forceRefresh: Bool = false,
        handle: TranslationHandle?,
        onUsage: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void
    ) async {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
            return
        }

        let chunks = TranslationChunker.split(trimmed, maxChunkChars: 750)
        let primaryTier = config.preferredSourceTier
        let includeDisk = !config.usesDemoMock
        var translatedByIndex: [Int: String] = [:]
        var hasAnyTranslatedChunk = false
        var didEmitFinalForBlock = false
        var shouldAbortBlock = false

        for chunk in chunks {
            if Task.isCancelled || (handle?.isCancelled ?? true) { return }
            let cacheKey = TranslationCacheStore.cacheKey(
                text: chunk.text,
                targetLanguage: config.targetLanguage,
                sourceTier: primaryTier
            )

            if !forceRefresh {
                switch await cache.lookup(key: cacheKey, includeDisk: includeDisk) {
                case .positive(let cached):
                    onLocalCacheHit()
                    translatedByIndex[chunk.index] = cached
                    hasAnyTranslatedChunk = true
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                    continue
                case .negative:
                    translatedByIndex[chunk.index] = chunk.text
                    continue
                case .miss:
                    break
                }
            }

            let protected = LocalTextFilter.protectLinks(in: chunk.text)

            // Provider-scoped circuit breaker: zero further failing 401/402 network requests for this provider slot.
            let stdChunkProviderSlot: TranslationProviderSlot = {
                if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                    return .secondary
                }
                return .primary
            }()
            if !config.usesDemoMock && !config.usesAppleNativeOnly && circuitBreaker.isBroken(for: stdChunkProviderSlot) {
                if config.appleNativeFallbackEnabled,
                   let localRestored = await translateChunkWithAppleOffline(
                       chunkText: chunk.text,
                       protected: protected,
                       targetLanguage: config.targetLanguage,
                       contextFingerprint: "",
                       forceRefresh: forceRefresh,
                       onLocalCacheHit: onLocalCacheHit
                   ) {
                    translatedByIndex[chunk.index] = localRestored
                    hasAnyTranslatedChunk = true
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                    continue
                }
                translatedByIndex[chunk.index] = chunk.text
                shouldAbortBlock = true
                break
            }

            let userPrompt = buildNovelUserPrompt(
                excerpt: protected.masked,
                metadata: metadata,
                targetLanguage: config.targetLanguage,
                bible: nil,
                prevTail: "",
                isFirstChunkOfNovel: false
            )

            let throttle = StreamUIThrottle()
            let streamBuffer = StreamTextBuffer()
            let baseTranslated = translatedByIndex

            do {
                let finalText: String
                let usage: TranslationUsageMetrics
                var usedAppleOffline = false
                if config.usesDemoMock {
                    let mock = try await DemoMockTranslator.mockNovelStream(
                        text: protected.masked,
                        targetLanguage: config.targetLanguage,
                        advanced: false
                    ) { delta in
                        let accumulated = streamBuffer.append(delta)
                        if throttle.shouldEmit() {
                            let restored = protected.restore(accumulated)
                            var previewMap = baseTranslated
                            previewMap[chunk.index] = restored
                            let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: previewMap)
                            Task { @MainActor in
                                if !(handle?.isCancelled ?? true) {
                                    onBlockUpdate(blockID, assembled, false)
                                }
                            }
                        }
                    }
                    finalText = mock.prose
                    usage = mock.usage
                } else if config.usesAppleNativeOnly {
                    if let local = await Self.translateChunkPreservingParagraphsWithApple(
                        protected.masked,
                        targetLanguage: config.targetLanguage
                    ) {
                        finalText = local
                        usage = .zero
                        usedAppleOffline = true
                    } else {
                        translatedByIndex[chunk.index] = chunk.text
                        continue
                    }
                } else {
                    let streamed = try await client.streamCompletion(
                        systemPrompt: Self.standardNovelSystemPrompt,
                        userPrompt: userPrompt,
                        config: config,
                        temperature: forceRefresh ? 0.45 : 0.25, isSensitive: metadata.isR18
                    ) { delta in
                        let accumulated = streamBuffer.append(delta)
                        if throttle.shouldEmit() {
                            let restored = protected.restore(accumulated)
                            var previewMap = baseTranslated
                            previewMap[chunk.index] = restored
                            let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: previewMap)
                            Task { @MainActor in
                                if !(handle?.isCancelled ?? true) {
                                    onBlockUpdate(blockID, assembled, false)
                                }
                            }
                        }
                    }
                    finalText = streamed.content
                    usage = streamed.usage
                    usedAppleOffline = streamed.usedAppleOffline
                }

                try Task.checkCancellation()
                if !usedAppleOffline {
                    onUsage(usage)
                }

                let restored = protected.restore(finalText).trimmingCharacters(in: .whitespacesAndNewlines)
                var chunkProducedTranslation = false

                if !usedAppleOffline && TranslationRefusalDetector.looksLikeRefusal(original: chunk.text, output: restored) {
                    if config.appleNativeFallbackEnabled,
                       let localRestored = await translateChunkWithAppleOffline(
                           chunkText: chunk.text,
                           protected: protected,
                           targetLanguage: config.targetLanguage,
                           contextFingerprint: "",
                           forceRefresh: forceRefresh,
                           onLocalCacheHit: onLocalCacheHit
                       ) {
                        translatedByIndex[chunk.index] = localRestored
                        hasAnyTranslatedChunk = true
                        chunkProducedTranslation = true
                    } else {
                        if metadata.isR18 {
                            await cache.storeNegative(
                                key: cacheKey,
                                reason: "r18_refused",
                                ttl: TranslationCacheStore.r18NegativeTTL,
                                persistToDisk: !config.usesDemoMock
                            )
                        }
                        translatedByIndex[chunk.index] = chunk.text
                    }
                } else if !restored.isEmpty {
                    await storeChunkPositive(
                        chunkText: chunk.text,
                        translatedText: restored,
                        targetLanguage: config.targetLanguage,
                        contextFingerprint: "",
                        config: config,
                        usedAppleOffline: usedAppleOffline
                    )
                    translatedByIndex[chunk.index] = restored
                    hasAnyTranslatedChunk = true
                    chunkProducedTranslation = true
                } else {
                    translatedByIndex[chunk.index] = chunk.text
                }

                if chunkProducedTranslation {
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch TranslationClientError.unauthorized(_, let msg) {
                if case .useSecondary = config.routeDecision(isSensitive: metadata.isR18) {
                    _ = circuitBreaker.trip(message: msg, for: .secondary)
                } else if circuitBreaker.trip(message: msg, for: .primary) {
                    onCircuitBroken(msg)
                }
                if config.appleNativeFallbackEnabled,
                   let localRestored = await translateChunkWithAppleOffline(
                       chunkText: chunk.text,
                       protected: protected,
                       targetLanguage: config.targetLanguage,
                       contextFingerprint: "",
                       forceRefresh: forceRefresh,
                       onLocalCacheHit: onLocalCacheHit
                   ) {
                    translatedByIndex[chunk.index] = localRestored
                    hasAnyTranslatedChunk = true
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                    continue
                }
                translatedByIndex[chunk.index] = chunk.text
                shouldAbortBlock = true
                break
            } catch TranslationClientError.contentFiltered {
                if config.appleNativeFallbackEnabled,
                   let localRestored = await translateChunkWithAppleOffline(
                       chunkText: chunk.text,
                       protected: protected,
                       targetLanguage: config.targetLanguage,
                       contextFingerprint: "",
                       forceRefresh: forceRefresh,
                       onLocalCacheHit: onLocalCacheHit
                   ) {
                    translatedByIndex[chunk.index] = localRestored
                    hasAnyTranslatedChunk = true
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                    continue
                }
                if metadata.isR18 {
                    await cache.storeNegative(
                        key: cacheKey,
                        reason: "r18_content_filter",
                        ttl: TranslationCacheStore.r18NegativeTTL,
                        persistToDisk: !config.usesDemoMock
                    )
                }
                translatedByIndex[chunk.index] = chunk.text
            } catch {
                if config.appleNativeFallbackEnabled,
                   let localRestored = await translateChunkWithAppleOffline(
                       chunkText: chunk.text,
                       protected: protected,
                       targetLanguage: config.targetLanguage,
                       contextFingerprint: "",
                       forceRefresh: forceRefresh,
                       onLocalCacheHit: onLocalCacheHit
                   ) {
                    translatedByIndex[chunk.index] = localRestored
                    hasAnyTranslatedChunk = true
                    let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
                    let isBlockFinal = chunk.index == chunks.count - 1
                    if isBlockFinal { didEmitFinalForBlock = true }
                    await MainActor.run {
                        if !(handle?.isCancelled ?? true) {
                            onBlockUpdate(blockID, assembled, isBlockFinal)
                        }
                    }
                    continue
                }
                translatedByIndex[chunk.index] = chunk.text
            }
        }

        // Guarantee multi-chunk blocks never get stuck in half-streamed limbo when a tail chunk
        // skips/fails after earlier chunks emitted `isFinal: false`.
        if !Task.isCancelled && !(handle?.isCancelled ?? true) && !didEmitFinalForBlock && hasAnyTranslatedChunk {
            let assembled = TranslationChunker.reassemble(chunks: chunks, translatedByIndex: translatedByIndex)
            await MainActor.run {
                if !(handle?.isCancelled ?? true) {
                    onBlockUpdate(blockID, assembled, true)
                }
            }
        }
        _ = shouldAbortBlock
    }

    /// Translates a multi-paragraph novel chunk via Apple's on-device `Translation` engine
    /// paragraph-by-paragraph so paragraph breaks stay 1-to-1 aligned for bilingual reading.
    private static func translateChunkPreservingParagraphsWithApple(
        _ maskedChunk: String,
        targetLanguage: AppLanguagePolicy
    ) async -> String? {
        let normalized = maskedChunk.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var items: [(id: Int, text: String)] = []
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                items.append((id: idx, text: trimmed))
            }
        }
        guard !items.isEmpty else { return nil }
        let translatedMap = await AppleNativeTranslationEngine.shared.translateBatch(
            items: items,
            targetLanguage: targetLanguage
        )
        guard !translatedMap.isEmpty else { return nil }
        var outputLines = lines
        for (idx, translated) in translatedMap {
            if outputLines.indices.contains(idx) {
                outputLines[idx] = translated
            }
        }
        return outputLines.joined(separator: "\n")
    }

    // MARK: - Prompt & Marker Helpers

    private func buildNovelUserPrompt(
        excerpt: String,
        metadata: NovelTranslationMetadata,
        targetLanguage: AppLanguagePolicy,
        bible: NovelStoryBible?,
        prevTail: String,
        isFirstChunkOfNovel: Bool
    ) -> String {
        var parts: [String] = ["Target: \(targetLanguage.promptTargetName)"]
        var metaBits: [String] = []
        let t = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { metaBits.append("Title: \(String(t.prefix(60)))") }
        if let st = metadata.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !st.isEmpty {
            metaBits.append("Series: \(String(st.prefix(50)))")
        }
        let cleanTags = metadata.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(6)
        if !cleanTags.isEmpty {
            metaBits.append("Tags: \(cleanTags.joined(separator: ", "))")
        }
        if !metaBits.isEmpty {
            parts.append("[Novel] " + metaBits.joined(separator: " | "))
        }
        // Only attach caption hint on the very first chunk before a Story Bible summary exists
        if isFirstChunkOfNovel {
            let cap = metadata.caption
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cap.isEmpty {
                parts.append("[Synopsis] \(String(cap.prefix(200)))")
            }
        }
        if let bibleBlock = bible?.renderPromptBlock() {
            parts.append(bibleBlock)
        }
        if !prevTail.isEmpty {
            parts.append("[PrevTail] \(prevTail)")
        }
        parts.append("[Excerpt]\n\(excerpt)")
        return parts.joined(separator: "\n")
    }

    /// Returns the safe visible prose prefix during live SSE streaming, hiding both complete
    /// `⟦MEM⟧...` tails AND any partial marker prefix (`⟦`, `⟦M`, `⟦ME`, `⟦MEM`) at the end.
    public static func visibleProsePrefix(from raw: String) -> String {
        if let markerRange = raw.range(of: memOpenMarker) {
            return String(raw[..<markerRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let partialPrefixes = ["⟦MEM", "⟦ME", "⟦M", "⟦"]
        for p in partialPrefixes where raw.hasSuffix(p) {
            return String(raw.dropLast(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }

    /// Splits final streamed completion into `(cleanProse, optionalMemoryDeltaJSON)`.
    public static func splitProseAndMemory(from raw: String) -> (prose: String, memoryJSON: String?) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let openRange = cleaned.range(of: memOpenMarker) else {
            return (cleaned, nil)
        }
        let prose = String(cleaned[..<openRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let afterOpen = cleaned[openRange.upperBound...]
        let memPayload: String
        if let closeRange = afterOpen.range(of: memCloseMarker) {
            memPayload = String(afterOpen[..<closeRange.lowerBound])
        } else {
            memPayload = String(afterOpen)
        }
        // Extract balanced JSON object inside marker
        if let start = memPayload.firstIndex(of: "{"), let end = memPayload.lastIndex(of: "}"), start <= end {
            return (prose, String(memPayload[start...end]))
        }
        return (prose, nil)
    }

    private static func extractSlidingTail(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 120 else { return trimmed }
        return String(trimmed.suffix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private final class StreamTextBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func append(_ delta: String) -> String {
        lock.withLock {
            text.append(delta)
            return text
        }
    }
}

private final class StreamUIThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastEmit: CFAbsoluteTime = 0
    private let minInterval: CFAbsoluteTime = 0.065

    func shouldEmit() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastEmit >= minInterval {
            lastEmit = now
            return true
        }
        return false
    }
}

// MARK: - Shared Paragraph Splitter & Numbered Batch Protocol

/// Splits rare wall-of-text paragraphs along natural sentence boundaries so both iOS and macOS
/// bilingual readers stay 1:1 paragraph-aligned without giant monolith blocks or cross-page tearing.
public enum NovelParagraphSplitter {
    public static let defaultMaxParagraphChars = 280

    public static func splitLongParagraph(
        _ rawText: String,
        maxChars: Int = defaultMaxParagraphChars
    ) -> [String] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let safeMax = max(80, maxChars)
        if trimmed.count <= safeMax {
            return [trimmed]
        }

        let terminators: Set<Character> = ["。", "！", "？", "!", "?", ".", "…"]
        let closingQuotes: Set<Character> = ["」", "』", "”", "\"", "）", ")", "】", "》"]

        // Slice strictly on original character spans so English inter-sentence spaces, consecutive
        // ellipses (`……`), `！？`, and closing quotes (`……」`) are preserved 100% verbatim.
        let chars = Array(trimmed)
        let count = chars.count
        var sentenceRanges: [Range<Int>] = []
        var segStart = 0
        var i = 0

        func isDecimalOrInlineDot(at idx: Int) -> Bool {
            guard chars[idx] == "." else { return false }
            let prevIsDigit = idx > 0 && chars[idx - 1].isASCII && chars[idx - 1].isNumber
            let nextIsDigit = idx + 1 < count && chars[idx + 1].isASCII && chars[idx + 1].isNumber
            if prevIsDigit && nextIsDigit { return true }
            // Avoid splitting abbreviations/domains like `v2.0` or `example.com` where next char is ASCII letter/digit.
            if idx + 1 < count && chars[idx + 1].isASCII && (chars[idx + 1].isLetter || chars[idx + 1].isNumber) {
                return true
            }
            return false
        }

        while i < count {
            let ch = chars[i]
            if terminators.contains(ch) && !isDecimalOrInlineDot(at: i) {
                // Consume consecutive terminators first (`……`, `...`, `！？`, `!!`)
                while i + 1 < count && terminators.contains(chars[i + 1]) {
                    i += 1
                }
                // Then consume immediately attached closing quotes/brackets (`……」`, `！”`)
                while i + 1 < count && closingQuotes.contains(chars[i + 1]) {
                    i += 1
                }
                // Consume trailing inline horizontal spaces so joining segments reproduces exact original spacing
                while i + 1 < count && (chars[i + 1] == " " || chars[i + 1] == "\t") {
                    i += 1
                }
                sentenceRanges.append(segStart..<(i + 1))
                segStart = i + 1
            } else if (i - segStart + 1) >= safeMax {
                sentenceRanges.append(segStart..<(i + 1))
                segStart = i + 1
            }
            i += 1
        }
        if segStart < count {
            sentenceRanges.append(segStart..<count)
        }

        var mergedRanges: [Range<Int>] = []
        for range in sentenceRanges {
            if let last = mergedRanges.last, (range.upperBound - last.lowerBound) <= safeMax {
                mergedRanges[mergedRanges.count - 1] = last.lowerBound..<range.upperBound
            } else {
                mergedRanges.append(range)
            }
        }
        let pieces = mergedRanges.map { String(chars[$0]) }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return pieces.isEmpty ? [trimmed] : pieces
    }
}

/// Packs fine-grained paragraphs into numbered LLM batches (`⟦P1⟧`, `⟦P2⟧`, ...) and parses
/// responses back into exact 1-based paragraph slots without relying on brittle newline counts.
public enum NovelBatchParagraphProtocol {
    public static let maxBatchChars = 680
    public static let maxItemsPerBatch = 10

    public static func packBatches(
        _ items: [(id: Int, text: String)],
        maxChars: Int = maxBatchChars,
        maxItems: Int = maxItemsPerBatch
    ) -> [[(id: Int, text: String)]] {
        guard !items.isEmpty else { return [] }
        let safeMaxChars = max(120, maxChars)
        let safeMaxItems = max(1, maxItems)
        var batches: [[(id: Int, text: String)]] = []
        var current: [(id: Int, text: String)] = []
        var currentChars = 0

        for item in items {
            let len = item.text.trimmingCharacters(in: .whitespacesAndNewlines).count
            let projected = currentChars + len + (current.isEmpty ? 0 : 8)
            if !current.isEmpty && (projected > safeMaxChars || current.count >= safeMaxItems) {
                batches.append(current)
                current.removeAll(keepingCapacity: true)
                currentChars = 0
            }
            current.append(item)
            currentChars += len + (current.count > 1 ? 8 : 0)
        }
        if !current.isEmpty {
            batches.append(current)
        }
        return batches
    }

    public static func formatBatchInput(_ items: [(id: Int, text: String)]) -> String {
        items.enumerated().map { idx, item in
            "⟦P\(idx + 1)⟧\(item.text)"
        }.joined(separator: "\n")
    }

    public static func parseBatchOutput(_ raw: String, expectedCount: Int) -> [Int: String] {
        guard expectedCount > 0 else { return [:] }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return [:] }

        let ns = cleaned as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        // Prefer strict `⟦P<k>⟧` markers; fall back to line-leading `[P<k>]` if model softened brackets.
        let strictRegex = try? NSRegularExpression(pattern: #"⟦\s*P(\d+)\s*⟧"#, options: [])
        var matches = strictRegex?.matches(in: cleaned, options: [], range: fullRange) ?? []
        if matches.isEmpty {
            let fallbackRegex = try? NSRegularExpression(pattern: #"(?:^|\n)\s*\[\s*P(\d+)\s*\]\s*"#, options: [])
            matches = fallbackRegex?.matches(in: cleaned, options: [], range: fullRange) ?? []
        }

        if matches.isEmpty {
            return expectedCount == 1 ? [1: cleaned] : [:]
        }

        var result: [Int: String] = [:]
        for (i, match) in matches.enumerated() {
            guard match.numberOfRanges >= 2 else { continue }
            let numStr = ns.substring(with: match.range(at: 1))
            guard let slot = Int(numStr), slot >= 1, slot <= expectedCount else { continue }
            let bodyStart = match.range.location + match.range.length
            let bodyEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
            guard bodyEnd >= bodyStart else { continue }
            let body = ns.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty && result[slot] == nil {
                result[slot] = body
            }
        }
        return result
    }
}
