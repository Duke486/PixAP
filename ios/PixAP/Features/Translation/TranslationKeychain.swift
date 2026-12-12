import Combine
import Foundation
import PixAPCore
import Security
import UIKit

/// Stores the user's BYOK DeepSeek / OpenAI-compatible API key securely in the iOS Keychain.
/// Never logs or persists the secret into `UserDefaults`.
enum TranslationKeychain {
    private static let service = "com.duke486.pixap.ai_translation"
    private static let legacyService = "com.duke486.pixez.ai_translation"
    private static let account = "deepseek_api_key"

    @discardableResult
    static func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteAPIKey()
        }
        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        // 用户决策：API 密钥写入优先执行 SecItemUpdate 原子更新，仅在 errSecItemNotFound 时回退 SecItemAdd，避免先删后写失败造成旧密钥丢失。
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            deleteFromService(legacyService)
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        if addStatus == errSecSuccess {
            deleteFromService(legacyService)
            return true
        }
        if addStatus == errSecDuplicateItem {
            let ok = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary) == errSecSuccess
            if ok { deleteFromService(legacyService) }
            return ok
        }
        return false
    }

    static func loadAPIKey() -> String {
        if let current = readAPIKey(fromService: service), !current.isEmpty {
            return current
        }
        // One-time transparent migration from legacy Keychain service name so existing users never lose their API key.
        if let legacy = readAPIKey(fromService: legacyService), !legacy.isEmpty {
            _ = save(apiKey: legacy)
            return legacy
        }
        return ""
    }

    private static func readAPIKey(fromService targetService: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: targetService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        return key
    }

    @discardableResult
    private static func deleteFromService(_ targetService: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: targetService,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    @discardableResult
    static func deleteAPIKey() -> Bool {
        let okNew = deleteFromService(service)
        let okLegacy = deleteFromService(legacyService)
        return okNew && okLegacy
    }

    static var hasAPIKey: Bool {
        !loadAPIKey().isEmpty
    }
}

/// Lightweight local usage telemetry accumulated from API responses (`usage` object) & local cache hits.
/// Uses memory accumulation + 3s throttled persistence into a dedicated `UserDefaults` suite so
/// L1 cache hits never trigger synchronous `UserDefaults.standard` write storms or observer loops.
// 用户决策：翻译用量统计采用独立 UserDefaults suite + 内存累加 + 3 秒节流/退后台批量落盘，杜绝 L1 命中触发主线程通知风暴。
@MainActor
final class TranslationUsageTracker: ObservableObject {
    static let shared = TranslationUsageTracker()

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

    @Published private(set) var promptTokens: Int
    @Published private(set) var promptCacheHitTokens: Int
    @Published private(set) var completionTokens: Int
    @Published private(set) var apiRequests: Int
    @Published private(set) var localCacheHits: Int

    init(defaults: UserDefaults? = nil) {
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
        let bgObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        let terminateObserver = center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        self.lifecycleObservers = [bgObserver, terminateObserver]
    }

