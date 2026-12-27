import Foundation

/// Central concurrency, micro-batching, cancellation, retry, AIMD backoff, and circuit-breaker
/// engine implemented as a Swift `actor`.
public actor TranslationScheduler {
    public static let shared = TranslationScheduler()

    private struct Subscriber: Sendable {
        let id: UUID
        let completion: @Sendable (TranslationResult) -> Void
    }

    private struct PendingItem: Sendable {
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
        let sourceTier: TranslationSourceTier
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

    // Tuned for low-latency progressive cascade:
    // P1/P2 pack up to 10 short items or 550 chars inside a tight 25ms coalescing window,
    // then stream each line out via SSE the moment it finishes generating.
    public static let microBatchWindowNs: UInt64 = 25_000_000
    public static let maxMicroBatchItems = 10
    public static let maxMicroBatchChars = 550

    private let backend: TranslationBackend
    private let cache: TranslationCacheStore
    private let circuitBreaker: TranslationCircuitBreaker
    private var onUsageRecorded: @Sendable (TranslationUsageMetrics) -> Void
    private var onLocalCacheHit: @Sendable () -> Void
    private var onCircuitBroken: @Sendable (String) -> Void

    private var stagingByKey: [BatchKey: QueuedBatch] = [:]
    private var stagingFlushTasks: [BatchKey: Task<Void, Never>] = [:]
    private var readyQueue: [QueuedBatch] = []
    private var inFlight: [UUID: InFlightBatch] = [:]
    /// External AI callers (such as `AIContentFilterEngine`) share the exact same concurrency
    /// window, AIMD backoff, circuit breaker, and token usage accounting as translation batches.
    private var externalActiveSlots: Int = 0
    private var externalSlotWaiters: [(id: UUID, slot: TranslationProviderSlot, continuation: CheckedContinuation<Void, Error>)] = []

    // Rate limiting & shared circuit breaker state
    private var effectiveConcurrencyLimit: Int = TranslationConfigSnapshot.defaultMaxConcurrency
    private var configuredMaxConcurrency: Int = TranslationConfigSnapshot.defaultMaxConcurrency
    private var hasSyncedInitialConcurrency = false
    private var consecutiveSuccesses = 0
    private var backoffUntil: CFAbsoluteTime = 0
    private var backoffWakeTask: Task<Void, Never>?
    private var breakerListenerID: UUID?

    public init(
        backend: TranslationBackend = OpenAICompatibleClient.shared,
        cache: TranslationCacheStore = .shared,
        circuitBreaker: TranslationCircuitBreaker = .shared,
        onUsageRecorded: @escaping @Sendable (TranslationUsageMetrics) -> Void = { _ in },
        onLocalCacheHit: @escaping @Sendable () -> Void = {},
        onCircuitBroken: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.backend = backend
        self.cache = cache
        self.circuitBreaker = circuitBreaker
        self.onUsageRecorded = onUsageRecorded
        self.onLocalCacheHit = onLocalCacheHit
        self.onCircuitBroken = onCircuitBroken
        self.breakerListenerID = circuitBreaker.addTripListener { [weak self] slot, message in
            guard let self else { return }
            Task {
                await self.handleExternalBreakerTrip(slot: slot, message: message)
            }
        }
    }

    deinit {
        if let id = breakerListenerID {
            circuitBreaker.removeTripListener(id)
        }
    }

    private func handleExternalBreakerTrip(slot: TranslationProviderSlot, message: String) async {
        drainExternalSlotWaitersForCircuitBreak(message: message, for: slot)

        let slotOfBatch: (QueuedBatch) -> TranslationProviderSlot = { batch in
            if case .useSecondary = batch.config.routeDecision(isSensitive: batch.context.isR18) {
                return .secondary
            }
            return .primary
        }

        var drainedReady: [QueuedBatch] = []
        var keptReady: [QueuedBatch] = []
        for batch in readyQueue {
            if !batch.config.usesDemoMock && !batch.config.usesAppleNativeOnly && slotOfBatch(batch) == slot {
                drainedReady.append(batch)
            } else {
                keptReady.append(batch)
            }
        }
        readyQueue = keptReady

        var drainedStaging: [QueuedBatch] = []
        for (key, batch) in stagingByKey where !batch.config.usesDemoMock && !batch.config.usesAppleNativeOnly && slotOfBatch(batch) == slot {
            stagingFlushTasks[key]?.cancel()
            stagingFlushTasks.removeValue(forKey: key)
            drainedStaging.append(batch)
            stagingByKey.removeValue(forKey: key)
        }

        var affected: [(item: PendingItem, subs: [Subscriber], targetLanguage: AppLanguagePolicy, config: TranslationConfigSnapshot, trackInFlight: Bool)] = []
        for batch in drainedReady + drainedStaging {
            for item in batch.items where !item.subscribers.isEmpty {
                affected.append((item, item.subscribers, batch.key.targetLanguage, batch.config, false))
            }
        }
        if !affected.isEmpty {
            await resolveCircuitBrokenItems(batchID: UUID(), entries: affected)
        }
        pumpQueue()
    }

    public func setCallbacks(
        onUsageRecorded: @escaping @Sendable (TranslationUsageMetrics) -> Void,
        onLocalCacheHit: @escaping @Sendable () -> Void,
        onCircuitBroken: @escaping @Sendable (String) -> Void
    ) {
        self.onUsageRecorded = onUsageRecorded
        self.onLocalCacheHit = onLocalCacheHit
        self.onCircuitBroken = onCircuitBroken
    }

    public func resetCircuitBreaker() {
        circuitBreaker.reset()
        backoffUntil = 0
        pumpQueue()
    }

    public func updateMaxConcurrency(_ limit: Int) {
        configuredMaxConcurrency = min(max(limit, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
        effectiveConcurrencyLimit = min(effectiveConcurrencyLimit, configuredMaxConcurrency)
        if effectiveConcurrencyLimit < configuredMaxConcurrency && backoffUntil <= CFAbsoluteTimeGetCurrent() {
            effectiveConcurrencyLimit = configuredMaxConcurrency
        }
        pumpQueue()
    }

    /// Cancels every staged, queued, and in-flight batch (used on language switch to Japanese or disabling).
    public func cancelAll() {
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
        let cancelledWaiters = externalSlotWaiters
        externalSlotWaiters.removeAll()
        for waiter in cancelledWaiters {
            waiter.continuation.resume(throwing: CancellationError())
        }
        backoffWakeTask?.cancel()
        backoffWakeTask = nil
    }

    /// Enqueues a single text translation request and returns a `UUID` subscriber token that can be cancelled.
    public func enqueue(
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

        // Circuit breaker active for 401/402 on THIS provider slot? Degrade to Apple on-device offline translation if installed.
        var effectiveConfig = config
        var effectiveSkipCacheCheck = skipCacheCheck
        let providerSlot: TranslationProviderSlot = {
            if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                return .secondary
            }
            return .primary
        }()
        if circuitBreaker.isBroken(for: providerSlot) && !config.usesDemoMock && !config.usesAppleNativeOnly {
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack {
                effectiveConfig = config.downgradedToAppleOfflineOnly()
                // Caller checked the `.ai` cache; now check `.appleOffline` cache before calling Apple Translation.
                effectiveSkipCacheCheck = false
            } else {
                completion(.fallbackOriginal)
                return
            }
        }

        let effectiveTier = effectiveConfig.preferredSourceTier
        let cacheKey = TranslationCacheStore.cacheKey(
            text: text,
            targetLanguage: effectiveConfig.targetLanguage,
            sourceTier: effectiveTier
        )

        // 1) Cache lookup (skipped if caller already checked L1+L2 for the exact same tier)
        if !effectiveSkipCacheCheck {
            switch await cache.lookup(key: cacheKey, includeDisk: !effectiveConfig.usesDemoMock) {
            case .positive(let translated):
                onLocalCacheHit()
                let sanitized = OpenAICompatibleClient.sanitizeTranslatedOutput(translated, original: text)
                completion(.translated(text: sanitized, fromCache: true))
                return
            case .negative:
                completion(.fallbackOriginal)
                return
            case .miss:
                break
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
            isR18: context.isR18,
            sourceTier: effectiveTier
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
    public func cancel(subscriberID: UUID) {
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

        // Actively reject any external waiters whose provider slot is already circuit-broken
        // so continuations can never hang indefinitely even if another subsystem tripped the breaker.
        if !externalSlotWaiters.isEmpty {
            var remaining: [(id: UUID, slot: TranslationProviderSlot, continuation: CheckedContinuation<Void, Error>)] = []
            var brokenWaiters: [(id: UUID, slot: TranslationProviderSlot, continuation: CheckedContinuation<Void, Error>)] = []
            for waiter in externalSlotWaiters {
                if circuitBreaker.isBroken(for: waiter.slot) {
                    brokenWaiters.append(waiter)
                } else {
                    remaining.append(waiter)
                }
            }
            if !brokenWaiters.isEmpty {
                externalSlotWaiters = remaining
                let err = TranslationClientError.unauthorized(statusCode: 401, message: "Circuit breaker open")
                for waiter in brokenWaiters {
                    waiter.continuation.resume(throwing: err)
                }
            }
        }

        while (inFlight.count + externalActiveSlots) < max(1, effectiveConcurrencyLimit) {
            if !readyQueue.isEmpty {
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
                let batchSlot: TranslationProviderSlot = {
                    if case .useSecondary = batch.config.routeDecision(isSensitive: batch.context.isR18) {
                        return .secondary
                    }
                    return .primary
                }()
                if !batch.config.usesDemoMock && !batch.config.usesAppleNativeOnly && circuitBreaker.isBroken(for: batchSlot) {
                    let affected = batch.items.compactMap { item -> (PendingItem, [Subscriber], AppLanguagePolicy, TranslationConfigSnapshot, Bool)? in
                        guard !item.subscribers.isEmpty else { return nil }
                        return (item, item.subscribers, batch.key.targetLanguage, batch.config, false)
                    }
                    if !affected.isEmpty {
                        Task { await self.resolveCircuitBrokenItems(batchID: UUID(), entries: affected) }
                    }
                    continue
                }
                launch(batch: batch)
            } else if let readyIdx = externalSlotWaiters.firstIndex(where: { !circuitBreaker.isBroken(for: $0.slot) }) {
                let waiter = externalSlotWaiters.remove(at: readyIdx)
                externalActiveSlots += 1
                waiter.continuation.resume()
            } else {
                break
            }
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

        // Re-check provider-scoped circuit breaker right before sending the network call so an external
        // breaker trip racing between `pumpQueue()` and `launch()`'s async Task never fires a doomed request.
        let batchSlot: TranslationProviderSlot = {
            if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                return .secondary
            }
            return .primary
        }()
        if !config.usesDemoMock && !config.usesAppleNativeOnly && circuitBreaker.isBroken(for: batchSlot) {
            let affected = items.compactMap { item -> (PendingItem, [Subscriber], AppLanguagePolicy, TranslationConfigSnapshot, Bool)? in
                let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                guard !subs.isEmpty else { return nil }
                return (item, subs, targetLanguage, config, true)
            }
            if !affected.isEmpty {
                await resolveCircuitBrokenItems(batchID: batchID, entries: affected)
            }
            return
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
                            translated: restored,
                            persistToDisk: !config.usesDemoMock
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
                        inFlight[batchID]?.deliveredByCacheKey[item.cacheKey] = restored
                        let writeKey = storageCacheKey(
                            for: item,
                            targetLanguage: targetLanguage,
                            config: config,
                            isAppleFallback: response.appleFallbackIDs.contains(idx)
                        )
                        await cache.storePositive(
                            key: writeKey,
                            translatedText: restored,
                            persistToDisk: !config.usesDemoMock
                        )
                        for sub in currentSubs {
                            sub.completion(.translated(text: restored, fromCache: false))
                        }
                    }
                } else if response.policyBlockedIDs.contains(idx) { for sub in currentSubs { sub.completion(.fallbackOriginal) }
                } else if response.refusedIDs.contains(idx) {
                    if context.isR18 {
                        await cache.storeNegative(key: item.cacheKey, reason: "r18_refused", ttl: TranslationCacheStore.r18NegativeTTL, persistToDisk: true)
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
                    batchID: batchID,
                    items: itemsNeedingSingleRetry,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config,
                    isRateLimitRetry: false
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
            let providerSlot: TranslationProviderSlot = {
                if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                    return .secondary
                }
                return .primary
            }()
            await handleCircuitBreak(
                message: msg,
                batchID: batchID,
                items: items,
                targetLanguage: targetLanguage,
                config: config,
                providerSlot: providerSlot
            )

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
                        batchID: batchID,
                        items: liveItems,
                        targetLanguage: targetLanguage,
                        context: context,
                        config: config,
                        isRateLimitRetry: true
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
                    batchID: batchID,
                    items: liveItems,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config,
                    isRateLimitRetry: false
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

        case .visionUnsupported:
            for item in items {
                for sub in activeSubscribers(batchID: batchID, cacheKey: item.cacheKey) {
                    sub.completion(.fallbackOriginal)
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
                    batchID: batchID,
                    items: liveItems,
                    targetLanguage: targetLanguage,
                    context: context,
                    config: config,
                    isRateLimitRetry: false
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

    private func storageCacheKey(
        for item: PendingItem,
        targetLanguage: AppLanguagePolicy,
        config: TranslationConfigSnapshot,
        isAppleFallback: Bool
    ) -> String {
        if config.usesDemoMock {
            return item.cacheKey
        }
        if isAppleFallback || config.usesAppleNativeOnly {
            return TranslationCacheStore.cacheKey(
                text: item.text,
                targetLanguage: targetLanguage,
                sourceTier: .appleOffline
            )
        }
        return item.cacheKey
    }

    private func deliverStreamedTranslation(
        batchID: UUID,
        cacheKey: String,
        translated: String,
        persistToDisk: Bool
    ) async {
        // Record delivered text on the in-flight batch immediately so any duplicate subscriber
        // arriving while `cache.storePositive` awaits also receives the translation.
        inFlight[batchID]?.deliveredByCacheKey[cacheKey] = translated
        await cache.storePositive(key: cacheKey, translatedText: translated, persistToDisk: persistToDisk)
        let currentSubs = activeSubscribers(batchID: batchID, cacheKey: cacheKey)
        for sub in currentSubs {
            sub.completion(.translated(text: translated, fromCache: false))
        }
    }

    /// Trips the provider-scoped circuit breaker, drains queued/staged batches and external waiters
    /// belonging ONLY to `providerSlot`, and guarantees affected subscribers receive Apple offline fallback or `.fallbackOriginal`.
    private func handleCircuitBreak(
        message: String,
        batchID: UUID,
        items: [PendingItem],
        targetLanguage: AppLanguagePolicy,
        config: TranslationConfigSnapshot,
        providerSlot: TranslationProviderSlot
    ) async {
        let shouldNotify = circuitBreaker.trip(message: message, for: providerSlot)

        let slotOfBatch: (QueuedBatch) -> TranslationProviderSlot = { batch in
            if case .useSecondary = batch.config.routeDecision(isSensitive: batch.context.isR18) {
                return .secondary
            }
            return .primary
        }

        // Drain only queued & staged batches and external waiters owned by the tripped provider slot.
        var drainedReady: [QueuedBatch] = []
        var keptReady: [QueuedBatch] = []
        for batch in readyQueue {
            if slotOfBatch(batch) == providerSlot {
                drainedReady.append(batch)
            } else {
                keptReady.append(batch)
            }
        }
        readyQueue = keptReady

        var drainedStaging: [QueuedBatch] = []
        for (key, batch) in stagingByKey where slotOfBatch(batch) == providerSlot {
            stagingFlushTasks[key]?.cancel()
            stagingFlushTasks.removeValue(forKey: key)
            drainedStaging.append(batch)
            stagingByKey.removeValue(forKey: key)
        }
        drainExternalSlotWaitersForCircuitBreak(message: message, for: providerSlot)

        if shouldNotify && providerSlot == .primary {
            onCircuitBroken(message)
        }

        // Collect every affected item + its live subscribers.
        var affected: [(item: PendingItem, subs: [Subscriber], targetLanguage: AppLanguagePolicy, config: TranslationConfigSnapshot, trackInFlight: Bool)] = []
        for item in items {
            let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
            if !subs.isEmpty {
                affected.append((item, subs, targetLanguage, config, true))
            }
        }
        for batch in drainedReady + drainedStaging {
            for item in batch.items where !item.subscribers.isEmpty {
                affected.append((item, item.subscribers, batch.key.targetLanguage, batch.config, false))
            }
        }

        await resolveCircuitBrokenItems(batchID: batchID, entries: affected)
    }

    private func resolveCircuitBrokenItems(
        batchID: UUID,
        entries: [(item: PendingItem, subs: [Subscriber], targetLanguage: AppLanguagePolicy, config: TranslationConfigSnapshot, trackInFlight: Bool)]
    ) async {
        var byAppleTarget: [AppLanguagePolicy: [(item: PendingItem, subs: [Subscriber], trackInFlight: Bool)]] = [:]

        for entry in entries {
            let canUseApple = !entry.config.usesDemoMock
                && entry.config.appleNativeFallbackEnabled
                && entry.config.hasInstalledAppleOfflinePack
            if canUseApple {
                byAppleTarget[entry.targetLanguage, default: []].append((entry.item, entry.subs, entry.trackInFlight))
            } else {
                for sub in entry.subs {
                    sub.completion(.fallbackOriginal)
                }
            }
        }

        for (lang, group) in byAppleTarget {
            var uncached: [(index: Int, item: PendingItem, subs: [Subscriber], trackInFlight: Bool)] = []
            for (idx, entry) in group.enumerated() {
                let appleKey = TranslationCacheStore.cacheKey(
                    text: entry.item.text,
                    targetLanguage: lang,
                    sourceTier: .appleOffline
                )
                if case let .positive(cached) = await cache.lookup(key: appleKey) {
                    onLocalCacheHit()
                    if entry.trackInFlight {
                        inFlight[batchID]?.deliveredByCacheKey[entry.item.cacheKey] = cached
                    }
                    let liveSubs = entry.trackInFlight
                        ? activeSubscribers(batchID: batchID, cacheKey: entry.item.cacheKey)
                        : entry.subs
                    for sub in liveSubs {
                        sub.completion(.translated(text: cached, fromCache: true))
                    }
                } else {
                    uncached.append((idx, entry.item, entry.subs, entry.trackInFlight))
                }
            }

            guard !uncached.isEmpty else { continue }
            let payload = uncached.map { (id: $0.index, text: $0.item.protected.masked) }
            let translatedMap = await AppleNativeTranslationEngine.shared.translateBatch(
                items: payload,
                targetLanguage: lang,
                onPartialItem: nil
            )
            for entry in uncached {
                let liveSubs = entry.trackInFlight
                    ? activeSubscribers(batchID: batchID, cacheKey: entry.item.cacheKey)
                    : entry.subs
                if let raw = translatedMap[entry.index] {
                    let restored = entry.item.protected.restore(raw)
                    if entry.trackInFlight {
                        inFlight[batchID]?.deliveredByCacheKey[entry.item.cacheKey] = restored
                    }
                    let appleKey = TranslationCacheStore.cacheKey(
                        text: entry.item.text,
                        targetLanguage: lang,
                        sourceTier: .appleOffline
                    )
                    await cache.storePositive(key: appleKey, translatedText: restored, persistToDisk: true)
                    for sub in liveSubs {
                        sub.completion(.translated(text: restored, fromCache: false))
                    }
                } else {
                    for sub in liveSubs {
                        sub.completion(.fallbackOriginal)
                    }
                }
            }
        }
    }

    private enum SingleRetryOutcome: Sendable {
        case success(TranslationBatchResponse)
        case unauthorized(String)
        case rateLimited(TimeInterval?)
        case contentFiltered
        case cancelled
        case failed
    }

    private func handleSingleRetryOutcome(
        doneItem: PendingItem,
        outcome: SingleRetryOutcome,
        batchID: UUID,
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot
    ) async -> String? {
        let currentSubs = activeSubscribers(batchID: batchID, cacheKey: doneItem.cacheKey)
        switch outcome {
        case .success(let res):
            onUsageRecorded(res.usage)
            recordAIMDSuccess()
            if let raw = res.translationsByID[0] {
                let restored = doneItem.protected.restore(raw)
                inFlight[batchID]?.deliveredByCacheKey[doneItem.cacheKey] = restored
                let writeKey = storageCacheKey(
                    for: doneItem,
                    targetLanguage: targetLanguage,
                    config: config,
                    isAppleFallback: res.appleFallbackIDs.contains(0)
                )
                await cache.storePositive(
                    key: writeKey,
                    translatedText: restored,
                    persistToDisk: !config.usesDemoMock
                )
                for sub in currentSubs {
                    sub.completion(.translated(text: restored, fromCache: false))
                }
            } else {
                if res.refusedIDs.contains(0) {
                    await cache.storeNegative(
                        key: doneItem.cacheKey,
                        reason: context.isR18 ? "r18_refused" : "retry_refused",
                        ttl: context.isR18 ? TranslationCacheStore.r18NegativeTTL : TranslationCacheStore.transientNegativeTTL,
                        persistToDisk: context.isR18
                    )
                }
                for sub in currentSubs { sub.completion(.fallbackOriginal) }
            }
            return nil
        case .unauthorized(let msg):
            let providerSlot: TranslationProviderSlot = {
                if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                    return .secondary
                }
                return .primary
            }()
            await handleCircuitBreak(
                message: msg,
                batchID: batchID,
                items: [doneItem],
                targetLanguage: targetLanguage,
                config: config,
                providerSlot: providerSlot
            )
            return msg
        case .rateLimited(let retryAfter):
            recordAIMDThrottle(retryAfter: retryAfter)
            for sub in currentSubs { sub.completion(.fallbackOriginal) }
            return nil
        case .contentFiltered:
            await cache.storeNegative(
                key: doneItem.cacheKey,
                reason: context.isR18 ? "r18_content_filter" : "content_filter",
                ttl: context.isR18 ? TranslationCacheStore.r18NegativeTTL : TranslationCacheStore.transientNegativeTTL,
                persistToDisk: context.isR18
            )
            for sub in currentSubs { sub.completion(.fallbackOriginal) }
            return nil
        case .cancelled:
            return nil
        case .failed:
            for sub in currentSubs { sub.completion(.fallbackOriginal) }
            return nil
        }
    }

    // 用户决策：单条重试严格受 AIMD 并发上限与退避窗口约束（429 时串行重试），统一经 activeSubscribers 广播给含重试期间新加入的去重订阅者，并正确处理 401/402 熔断。
    private func retryIndividuallyOnce(
        batchID: UUID,
        items: [PendingItem],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        isRateLimitRetry: Bool
    ) async {
        guard !items.isEmpty else { return }

        var pendingIndex = 0
        var trippedUnauthorizedMessage: String?
        let providerSlot: TranslationProviderSlot = {
            if case .useSecondary = config.routeDecision(isSensitive: context.isR18) {
                return .secondary
            }
            return .primary
        }()

        await withTaskGroup(of: (PendingItem, SingleRetryOutcome).self) { group in
            var activeCount = 0

            while pendingIndex < items.count {
                if Task.isCancelled || trippedUnauthorizedMessage != nil { break }

                if circuitBreaker.isBroken(for: providerSlot) && !config.usesDemoMock && !config.usesAppleNativeOnly {
                    break
                }

                let now = CFAbsoluteTimeGetCurrent()
                if backoffUntil > now {
                    let waitSec = backoffUntil - now
                    try? await Task.sleep(nanoseconds: UInt64(waitSec * 1_000_000_000))
                    if Task.isCancelled || trippedUnauthorizedMessage != nil { break }
                }

                let maxRetryConcurrency = isRateLimitRetry ? 1 : max(1, effectiveConcurrencyLimit)
                while activeCount >= maxRetryConcurrency {
                    if let (doneItem, outcome) = await group.next() {
                        activeCount -= 1
                        if let msg = await handleSingleRetryOutcome(
                            doneItem: doneItem,
                            outcome: outcome,
                            batchID: batchID,
                            targetLanguage: targetLanguage,
                            context: context,
                            config: config
                        ) {
                            trippedUnauthorizedMessage = msg
                            group.cancelAll()
                            break
                        }
                    } else {
                        break
                    }
                }
                if Task.isCancelled || trippedUnauthorizedMessage != nil { break }
                if circuitBreaker.isBroken(for: providerSlot) && !config.usesDemoMock && !config.usesAppleNativeOnly { break }

                let item = items[pendingIndex]
                pendingIndex += 1

                // Skip items whose subscribers all left during backoff/retry.
                guard !activeSubscribers(batchID: batchID, cacheKey: item.cacheKey).isEmpty else {
                    continue
                }

                activeCount += 1
                let backendRef = self.backend
                group.addTask {
                    if Task.isCancelled { return (item, .cancelled) }
                    do {
                        let res = try await backendRef.translateBatch(
                            items: [(id: 0, text: item.protected.masked)],
                            targetLanguage: targetLanguage,
                            context: context,
                            config: config,
                            onPartialItem: nil
                        )
                        return (item, .success(res))
                    } catch is CancellationError {
                        return (item, .cancelled)
                    } catch TranslationClientError.unauthorized(_, let msg) {
                        return (item, .unauthorized(msg))
                    } catch TranslationClientError.rateLimited(let retryAfter) {
                        return (item, .rateLimited(retryAfter))
                    } catch TranslationClientError.contentFiltered {
                        return (item, .contentFiltered)
                    } catch {
                        return (item, .failed)
                    }
                }
            }

            while let (doneItem, outcome) = await group.next() {
                activeCount -= 1
                if trippedUnauthorizedMessage != nil {
                    if case .cancelled = outcome {
                        let subs = activeSubscribers(batchID: batchID, cacheKey: doneItem.cacheKey)
                        if !subs.isEmpty {
                            await resolveCircuitBrokenItems(
                                batchID: batchID,
                                entries: [(doneItem, subs, targetLanguage, config, true)]
                            )
                        }
                    } else {
                        _ = await handleSingleRetryOutcome(
                            doneItem: doneItem,
                            outcome: outcome,
                            batchID: batchID,
                            targetLanguage: targetLanguage,
                            context: context,
                            config: config
                        )
                    }
                } else {
                    if let msg = await handleSingleRetryOutcome(
                        doneItem: doneItem,
                        outcome: outcome,
                        batchID: batchID,
                        targetLanguage: targetLanguage,
                        context: context,
                        config: config
                    ) {
                        trippedUnauthorizedMessage = msg
                        group.cancelAll()
                    }
                }
            }
        }

        // Resolve any unlaunched items left over when circuit breaker tripped mid-retry.
        if pendingIndex < items.count && !Task.isCancelled {
            let remaining = Array(items[pendingIndex...])
            let entries = remaining.compactMap { item -> (PendingItem, [Subscriber], AppLanguagePolicy, TranslationConfigSnapshot, Bool)? in
                let subs = activeSubscribers(batchID: batchID, cacheKey: item.cacheKey)
                guard !subs.isEmpty else { return nil }
                return (item, subs, targetLanguage, config, true)
            }
            if !entries.isEmpty {
                await resolveCircuitBrokenItems(batchID: batchID, entries: entries)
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

    // MARK: - Shared External AI Slot (Used by AIContentFilterEngine)

    /// Acquires one concurrency slot inside the shared `effectiveConcurrencyLimit` window,
    /// obeying AIMD backoff and provider-scoped circuit breaker state.
    public func acquireExternalAISlot(maxConcurrency: Int, isSecondary: Bool = false) async throws {
        if !hasSyncedInitialConcurrency {
            hasSyncedInitialConcurrency = true
            let clamped = min(max(maxConcurrency, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            configuredMaxConcurrency = clamped
            effectiveConcurrencyLimit = clamped
        }
        let slot: TranslationProviderSlot = isSecondary ? .secondary : .primary
        if circuitBreaker.isBroken(for: slot) {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "Circuit breaker open")
        }
        try Task.checkCancellation()

        let now = CFAbsoluteTimeGetCurrent()
        if backoffUntil <= now && (inFlight.count + externalActiveSlots) < max(1, effectiveConcurrencyLimit) {
            externalActiveSlots += 1
            return
        }

        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                externalSlotWaiters.append((id: waiterID, slot: slot, continuation: continuation))
                if backoffUntil > CFAbsoluteTimeGetCurrent() {
                    scheduleBackoffWake(delay: backoffUntil - CFAbsoluteTimeGetCurrent())
                }
            }
        } onCancel: {
            Task { await self.cancelExternalSlotWaiter(id: waiterID) }
        }
    }

    private func cancelExternalSlotWaiter(id: UUID) {
        if let idx = externalSlotWaiters.firstIndex(where: { $0.id == id }) {
            let waiter = externalSlotWaiters.remove(at: idx)
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    public func releaseExternalAISlot() {
        externalActiveSlots = max(0, externalActiveSlots - 1)
        pumpQueue()
    }

    public func recordExternalAISuccess(usage: TranslationUsageMetrics) {
        onUsageRecorded(usage)
        recordAIMDSuccess()
    }

    private func drainExternalSlotWaitersForCircuitBreak(message: String, for slot: TranslationProviderSlot) {
        guard !externalSlotWaiters.isEmpty else { return }
        var drained: [(id: UUID, slot: TranslationProviderSlot, continuation: CheckedContinuation<Void, Error>)] = []
        var kept: [(id: UUID, slot: TranslationProviderSlot, continuation: CheckedContinuation<Void, Error>)] = []
        for waiter in externalSlotWaiters {
            if waiter.slot == slot {
                drained.append(waiter)
            } else {
                kept.append(waiter)
            }
        }
        externalSlotWaiters = kept
        guard !drained.isEmpty else { return }
        let err = TranslationClientError.unauthorized(statusCode: 401, message: message)
        for waiter in drained {
            waiter.continuation.resume(throwing: err)
        }
    }

    public func recordExternalAIError(_ error: Error, isSecondary: Bool = false) {
        if case TranslationClientError.rateLimited(let retryAfter) = error {
            recordAIMDThrottle(retryAfter: retryAfter)
        } else if case TranslationClientError.unauthorized(let status, let msg) = error,
                  status == 401 || status == 402 {
            let slot: TranslationProviderSlot = isSecondary ? .secondary : .primary
            let shouldNotify = circuitBreaker.trip(message: msg, for: slot)
            drainExternalSlotWaitersForCircuitBreak(message: msg, for: slot)

            let slotOfBatch: (QueuedBatch) -> TranslationProviderSlot = { batch in
                if case .useSecondary = batch.config.routeDecision(isSensitive: batch.context.isR18) {
                    return .secondary
                }
                return .primary
            }

            // Drain only queued & staged translation batches belonging to the tripped provider slot.
            var drainedReady: [QueuedBatch] = []
            var keptReady: [QueuedBatch] = []
            for batch in readyQueue {
                if slotOfBatch(batch) == slot {
                    drainedReady.append(batch)
                } else {
                    keptReady.append(batch)
                }
            }
            readyQueue = keptReady

            var drainedStaging: [QueuedBatch] = []
            for (key, batch) in stagingByKey where slotOfBatch(batch) == slot {
                stagingFlushTasks[key]?.cancel()
                stagingFlushTasks.removeValue(forKey: key)
                drainedStaging.append(batch)
                stagingByKey.removeValue(forKey: key)
            }

            if shouldNotify && slot == .primary {
                onCircuitBroken(msg)
            }

            var affected: [(item: PendingItem, subs: [Subscriber], targetLanguage: AppLanguagePolicy, config: TranslationConfigSnapshot, trackInFlight: Bool)] = []
            for batch in drainedReady + drainedStaging {
                for item in batch.items where !item.subscribers.isEmpty {
                    affected.append((item, item.subscribers, batch.key.targetLanguage, batch.config, false))
                }
            }
            if !affected.isEmpty {
                let syntheticID = UUID()
                Task { [weak self] in
                    await self?.resolveCircuitBrokenItems(batchID: syntheticID, entries: affected)
                }
            }
        }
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
