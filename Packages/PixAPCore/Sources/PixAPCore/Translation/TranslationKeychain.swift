import Combine
import Foundation
import Security
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Stores the user's BYOK DeepSeek / OpenAI-compatible API key securely in the Keychain.
/// Never logs or persists the secret into `UserDefaults`.
public enum TranslationKeychain {
    private static let service = "com.duke486.pixap.ai_translation"
    private static let legacyService = "com.duke486.pixez.ai_translation"
    private static let account = "deepseek_api_key"

    @discardableResult
    public static func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteAPIKey()
        }
        // 用户决策：API 密钥写入优先执行 SecItemUpdate 原子更新，仅在 errSecItemNotFound 时回退 SecItemAdd，避免先删后写失败造成旧密钥丢失。
        let ok = PixAPKeychainSupport.writeData(
            Data(trimmed.utf8),
            service: service,
            account: account
        )
        if ok {
            deleteFromService(legacyService)
        }
        return ok
    }

    public enum ReadOutcome {
        case value(String)
        case notFound
        case failure(OSStatus)
    }

    public static func loadAPIKeyOutcome() -> ReadOutcome {
        switch readAPIKeyOutcome(fromService: service) {
        case .value(let current) where !current.isEmpty:
            return .value(current)
        case .failure(let status):
            return .failure(status)
        case .value, .notFound:
            break
        }
        // One-time transparent migration from legacy Keychain service name so existing users never lose their API key.
        switch readAPIKeyOutcome(fromService: legacyService) {
        case .value(let legacy) where !legacy.isEmpty:
            _ = save(apiKey: legacy)
            return .value(legacy)
        case .failure(let status):
            return .failure(status)
        case .value, .notFound:
            return .notFound
        }
    }

    public static func loadAPIKey() -> String {
        if case .value(let key) = loadAPIKeyOutcome() { return key }
        return ""
    }

    private static func readAPIKeyOutcome(fromService targetService: String) -> ReadOutcome {
        switch PixAPKeychainSupport.readDataOutcome(service: targetService, account: account) {
        case .notFound:
            return .notFound
        case .failure(let status):
            return .failure(OSStatus(status))
        case .data(let data):
            guard let key = String(data: data, encoding: .utf8) else { return .notFound }
            return .value(key)
        }
    }

    @discardableResult
    private static func deleteFromService(_ targetService: String) -> Bool {
        PixAPKeychainSupport.deleteData(service: targetService, account: account)
    }

    @discardableResult
    public static func deleteAPIKey() -> Bool {
        let okNew = deleteFromService(service)
        let okLegacy = deleteFromService(legacyService)
        return okNew && okLegacy
    }

    public static var hasAPIKey: Bool {
        !loadAPIKey().isEmpty
    }
}

/// Lightweight local usage telemetry accumulated from API responses (`usage` object) & local cache hits.
/// Uses memory accumulation + 3s throttled persistence into a dedicated `UserDefaults` suite so
/// L1 cache hits never trigger synchronous `UserDefaults.standard` write storms or observer loops.
// 用户决策：翻译用量统计采用独立 UserDefaults suite + 内存累加 + 3 秒节流/退后台批量落盘，杜绝 L1 命中触发主线程通知风暴。
@MainActor
public final class TranslationUsageTracker: ObservableObject {
    public static let shared = TranslationUsageTracker()

    private static let dedicatedSuiteName = "com.duke486.pixap.ai_translation_usage"
    private static let legacySuiteName = "com.duke486.pixez.ai_translation_usage"
    private static let persistThrottleNs: UInt64 = 3_000_000_000

    private enum Keys {
        static let promptTokens = "pixap.ai_tr.usage.prompt_tokens"
        static let cacheHitTokens = "pixap.ai_tr.usage.cache_hit_tokens"
        static let completionTokens = "pixap.ai_tr.usage.completion_tokens"
        static let apiRequests = "pixap.ai_tr.usage.api_requests"
        static let localCacheHits = "pixap.ai_tr.usage.local_cache_hits"
        static let migratedFromStandard = "pixap.ai_tr.usage.migrated_suite_v1"
        static let migratedFromLegacySuite = "pixap.ai_tr.usage.migrated_suite_v2"
    }

    private let defaults: UserDefaults
    private var isDirty = false
    private nonisolated(unsafe) var persistTask: Task<Void, Never>?
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    @Published public private(set) var promptTokens: Int
    @Published public private(set) var promptCacheHitTokens: Int
    @Published public private(set) var completionTokens: Int
    @Published public private(set) var apiRequests: Int
    @Published public private(set) var localCacheHits: Int

