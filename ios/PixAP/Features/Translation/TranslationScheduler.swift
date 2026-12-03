import Foundation

/// Central concurrency, micro-batching, cancellation, retry, AIMD backoff, and circuit-breaker
/// engine implemented as a Swift `actor`.
actor TranslationScheduler {
    static let shared = TranslationScheduler()

    private struct Subscriber {
        let id: UUID
        let completion: @Sendable (TranslationResult) -> Void
    }

    private struct PendingItem {
        let text: String
        let protected: LocalTextFilter.ProtectedText
        let cacheKey: String
        let targetLanguage: AppLanguagePolicy
        let priority: TranslationPriority
        let context: TranslationContext
        var subscribers: [Subscriber]
    }

    private struct BatchKey: Hashable {
        let priority: TranslationPriority
        let targetLanguage: AppLanguagePolicy
        let contextFingerprint: String
        let isR18: Bool
    }

    private final class QueuedBatch {
        let id = UUID()
        let key: BatchKey
        let context: TranslationContext
        let config: TranslationConfigSnapshot
        var items: [PendingItem]
        let createdAt: CFAbsoluteTime

        init(key: BatchKey, context: TranslationContext, config: TranslationConfigSnapshot, items: [PendingItem]) {
            self.key = key
            self.context = context
            self.config = config
            self.items = items
            self.createdAt = CFAbsoluteTimeGetCurrent()
        }

        var totalChars: Int {
            items.reduce(0) { $0 + $1.protected.masked.count }
        }

        var hasActiveSubscribers: Bool {
            items.contains { !$0.subscribers.isEmpty }
        }
    }

    private final class InFlightBatch {
        let id: UUID
        var items: [PendingItem]
        var task: Task<Void, Never>?
        /// Translations already delivered via SSE streaming while this batch is still in flight,
        /// so late-joining duplicate subscribers receive the result immediately instead of hanging.
        var deliveredByCacheKey: [String: String] = [:]

        init(id: UUID, items: [PendingItem]) {
            self.id = id
            self.items = items
        }

        var hasActiveSubscribers: Bool {
            items.contains { !$0.subscribers.isEmpty }
        }
    }

    // Tuned for Immersive-Translate-grade instant cascade:
    // P1/P2 pack up to 10 short items or 550 chars inside a tight 25ms coalescing window,
    // then stream each line out via SSE the moment it finishes generating.
    static let microBatchWindowNs: UInt64 = 25_000_000
    static let maxMicroBatchItems = 10
    static let maxMicroBatchChars = 550

    private let backend: TranslationBackend
    private let cache: TranslationCacheStore
    private var onUsageRecorded: @Sendable (TranslationUsageMetrics) -> Void
    private var onLocalCacheHit: @Sendable () -> Void
    private var onCircuitBroken: @Sendable (String) -> Void

    private var stagingByKey: [BatchKey: QueuedBatch] = [:]
    private var stagingFlushTasks: [BatchKey: Task<Void, Never>] = [:]
    private var readyQueue: [QueuedBatch] = []
    private var inFlight: [UUID: InFlightBatch] = [:]

    // Rate limiting & circuit breaker state
    private var effectiveConcurrencyLimit: Int = TranslationConfigSnapshot.defaultMaxConcurrency
    private var configuredMaxConcurrency: Int = TranslationConfigSnapshot.defaultMaxConcurrency
    private var hasSyncedInitialConcurrency = false
    private var consecutiveSuccesses = 0
    private var backoffUntil: CFAbsoluteTime = 0
    private var backoffWakeTask: Task<Void, Never>?
    private var isCircuitBroken = false
    private var hasNotifiedCircuitBreak = false

    init(
        backend: TranslationBackend = OpenAICompatibleClient.shared,
        cache: TranslationCacheStore = .shared,
        onUsageRecorded: @escaping @Sendable (TranslationUsageMetrics) -> Void = { _ in },
        onLocalCacheHit: @escaping @Sendable () -> Void = {},
        onCircuitBroken: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.backend = backend
        self.cache = cache
        self.onUsageRecorded = onUsageRecorded
        self.onLocalCacheHit = onLocalCacheHit
        self.onCircuitBroken = onCircuitBroken
    }

    func setCallbacks(
        onUsageRecorded: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void
    ) {
        self.onUsageRecorded = onUsageRecorded
        self.onLocalCacheHit = onLocalCacheHit
        self.onCircuitBroken = onCircuitBroken
    }

    func resetCircuitBreaker() {
        isCircuitBroken = false
        hasNotifiedCircuitBreak = false
        backoffUntil = 0
    }

    func updateMaxConcurrency(_ limit: Int) {
        configuredMaxConcurrency = min(max(limit, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
        effectiveConcurrencyLimit = min(effectiveConcurrencyLimit, configuredMaxConcurrency)
        if effectiveConcurrencyLimit < configuredMaxConcurrency && backoffUntil <= CFAbsoluteTimeGetCurrent() {
            effectiveConcurrencyLimit = configuredMaxConcurrency
        }
        pumpQueue()
    }

    /// Cancels every staged, queued, and in-flight batch (used on language switch to Japanese or disabling).
    func cancelAll() {
        for (_, flushTask) in stagingFlushTasks {
            flushTask.cancel()
        }
        stagingFlushTasks.removeAll()
        stagingByKey.removeAll()
        readyQueue.removeAll()
        for (_, running) in inFlight {
            running.task?.cancel()
        }
        inFlight.removeAll()
        backoffWakeTask?.cancel()
        backoffWakeTask = nil
    }

    /// Enqueues a single text translation request and returns a `UUID` subscriber token that can be cancelled.
    func enqueue(
        text: String,
        priority: TranslationPriority,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        subscriberID: UUID,
        skipCacheCheck: Bool = false,
        completion: @escaping @Sendable (TranslationResult) -> Void
    ) async {
        guard config.canTranslate else {
            completion(.skipped)
            return
        }

        // Update configured ceiling and honor user's configured concurrency immediately on startup
        let newMax = min(max(config.maxConcurrency, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
        let prevMax = configuredMaxConcurrency
        configuredMaxConcurrency = newMax
        if !hasSyncedInitialConcurrency || newMax > prevMax {
            hasSyncedInitialConcurrency = true
            if backoffUntil <= CFAbsoluteTimeGetCurrent() {
                effectiveConcurrencyLimit = newMax
            }
        }
        if effectiveConcurrencyLimit > configuredMaxConcurrency {
            effectiveConcurrencyLimit = configuredMaxConcurrency
        }

        guard LocalTextFilter.shouldTranslate(text, targetLanguage: config.targetLanguage) else {
            completion(.skipped)
            return
        }

        let cacheKey = TranslationCacheStore.cacheKey(
            text: text,
            targetLanguage: config.targetLanguage
        )

        // 1) Cache lookup (skipped if caller already checked L1+L2 to avoid duplicate SQLite reads)
        if !skipCacheCheck {
            switch await cache.lookup(key: cacheKey) {
            case .positive(let translated):
                onLocalCacheHit()
                completion(.translated(text: translated, fromCache: true))
                return
            case .negative:
                completion(.fallbackOriginal)
                return
            case .miss:
                break
            }
        }

        // Circuit breaker active for 401/402? Degrade to Apple on-device offline translation if installed.
        var effectiveConfig = config
        if isCircuitBroken && !config.usesDemoMock && !config.usesAppleNativeOnly {
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack {
                effectiveConfig = TranslationConfigSnapshot(
                    isEnabled: config.isEnabled,
                    translateComments: config.translateComments,
                    novelAdvancedTranslationEnabled: config.novelAdvancedTranslationEnabled,
                    novelMemoryRetentionDays: config.novelMemoryRetentionDays,
                    baseURL: config.baseURL,
                    model: config.model,
                    maxConcurrency: config.maxConcurrency,
                    targetLanguage: config.targetLanguage,
                    apiKey: "",
                    isDemoMode: false,
                    appleNativeFallbackEnabled: true,
                    hasInstalledAppleOfflinePack: true
                )
            } else {
                completion(.fallbackOriginal)
                return
            }
        }

        // 2) Coalesce duplicate in-flight / queued / staged requests with identical cacheKey!
        let sub = Subscriber(id: subscriberID, completion: completion)
        if attachSubscriberIfDuplicate(cacheKey: cacheKey, subscriber: sub) {
            return
        }

        let protected = LocalTextFilter.protectLinks(in: text)
        let pending = PendingItem(
            text: text,
            protected: protected,
            cacheKey: cacheKey,
            targetLanguage: effectiveConfig.targetLanguage,
            priority: priority,
            context: context,
            subscribers: [sub]
        )

        let batchKey = BatchKey(
            priority: priority,
            targetLanguage: effectiveConfig.targetLanguage,
            contextFingerprint: context.fingerprint,
            isR18: context.isR18
        )

        // P0 (critical) bypasses micro-batching and dispatches immediately for minimum latency.
        if priority == .critical {
            let batch = QueuedBatch(key: batchKey, context: context, config: effectiveConfig, items: [pending])
            readyQueue.append(batch)
            pumpQueue()
            return
        }

        // P1 / P2 use a 50ms micro-batch window (up to 4 items or 200 chars).
        if let existing = stagingByKey[batchKey] {
            let wouldExceedItems = existing.items.count + 1 > Self.maxMicroBatchItems
            let wouldExceedChars = existing.totalChars + protected.masked.count > Self.maxMicroBatchChars
            if wouldExceedItems || wouldExceedChars {
                flushStaging(for: batchKey)
                let next = QueuedBatch(key: batchKey, context: context, config: effectiveConfig, items: [pending])
                stagingByKey[batchKey] = next
                scheduleStagingFlush(for: batchKey)
            } else {
                existing.items.append(pending)
                if existing.items.count >= Self.maxMicroBatchItems || existing.totalChars >= Self.maxMicroBatchChars {
                    flushStaging(for: batchKey)
                }
            }
        } else {
            let batch = QueuedBatch(key: batchKey, context: context, config: effectiveConfig, items: [pending])
            stagingByKey[batchKey] = batch
            if protected.masked.count >= Self.maxMicroBatchChars {
                flushStaging(for: batchKey)
            } else {
                scheduleStagingFlush(for: batchKey)
            }
        }
    }

    /// Cancels a single subscriber (e.g. when a cell scrolls off-screen or VC disappears).
    /// When all subscribers of a staged, queued, or in-flight batch leave, the batch (and its
    /// underlying HTTP `URLSessionTask`) is cancelled immediately!
    func cancel(subscriberID: UUID) {
        // 1) Remove from staging
        for (key, batch) in stagingByKey {
            removeSubscriber(subscriberID, from: &batch.items)
            if !batch.hasActiveSubscribers {
                stagingByKey.removeValue(forKey: key)
                stagingFlushTasks[key]?.cancel()
                stagingFlushTasks.removeValue(forKey: key)
            }
        }

        // 2) Remove from readyQueue
        readyQueue.removeAll { batch in
            removeSubscriber(subscriberID, from: &batch.items)
            return !batch.hasActiveSubscribers
        }

        // 3) Remove from in-flight batches; cancel URLSessionTask if 0 subscribers remain!
        for (batchID, running) in inFlight {
            removeSubscriber(subscriberID, from: &running.items)
            if !running.hasActiveSubscribers {
                running.task?.cancel()
                inFlight.removeValue(forKey: batchID)
            }
        }
        pumpQueue()
    }

    // MARK: - Private Queue & Execution

    private func attachSubscriberIfDuplicate(cacheKey: String, subscriber: Subscriber) -> Bool {
        for running in inFlight.values {
            if let delivered = running.deliveredByCacheKey[cacheKey] {
                subscriber.completion(.translated(text: delivered, fromCache: false))
                return true
            }
            if let idx = running.items.firstIndex(where: { $0.cacheKey == cacheKey }) {
                running.items[idx].subscribers.append(subscriber)
                return true
            }
        }
        for batch in readyQueue {
            if let idx = batch.items.firstIndex(where: { $0.cacheKey == cacheKey }) {
                batch.items[idx].subscribers.append(subscriber)
                return true
            }
        }
        for batch in stagingByKey.values {
            if let idx = batch.items.firstIndex(where: { $0.cacheKey == cacheKey }) {
                batch.items[idx].subscribers.append(subscriber)
                return true
            }
        }
        return false
    }

    private func removeSubscriber(_ id: UUID, from items: inout [PendingItem]) {
        for i in items.indices {
            items[i].subscribers.removeAll { $0.id == id }
        }
        items.removeAll { $0.subscribers.isEmpty }
    }

    private func scheduleStagingFlush(for key: BatchKey) {
        stagingFlushTasks[key]?.cancel()
        stagingFlushTasks[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.microBatchWindowNs)
            guard !Task.isCancelled else { return }
            await self?.flushStaging(for: key)
        }
    }

    private func flushStaging(for key: BatchKey) {
        stagingFlushTasks[key]?.cancel()
        stagingFlushTasks.removeValue(forKey: key)
        guard let batch = stagingByKey.removeValue(forKey: key) else { return }
        guard batch.hasActiveSubscribers else { return }
        readyQueue.append(batch)
        pumpQueue()
    }

    private func pumpQueue() {
        let now = CFAbsoluteTimeGetCurrent()
        if backoffUntil > now {
            scheduleBackoffWake(delay: backoffUntil - now)
            return
        }

        while inFlight.count < max(1, effectiveConcurrencyLimit) && !readyQueue.isEmpty {
            // Pick highest priority (smallest rawValue); within same priority pick LIFO (newest visible screen first).
            var bestIndex = 0
            for i in 1..<readyQueue.count {
                let lhs = readyQueue[i]
                let rhs = readyQueue[bestIndex]
                if lhs.key.priority < rhs.key.priority
                    || (lhs.key.priority == rhs.key.priority && lhs.createdAt > rhs.createdAt) {
                    bestIndex = i
                }
            }

            let batch = readyQueue.remove(at: bestIndex)
            guard batch.hasActiveSubscribers else { continue }
            launch(batch: batch)
        }
    }

    private func scheduleBackoffWake(delay: TimeInterval) {
        backoffWakeTask?.cancel()
        backoffWakeTask = Task { [weak self] in
            let ns = UInt64(max(0.05, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled else { return }
            await self?.pumpQueue()
        }
    }

    private func launch(batch: QueuedBatch) {
        let running = InFlightBatch(id: batch.id, items: batch.items)
        inFlight[batch.id] = running

        let snapshotItems = batch.items
        let context = batch.context
        let config = batch.config
        let targetLang = batch.key.targetLanguage

        running.task = Task { [weak self] in
            guard let self else { return }
            await self.execute(
                batchID: batch.id,
                items: snapshotItems,
                targetLanguage: targetLang,
                context: context,
                config: config,
                allowRetry: !context.isR18
            )
        }
    }

    private func execute(
        batchID: UUID,
        items: [PendingItem],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        allowRetry: Bool
    ) async {
        defer {
            inFlight.removeValue(forKey: batchID)
            pumpQueue()
        }

        let payloadItems = items.enumerated().map { (id: $0.offset, text: $0.element.protected.masked) }
        let deliveredTracker = DeliveredIDTracker()

        do {
            let response = try await backend.translateBatch(
                items: payloadItems,
                targetLanguage: targetLanguage,
                context: context,
                config: config,
                onPartialItem: { [weak self] idx, rawTranslated in
                    guard let self, items.indices.contains(idx) else { return }
                    guard deliveredTracker.markDelivered(idx) else { return }
                    let item = items[idx]
                    let restored = item.protected.restore(rawTranslated)
                    let deliveryTask = Task {
                        await self.deliverStreamedTranslation(
                            batchID: batchID,
                            cacheKey: item.cacheKey,
                            translated: restored
                        )
                    }
                    deliveredTracker.trackDeliveryTask(deliveryTask)
                }
            )
            // Wait for every streamed delivery task to finish writing cache and notifying
            // active subscribers BEFORE `defer` removes `inFlight[batchID]`.
            await deliveredTracker.drainDeliveryTasks()
            try Task.checkCancellation()

            onUsageRecorded(response.usage)
            recordAIMDSuccess()

            // Deliver any remaining items not already emitted during SSE streaming & handle refusals/misses.
            var itemsNeedingSingleRetry: [PendingItem] = []

            for (idx, item) in items.enumerated() {
                if deliveredTracker.isDelivered(idx) {
                    continue
                }
                let currentSubs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                if let rawTranslated = response.translationsByID[idx] {
                    if deliveredTracker.markDelivered(idx) {
                        let restored = item.protected.restore(rawTranslated)
                        await cache.storePositive(key: item.cacheKey, translatedText: restored)
                        for sub in currentSubs {
                            sub.completion(.translated(text: restored, fromCache: false))
                        }
                    }
                } else if response.refusedIDs.contains(idx) {
                    if context.isR18 {
                        await cache.storeNegative(
                            key: item.cacheKey,
                            reason: "r18_refused",
                            ttl: TranslationCacheStore.r18NegativeTTL,
                            persistToDisk: true
                        )
                        for sub in currentSubs { sub.completion(.fallbackOriginal) }
                    } else if allowRetry && items.count > 1 {
                        if !currentSubs.isEmpty {
                            var retryItem = item
                            retryItem.subscribers = currentSubs
                            itemsNeedingSingleRetry.append(retryItem)
                        }
                    } else {
                        await cache.storeNegative(
                            key: item.cacheKey,
                            reason: "refused",
                            ttl: TranslationCacheStore.transientNegativeTTL,
                            persistToDisk: false
                        )
                        for sub in currentSubs { sub.completion(.fallbackOriginal) }
                    }
                } else {
                    if items.count > 1 && !currentSubs.isEmpty {
                        var retryItem = item
                        retryItem.subscribers = currentSubs
                        itemsNeedingSingleRetry.append(retryItem)
                    } else {
                        for sub in currentSubs { sub.completion(.fallbackOriginal) }
                    }
                }
            }

            if !itemsNeedingSingleRetry.isEmpty {
                await retryIndividuallyOnce(
                    items: itemsNeedingSingleRetry,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config
                )
            }
        } catch is CancellationError {
            return
        } catch let error as TranslationClientError {
            await deliveredTracker.drainDeliveryTasks()
            let undeliveredItems = items.enumerated().compactMap { deliveredTracker.isDelivered($0.offset) ? nil : $0.element }
            guard !undeliveredItems.isEmpty else { return }
            await handleBatchError(
                error,
                batchID: batchID,
                items: undeliveredItems,
                targetLanguage: targetLanguage,
                context: context,
                config: config,
                allowRetry: allowRetry
            )
        } catch {
            await deliveredTracker.drainDeliveryTasks()
            let undeliveredItems = items.enumerated().compactMap { deliveredTracker.isDelivered($0.offset) ? nil : $0.element }
            guard !undeliveredItems.isEmpty else { return }
            await handleBatchError(
                .transientNetwork(error.localizedDescription),
                batchID: batchID,
                items: undeliveredItems,
                targetLanguage: targetLanguage,
                context: context,
                config: config,
                allowRetry: allowRetry
            )
        }
    }

    private func handleBatchError(
        _ error: TranslationClientError,
        batchID: UUID,
        items: [PendingItem],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        allowRetry: Bool
    ) async {
        switch error {
        case .unauthorized(_, let msg):
            isCircuitBroken = true
            let shouldNotify = !hasNotifiedCircuitBreak
            hasNotifiedCircuitBreak = true
            // Fail active subscribers quietly and clear queued work so we stop hitting 401/402.
            for item in items {
                for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                    sub.completion(.fallbackOriginal)
                }
            }
            readyQueue.removeAll()
            if shouldNotify {
                onCircuitBroken(msg)
            }

        case .rateLimited(let retryAfter):
            recordAIMDThrottle(retryAfter: retryAfter)
            if !context.isR18 && allowRetry {
                // Re-enqueue once after AIMD cooldown if still visible.
                let liveItems = items.compactMap { item -> PendingItem? in
                    let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                    guard !subs.isEmpty else { return nil }
                    var copy = item
                    copy.subscribers = subs
                    return copy
                }
                if !liveItems.isEmpty {
                    let delayNs = UInt64(max(0.8, retryAfter ?? 1.5) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: delayNs)
                    guard !Task.isCancelled else { return }
                    await retryIndividuallyOnce(
                        items: liveItems,
                        targetLanguage: targetLanguage,
                        context: context,
                        config: config
                    )
                    return
                }
            }
            for item in items {
                for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                    sub.completion(.fallbackOriginal)
                }
            }

        case .contentFiltered:
            if items.count > 1 {
                // Multi-item micro-batch blocked: split into single-item retry once (even on R-18 works)
                // so 1 sensitive comment/tag never poisons 9 innocent items into a 5-day negative cache.
                let liveItems = items.compactMap { item -> PendingItem? in
                    let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                    guard !subs.isEmpty else { return nil }
                    var copy = item
                    copy.subscribers = subs
                    return copy
                }
                await retryIndividuallyOnce(
                    items: liveItems,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config
                )
            } else if context.isR18 {
                // Single-item explicit R-18 policy block: zero retry, store 5-day persistent negative cache.
                for item in items {
                    await cache.storeNegative(
                        key: item.cacheKey,
                        reason: "r18_content_filter",
                        ttl: TranslationCacheStore.r18NegativeTTL,
                        persistToDisk: true
                    )
                    for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                        sub.completion(.fallbackOriginal)
                    }
                }
            } else {
                // Non-R-18 single-item content filter: brief in-memory cooldown only (never persisted to SQLite).
                for item in items {
                    await cache.storeNegative(
                        key: item.cacheKey,
                        reason: "content_filter",
                        ttl: TranslationCacheStore.transientNegativeTTL,
                        persistToDisk: false
                    )
                    for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                        sub.completion(.fallbackOriginal)
                    }
                }
            }

        case .transientNetwork, .invalidResponse, .invalidConfiguration:
            // Transient/network/parse errors are never persisted to negative_cache; retry once for all live items.
            if allowRetry || items.count > 1 {
                let liveItems = items.compactMap { item -> PendingItem? in
                    let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                    guard !subs.isEmpty else { return nil }
                    var copy = item
                    copy.subscribers = subs
                    return copy
                }
                await retryIndividuallyOnce(
                    items: liveItems,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config
                )
            } else {
                for item in items {
                    for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                        sub.completion(.fallbackOriginal)
                    }
                }
            }
        }
    }

    private func deliverStreamedTranslation(batchID: UUID, cacheKey: String, translated: String) async {
        // Record delivered text on the in-flight batch immediately so any duplicate subscriber
        // arriving while `cache.storePositive` awaits also receives the translation.
        inFlight[batchID]?.deliveredByCacheKey[cacheKey] = translated
        await cache.storePositive(key: cacheKey, translatedText: translated)
        let currentSubs = activeSubscribers(batchID: batchID, cacheKey: cacheKey)
        for sub in currentSubs {
            sub.completion(.translated(text: translated, fromCache: false))
        }
    }

    private func retryIndividuallyOnce(
        items: [PendingItem],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot
    ) async {
        // Retry live missed/refused items IN PARALLEL instead of blocking serially one-by-one.
        await withTaskGroup(of: Void.self) { group in
            for item in items {
                group.addTask { [backend, cache, onUsageRecorded] in
                    if Task.isCancelled { return }
                    do {
                        let res = try await backend.translateBatch(
                            items: [(id: 0, text: item.protected.masked)],
                            targetLanguage: targetLanguage,
                            context: context,
                            config: config,
                            onPartialItem: nil
                        )
                        onUsageRecorded(res.usage)
                        if let raw = res.translationsByID[0] {
                            let restored = item.protected.restore(raw)
                            await cache.storePositive(key: item.cacheKey, translatedText: restored)
                            for sub in item.subscribers {
                                sub.completion(.translated(text: restored, fromCache: false))
                            }
                        } else {
                            if res.refusedIDs.contains(0) {
                                await cache.storeNegative(
                                    key: item.cacheKey,
                                    reason: context.isR18 ? "r18_refused" : "retry_refused",
                                    ttl: context.isR18 ? TranslationCacheStore.r18NegativeTTL : TranslationCacheStore.transientNegativeTTL,
                                    persistToDisk: context.isR18
                                )
                            }
                            for sub in item.subscribers { sub.completion(.fallbackOriginal) }
                        }
                    } catch is CancellationError {
                        return
                    } catch TranslationClientError.contentFiltered {
                        await cache.storeNegative(
                            key: item.cacheKey,
                            reason: context.isR18 ? "r18_content_filter" : "content_filter",
                            ttl: context.isR18 ? TranslationCacheStore.r18NegativeTTL : TranslationCacheStore.transientNegativeTTL,
                            persistToDisk: context.isR18
                        )
                        for sub in item.subscribers { sub.completion(.fallbackOriginal) }
                    } catch {
                        for sub in item.subscribers { sub.completion(.fallbackOriginal) }
                    }
                }
            }
        }
    }

    private func activeSubscribers(batchID: UUID, cacheKey: String) -> [Subscriber] {
        guard let running = inFlight[batchID],
              let item = running.items.first(where: { $0.cacheKey == cacheKey }) else {
            return []
        }
        return item.subscribers
    }

    private func recordAIMDSuccess() {
        consecutiveSuccesses += 1
        if consecutiveSuccesses >= 6 && effectiveConcurrencyLimit < configuredMaxConcurrency {
            consecutiveSuccesses = 0
            effectiveConcurrencyLimit += 1
        }
    }

    private func recordAIMDThrottle(retryAfter: TimeInterval?) {
        consecutiveSuccesses = 0
        effectiveConcurrencyLimit = max(1, effectiveConcurrencyLimit / 2)
        let jitter = Double.random(in: 0.15...0.55)
        let wait = max(1.0, retryAfter ?? 2.0) + jitter
        backoffUntil = max(backoffUntil, CFAbsoluteTimeGetCurrent() + wait)
    }
}

/// Thread-safe tracker ensuring each SSE-streamed batch item is delivered at most once
/// and that all in-flight delivery tasks finish before the batch is removed from `inFlight`.
private final class DeliveredIDTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var delivered: Set<Int> = []
    private var deliveryTasks: [Task<Void, Never>] = []

    func markDelivered(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return delivered.insert(id).inserted
    }

    func isDelivered(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return delivered.contains(id)
    }

    func trackDeliveryTask(_ task: Task<Void, Never>) {
        lock.lock()
        deliveryTasks.append(task)
        lock.unlock()
    }

    func drainDeliveryTasks() async {
        while true {
            let pending: [Task<Void, Never>] = {
                lock.lock()
                defer { lock.unlock() }
                let copy = deliveryTasks
                deliveryTasks.removeAll(keepingCapacity: true)
                return copy
            }()
            if pending.isEmpty { break }
            for task in pending {
                await task.value
            }
        }
    }
}
