import Combine
import Foundation
import PixAPCore
import Security

/// Stores the user's BYOK DeepSeek / OpenAI-compatible API key securely in the iOS Keychain.
/// Never logs or persists the secret into `UserDefaults`.
enum TranslationKeychain {
    private static let service = "com.duke486.pixez.ai_translation"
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
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func loadAPIKey() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return ""
        }
        return key
    }

    @discardableResult
    static func deleteAPIKey() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    static var hasAPIKey: Bool {
        !loadAPIKey().isEmpty
    }
}

/// Lightweight local usage telemetry accumulated from API responses (`usage` object) & local cache hits.
@MainActor
final class TranslationUsageTracker: ObservableObject {
    static let shared = TranslationUsageTracker()

    private enum Keys {
        static let promptTokens = "pixap.ai_tr.usage.prompt_tokens"
        static let cacheHitTokens = "pixap.ai_tr.usage.cache_hit_tokens"
        static let completionTokens = "pixap.ai_tr.usage.completion_tokens"
        static let apiRequests = "pixap.ai_tr.usage.api_requests"
        static let localCacheHits = "pixap.ai_tr.usage.local_cache_hits"
    }

    private let defaults: UserDefaults

    @Published private(set) var promptTokens: Int
    @Published private(set) var promptCacheHitTokens: Int
    @Published private(set) var completionTokens: Int
    @Published private(set) var apiRequests: Int
    @Published private(set) var localCacheHits: Int

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.promptTokens = defaults.integer(forKey: Keys.promptTokens)
        self.promptCacheHitTokens = defaults.integer(forKey: Keys.cacheHitTokens)
        self.completionTokens = defaults.integer(forKey: Keys.completionTokens)
        self.apiRequests = defaults.integer(forKey: Keys.apiRequests)
        self.localCacheHits = defaults.integer(forKey: Keys.localCacheHits)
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
        persist()
    }

    func recordLocalCacheHit(count: Int = 1) {
        localCacheHits += max(1, count)
        persist()
    }

    func reset() {
        promptTokens = 0
        promptCacheHitTokens = 0
        completionTokens = 0
        apiRequests = 0
        localCacheHits = 0
        persist()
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
/// Listens to `.pixapSettingsDidChange` and `.pixapDemoModeRestartRequested` via `PixAPCore` so both
/// OOBE and Settings language/demo mode changes immediately update availability.
@MainActor
final class TranslationSettingsStore: ObservableObject {
    static let shared = TranslationSettingsStore()

    private enum Keys {
        static let enabled = "pixap.ai_tr.enabled"
        static let translateComments = "pixap.ai_tr.translate_comments"
        static let novelAdvanced = "pixap.ai_tr.novel_advanced"
        static let novelMemoryRetentionDays = "pixap.ai_tr.novel_memory_retention_days"
        static let baseURL = "pixap.ai_tr.base_url"
        static let model = "pixap.ai_tr.model"
        static let maxConcurrency = "pixap.ai_tr.max_concurrency"
        static let appleNativeFallback = "pixap.ai_tr.apple_native_fallback"
    }

    static let defaultNovelMemoryRetentionDays = 14

    private let defaults: UserDefaults
    private var observers: [NSObjectProtocol] = []
    /// In-memory mirror of the Keychain API key so `snapshot` never triggers synchronous
    /// Keychain IPC (`SecItemCopyMatching`) on the MainActor hot path.
    private var cachedAPIKey: String

    @Published var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            defaults.set(isEnabled, forKey: Keys.enabled)
            broadcastStateChange()
        }
    }

    @Published var translateComments: Bool {
        didSet {
            guard oldValue != translateComments else { return }
            defaults.set(translateComments, forKey: Keys.translateComments)
            broadcastStateChange()
        }
    }

    @Published var novelAdvancedTranslationEnabled: Bool {
        didSet {
            guard oldValue != novelAdvancedTranslationEnabled else { return }
            defaults.set(novelAdvancedTranslationEnabled, forKey: Keys.novelAdvanced)
            broadcastStateChange()
        }
    }

    /// Sliding retention period in days for per-novel Story Bible cache (`0` = never expire).
    @Published var novelMemoryRetentionDays: Int {
        didSet {
            guard oldValue != novelMemoryRetentionDays else { return }
            defaults.set(novelMemoryRetentionDays, forKey: Keys.novelMemoryRetentionDays)
            broadcastStateChange()
        }
    }

    @Published var baseURL: String {
        didSet {
            guard oldValue != baseURL else { return }
            defaults.set(baseURL, forKey: Keys.baseURL)
            broadcastStateChange()
        }
    }

    @Published var model: String {
        didSet {
            guard oldValue != model else { return }
            defaults.set(model, forKey: Keys.model)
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
            defaults.set(clamped, forKey: Keys.maxConcurrency)
            broadcastStateChange()
        }
    }

    // 用户决策：接入 Apple 原生端侧 Translation 框架作为无 AI 时的离线默认源，以及 AI 触发敏感审查/失败时的无审查自动兜底回退。
    @Published var appleNativeFallbackEnabled: Bool {
        didSet {
            guard oldValue != appleNativeFallbackEnabled else { return }
            defaults.set(appleNativeFallbackEnabled, forKey: Keys.appleNativeFallback)
            broadcastStateChange()
        }
    }

    @Published private(set) var currentLanguage: AppLanguagePolicy
    @Published private(set) var isDemoMode: Bool
    @Published private(set) var hasAPIKey: Bool
    @Published private(set) var hasInstalledAppleOfflinePack: Bool = false
    @Published private(set) var applePairStatuses: [String: AppleLanguagePackStatus] = [:]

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

        let center = NotificationCenter.default
        let settingsObserver = center.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncExternalDefaultsIfNeeded()
            }
        }
        let demoObserver = center.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncExternalDefaultsIfNeeded()
            }
        }
        let defaultsObserver = center.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncExternalDefaultsIfNeeded()
            }
        }
        self.observers = [settingsObserver, demoObserver, defaultsObserver]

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

    func refreshAppleOfflineAvailability() async {
        let targetLang = currentLanguage
        let statuses = await AppleNativeTranslationEngine.shared.checkStatuses(for: targetLang)
        let anyInstalled = statuses.values.contains(.installed)
        let changed = (statuses != applePairStatuses) || (anyInstalled != hasInstalledAppleOfflinePack)
        applePairStatuses = statuses
        hasInstalledAppleOfflinePack = anyInstalled
        if anyInstalled && appleNativeFallbackEnabled && !isEnabled && defaults.object(forKey: Keys.enabled) == nil {
            isEnabled = true
        }
        if changed {
            broadcastStateChange()
        }
    }

    func updateAPIKey(_ newKey: String) {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        TranslationKeychain.save(apiKey: trimmed)
        cachedAPIKey = trimmed
        hasAPIKey = !trimmed.isEmpty
        if hasAPIKey && !isEnabled && defaults.object(forKey: Keys.enabled) == nil {
            isEnabled = true
        }
        circuitBrokenMessage = nil
        broadcastStateChange()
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
