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
    4. Output ONLY the translated prose with zero notes, commentary, or markdown code fences.
    """

    /// Static byte-identical system prompt for Advanced Novel Translation with compact single-pass Story Bible delta.
    private static let advancedNovelSystemPrompt = """
    You are a master literary translator specializing in Japanese light novels, Pixiv fanfiction, and ACGN fiction.
    Translate the excerpt into cohesive, natural, expressive target-language literary prose.
    Rules:
    1. STRICT CONSISTENCY: Always obey every locked name/term in `[Story Bible]` verbatim—NEVER change an already-established character name or term translation. Use `[PrevTail]` solely for pronoun and flow continuity (do NOT re-translate `[PrevTail]`).
    2. Preserve character voice, dialogue rhythm, honorific nuance, and original paragraph breaks.
    3. Output ONLY the translated prose first, with zero commentary or code fences.
    4. MEMORY DELTA (OPTIONAL, STRICTLY COMPACT): At the very end AFTER the translated prose, ONLY IF this excerpt introduces important NEW recurring character names, key locations, specialized world terms, or needs initial/updated premise summary, append ONE single-line block:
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

        for (blockID, rawText) in blocks {
            if Task.isCancelled || (handle?.isCancelled ?? true) { return }
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
                continue
            }

            let chunks = TranslationChunker.split(trimmed, maxChunkChars: 780)
            var translatedByIndex: [Int: String] = [:]
            var hasAnyTranslatedChunk = false
            var didEmitFinalForBlock = false
            var shouldAbortPipeline = false

            for chunk in chunks {
                if Task.isCancelled || (handle?.isCancelled ?? true) { return }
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

                // Shared circuit breaker: zero further failing 401/402 network requests for remaining chunks.
                if !config.usesDemoMock && !config.usesAppleNativeOnly && circuitBreaker.isBroken {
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
                    return
                } catch TranslationClientError.unauthorized(_, let msg) {
                    if circuitBreaker.trip(message: msg) {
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

            if shouldAbortPipeline {
                return
            }
        }
    }

    // MARK: - Standard High-Speed Concurrent Streaming Pipeline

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
        // Bound concurrent novel streams cleanly while respecting user's configured maxConcurrency
        let maxConcurrent = min(max(2, config.maxConcurrency), 6)

        await withTaskGroup(of: Void.self) { group in
            var active = 0
            for (blockID, rawText) in blocks {
                if Task.isCancelled || (handle?.isCancelled ?? true) { break }
                if active >= maxConcurrent {
                    await group.next()
                    active -= 1
                }
                active += 1
                group.addTask { [weak self] in
                    guard let self else { return }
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
            await group.waitForAll()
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

            // Shared circuit breaker: zero further failing 401/402 network requests for remaining chunks.
            if !config.usesDemoMock && !config.usesAppleNativeOnly && circuitBreaker.isBroken {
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
                if circuitBreaker.trip(message: msg) {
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