    deinit {
        persistTask?.cancel()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var totalTokens: Int {
        promptTokens + completionTokens
    }

    var prefixCacheHitRatePercent: Int {
        guard promptTokens > 0 else { return 0 }
        return min(100, Int((Double(promptCacheHitTokens) / Double(promptTokens) * 100.0).rounded()))
    }

    func recordAPIUsage(prompt: Int, cacheHit: Int, completion: Int) {
        promptTokens += max(0, prompt)
        promptCacheHitTokens += max(0, cacheHit)
        completionTokens += max(0, completion)
        apiRequests += 1
        markDirtyAndSchedulePersist()
    }

    func recordLocalCacheHit(count: Int = 1) {
        localCacheHits += max(1, count)
        markDirtyAndSchedulePersist()
    }

    func reset() {
        promptTokens = 0
        promptCacheHitTokens = 0
        completionTokens = 0
        apiRequests = 0
        localCacheHits = 0
        isDirty = true
        flushNow()
    }

    func flushNow() {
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

/// Reactive settings & language policy store observed by SwiftUI (`MoreRootView`) and UIKit controllers.
/// Tracks lifecycle of a system offline translation language pack download across page navigation.
// 用户决策：系统离线语言包下载状态由单例持久跟踪，离开再返回翻译设置页不重置 UI，并支持超时降级提示与后台轮询刷新。
enum ApplePackDownloadState: Equatable, Sendable {
    case idle
    case requestingSheet
    case downloadingInBackground(startedAt: Date)

    var isActive: Bool {
        switch self {
        case .idle: return false
        case .requestingSheet, .downloadingInBackground: return true
        }
    }

    var isBackgroundDownloading: Bool {
        if case .downloadingInBackground = self { return true }
        return false
    }
}

/// Listens to `.pixapSettingsDidChange` and `.pixapDemoModeRestartRequested` via `PixAPCore` so both
/// OOBE and Settings language/demo mode changes immediately update availability.
@MainActor
final class TranslationSettingsStore: ObservableObject {
    static let shared = TranslationSettingsStore()

    private enum Keys {
        static let enabled = "pixap.ai_tr.enabled"
        static let translateComments = "pixap.ai_tr.translate_comments"
        static let translateImages = "pixap.ai_tr.translate_images"
        static let autoTranslateImagesOnSwipe = "pixap.ai_tr.auto_translate_images_on_swipe"
        static let imagePrefetchPages = "pixap.ai_tr.image_prefetch_pages"
        static let novelAdvanced = "pixap.ai_tr.novel_advanced"
        static let novelMemoryRetentionDays = "pixap.ai_tr.novel_memory_retention_days"
        static let baseURL = "pixap.ai_tr.base_url"
        static let model = "pixap.ai_tr.model"
        static let maxConcurrency = "pixap.ai_tr.max_concurrency"
        static let appleNativeFallback = "pixap.ai_tr.apple_native_fallback"
        static let visionSupportCache = "pixap.ai_tr.vision_support_cache"
    }

    static let defaultNovelMemoryRetentionDays = 14
    static let maxImagePrefetchPages = 5

    private let defaults: UserDefaults
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    /// Suppresses re-entrant `UserDefaults.didChangeNotification` handling during own writes.
    private var isWritingOwnDefaults = false
    /// In-memory mirror of the Keychain API key so `snapshot` never triggers synchronous
    /// Keychain IPC (`SecItemCopyMatching`) on the MainActor hot path.
    private var cachedAPIKey: String

    private func writeDefault(_ value: Any?, forKey key: String) {
        isWritingOwnDefaults = true
        defer { isWritingOwnDefaults = false }
        defaults.set(value, forKey: key)
    }

    @Published var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            writeDefault(isEnabled, forKey: Keys.enabled)
            broadcastStateChange()
        }
    }

    @Published var translateComments: Bool {
        didSet {
            guard oldValue != translateComments else { return }
            writeDefault(translateComments, forKey: Keys.translateComments)
            broadcastStateChange()
        }
    }

    // 用户决策：图片翻译为实验性功能，默认关闭；未开启时不展示大图查看器中的图片翻译按钮。
    @Published var translateImages: Bool {
        didSet {
            guard oldValue != translateImages else { return }
            writeDefault(translateImages, forKey: Keys.translateImages)
            broadcastStateChange()
        }
    }

    // 用户决策：开启「翻译图片」后在其内部无分割线内联「自动图片翻译」开关与「预先翻译页数」（无 / 1~5）下拉选项，无图标；
    // 「预先翻译页数」依赖「自动图片翻译」开启（关闭时置灰禁用且不生效）。
    @Published var autoTranslateImagesOnSwipe: Bool {
        didSet {
            guard oldValue != autoTranslateImagesOnSwipe else { return }
            writeDefault(autoTranslateImagesOnSwipe, forKey: Keys.autoTranslateImagesOnSwipe)
            broadcastStateChange()
        }
    }

    /// Number of upcoming pages to pre-translate in the background (`0` = none, `1...5` = 1–5 pages).
    /// Only active when both `translateImages` and `autoTranslateImagesOnSwipe` are enabled.
    @Published var imagePrefetchPages: Int {
        didSet {
            let clamped = min(max(imagePrefetchPages, 0), Self.maxImagePrefetchPages)
            if imagePrefetchPages != clamped {
                imagePrefetchPages = clamped
                return
            }
            guard oldValue != clamped else { return }
            writeDefault(clamped, forKey: Keys.imagePrefetchPages)
            broadcastStateChange()
        }
    }

    @Published var novelAdvancedTranslationEnabled: Bool {
        didSet {
            guard oldValue != novelAdvancedTranslationEnabled else { return }
            writeDefault(novelAdvancedTranslationEnabled, forKey: Keys.novelAdvanced)
            broadcastStateChange()
        }
    }

    /// Sliding retention period in days for per-novel Story Bible cache (`0` = never expire).
    @Published var novelMemoryRetentionDays: Int {
        didSet {
            guard oldValue != novelMemoryRetentionDays else { return }
            writeDefault(novelMemoryRetentionDays, forKey: Keys.novelMemoryRetentionDays)
            broadcastStateChange()
        }
    }

    @Published var baseURL: String {
        didSet {
            guard oldValue != baseURL else { return }
            writeDefault(baseURL, forKey: Keys.baseURL)
            refreshCachedVisionSupportStatus()
            broadcastStateChange()
        }
    }

    @Published var model: String {
        didSet {
            guard oldValue != model else { return }
            writeDefault(model, forKey: Keys.model)
            refreshCachedVisionSupportStatus()
            broadcastStateChange()
        }
    }

    @Published var maxConcurrency: Int {
        didSet {
            let clamped = min(max(maxConcurrency, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            if maxConcurrency != clamped {
                maxConcurrency = clamped
                return
            }
            guard oldValue != clamped else { return }
            writeDefault(clamped, forKey: Keys.maxConcurrency)
            broadcastStateChange()
        }
    }

    // 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。
    @Published var appleNativeFallbackEnabled: Bool {
        didSet {
            guard oldValue != appleNativeFallbackEnabled else { return }
            writeDefault(appleNativeFallbackEnabled, forKey: Keys.appleNativeFallback)
            broadcastStateChange()
        }
    }

    @Published private(set) var currentLanguage: AppLanguagePolicy
    @Published private(set) var isDemoMode: Bool
    @Published private(set) var hasAPIKey: Bool
    @Published private(set) var hasInstalledAppleOfflinePack: Bool = false
    @Published private(set) var applePairStatuses: [String: AppleLanguagePackStatus] = [:]
    @Published private(set) var applePackDownloadStates: [String: ApplePackDownloadState] = [:]
    @Published private(set) var applePackFeedbackMessage: String?
    @Published private(set) var applePackFeedbackIsError: Bool = false
    @Published private(set) var visionSupportStatus: VisionSupportStatus = .unknown
    @Published private(set) var debugPretendUnknownDSVisionOnce: Bool = false

    private static let backgroundDownloadExpirySeconds: TimeInterval = 15 * 60

    /// Set when a 401/402 error trips the circuit breaker; cleared when the user updates Key or passes test.
    @Published var circuitBrokenMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let demo = AppSettingsStore.isDemoModeEnabled(defaults: defaults)
        let savedKey = TranslationKeychain.loadAPIKey()
        self.cachedAPIKey = savedKey
        self.isDemoMode = demo
        self.hasAPIKey = !savedKey.isEmpty
        self.currentLanguage = AppLanguagePolicy.current(defaults: defaults)

        if defaults.object(forKey: Keys.enabled) != nil {
            self.isEnabled = defaults.bool(forKey: Keys.enabled)
        } else {
            // Default ON when DemoMode or key exists; otherwise ready as soon as user enters key.
            self.isEnabled = demo || !savedKey.isEmpty
        }

        if defaults.object(forKey: Keys.translateComments) != nil {
            self.translateComments = defaults.bool(forKey: Keys.translateComments)
        } else {
            self.translateComments = true
        }

        self.translateImages = defaults.bool(forKey: Keys.translateImages)
        self.autoTranslateImagesOnSwipe = defaults.bool(forKey: Keys.autoTranslateImagesOnSwipe)
        self.imagePrefetchPages = min(max(defaults.integer(forKey: Keys.imagePrefetchPages), 0), Self.maxImagePrefetchPages)

        self.novelAdvancedTranslationEnabled = defaults.bool(forKey: Keys.novelAdvanced)
        if defaults.object(forKey: Keys.novelMemoryRetentionDays) != nil {
            self.novelMemoryRetentionDays = max(0, defaults.integer(forKey: Keys.novelMemoryRetentionDays))
        } else {
            self.novelMemoryRetentionDays = Self.defaultNovelMemoryRetentionDays
        }

        self.baseURL = defaults.string(forKey: Keys.baseURL) ?? TranslationConfigSnapshot.defaultBaseURL
        self.model = defaults.string(forKey: Keys.model) ?? TranslationConfigSnapshot.defaultModel

        let savedConc = defaults.integer(forKey: Keys.maxConcurrency)
        self.maxConcurrency = savedConc > 0
            ? min(max(savedConc, 2), TranslationConfigSnapshot.maxAllowedConcurrency)
            : TranslationConfigSnapshot.defaultMaxConcurrency

        if defaults.object(forKey: Keys.appleNativeFallback) != nil {
            self.appleNativeFallbackEnabled = defaults.bool(forKey: Keys.appleNativeFallback)
        } else {
            self.appleNativeFallbackEnabled = true
        }

        self.visionSupportStatus = Self.loadVisionSupportStatus(
            defaults: defaults,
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

        Task { @MainActor [weak self] in
            await self?.refreshAppleOfflineAvailability()
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var isFeatureAvailable: Bool {
        !currentLanguage.isJapanese
    }

    var snapshot: TranslationConfigSnapshot {
        TranslationConfigSnapshot(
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
            hasInstalledAppleOfflinePack: hasInstalledAppleOfflinePack
        )
    }

    func applePackDownloadState(for pairID: String) -> ApplePackDownloadState {
        applePackDownloadStates[pairID] ?? .idle
    }

    var isRequestingAnyApplePackSheet: Bool {
        applePackDownloadStates.values.contains { $0 == .requestingSheet }
    }

    var hasBackgroundDownloadingApplePacks: Bool {
        applePackDownloadStates.values.contains(where: \.isBackgroundDownloading)
    }

    func beginApplePackRequest(pairID: String, feedbackMessage: String? = nil) {
        applePackDownloadStates[pairID] = .requestingSheet
        applePackFeedbackMessage = feedbackMessage
        applePackFeedbackIsError = false
    }

    func markApplePackDownloadingInBackground(pairID: String, feedbackMessage: String?) {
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

    func finishApplePackRequest(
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

    func clearApplePackDownloadState(pairID: String) {
        applePackDownloadStates.removeValue(forKey: pairID)
    }

    func refreshAppleOfflineAvailability() async {
        let targetLang = currentLanguage
        let statuses = await AppleNativeTranslationEngine.shared.checkStatuses(for: targetLang)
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

        if anyInstalled && appleNativeFallbackEnabled && !isEnabled && defaults.object(forKey: Keys.enabled) == nil {
            isEnabled = true
        }
        if changed {
            broadcastStateChange()
        }
    }

    @discardableResult
    func updateAPIKey(_ newKey: String) -> Bool {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != cachedAPIKey || circuitBrokenMessage != nil else {
            return true
        }
        guard TranslationKeychain.save(apiKey: trimmed) else {
            return false
        }
        cachedAPIKey = trimmed
        hasAPIKey = !trimmed.isEmpty
        if hasAPIKey && !isEnabled && defaults.object(forKey: Keys.enabled) == nil {
            isEnabled = true
        }
        circuitBrokenMessage = nil
        TranslationCircuitBreaker.shared.reset()
        broadcastStateChange()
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
        baseURL: String,
        model: String
    ) -> VisionSupportStatus {
        let dict = defaults.dictionary(forKey: Keys.visionSupportCache) as? [String: String] ?? [:]
        let key = visionCacheKey(baseURL: baseURL, model: model)
        return dict[key].flatMap(VisionSupportStatus.init(rawValue:)) ?? .unknown
    }

    // 用户决策：DS 官方 deepseek-flash 默认支持图片输入无需探测；其它模型/地址须通过图片支持检测后才允许开启「翻译图片」。
    var isOfficialDeepSeekFlash: Bool {
        snapshot.isOfficialDeepSeekFlash
    }

    var effectiveVisionSupportStatus: VisionSupportStatus {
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

    /// One-shot debug helper: makes the next image-translation toggle / test treat official DS Flash
    /// as unverified so the real vision probe flow can be tested end-to-end.
    func armDebugPretendUnknownDSVisionOnce() {
        debugPretendUnknownDSVisionOnce = true
        recordVisionSupportStatus(.unknown)
        if translateImages {
            translateImages = false
        }
    }

    func consumeDebugPretendUnknownDSVisionOnce() {
        if debugPretendUnknownDSVisionOnce {
            debugPretendUnknownDSVisionOnce = false
        }
    }

    private func refreshCachedVisionSupportStatus() {
        let next = Self.loadVisionSupportStatus(defaults: defaults, baseURL: baseURL, model: model)
        if visionSupportStatus != next {
            visionSupportStatus = next
        }
        // If user switched to a model/endpoint that is not confirmed vision-capable, auto-disable image translation.
        if translateImages && effectiveVisionSupportStatus != .supported {
            translateImages = false
        }
    }

    func recordVisionSupportStatus(_ status: VisionSupportStatus, baseURL targetBaseURL: String? = nil, model targetModel: String? = nil) {
        let b = targetBaseURL ?? baseURL
        let m = targetModel ?? model
        var dict = defaults.dictionary(forKey: Keys.visionSupportCache) as? [String: String] ?? [:]
        let key = Self.visionCacheKey(baseURL: b, model: m)
        if status == .unknown {
            dict.removeValue(forKey: key)
        } else {
            dict[key] = status.rawValue
        }
        writeDefault(dict, forKey: Keys.visionSupportCache)
        refreshCachedVisionSupportStatus()
    }

    func resetAdvancedDefaults() {
        baseURL = TranslationConfigSnapshot.defaultBaseURL
        model = TranslationConfigSnapshot.defaultModel
        maxConcurrency = TranslationConfigSnapshot.defaultMaxConcurrency
    }

    func syncExternalDefaultsIfNeeded() {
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
            if latestDemo && defaults.object(forKey: Keys.enabled) == nil {
                isEnabled = true
            }
            changed = true
        }
        if langChanged {
            Task { @MainActor [weak self] in
                await self?.refreshAppleOfflineAvailability()
            }
        }
        if changed {
            broadcastStateChange()
        }
    }

    private func broadcastStateChange() {
        NotificationCenter.default.post(name: .pixapTranslationStateDidChange, object: self)
    }
}
