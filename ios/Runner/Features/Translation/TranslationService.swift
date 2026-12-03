#if canImport(Flutter)
import Flutter
#endif
import Foundation
import UIKit

/// Main-actor facade consumed by all native iOS/iPadOS Swift screens and cells,
/// and bridged to remaining Flutter cards (QuickView / Search Results) over `pixez/translation`.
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
    #if canImport(Flutter)
    private var bridgeChannel: FlutterMethodChannel?
    private var bridgeHandles: [String: TranslationHandle] = [:]
    #endif

    init(
        settings: TranslationSettingsStore = .shared,
        usage: TranslationUsageTracker = .shared,
        scheduler: TranslationScheduler = .shared,
        cache: TranslationCacheStore = .shared,
        client: OpenAICompatibleClient = .shared
    ) {
        self.settings = settings
        self.usage = usage
        self.scheduler = scheduler
        self.cache = cache
        self.client = client

        Task {
            await scheduler.setCallbacks(
                onUsageRecorded: { metrics in
                    Task { @MainActor in
                        usage.recordAPIUsage(
                            prompt: metrics.promptTokens,
                            cacheHit: metrics.promptCacheHitTokens,
                            completion: metrics.completionTokens
                        )
                    }
                },
                onLocalCacheHit: {
                    Task { @MainActor in
                        usage.recordLocalCacheHit()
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
            object: settings,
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

        let subscriberID = UUID()
        let handle = TranslationHandle()

        let task = Task { [weak self, weak handle] in
            guard let self else { return }

            // Fast path: check cache BEFORE waiting for debounce so cached items render at 0ms!
            let key = TranslationCacheStore.cacheKey(
                text: trimmed,
                targetLanguage: config.targetLanguage,
                contextFingerprint: context.fingerprint
            )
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

            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: UInt64(debounceMs) * 1_000_000)
                guard !(handle?.isCancelled ?? true), !Task.isCancelled else { return }
            }

            await self.scheduler.enqueue(
                text: trimmed,
                priority: priority,
                context: context,
                config: config,
                subscriberID: subscriberID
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

    func cancelAll() {
        Task {
            await scheduler.cancelAll()
        }
    }

    func clearCache() async {
        await cache.clearAll()
        NotificationCenter.default.post(name: .pixapTranslationCacheDidClear, object: self)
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
        let friendly = "AI 翻译暂停：API Key 无效或余额不足，请在设置中检查"
        settings.circuitBrokenMessage = message.isEmpty ? friendly : message
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        NativeHUD.show(friendly, kind: "warning", actions: [], in: window) { _ in }
    }

    #if canImport(Flutter)
    func bindBridge(_ messenger: FlutterBinaryMessenger) {
        let ch = FlutterMethodChannel(name: "pixez/translation", binaryMessenger: messenger)
        bridgeChannel = ch
        ch.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "status":
                self.settings.syncExternalDefaultsIfNeeded()
                let snap = self.settings.snapshot
                result([
                    "available": snap.isFeatureAvailable,
                    "enabled": snap.canTranslate,
                ])

            case "translate":
                guard let args = call.arguments as? [String: Any],
                      let text = args["text"] as? String else {
                    result(nil)
                    return
                }
                let token = (args["token"] as? String) ?? UUID().uuidString
                let isR18 = (args["isR18"] as? Bool) ?? false
                let tags = (args["tags"] as? [String]) ?? []
                let debounceMs = (args["debounceMs"] as? Int) ?? 180
                let priorityRaw = (args["priority"] as? Int) ?? TranslationPriority.normal.rawValue
                let priority = TranslationPriority(rawValue: priorityRaw) ?? .normal

                self.bridgeHandles[token]?.cancel()
                var responded = false
                let finish: (Any?) -> Void = { value in
                    guard !responded else { return }
                    responded = true
                    self.bridgeHandles.removeValue(forKey: token)
                    result(value)
                }

                let handle = self.translate(
                    text: text,
                    priority: priority,
                    context: TranslationContext(artworkTitle: nil, knownTags: tags, isR18: isR18),
                    debounceMs: debounceMs
                ) { outcome in
                    switch outcome {
                    case .translated(let out, let fromCache):
                        finish(["text": out, "fromCache": fromCache])
                    case .skipped, .fallbackOriginal:
                        finish(nil)
                    }
                }
                if !responded {
                    self.bridgeHandles[token] = handle
                }

            case "cancel":
                if let token = call.arguments as? String {
                    self.bridgeHandles[token]?.cancel()
                    self.bridgeHandles.removeValue(forKey: token)
                }
                result(nil)

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
    #endif

    private func handleSettingsChanged() {
        let snap = settings.snapshot
        #if canImport(Flutter)
        bridgeChannel?.invokeMethod("stateChanged", arguments: [
            "available": snap.isFeatureAvailable,
            "enabled": snap.canTranslate,
        ])
        #endif
        if !snap.isFeatureAvailable || !snap.isEnabled {
            #if canImport(Flutter)
            bridgeHandles.values.forEach { $0.cancel() }
            bridgeHandles.removeAll()
            #endif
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