    public init(defaults: UserDefaults? = nil) {
        let resolvedDefaults = defaults
            ?? UserDefaults(suiteName: Self.dedicatedSuiteName)
            ?? .standard
        self.defaults = resolvedDefaults

        // One-time migration from legacy usage suite or `UserDefaults.standard` into the dedicated usage suite.
        if resolvedDefaults !== UserDefaults.standard,
           !resolvedDefaults.bool(forKey: Keys.migratedFromLegacySuite) {
            let sources: [UserDefaults] = [
                UserDefaults(suiteName: Self.legacySuiteName),
                UserDefaults.standard,
            ].compactMap { $0 }
            for source in sources {
                let legacyPrompt = source.integer(forKey: Keys.promptTokens)
                let legacyCacheHit = source.integer(forKey: Keys.cacheHitTokens)
                let legacyCompletion = source.integer(forKey: Keys.completionTokens)
                let legacyRequests = source.integer(forKey: Keys.apiRequests)
                let legacyLocalHits = source.integer(forKey: Keys.localCacheHits)
                if legacyPrompt > 0 || legacyCacheHit > 0 || legacyCompletion > 0 || legacyRequests > 0 || legacyLocalHits > 0 {
                    resolvedDefaults.set(legacyPrompt, forKey: Keys.promptTokens)
                    resolvedDefaults.set(legacyCacheHit, forKey: Keys.cacheHitTokens)
                    resolvedDefaults.set(legacyCompletion, forKey: Keys.completionTokens)
                    resolvedDefaults.set(legacyRequests, forKey: Keys.apiRequests)
                    resolvedDefaults.set(legacyLocalHits, forKey: Keys.localCacheHits)
                    break
                }
            }
            resolvedDefaults.set(true, forKey: Keys.migratedFromStandard)
            resolvedDefaults.set(true, forKey: Keys.migratedFromLegacySuite)
        }

        self.promptTokens = resolvedDefaults.integer(forKey: Keys.promptTokens)
        self.promptCacheHitTokens = resolvedDefaults.integer(forKey: Keys.cacheHitTokens)
        self.completionTokens = resolvedDefaults.integer(forKey: Keys.completionTokens)
        self.apiRequests = resolvedDefaults.integer(forKey: Keys.apiRequests)
        self.localCacheHits = resolvedDefaults.integer(forKey: Keys.localCacheHits)

        let center = NotificationCenter.default
        #if canImport(UIKit)
        let bgNotificationName = UIApplication.didEnterBackgroundNotification
        let terminateNotificationName = UIApplication.willTerminateNotification
        #elseif canImport(AppKit)
        let bgNotificationName = NSApplication.willResignActiveNotification
        let terminateNotificationName = NSApplication.willTerminateNotification
        #endif
        #if canImport(UIKit) || canImport(AppKit)
        let bgObserver = center.addObserver(
            forName: bgNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        let terminateObserver = center.addObserver(
            forName: terminateNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        self.lifecycleObservers = [bgObserver, terminateObserver]
        #endif
    }

    deinit {
        persistTask?.cancel()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var totalTokens: Int {
        promptTokens + completionTokens
    }

    public var prefixCacheHitRatePercent: Int {
        guard promptTokens > 0 else { return 0 }
        return min(100, Int((Double(promptCacheHitTokens) / Double(promptTokens) * 100.0).rounded()))
    }

    public func recordAPIUsage(prompt: Int, cacheHit: Int, completion: Int) {
        guard !AppSettingsStore.isDemoModeEnabled() else { return }
        promptTokens += max(0, prompt)
        promptCacheHitTokens += max(0, cacheHit)
        completionTokens += max(0, completion)
        apiRequests += 1
        markDirtyAndSchedulePersist()
    }

    public func recordLocalCacheHit(count: Int = 1) {
        guard !AppSettingsStore.isDemoModeEnabled() else { return }
        localCacheHits += max(1, count)
        markDirtyAndSchedulePersist()
    }

    public func reset() {
        promptTokens = 0
        promptCacheHitTokens = 0
        completionTokens = 0
        apiRequests = 0
        localCacheHits = 0
        isDirty = true
        flushNow()
    }

    public func flushNow() {
        persistTask?.cancel()
        persistTask = nil
        guard isDirty else { return }
        isDirty = false
        persist()
    }

    private func markDirtyAndSchedulePersist() {
        isDirty = true
        guard persistTask == nil else { return }
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.persistThrottleNs)
            guard !Task.isCancelled else { return }
            self?.flushNow()
        }
    }

    private func persist() {
        defaults.set(promptTokens, forKey: Keys.promptTokens)
        defaults.set(promptCacheHitTokens, forKey: Keys.cacheHitTokens)
        defaults.set(completionTokens, forKey: Keys.completionTokens)
        defaults.set(apiRequests, forKey: Keys.apiRequests)
        defaults.set(localCacheHits, forKey: Keys.localCacheHits)
    }
}

/// Reactive settings & language policy store observed by SwiftUI (`MoreRootView`) and native controllers.
/// Tracks lifecycle of a system offline translation language pack download across page navigation.
// 用户决策：系统离线语言包下载状态由单例持久跟踪，离开再返回翻译设置页不重置 UI，并支持超时降级提示与后台轮询刷新。
public enum ApplePackDownloadState: Equatable, Sendable {
    case idle
    case requestingSheet
    case downloadingInBackground(startedAt: Date)

    public var isActive: Bool {
        switch self {
        case .idle: return false
        case .requestingSheet, .downloadingInBackground: return true
        }
    }

