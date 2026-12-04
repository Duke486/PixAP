import Foundation
import UIKit

/// Pure-Swift main-actor facade consumed by all native iPhone / iPad / Mac Catalyst screens
/// (artwork feeds, detail, comments, profiles, spotlights, search, and novels).
/// Handles debouncing, Japanese-locale disabling, progressive long-text chunking,
/// cancellation, cache management, and single-shot circuit-breaker notifications.
@MainActor
final class TranslationService {
    static let shared = TranslationService()

    let settings: TranslationSettingsStore
    let usage: TranslationUsageTracker
    private let scheduler: TranslationScheduler
    private let cache: TranslationCacheStore
    private let client: OpenAICompatibleClient
    private var stateObserver: NSObjectProtocol?

    init(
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

    var isFeatureAvailable: Bool {
        settings.isFeatureAvailable
    }

    var canTranslate: Bool {
        settings.snapshot.canTranslate
    }

    var canTranslateComments: Bool {
        let snap = settings.snapshot
        return snap.canTranslate && snap.translateComments
    }

    /// Requests translation of a short/medium text (title, tag, comment, search trend/suggestion).
    /// Supports optional viewport dwell `debounceMs` (e.g. 200ms for waterfall feeds) and immediate
    /// cancellation when the caller scrolls off-screen or reuses a cell.
    @discardableResult
    func translate(
        text: String,
        priority: TranslationPriority,
        context: TranslationContext = .none,
        debounceMs: Int = 0,
        completion: @escaping @MainActor (TranslationResult) -> Void
    ) -> TranslationHandle {
        settings.syncExternalDefaultsIfNeeded()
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

        let key = TranslationCacheStore.cacheKey(
            text: trimmed,
            targetLanguage: config.targetLanguage
        )

        // Ultra-fast synchronous L1 memory path: 0ms, zero Task allocation, zero actor hop!
        switch cache.lookupMemorySync(key: key) {
        case .positive(let cached):
            usage.recordLocalCacheHit()
            completion(.translated(text: cached, fromCache: true))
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
            switch await self.cache.lookup(key: key) {
            case .positive(let cached):
                guard !(handle?.isCancelled ?? true), !Task.isCancelled else { return }
                self.usage.recordLocalCacheHit()
                completion(.translated(text: cached, fromCache: true))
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
    func translateLongText(
        text: String,
        context: TranslationContext = .none,
        onUpdate: @escaping @MainActor (_ text: String, _ fromCache: Bool, _ isFinal: Bool) -> Void
    ) -> TranslationHandle {
        settings.syncExternalDefaultsIfNeeded()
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
    func touchNovelMemory(novelId: Int, seriesId: Int?) {
        settings.syncExternalDefaultsIfNeeded()
        let config = settings.snapshot
        guard config.isFeatureAvailable else { return }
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

    /// Translates novel prose blocks using either fast concurrent streaming (standard) or
    /// the sequential compact Story-Bible pipeline ("小说高级翻译") based on user settings.
    @discardableResult
    func translateNovelBlocks(
        _ blocks: [(id: Int, text: String)],
        metadata: NovelTranslationMetadata,
        forceRefresh: Bool = false,
        onBlockUpdate: @escaping @MainActor (_ blockID: Int, _ text: String, _ isFinal: Bool) -> Void,
        onAllFinished: @escaping @MainActor () -> Void
    ) -> TranslationHandle {
        settings.syncExternalDefaultsIfNeeded()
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

    func cancelAll() {
        Task {
            await scheduler.cancelAll()
        }
    }

    func clearCache() async {
        await cache.clearAll()
        await NovelMemoryStore.shared.clearAll()
        NotificationCenter.default.postOnMain(name: .pixapTranslationCacheDidClear, object: self)
    }

    func cacheEntryCount() async -> Int {
        await cache.entryCount()
    }

    func testConnection() async throws -> TranslationConnectionTestResult {
        settings.syncExternalDefaultsIfNeeded()
        let config = settings.snapshot
        let result = try await client.testConnection(config: config)
        settings.circuitBrokenMessage = nil
        await scheduler.resetCircuitBreaker()
        return result
    }

    func handleCircuitBreakNotice(message: String) {
        let hasAppleOffline = settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack
        let friendly = hasAppleOffline
            ? "AI API 鉴权异常，已自动切换为 Apple 系统离线翻译"
            : "AI 翻译暂停：API Key 无效或余额不足，请在设置中检查"
        settings.circuitBrokenMessage = message.isEmpty ? friendly : message
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        NativeHUD.show(friendly, kind: "warning", actions: [], in: window) { _ in }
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
