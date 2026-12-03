import CryptoKit
import Foundation
import PixAPCore

/// Maps PixAP's persisted `AppLanguage` setting to a translation target policy.
///   0: en-US, 1: zh-CN, 2: zh-TW, 3: ja, 4: ko
enum AppLanguagePolicy: Int, CaseIterable, Sendable {
    case enUS = 0
    case zhCN = 1
    case zhTW = 2
    case ja = 3
    case ko = 4

    static let defaultLanguageIndex = AppLanguage.zhCN.rawValue

    init(language: AppLanguage) {
        self = AppLanguagePolicy(rawValue: language.rawValue) ?? .zhCN
    }

    static func current(defaults: UserDefaults = .standard) -> AppLanguagePolicy {
        if defaults === UserDefaults.standard {
            return AppLanguagePolicy(language: PixAPRuntime.shared.settings.language)
        }
        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: nil)
        return AppLanguagePolicy(language: store.language)
    }

    var isJapanese: Bool { self == .ja }

    /// Stable target language identifier used in cache keys and prompts.
    var code: String {
        switch self {
        case .enUS: return "en-US"
        case .zhCN: return "zh-CN"
        case .zhTW: return "zh-TW"
        case .ja: return "ja"
        case .ko: return "ko"
        }
    }

    /// Clear instruction label for the LLM prompt.
    var promptTargetName: String {
        switch self {
        case .enUS: return "Natural English"
        case .zhCN: return "Simplified Chinese (简体中文)"
        case .zhTW: return "Traditional Chinese (繁體中文)"
        case .ja: return "Japanese"
        case .ko: return "Korean (한국어)"
        }
    }

    var isChinese: Bool {
        self == .zhCN || self == .zhTW
    }
}

/// Scheduling priority matching PixAP UX latency expectations:
/// - `critical` (P0): detail title & first caption chunk — dispatched immediately without waiting for batching.
/// - `high` (P1): comments, artist bio, spotlight description/tags, missing detail tags, search suggestions.
/// - `normal` (P2): waterfall card titles, search trend tags, spotlight featured work titles.
enum TranslationPriority: Int, Comparable, Sendable {
    case critical = 0
    case high = 1
    case normal = 2

    static func < (lhs: TranslationPriority, rhs: TranslationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Lightweight per-page context attached to captions, comments, and missing tags.
/// Adds ~30–60 input tokens with 0 extra RTT while dramatically improving ACGN & Pixiv accuracy.
struct TranslationContext: Equatable, Hashable, Sendable {
    let artworkTitle: String?
    let knownTags: [String]
    let isR18: Bool

    static let none = TranslationContext(artworkTitle: nil, knownTags: [], isR18: false)

    init(artworkTitle: String? = nil, knownTags: [String] = [], isR18: Bool = false) {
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

    var hasSemanticContext: Bool {
        artworkTitle != nil || !knownTags.isEmpty
    }

    /// Concise single-line context header injected into the user message.
    var promptHeader: String? {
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
    var fingerprint: String {
        guard artworkTitle != nil, let header = promptHeader else { return "" }
        let digest = SHA256.hash(data: Data(header.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

/// Result returned to UI callers.
enum TranslationResult: Equatable, Sendable {
    case translated(text: String, fromCache: Bool)
    case skipped
    case fallbackOriginal
}

/// Cancellable handle returned to UI controllers & reusable cells.
final class TranslationHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var cancelAction: (() -> Void)?

    init(onCancel: @escaping () -> Void = {}) {
        self.cancelAction = onCancel
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func setCancelAction(_ action: @escaping () -> Void) {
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

    func cancel() {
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

    static var noop: TranslationHandle { TranslationHandle() }
}

/// Immutable snapshot of translation configuration passed into the networking/scheduler layers.
struct TranslationConfigSnapshot: Equatable, Sendable {
    static let defaultBaseURL = "https://api.deepseek.com"
    static let defaultModel = "deepseek-flash"
    static let defaultMaxConcurrency = 15
    static let maxAllowedConcurrency = 24
    static let promptVersion = "v3"

    let isEnabled: Bool
    let translateComments: Bool
    let novelAdvancedTranslationEnabled: Bool
    let novelMemoryRetentionDays: Int
    let baseURL: String
    let model: String
    let maxConcurrency: Int
    let targetLanguage: AppLanguagePolicy
    let apiKey: String
    let isDemoMode: Bool

    var isFeatureAvailable: Bool {
        !targetLanguage.isJapanese
    }

    /// True when either a real API key is configured or DemoMode offline simulation is active.
    var canTranslate: Bool {
        guard isFeatureAvailable, isEnabled else { return false }
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return isDemoMode
    }

    var usesDemoMock: Bool {
        isDemoMode && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var resolvedEndpointURL: URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? Self.defaultBaseURL : trimmed
        let stripped = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        if stripped.hasSuffix("/chat/completions") {
            return URL(string: stripped)
        }
        if stripped.hasSuffix("/v1") {
            return URL(string: stripped + "/chat/completions")
        }
        return URL(string: stripped + "/chat/completions")
    }
}

/// Notifications posted whenever translation availability, settings, or language changes.
extension Notification.Name {
    static let pixapTranslationStateDidChange = Notification.Name("pixap.translation.stateDidChange")
    static let pixapTranslationCacheDidClear = Notification.Name("pixap.translation.cacheDidClear")
}