    public var isBackgroundDownloading: Bool {
        if case .downloadingInBackground = self { return true }
        return false
    }
}

/// Listens to `.pixapSettingsDidChange` and `.pixapDemoModeRestartRequested` so both
/// OOBE and Settings language/demo mode changes immediately update availability.
@MainActor
public final class TranslationSettingsStore: ObservableObject {
    public static let shared = TranslationSettingsStore(publishesToBridge: true)

    private enum Keys {
        nonisolated static let enabled = "enabled"
        nonisolated static let translateComments = "translate_comments"
        nonisolated static let translateImages = "translate_images"
        nonisolated static let autoTranslateImagesOnSwipe = "auto_translate_images_on_swipe"
        nonisolated static let imagePrefetchPages = "image_prefetch_pages"
        nonisolated static let novelAdvanced = "novel_advanced"
        nonisolated static let novelMemoryRetentionDays = "novel_memory_retention_days"
        nonisolated static let baseURL = "base_url"
        nonisolated static let model = "model"
        nonisolated static let maxConcurrency = "max_concurrency"
        nonisolated static let appleNativeFallback = "apple_native_fallback"
        nonisolated static let visionSupportCache = "vision_support_cache"
    }

    private nonisolated static func storageKey(_ suffix: String, demoMode: Bool) -> String {
        demoMode ? "pixap.demo.ai_tr.\(suffix)" : "pixap.ai_tr.\(suffix)"
    }

    public nonisolated static let defaultNovelMemoryRetentionDays = 14
    public nonisolated static let maxImagePrefetchPages = 5

    private let defaults: UserDefaults
    let publishesToBridge: Bool
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    /// Suppresses re-entrant `UserDefaults.didChangeNotification` handling during own writes.
    private var isWritingOwnDefaults = false
    /// Suppresses `didSet` persistence & broadcasts while reloading properties across Live <-> DemoMode switches.
    private var isSuppressingPropertyPersistence = false
    /// In-memory mirror of the live Keychain API key (or ephemeral DemoMode key) so `snapshot`
    /// never triggers synchronous Keychain IPC (`SecItemCopyMatching`) on the MainActor hot path.
    private var liveCachedAPIKey: String
    private var demoCachedAPIKey: String = ""
    private var cachedAPIKey: String {
        get { isDemoMode ? demoCachedAPIKey : liveCachedAPIKey }
        set {
            if isDemoMode {
                demoCachedAPIKey = newValue
            } else {
                liveCachedAPIKey = newValue
            }
        }
    }

    private func writeDefault(_ value: Any?, forKey suffix: String) {
        guard !isSuppressingPropertyPersistence else { return }
        isWritingOwnDefaults = true
        defer { isWritingOwnDefaults = false }
        defaults.set(value, forKey: Self.storageKey(suffix, demoMode: isDemoMode))
    }

    private func hasStoredDefault(forKey suffix: String) -> Bool {
        defaults.object(forKey: Self.storageKey(suffix, demoMode: isDemoMode)) != nil
    }

