import CoreGraphics
import CryptoKit
import Foundation

/// Maps PixAP's persisted `AppLanguage` setting to a translation target policy.
///   0: en-US, 1: zh-CN, 2: zh-TW, 3: ja, 4: ko
public enum AppLanguagePolicy: Int, CaseIterable, Sendable {
    case enUS = 0
    case zhCN = 1
    case zhTW = 2
    case ja = 3
    case ko = 4

    public init(language: AppLanguage) {
        self = AppLanguagePolicy(rawValue: language.rawValue) ?? .zhCN
    }

    public static func current(defaults: UserDefaults = .standard) -> AppLanguagePolicy {
        if defaults === UserDefaults.standard {
            return AppLanguagePolicy(language: PixAPRuntime.shared.settings.language)
        }
        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: nil)
        return AppLanguagePolicy(language: store.language)
    }

    public var isJapanese: Bool { self == .ja }

    /// Stable target language identifier used in cache keys and prompts.
    public var code: String {
        switch self {
        case .enUS: return "en-US"
        case .zhCN: return "zh-CN"
        case .zhTW: return "zh-TW"
        case .ja: return "ja"
        case .ko: return "ko"
        }
    }

    /// Clear instruction label for the LLM prompt.
    public var promptTargetName: String {
        switch self {
        case .enUS: return "Natural English"
        case .zhCN: return "Simplified Chinese (简体中文)"
        case .zhTW: return "Traditional Chinese (繁體中文)"
        case .ja: return "Japanese"
        case .ko: return "Korean (한국어)"
        }
    }

    public var isChinese: Bool {
        self == .zhCN || self == .zhTW
    }

    /// Maps PixAP's target `AppLanguage` to Foundation's `Locale.Language` for Apple's on-device `Translation` framework.
    public var localeLanguage: Locale.Language {
        switch self {
        case .enUS: return Locale.Language(identifier: "en")
        case .zhCN: return Locale.Language(identifier: "zh-Hans")
        case .zhTW: return Locale.Language(identifier: "zh-Hant")
        case .ja: return Locale.Language(identifier: "ja")
        case .ko: return Locale.Language(identifier: "ko")
        }
    }

    public var shortTargetDisplayName: String {
        switch self {
        case .enUS: return "English"
        case .zhCN: return "中文"
        case .zhTW: return "繁體中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        }
    }
}

/// Scheduling priority matching PixAP UX latency expectations:
/// - `critical` (P0): detail title & first caption chunk — dispatched immediately without waiting for batching.
/// - `high` (P1): comments, artist bio, spotlight description/tags, missing detail tags, search suggestions.
/// - `normal` (P2): waterfall card titles, search trend tags, spotlight featured work titles.
public enum TranslationPriority: Int, Comparable, Sendable {
    case critical = 0
    case high = 1
    case normal = 2