    @Published public var isEnabled: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != isEnabled else { return }
            writeDefault(isEnabled, forKey: Keys.enabled)
            broadcastStateChange()
        }
    }

    @Published public var translateComments: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != translateComments else { return }
            writeDefault(translateComments, forKey: Keys.translateComments)
            broadcastStateChange()
        }
    }

    // 用户决策：图片翻译为实验性功能，默认关闭；未开启时不展示大图查看器中的图片翻译按钮。
    @Published public var translateImages: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != translateImages else { return }
            writeDefault(translateImages, forKey: Keys.translateImages)
            broadcastStateChange()
        }
    }

    // 用户决策：开启「翻译图片」后在其内部无分割线内联「自动图片翻译」开关与「预先翻译页数」（无 / 1~5）下拉选项，无图标；
    // 「预先翻译页数」依赖「自动图片翻译」开启（关闭时置灰禁用且不生效）。
    @Published public var autoTranslateImagesOnSwipe: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != autoTranslateImagesOnSwipe else { return }
            writeDefault(autoTranslateImagesOnSwipe, forKey: Keys.autoTranslateImagesOnSwipe)
            broadcastStateChange()
        }
    }

    /// Number of upcoming pages to pre-translate in the background (`0` = none, `1...5` = 1–5 pages).
    /// Only active when both `translateImages` and `autoTranslateImagesOnSwipe` are enabled.
    @Published public var imagePrefetchPages: Int {
        didSet {
            let clamped = min(max(imagePrefetchPages, 0), Self.maxImagePrefetchPages)
            if imagePrefetchPages != clamped {
                imagePrefetchPages = clamped
                return
            }
            guard !isSuppressingPropertyPersistence, oldValue != clamped else { return }
            writeDefault(clamped, forKey: Keys.imagePrefetchPages)
            broadcastStateChange()
        }
    }

    @Published public var novelAdvancedTranslationEnabled: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != novelAdvancedTranslationEnabled else { return }
            writeDefault(novelAdvancedTranslationEnabled, forKey: Keys.novelAdvanced)
            broadcastStateChange()
        }
    }

    /// Sliding retention period in days for per-novel Story Bible cache (`0` = never expire).
    @Published public var novelMemoryRetentionDays: Int {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != novelMemoryRetentionDays else { return }
            writeDefault(novelMemoryRetentionDays, forKey: Keys.novelMemoryRetentionDays)
            broadcastStateChange()
        }
    }

    @Published public var baseURL: String {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != baseURL else { return }
            writeDefault(baseURL, forKey: Keys.baseURL)
            refreshCachedVisionSupportStatus()
            broadcastStateChangeClearingNegativeCache()
        }
    }

    @Published public var model: String {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != model else { return }
            writeDefault(model, forKey: Keys.model)
            refreshCachedVisionSupportStatus()
            broadcastStateChangeClearingNegativeCache()
        }
    }

    @Published public var maxConcurrency: Int {
        didSet {
            let clamped = min(max(maxConcurrency, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            if maxConcurrency != clamped {
                maxConcurrency = clamped
                return
            }
            guard !isSuppressingPropertyPersistence, oldValue != clamped else { return }
            writeDefault(clamped, forKey: Keys.maxConcurrency)
            broadcastStateChange()
        }
    }

    // 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。
    @Published public var appleNativeFallbackEnabled: Bool {
        didSet {
            guard !isSuppressingPropertyPersistence, oldValue != appleNativeFallbackEnabled else { return }
            writeDefault(appleNativeFallbackEnabled, forKey: Keys.appleNativeFallback)
            broadcastStateChangeClearingNegativeCache()
        }
    }

    @Published public private(set) var currentLanguage: AppLanguagePolicy
    @Published public private(set) var isDemoMode: Bool
    @Published public private(set) var hasAPIKey: Bool
    @Published public private(set) var hasInstalledAppleOfflinePack: Bool = false
    @Published public private(set) var applePairStatuses: [String: AppleLanguagePackStatus] = [:]
    @Published public private(set) var applePackDownloadStates: [String: ApplePackDownloadState] = [:]
    @Published public private(set) var applePackFeedbackMessage: String?
    @Published public private(set) var applePackFeedbackIsError: Bool = false
    @Published public private(set) var visionSupportStatus: VisionSupportStatus = .unknown
    @Published public private(set) var debugPretendUnknownDSVisionOnce: Bool = false

    private static let backgroundDownloadExpirySeconds: TimeInterval = 15 * 60

    /// Set when a 401/402 error trips the circuit breaker; cleared when the user updates Key or passes test.
    @Published public var circuitBrokenMessage: String?

    public init(defaults: UserDefaults = .standard, publishesToBridge: Bool = false) {
        self.defaults = defaults
        self.publishesToBridge = publishesToBridge
        let demo = AppSettingsStore.isDemoModeEnabled(defaults: defaults)
        let savedLiveKey = TranslationKeychain.loadAPIKey()
        self.liveCachedAPIKey = savedLiveKey
        self.isDemoMode = demo
        let activeKey = demo ? "" : savedLiveKey
        self.hasAPIKey = !activeKey.isEmpty
        self.currentLanguage = AppLanguagePolicy.current(defaults: defaults)

        let k: (String) -> String = { Self.storageKey($0, demoMode: demo) }
        if defaults.object(forKey: k(Keys.enabled)) != nil {
            self.isEnabled = defaults.bool(forKey: k(Keys.enabled))
        } else {
            self.isEnabled = demo || !activeKey.isEmpty
        }

        if defaults.object(forKey: k(Keys.translateComments)) != nil {
            self.translateComments = defaults.bool(forKey: k(Keys.translateComments))
        } else {
            self.translateComments = true
        }

        self.translateImages = defaults.bool(forKey: k(Keys.translateImages))
        self.autoTranslateImagesOnSwipe = defaults.bool(forKey: k(Keys.autoTranslateImagesOnSwipe))
        self.imagePrefetchPages = min(max(defaults.integer(forKey: k(Keys.imagePrefetchPages)), 0), Self.maxImagePrefetchPages)

        self.novelAdvancedTranslationEnabled = defaults.bool(forKey: k(Keys.novelAdvanced))
        if defaults.object(forKey: k(Keys.novelMemoryRetentionDays)) != nil {
            self.novelMemoryRetentionDays = max(0, defaults.integer(forKey: k(Keys.novelMemoryRetentionDays)))
        } else {
            self.novelMemoryRetentionDays = Self.defaultNovelMemoryRetentionDays
        }

        self.baseURL = defaults.string(forKey: k(Keys.baseURL)) ?? TranslationConfigSnapshot.defaultBaseURL
        self.model = defaults.string(forKey: k(Keys.model)) ?? TranslationConfigSnapshot.defaultModel

        let savedConc = defaults.integer(forKey: k(Keys.maxConcurrency))
        self.maxConcurrency = savedConc > 0
            ? min(max(savedConc, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            : TranslationConfigSnapshot.defaultMaxConcurrency

        if defaults.object(forKey: k(Keys.appleNativeFallback)) != nil {
            self.appleNativeFallbackEnabled = defaults.bool(forKey: k(Keys.appleNativeFallback))
        } else {
            self.appleNativeFallbackEnabled = true
        }

        self.visionSupportStatus = Self.loadVisionSupportStatus(
            defaults: defaults,
            demoMode: demo,
            baseURL: self.baseURL,
            model: self.model
        )

        let center = NotificationCenter.default
        let settingsObserver = center.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncExternalDefaultsIfNeeded()
            }
        }
        let demoObserver = center.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncExternalDefaultsIfNeeded()
            }
        }
        // Only observe `UserDefaults.didChangeNotification` when using a custom/injected non-standard defaults
        // (standard language & DemoMode changes already fire `.pixapSettingsDidChange` / `.pixapDemoModeRestartRequested`),
        // avoiding main-thread notification storms from unrelated `UserDefaults.standard` writes.
        var registeredObservers: [NSObjectProtocol] = [settingsObserver, demoObserver]
        if defaults !== UserDefaults.standard {
            let defaultsObserver = center.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: defaults,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isWritingOwnDefaults else { return }
                    self.syncExternalDefaultsIfNeeded()
                }
            }
            registeredObservers.append(defaultsObserver)
        }
        self.observers = registeredObservers
        _ = self.snapshot

        Task { @MainActor [weak self] in
            await self?.refreshAppleOfflineAvailability()
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var isFeatureAvailable: Bool {
        !currentLanguage.isJapanese
    }

    public var snapshot: TranslationConfigSnapshot {
        let snap = TranslationConfigSnapshot(
            isEnabled: isEnabled,
            translateComments: translateComments,
            translateImages: translateImages,
            autoTranslateImagesOnSwipe: autoTranslateImagesOnSwipe,
            imagePrefetchPages: imagePrefetchPages,
            novelAdvancedTranslationEnabled: novelAdvancedTranslationEnabled,
            novelMemoryRetentionDays: novelMemoryRetentionDays,
            baseURL: baseURL,
            model: model,
            maxConcurrency: maxConcurrency,
            targetLanguage: currentLanguage,
            apiKey: cachedAPIKey,
            isDemoMode: isDemoMode,
            appleNativeFallbackEnabled: appleNativeFallbackEnabled,
            hasInstalledAppleOfflinePack: hasInstalledAppleOfflinePack,
            allowSensitiveAI: allowSensitiveAI,
            routeSensitiveToSecondary: routeSensitiveToSecondary,
            secondaryBaseURL: secondaryBaseURL,
            secondaryModel: secondaryModel,
            secondaryAPIKey: loadSecondaryAPIKey()
        )
        if publishesToBridge {
            TranslationSnapshotBridge.update(snap)
        }
        return snap
    }

    public func applePackDownloadState(for pairID: String) -> ApplePackDownloadState {
        applePackDownloadStates[pairID] ?? .idle
    }

    public var isRequestingAnyApplePackSheet: Bool {
        applePackDownloadStates.values.contains { $0 == .requestingSheet }
    }

    public var hasBackgroundDownloadingApplePacks: Bool {
        applePackDownloadStates.values.contains(where: \.isBackgroundDownloading)
    }

    public func beginApplePackRequest(pairID: String, feedbackMessage: String? = nil) {
        applePackDownloadStates[pairID] = .requestingSheet
        applePackFeedbackMessage = feedbackMessage
        applePackFeedbackIsError = false
    }

    public func markApplePackDownloadingInBackground(pairID: String, feedbackMessage: String?) {
        if case .downloadingInBackground = applePackDownloadStates[pairID] {
            if let feedbackMessage {
                applePackFeedbackMessage = feedbackMessage
                applePackFeedbackIsError = false
            }
            return
        }
        applePackDownloadStates[pairID] = .downloadingInBackground(startedAt: Date())
        if let feedbackMessage {
            applePackFeedbackMessage = feedbackMessage
            applePackFeedbackIsError = false
        }
    }

    public func finishApplePackRequest(
        pairID: String,
        installed: Bool,
        feedbackMessage: String?,
        isError: Bool
    ) {
        applePackDownloadStates.removeValue(forKey: pairID)
        applePackFeedbackMessage = feedbackMessage
        applePackFeedbackIsError = isError
        if installed {
            applePairStatuses[pairID] = .installed
            hasInstalledAppleOfflinePack = true
        }
    }

    public func clearApplePackDownloadState(pairID: String) {
        applePackDownloadStates.removeValue(forKey: pairID)
    }

    public func refreshAppleOfflineAvailability() async {
        let targetLang = currentLanguage
        var statuses = await AppleNativeTranslationEngine.shared.checkStatuses(for: targetLang)
        if isDemoMode && !statuses.values.contains(.installed) {
            let pairs = AppleTranslationPair.keyPairs(for: targetLang)
            var demoStatuses: [String: AppleLanguagePackStatus] = [:]
            for (idx, pair) in pairs.enumerated() {
                demoStatuses[pair.id] = idx < 2 ? .installed : .supported
            }
            statuses = demoStatuses
        }
        let anyInstalled = statuses.values.contains(.installed)
        let changed = (statuses != applePairStatuses) || (anyInstalled != hasInstalledAppleOfflinePack)
        applePairStatuses = statuses
        hasInstalledAppleOfflinePack = anyInstalled

        let now = Date()
        var newlyInstalledCount = 0
        for (pairID, dlState) in applePackDownloadStates {
            if statuses[pairID] == .installed {
                applePackDownloadStates.removeValue(forKey: pairID)
                newlyInstalledCount += 1
            } else if case .downloadingInBackground(let startedAt) = dlState,
                      now.timeIntervalSince(startedAt) > Self.backgroundDownloadExpirySeconds {
                applePackDownloadStates.removeValue(forKey: pairID)
            }
        }
        if newlyInstalledCount > 0 {
            applePackFeedbackIsError = false
            applePackFeedbackMessage = PixAPL10n.text(
                "translation_pack_installed_success",
                language: PixAPRuntime.shared.settings.language,
                fallback: "离线语言包安装完成，可供使用"
            )
        }

        if anyInstalled && appleNativeFallbackEnabled && !isEnabled && !hasStoredDefault(forKey: Keys.enabled) {
            isEnabled = true
        }
        if changed {
            broadcastStateChange()
        } else if publishesToBridge {
            // Keep synchronous bridge current even when only sensitive-routing settings changed via AppSettingsStore.
            _ = self.snapshot
        }
    }

    @discardableResult
    public func updateAPIKey(_ newKey: String) -> Bool {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != cachedAPIKey || circuitBrokenMessage != nil else {
            return true
        }
        if !isDemoMode {
            guard TranslationKeychain.save(apiKey: trimmed) else {
                return false
            }
        }
        cachedAPIKey = trimmed
        hasAPIKey = !trimmed.isEmpty
        if hasAPIKey && !isEnabled && !hasStoredDefault(forKey: Keys.enabled) {
            isEnabled = true
        }
        circuitBrokenMessage = nil
        TranslationCircuitBreaker.shared.reset()
        broadcastStateChangeClearingNegativeCache()
        return true
    }

    private static func visionCacheKey(baseURL: String, model: String) -> String {
        let host = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mdl = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effHost = host.isEmpty ? TranslationConfigSnapshot.defaultBaseURL.lowercased() : host
        let effMdl = mdl.isEmpty ? TranslationConfigSnapshot.defaultModel.lowercased() : mdl
        return "\(effHost)|\(effMdl)"
    }

    private static func loadVisionSupportStatus(
        defaults: UserDefaults,
        demoMode: Bool,
        baseURL: String,
        model: String
    ) -> VisionSupportStatus {
        let dict = defaults.dictionary(forKey: storageKey(Keys.visionSupportCache, demoMode: demoMode)) as? [String: String] ?? [:]
        let key = visionCacheKey(baseURL: baseURL, model: model)
        return dict[key].flatMap(VisionSupportStatus.init(rawValue:)) ?? .unknown
    }

    // 用户决策：DS 官方 deepseek-flash 默认支持图片输入无需探测；其它模型/地址须通过图片支持检测后才允许开启「翻译图片」。
    public var isOfficialDeepSeekFlash: Bool {
        snapshot.isOfficialDeepSeekFlash
    }

    public var effectiveVisionSupportStatus: VisionSupportStatus {
        if isOfficialDeepSeekFlash && debugPretendUnknownDSVisionOnce {
            return .unknown
        }
        if visionSupportStatus != .unknown {
            return visionSupportStatus
        }
        if isDemoMode {
            return .supported
        }
        if isOfficialDeepSeekFlash {
            return .supported
        }
        return .unknown
    }

    /// True when the user enabled 「翻译图片」, but the currently configured provider/model
    /// has not yet passed vision verification. In this dimmed state image translation acts as OFF
    /// at runtime and automatically lights back up once the provider test succeeds.
    // 用户决策：切换 AI 服务商期间「翻译图片」保持原开关态但呈灰态（等同关闭），待新服务商测试通过后自动恢复亮色生效，严禁静默关闭锁定。
    public var isImageTranslationPendingVerification: Bool {
        translateImages && effectiveVisionSupportStatus != .supported
    }

    /// One-shot debug helper: makes the next image-translation toggle / test treat official DS Flash
    /// as unverified so the real vision probe flow can be tested end-to-end.
    public func armDebugPretendUnknownDSVisionOnce() {
        debugPretendUnknownDSVisionOnce = true
        recordVisionSupportStatus(.unknown)
    }

    public func consumeDebugPretendUnknownDSVisionOnce() {
        if debugPretendUnknownDSVisionOnce {
            debugPretendUnknownDSVisionOnce = false
        }
    }

    private func refreshCachedVisionSupportStatus() {
        let next = Self.loadVisionSupportStatus(defaults: defaults, demoMode: isDemoMode, baseURL: baseURL, model: model)
        if visionSupportStatus != next {
            visionSupportStatus = next
        }
    }

    public func recordVisionSupportStatus(_ status: VisionSupportStatus, baseURL targetBaseURL: String? = nil, model targetModel: String? = nil) {
        let b = targetBaseURL ?? baseURL
        let m = targetModel ?? model
        let storageKeyName = Self.storageKey(Keys.visionSupportCache, demoMode: isDemoMode)
        var dict = defaults.dictionary(forKey: storageKeyName) as? [String: String] ?? [:]
        let key = Self.visionCacheKey(baseURL: b, model: m)
        if status == .unknown {
            dict.removeValue(forKey: key)
        } else {
            dict[key] = status.rawValue
        }
        writeDefault(dict, forKey: Keys.visionSupportCache)
        refreshCachedVisionSupportStatus()
    }

    private func reloadModeScopedValuesFromDefaults(demo: Bool) {
        isSuppressingPropertyPersistence = true
        defer { isSuppressingPropertyPersistence = false }

        if !demo {
            switch TranslationKeychain.loadAPIKeyOutcome() {
            case .value(let key):
                liveCachedAPIKey = key
            case .notFound:
                liveCachedAPIKey = ""
            case .failure:
                // Preserve last known live key on transient Keychain failure (e.g. pre-first-unlock).
                break
            }
        }
        let activeKey = demo ? demoCachedAPIKey : liveCachedAPIKey
        hasAPIKey = !activeKey.isEmpty
        let k: (String) -> String = { Self.storageKey($0, demoMode: demo) }

        if defaults.object(forKey: k(Keys.enabled)) != nil {
            isEnabled = defaults.bool(forKey: k(Keys.enabled))
        } else {
            isEnabled = demo || !activeKey.isEmpty || (appleNativeFallbackEnabled && hasInstalledAppleOfflinePack)
        }
        if defaults.object(forKey: k(Keys.translateComments)) != nil {
            translateComments = defaults.bool(forKey: k(Keys.translateComments))
        } else {
            translateComments = true
        }
        translateImages = defaults.bool(forKey: k(Keys.translateImages))
        autoTranslateImagesOnSwipe = defaults.bool(forKey: k(Keys.autoTranslateImagesOnSwipe))
        imagePrefetchPages = min(max(defaults.integer(forKey: k(Keys.imagePrefetchPages)), 0), Self.maxImagePrefetchPages)
        novelAdvancedTranslationEnabled = defaults.bool(forKey: k(Keys.novelAdvanced))
        if defaults.object(forKey: k(Keys.novelMemoryRetentionDays)) != nil {
            novelMemoryRetentionDays = max(0, defaults.integer(forKey: k(Keys.novelMemoryRetentionDays)))
        } else {
            novelMemoryRetentionDays = Self.defaultNovelMemoryRetentionDays
        }
        baseURL = defaults.string(forKey: k(Keys.baseURL)) ?? TranslationConfigSnapshot.defaultBaseURL
        model = defaults.string(forKey: k(Keys.model)) ?? TranslationConfigSnapshot.defaultModel
        let savedConc = defaults.integer(forKey: k(Keys.maxConcurrency))
        maxConcurrency = savedConc > 0
            ? min(max(savedConc, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            : TranslationConfigSnapshot.defaultMaxConcurrency
        if defaults.object(forKey: k(Keys.appleNativeFallback)) != nil {
            appleNativeFallbackEnabled = defaults.bool(forKey: k(Keys.appleNativeFallback))
        } else {
            appleNativeFallbackEnabled = true
        }
        visionSupportStatus = Self.loadVisionSupportStatus(
            defaults: defaults,
            demoMode: demo,
            baseURL: baseURL,
            model: model
        )
    }

    public func syncExternalDefaultsIfNeeded() {
        let latestLang = AppLanguagePolicy.current(defaults: defaults)
        let latestDemo = AppSettingsStore.isDemoModeEnabled(defaults: defaults)
        var changed = false

        var langChanged = false
        if latestLang != currentLanguage {
            currentLanguage = latestLang
            langChanged = true
            changed = true
        }
        if latestDemo != isDemoMode {
            isDemoMode = latestDemo
            TranslationCacheStore.shared.handleModeDidChange()
            SecondaryTranslationKeyVault.shared.clearDemoKey()
            reloadModeScopedValuesFromDefaults(demo: latestDemo)
            circuitBrokenMessage = nil
            changed = true
        } else {
            let before = (
                isEnabled, translateComments, translateImages, autoTranslateImagesOnSwipe,
                imagePrefetchPages, novelAdvancedTranslationEnabled, novelMemoryRetentionDays,
                baseURL, model, maxConcurrency, appleNativeFallbackEnabled
            )
            reloadModeScopedValuesFromDefaults(demo: latestDemo)
            let after = (
                isEnabled, translateComments, translateImages, autoTranslateImagesOnSwipe,
                imagePrefetchPages, novelAdvancedTranslationEnabled, novelMemoryRetentionDays,
                baseURL, model, maxConcurrency, appleNativeFallbackEnabled
            )
            if String(describing: before) != String(describing: after) {
                changed = true
            }
        }
        if langChanged {
            Task { @MainActor [weak self] in
                await self?.refreshAppleOfflineAvailability()
            }
        }
        if changed {
            broadcastStateChange()
        } else if publishesToBridge {
            // Keep synchronous bridge current even when only sensitive-routing settings changed via AppSettingsStore.
            _ = self.snapshot
        }
    }

    /// Exports non-secret AI translation preferences into a full settings backup.
    /// Security invariant: NEVER exports or restores `baseURL` (API endpoint host) so importing a third-party
    /// backup file can never redirect the user's local Keychain API key to an untrusted endpoint.
    public nonisolated static func attachToFullBackupJSON(
        _ payload: Data,
        defaults: UserDefaults = .standard,
        demoMode: Bool
    ) -> Data {
        guard var root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
            return payload
        }
        let k: (String) -> String = { storageKey($0, demoMode: demoMode) }
        var section: [String: Any] = [
            "translateComments": defaults.object(forKey: k(Keys.translateComments)) != nil ? defaults.bool(forKey: k(Keys.translateComments)) : true,
            "translateImages": defaults.bool(forKey: k(Keys.translateImages)),
            "autoTranslateImagesOnSwipe": defaults.bool(forKey: k(Keys.autoTranslateImagesOnSwipe)),
            "imagePrefetchPages": min(max(defaults.integer(forKey: k(Keys.imagePrefetchPages)), 0), maxImagePrefetchPages),
            "novelAdvanced": defaults.bool(forKey: k(Keys.novelAdvanced)),
            "novelMemoryRetentionDays": defaults.object(forKey: k(Keys.novelMemoryRetentionDays)) != nil
                ? max(0, defaults.integer(forKey: k(Keys.novelMemoryRetentionDays)))
                : defaultNovelMemoryRetentionDays,
            "model": defaults.string(forKey: k(Keys.model)) ?? TranslationConfigSnapshot.defaultModel,
            "maxConcurrency": defaults.integer(forKey: k(Keys.maxConcurrency)) > 0
                ? min(max(defaults.integer(forKey: k(Keys.maxConcurrency)), 2), TranslationConfigSnapshot.maxAllowedConcurrency)
                : TranslationConfigSnapshot.defaultMaxConcurrency,
            "appleNativeFallback": defaults.object(forKey: k(Keys.appleNativeFallback)) != nil ? defaults.bool(forKey: k(Keys.appleNativeFallback)) : true,
        ]
        if defaults.object(forKey: k(Keys.enabled)) != nil {
            section["enabled"] = defaults.bool(forKey: k(Keys.enabled))
        }
        root["aiTranslationSettings"] = section
        let opts: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: root, options: opts)) ?? payload
    }

    @discardableResult
    public nonisolated static func restoreFromBackupJSONIfPresent(
        _ payload: Data,
        defaults: UserDefaults = .standard,
        demoMode: Bool
    ) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              let section = root["aiTranslationSettings"] as? [String: Any] else {
            return false
        }
        let k: (String) -> String = { storageKey($0, demoMode: demoMode) }
        // Security invariant: intentionally ignore any `baseURL` field in imported JSON so an imported
        // backup can NEVER redirect an existing or future Keychain API key to an attacker-controlled host.
        if let v = section["enabled"] as? Bool { defaults.set(v, forKey: k(Keys.enabled)) }
        if let v = section["translateComments"] as? Bool { defaults.set(v, forKey: k(Keys.translateComments)) }
        if let v = section["translateImages"] as? Bool { defaults.set(v, forKey: k(Keys.translateImages)) }
        if let v = section["autoTranslateImagesOnSwipe"] as? Bool { defaults.set(v, forKey: k(Keys.autoTranslateImagesOnSwipe)) }
        if let v = section["imagePrefetchPages"] as? Int {
            defaults.set(min(max(v, 0), maxImagePrefetchPages), forKey: k(Keys.imagePrefetchPages))
        }
        if let v = section["novelAdvanced"] as? Bool { defaults.set(v, forKey: k(Keys.novelAdvanced)) }
        if let v = section["novelMemoryRetentionDays"] as? Int {
            defaults.set(max(0, v), forKey: k(Keys.novelMemoryRetentionDays))
        }
        if let v = section["model"] as? String { defaults.set(v, forKey: k(Keys.model)) }
        if let v = section["maxConcurrency"] as? Int {
            defaults.set(min(max(v, 2), TranslationConfigSnapshot.maxAllowedConcurrency), forKey: k(Keys.maxConcurrency))
        }
        if let v = section["appleNativeFallback"] as? Bool { defaults.set(v, forKey: k(Keys.appleNativeFallback)) }
        return true
    }

    private func broadcastStateChange() {
        if publishesToBridge {
            _ = self.snapshot
        }
        NotificationCenter.default.post(name: .pixapTranslationStateDidChange, object: self)
    }

    private func broadcastStateChangeClearingNegativeCache() {
        if publishesToBridge {
            _ = self.snapshot
        }
        Task {
            await TranslationCacheStore.shared.clearNegativeEntries()
            await MainActor.run {
                NotificationCenter.default.post(name: .pixapTranslationStateDidChange, object: self)
            }
        }
    }
}