    public static func < (lhs: TranslationPriority, rhs: TranslationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Lightweight per-page context attached to captions, comments, and missing tags.
/// Adds ~30–60 input tokens with 0 extra RTT while dramatically improving ACGN & Pixiv accuracy.
public struct TranslationContext: Equatable, Hashable, Sendable {
    public let artworkTitle: String?
    public let knownTags: [String]
    public let isR18: Bool

    public static let none = TranslationContext(artworkTitle: nil, knownTags: [], isR18: false)

    public init(artworkTitle: String? = nil, knownTags: [String] = [], isR18: Bool = false) {
        let trimmedTitle = artworkTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artworkTitle = (trimmedTitle?.isEmpty == false) ? String(trimmedTitle!.prefix(80)) : nil
        self.knownTags = Array(
            knownTags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(6)
        )
        self.isR18 = isR18
    }

    public var hasSemanticContext: Bool {
        artworkTitle != nil || !knownTags.isEmpty
    }

    /// Concise single-line context header injected into the user message.
    public var promptHeader: String? {
        guard hasSemanticContext else { return nil }
        var parts: [String] = []
        if let title = artworkTitle {
            parts.append("Title: \(title)")
        }
        if !knownTags.isEmpty {
            parts.append("Tags: \(knownTags.joined(separator: ", "))")
        }
        return "[Context] " + parts.joined(separator: " | ")
    }

    /// Deterministic fingerprint included in the cache key ONLY when page-specific semantic context
    /// (an artwork/novel title) exists. Feed-level cards without an artwork title intentionally share
    /// the global cache so common titles/tags hit L1/L2 cache across all artworks instantly.
    public var fingerprint: String {
        guard artworkTitle != nil, let header = promptHeader else { return "" }
        let digest = SHA256.hash(data: Data(header.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

/// Result returned to UI callers.
public enum TranslationResult: Equatable, Sendable {
    case translated(text: String, fromCache: Bool)
    case skipped
    case fallbackOriginal
}

/// Cancellable handle returned to UI controllers & reusable cells.
public final class TranslationHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var cancelAction: (() -> Void)?

    public init(onCancel: @escaping () -> Void = {}) {
        self.cancelAction = onCancel
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func setCancelAction(_ action: @escaping () -> Void) {
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled {
            cancelAction = action
        }
        lock.unlock()
        if alreadyCancelled {
            action()
        }
    }

    public func cancel() {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            return
        }
        cancelled = true
        let action = cancelAction
        cancelAction = nil
        lock.unlock()
        action?()
    }

    public static var noop: TranslationHandle { TranslationHandle() }
}

/// Immutable snapshot of translation configuration passed into the networking/scheduler layers.
public struct TranslationConfigSnapshot: Equatable, Sendable {
    public static let defaultBaseURL = "https://api.deepseek.com"
    public static let defaultModel = "deepseek-flash"
    public static let defaultMaxConcurrency = 15
    public static let maxAllowedConcurrency = 24
    public static let promptVersion = "v3"

    public let isEnabled: Bool
    public let translateComments: Bool
    public let translateImages: Bool
    public let autoTranslateImagesOnSwipe: Bool
    public let imagePrefetchPages: Int
    public let novelAdvancedTranslationEnabled: Bool
    public let novelMemoryRetentionDays: Int
    public let baseURL: String
    public let model: String
    public let maxConcurrency: Int
    public let targetLanguage: AppLanguagePolicy
    public let apiKey: String
    public let isDemoMode: Bool
    // 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。
    public let appleNativeFallbackEnabled: Bool
    public let hasInstalledAppleOfflinePack: Bool
    // 用户决策：翻译设置新增「允许 AI 翻译特定/敏感内容」（新装关/老用户开）及「发至另一个 AI 服务」双服务商路由。
    public let allowSensitiveAI: Bool
    public let routeSensitiveToSecondary: Bool
    public let secondaryBaseURL: String
    public let secondaryModel: String
    public let secondaryAPIKey: String

    public init(
        isEnabled: Bool,
        translateComments: Bool,
        translateImages: Bool = false,
        autoTranslateImagesOnSwipe: Bool = false,
        imagePrefetchPages: Int = 0,
        novelAdvancedTranslationEnabled: Bool,
        novelMemoryRetentionDays: Int,
        baseURL: String,
        model: String,
        maxConcurrency: Int,
        targetLanguage: AppLanguagePolicy,
        apiKey: String,
        isDemoMode: Bool,
        appleNativeFallbackEnabled: Bool = true,
        hasInstalledAppleOfflinePack: Bool = false,
        allowSensitiveAI: Bool = true,
        routeSensitiveToSecondary: Bool = false,
        secondaryBaseURL: String = "",
        secondaryModel: String = "",
        secondaryAPIKey: String = ""
    ) {
        self.isEnabled = isEnabled
        self.translateComments = translateComments
        self.translateImages = translateImages
        self.autoTranslateImagesOnSwipe = autoTranslateImagesOnSwipe
        self.imagePrefetchPages = min(max(imagePrefetchPages, 0), 5)
        self.novelAdvancedTranslationEnabled = novelAdvancedTranslationEnabled
        self.novelMemoryRetentionDays = novelMemoryRetentionDays
        self.baseURL = baseURL
        self.model = model
        self.maxConcurrency = maxConcurrency
        self.targetLanguage = targetLanguage
        self.apiKey = apiKey
        self.isDemoMode = isDemoMode
        self.appleNativeFallbackEnabled = appleNativeFallbackEnabled
        self.hasInstalledAppleOfflinePack = hasInstalledAppleOfflinePack
        self.allowSensitiveAI = allowSensitiveAI
        self.routeSensitiveToSecondary = routeSensitiveToSecondary
        self.secondaryBaseURL = secondaryBaseURL
        self.secondaryModel = secondaryModel
        self.secondaryAPIKey = secondaryAPIKey
    }

    public var isFeatureAvailable: Bool {
        !targetLanguage.isJapanese
    }

    public var hasAPIKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True when AI Translation is turned on AND a valid remote OpenAI-compatible provider
    /// (endpoint URL, model, and API key) is configured. Apple on-device offline translation
    /// cannot run custom filter prompts, so it does not satisfy this requirement.
    public var isRemoteAIConfiguredForFilter: Bool {
        isEnabled
            && hasAPIKey
            && resolvedEndpointURL != nil
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True when translating directly via Apple's on-device `Translation` framework with zero API key.
    public var usesAppleNativeOnly: Bool {
        !usesDemoMock && !hasAPIKey && appleNativeFallbackEnabled && hasInstalledAppleOfflinePack
    }

    /// True when a real API key is configured, DemoMode offline simulation is active,
    /// OR Apple's on-device offline translation language pack is installed and enabled.
    public var canTranslate: Bool {
        guard isFeatureAvailable, isEnabled else { return false }
        if hasAPIKey {
            return true
        }
        if isDemoMode {
            return true
        }
        return appleNativeFallbackEnabled && hasInstalledAppleOfflinePack
    }

    public var usesDemoMock: Bool {
        isDemoMode && !hasAPIKey
    }

    /// Primary cache tier namespace for this configuration.
    public var preferredSourceTier: TranslationSourceTier {
        if usesDemoMock {
            return .demoMemory
        }
        if usesAppleNativeOnly {
            return .appleOffline
        }
        return .ai
    }

    /// Resolves whether a request should use primary AI, secondary AI, or be blocked from remote AI.
    public func routeDecision(isSensitive: Bool) -> SensitiveTranslationRouteDecision {
        let primary = AIProviderEndpointConfig(baseURL: baseURL, model: model, apiKey: apiKey)
        let secondary = AIProviderEndpointConfig(
            baseURL: secondaryBaseURL,
            model: secondaryModel,
            apiKey: secondaryAPIKey
        )
        return SensitiveTranslationRouter.resolve(
            isSensitive: isSensitive,
            allowSensitiveAI: allowSensitiveAI,
            routeSensitiveToSecondary: routeSensitiveToSecondary,
            primary: primary,
            secondary: secondary
        )
    }

    /// Returns a copy bound to a specific remote AI provider endpoint (e.g. secondary sensitive provider).
    public func applying(provider: AIProviderEndpointConfig) -> TranslationConfigSnapshot {
        TranslationConfigSnapshot(
            isEnabled: isEnabled,
            translateComments: translateComments,
            translateImages: translateImages,
            autoTranslateImagesOnSwipe: autoTranslateImagesOnSwipe,
            imagePrefetchPages: imagePrefetchPages,
            novelAdvancedTranslationEnabled: novelAdvancedTranslationEnabled,
            novelMemoryRetentionDays: novelMemoryRetentionDays,
            baseURL: provider.baseURL,
            model: provider.model,
            maxConcurrency: maxConcurrency,
            targetLanguage: targetLanguage,
            apiKey: provider.apiKey,
            isDemoMode: isDemoMode,
            appleNativeFallbackEnabled: appleNativeFallbackEnabled,
            hasInstalledAppleOfflinePack: hasInstalledAppleOfflinePack,
            allowSensitiveAI: allowSensitiveAI,
            routeSensitiveToSecondary: routeSensitiveToSecondary,
            secondaryBaseURL: secondaryBaseURL,
            secondaryModel: secondaryModel,
            secondaryAPIKey: secondaryAPIKey
        )
    }

    /// Returns a copy downgraded to Apple on-device offline translation only (zero network calls).
    public func downgradedToAppleOfflineOnly() -> TranslationConfigSnapshot {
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
            targetLanguage: targetLanguage,
            apiKey: "",
            isDemoMode: false,
            appleNativeFallbackEnabled: true,
            hasInstalledAppleOfflinePack: hasInstalledAppleOfflinePack
        )
    }

    /// True when targeting DeepSeek's official API with `deepseek-flash` (natively supports vision input).
    public var isOfficialDeepSeekFlash: Bool {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effectiveModel = trimmedModel.isEmpty ? Self.defaultModel.lowercased() : trimmedModel
        guard effectiveModel == "deepseek-flash" else { return false }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBase.isEmpty { return true }
        guard let host = resolvedEndpointURL?.host?.lowercased() else { return false }
        return host == "api.deepseek.com"
    }

    private static func normalizedBaseComponents(for baseURL: String) -> (components: URLComponents, path: String)? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? Self.defaultBaseURL : trimmed
        var stripped = raw
        while stripped.hasSuffix("/") {
            stripped.removeLast()
        }
        guard !stripped.isEmpty,
              let components = URLComponents(string: stripped),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        var normalizedPath = components.path
        while normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }
        return (components, normalizedPath)
    }

    // 用户决策：AI 翻译端点解析自动清除多余尾斜杠，对裸域名补齐 /v1/chat/completions，同时保留自定义版本路径与完整 /chat/completions 地址。
    public var resolvedEndpointURL: URL? {
        guard let parsed = Self.normalizedBaseComponents(for: baseURL) else {
            return nil
        }
        var components = parsed.components
        let normalizedPath = parsed.path
        if normalizedPath.lowercased().hasSuffix("/chat/completions") {
            components.path = normalizedPath
            return components.url
        }
        components.path = normalizedPath.isEmpty ? "/v1/chat/completions" : normalizedPath + "/chat/completions"
        return components.url
    }

    /// Resolves the OpenAI-compatible `GET /models` endpoint from any configured `baseURL`.
    public static func resolvedModelsURL(for baseURL: String) -> URL? {
        guard let parsed = normalizedBaseComponents(for: baseURL) else {
            return nil
        }
        var components = parsed.components
        var normalizedPath = parsed.path
        if normalizedPath.lowercased().hasSuffix("/chat/completions") {
            normalizedPath = String(normalizedPath.dropLast("/chat/completions".count))
        } else if normalizedPath.lowercased().hasSuffix("/models") {
            components.path = normalizedPath
            return components.url
        }
        components.path = normalizedPath.isEmpty ? "/v1/models" : normalizedPath + "/models"
        return components.url
    }
}

// MARK: - Well-Known AI Provider Endpoint Presets

// 用户决策：AI 翻译「API 服务商地址」右侧提供主流服务商快捷下拉（最后一项为「自定义」），手动修改输入框地址时自动切回「自定义」。
public struct AIProviderEndpointPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let baseURL: String

    public init(id: String, name: String, baseURL: String) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
    }

    public static let all: [AIProviderEndpointPreset] = [
        .init(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com"),
        .init(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1"),
        .init(id: "gemini", name: "Google Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai"),
        .init(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1"),
        .init(id: "anthropic", name: "Anthropic", baseURL: "https://api.anthropic.com/v1"),
        .init(id: "xai", name: "xAI (Grok)", baseURL: "https://api.x.ai/v1"),
        .init(id: "groq", name: "Groq", baseURL: "https://api.groq.com/openai/v1"),
        .init(id: "siliconflow", name: "SiliconFlow", baseURL: "https://api.siliconflow.cn/v1"),
        .init(id: "dashscope", name: "阿里云百炼", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        .init(id: "volcengine", name: "火山方舟", baseURL: "https://ark.cn-beijing.volces.com/api/v3"),
        .init(id: "moonshot", name: "Moonshot (Kimi)", baseURL: "https://api.moonshot.cn/v1"),
        .init(id: "zhipu", name: "智谱清言 (GLM)", baseURL: "https://open.bigmodel.cn/api/paas/v4"),
        .init(id: "yi", name: "零一万物", baseURL: "https://api.lingyiwanwu.com/v1"),
        .init(id: "mistral", name: "Mistral", baseURL: "https://api.mistral.ai/v1"),
        .init(id: "together", name: "Together AI", baseURL: "https://api.together.xyz/v1"),
        .init(id: "deepinfra", name: "DeepInfra", baseURL: "https://api.deepinfra.com/v1/openai"),
        .init(id: "fireworks", name: "Fireworks AI", baseURL: "https://api.fireworks.ai/inference/v1"),
        .init(id: "cerebras", name: "Cerebras", baseURL: "https://api.cerebras.ai/v1"),
        .init(id: "ollama", name: "Ollama (Local)", baseURL: "http://127.0.0.1:11434/v1"),
        .init(id: "lmstudio", name: "LM Studio (Local)", baseURL: "http://127.0.0.1:1234/v1"),
    ]

    public static func normalizedURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    public static func matching(url: String) -> AIProviderEndpointPreset? {
        let target = normalizedURL(url)
        guard !target.isEmpty else { return nil }
        return all.first { normalizedURL($0.baseURL) == target }
    }
}

/// Engine tier namespace included in translation cache keys so Custom AI, Apple on-device offline,
/// and DemoMode never cross-contaminate each other's cached results.
// 用户决策：翻译缓存按引擎层级（ai / apple_offline / demo_memory）严格隔离，AI 降级离线结果不污染 AI 缓存，DemoMode 假译文严禁落盘。
public enum TranslationSourceTier: String, Equatable, Hashable, Sendable {
    case ai = "ai"
    case appleOffline = "apple_offline"
    case demoMemory = "demo_memory"
    /// Legacy pre-tier format kept for call-site backward compatibility.
    case legacy = ""
}

/// Identifies which AI provider slot owns a translation request or circuit-breaker trip.
public enum TranslationProviderSlot: String, Hashable, Sendable {
    case primary
    case secondary
}

/// Shared thread-safe circuit breaker for HTTP 401/402 authentication/billing errors across
/// `TranslationScheduler`, `NovelTranslationEngine`, and `TranslationService`, isolated per provider slot
/// so tripping the primary provider never blocks a healthy secondary provider (and vice versa).
public final class TranslationCircuitBreaker: @unchecked Sendable {
    public static let shared = TranslationCircuitBreaker()

    private let lock = NSLock()
    private var brokenSlots: Set<TranslationProviderSlot> = []
    private var notifiedSlots: Set<TranslationProviderSlot> = []
    private var tripListeners: [UUID: @Sendable (TranslationProviderSlot, String) -> Void] = [:]

    public init() {}

    /// Registers a listener invoked whenever ANY caller trips a provider slot, so schedulers can
    /// immediately wake & fail waiters for that slot without hanging continuations.
    @discardableResult
    public func addTripListener(_ listener: @escaping @Sendable (TranslationProviderSlot, String) -> Void) -> UUID {
        let id = UUID()
        lock.withLock {
            tripListeners[id] = listener
        }
        return id
    }

    public func removeTripListener(_ id: UUID) {
        lock.withLock {
            tripListeners.removeValue(forKey: id)
        }
    }

    /// Backward-compatible check for the primary provider slot.
    public var isBroken: Bool {
        isBroken(for: .primary)
    }

    public func isBroken(for slot: TranslationProviderSlot) -> Bool {
        lock.withLock { brokenSlots.contains(slot) }
    }

    /// Trips the breaker for `slot` and returns `true` only for the first caller that should notify the user.
    public func trip(message: String, for slot: TranslationProviderSlot = .primary) -> Bool {
        let (shouldNotify, listeners): (Bool, [@Sendable (TranslationProviderSlot, String) -> Void]) = lock.withLock {
            brokenSlots.insert(slot)
            let notify: Bool
            if notifiedSlots.contains(slot) {
                notify = false
            } else {
                notifiedSlots.insert(slot)
                notify = true
            }
            return (notify, Array(tripListeners.values))
        }
        for listener in listeners {
            listener(slot, message)
        }
        return shouldNotify
    }

    public func reset(for slot: TranslationProviderSlot? = nil) {
        lock.withLock {
            if let slot {
                brokenSlots.remove(slot)
                notifiedSlots.remove(slot)
            } else {
                brokenSlots.removeAll()
                notifiedSlots.removeAll()
            }
        }
    }
}

/// Cached vision/image-input support status for a `(baseURL, model)` pair.
public enum VisionSupportStatus: String, Equatable, Sendable {
    case unknown
    case supported
    case unsupported
}

public enum ImageTextDirection: String, Equatable, Sendable {
    case vertical
    case horizontal
}

public enum ImageTextKind: String, Equatable, Sendable {
    case bubble
    case caption
    case sfx
}

public enum ImageTextScale: String, Equatable, Sendable {
    case small
    case normal
    case large
}

/// Pixel-exact text region anchor detected on-device via Apple Vision (`RecognizeDocumentsRequest`),
/// sent alongside the image so the VLM produces zero-drift grounding, clean multi-lobe splitting,
/// and true rotated-box geometry for tilted signs, banners, and SFX.
public struct ImageTextAnchor: Identifiable, Equatable, Sendable {
    public let id: Int
    /// Normalized UIKit bounding box (origin top-left, 0...1).
    /// When `abs(angleDeg) >= 6`, represents the unrotated tight oriented box centered at `(midX, midY)`.
    public let normalizedRect: CGRect
    public let ocrText: String
    public let isVertical: Bool
    /// Clockwise rotation angle in degrees (`0` for upright text; typically `-55...55` when tilted).
    public let angleDeg: Double

    public init(
        id: Int,
        normalizedRect: CGRect,
        ocrText: String,
        isVertical: Bool,
        angleDeg: Double = 0
    ) {
        self.id = id
        self.normalizedRect = normalizedRect
        self.ocrText = ocrText
        self.isVertical = isVertical
        self.angleDeg = angleDeg
    }

    /// Axis-aligned bounding box enclosing the (possibly rotated) anchor in normalized `0...1` coordinates.
    public func axisAlignedRect(aspectRatio: CGFloat = 1.0) -> CGRect {
        guard abs(angleDeg) >= 1.0 else { return normalizedRect }
        let rad = CGFloat(angleDeg * .pi / 180.0)
        let cosA = abs(cos(rad))
        let sinA = abs(sin(rad))
        let wPx = normalizedRect.width * max(aspectRatio, 0.1)
        let hPx = normalizedRect.height
        let aabbW = (wPx * cosA + hPx * sinA) / max(aspectRatio, 0.1)
        let aabbH = wPx * sinA + hPx * cosA
        return CGRect(
            x: max(0, normalizedRect.midX - aabbW * 0.5),
            y: max(0, normalizedRect.midY - aabbH * 0.5),
            width: min(1.0, aabbW),
            height: min(1.0, aabbH)
        )
    }
}

/// Structured comic/image translation region returned by VLM (or R-18 on-device fallback).
public struct ImageTranslationBlock: Identifiable, Equatable, Sendable {
    public let id: Int
    /// Normalized UIKit bounding box (origin top-left, 0...1).
    /// When `abs(angleDeg) >= 6`, represents the unrotated tight oriented box centered at `(midX, midY)`.
    public let normalizedRect: CGRect
    public let translatedText: String
    public let originalText: String
    public let direction: ImageTextDirection
    public let kind: ImageTextKind
    public let scale: ImageTextScale
    /// Clockwise rotation angle in degrees (`0` for upright text; `-55...55` for tilted banners/signs/SFX).
    public let angleDeg: Double

    public init(
        id: Int,
        normalizedRect: CGRect,
        translatedText: String,
        originalText: String,
        direction: ImageTextDirection,
        kind: ImageTextKind,
        scale: ImageTextScale,
        angleDeg: Double = 0
    ) {
        self.id = id
        self.normalizedRect = normalizedRect
        self.translatedText = translatedText
        self.originalText = originalText
        self.direction = direction
        self.kind = kind
        self.scale = scale
        self.angleDeg = angleDeg
    }
}

/// Preset inline emphasis colors emitted by the VLM when specific words inside a single text block
/// use a distinctly different accent color from the rest of the block (e.g. `我才是你的<red>老婆</red>`).
public enum ComicInlineColor: String, Equatable, Hashable, Sendable {
    case red
    case pink
    case orange
    case yellow
    case gold
    case green
    case cyan
    case blue
    case purple
    case gray
    case white
    case black

    public init?(tagName: String) {
        switch tagName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "red", "crimson": self = .red
        case "pink", "rose", "magenta": self = .pink
        case "orange", "amber": self = .orange
        case "yellow": self = .yellow
        case "gold": self = .gold
        case "green", "lime", "emerald": self = .green
        case "cyan", "teal", "aqua": self = .cyan
        case "blue", "sky", "navy": self = .blue
        case "purple", "violet", "lavender": self = .purple
        case "gray", "grey", "silver": self = .gray
        case "white": self = .white
        case "black": self = .black
        default: return nil
        }
    }

    /// Background-luminance-adaptive high-contrast RGB values so inline colored words stay crisp on both light and dark surfaces.
    public func resolvedRGB(onLightBackground: Bool) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        if onLightBackground {
            switch self {
            case .red: return (0.85, 0.14, 0.20)
            case .pink: return (0.85, 0.11, 0.38)
            case .orange: return (0.85, 0.36, 0.00)
            case .yellow: return (0.72, 0.49, 0.00)
            case .gold: return (0.68, 0.48, 0.04)
            case .green: return (0.11, 0.54, 0.24)
            case .cyan: return (0.00, 0.49, 0.57)
            case .blue: return (0.08, 0.40, 0.75)
            case .purple: return (0.48, 0.12, 0.64)
            case .gray: return (0.40, 0.42, 0.46)
            case .white: return (0.20, 0.22, 0.26)
            case .black: return (0.07, 0.07, 0.08)
            }
        } else {
            switch self {
            case .red: return (1.00, 0.34, 0.34)
            case .pink: return (1.00, 0.44, 0.68)
            case .orange: return (1.00, 0.64, 0.20)
            case .yellow: return (1.00, 0.88, 0.28)
            case .gold: return (1.00, 0.82, 0.35)
            case .green: return (0.34, 0.90, 0.48)
            case .cyan: return (0.28, 0.92, 1.00)
            case .blue: return (0.42, 0.74, 1.00)
            case .purple: return (0.82, 0.60, 1.00)
            case .gray: return (0.74, 0.77, 0.82)
            case .white: return (0.98, 0.98, 0.99)
            case .black: return (0.92, 0.92, 0.94)
            }
        }
    }
}

public struct ComicTextSegment: Equatable, Sendable {
    public let text: String
    public let color: ComicInlineColor?

    public init(text: String, color: ComicInlineColor?) {
        self.text = text
        self.color = color
    }
}

/// Fault-tolerant parser for lightweight inline color tags (`我才是你的<red>老婆</red>`).
/// Unknown or malformed angle-bracket tags are stripped safely rather than leaking raw markup into rendered bubbles.
public enum ComicColorMarkupParser {
    private static let knownTagPattern = try? NSRegularExpression(
        pattern: #"</?([a-zA-Z]{2,12})\s*>"#,
        options: []
    )

    public static func parse(_ raw: String) -> (plainText: String, segments: [ComicTextSegment]) {
        guard raw.contains("<"), let regex = knownTagPattern else {
            return (raw, [ComicTextSegment(text: raw, color: nil)])
        }

        let ns = raw as NSString
        let matches = regex.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return (raw, [ComicTextSegment(text: raw, color: nil)])
        }

        var segments: [ComicTextSegment] = []
        var plain = ""
        var colorStack: [ComicInlineColor] = []
        var cursor = 0

        for match in matches {
            let fullRange = match.range
            let nameRange = match.range(at: 1)
            let tagName = ns.substring(with: nameRange)
            guard let color = ComicInlineColor(tagName: tagName) else {
                // Leave non-color angle brackets (e.g. `<3`, `<<<`) untouched as literal text!
                continue
            }

            if fullRange.location > cursor {
                let chunk = ns.substring(with: NSRange(location: cursor, length: fullRange.location - cursor))
                if !chunk.isEmpty {
                    segments.append(ComicTextSegment(text: chunk, color: colorStack.last))
                    plain.append(chunk)
                }
            }

            let token = ns.substring(with: fullRange)
            if token.hasPrefix("</") {
                if let idx = colorStack.lastIndex(of: color) {
                    colorStack.remove(at: idx)
                }
            } else {
                colorStack.append(color)
            }
            cursor = fullRange.location + fullRange.length
        }

        if cursor < ns.length {
            let tail = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
            if !tail.isEmpty {
                segments.append(ComicTextSegment(text: tail, color: colorStack.last))
                plain.append(tail)
            }
        }

        if segments.isEmpty {
            return (raw, [ComicTextSegment(text: raw, color: nil)])
        }
        return (plain, segments)
    }

    public static func stripTags(_ raw: String) -> String {
        parse(raw).plainText
    }
}

/// Notifications posted whenever translation availability, settings, or language changes.
public extension Notification.Name {
    static let pixapTranslationStateDidChange = Notification.Name("pixap.translation.stateDidChange")
    static let pixapTranslationCacheDidClear = Notification.Name("pixap.translation.cacheDidClear")
}
