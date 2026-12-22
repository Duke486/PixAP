import Foundation

// MARK: - Cross-Platform Sensitive AI Translation Policy & Secondary Provider Routing

// 用户决策：翻译设置新增两项配置：
// 1. 「允许 AI 翻译敏感内容」（老用户升级默认开启，新安装默认关闭；小字提示服务商风险）；
// 2. 现有「AI 服务商设置」折叠项下方新增「敏感内容发至另一个 AI 服务」，开启后在其下方展示新的折叠项「敏感内容 AI 服务商」。

public struct AIProviderEndpointConfig: Equatable, Hashable, Sendable, Codable {
    public let baseURL: String
    public let model: String
    public let apiKey: String

    public init(baseURL: String, model: String, apiKey: String) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool {
        !baseURL.isEmpty && !model.isEmpty && !apiKey.isEmpty
    }
}

public enum SensitiveTranslationRouteDecision: Equatable, Sendable {
    /// Proceed with the primary AI provider.
    case usePrimary(AIProviderEndpointConfig)
    /// Route sensitive content to the dedicated secondary AI provider.
    case useSecondary(AIProviderEndpointConfig)
    /// Sensitive content translation is disallowed by user setting; do not send to remote AI.
    case blockedByPolicy
    /// User enabled secondary routing, but the secondary provider is not fully configured yet.
    case secondaryNotConfigured
}

public enum SensitiveTranslationRouter {
    /// Resolves which remote AI provider (if any) should handle a translation request.
    /// Non-sensitive requests always use the primary provider.
    /// Sensitive requests (`isSensitive == true`):
    /// - When `allowSensitiveAI == false`, returns `.blockedByPolicy` (remote AI must NOT be called).
    /// - When `routeSensitiveToSecondary == true`, routes strictly to `secondary` (never leaks to `primary`
    ///   even if `secondary` is incomplete — returns `.secondaryNotConfigured` instead).
    /// - Otherwise uses `primary`.
    public static func resolve(
        isSensitive: Bool,
        allowSensitiveAI: Bool,
        routeSensitiveToSecondary: Bool,
        primary: AIProviderEndpointConfig,
        secondary: AIProviderEndpointConfig?
    ) -> SensitiveTranslationRouteDecision {
        guard isSensitive else {
            return .usePrimary(primary)
        }
        guard allowSensitiveAI else {
            return .blockedByPolicy
        }
        if routeSensitiveToSecondary {
            if let secondary, secondary.isConfigured {
                return .useSecondary(secondary)
            }
            return .secondaryNotConfigured
        }
        return .usePrimary(primary)
    }
}

/// Keychain storage for the optional secondary AI provider dedicated to sensitive content.
/// Uses the same atomic `SecItemUpdate` -> `SecItemAdd` pattern via `PixAPKeychainSupport`.
public enum SecondaryTranslationKeychain {
    public static let service = "com.duke486.pixap.ai_translation"
    public static let account = "secondary_sensitive_api_key"

    @discardableResult
    public static func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteAPIKey()
        }
        return PixAPKeychainSupport.writeData(
            Data(trimmed.utf8),
            service: service,
            account: account
        )
    }

    public static func loadAPIKey() -> String {
        switch PixAPKeychainSupport.readDataOutcome(service: service, account: account) {
        case .data(let data):
            return String(data: data, encoding: .utf8) ?? ""
        case .notFound, .failure:
            return ""
        }
    }

    @discardableResult
    public static func deleteAPIKey() -> Bool {
        PixAPKeychainSupport.deleteData(service: service, account: account)
    }

    public static var hasAPIKey: Bool {
        !loadAPIKey().isEmpty
    }
}

/// Mode-isolated in-memory + Keychain vault for the optional secondary AI provider API key.
/// - Live mode lazily loads once from `SecondaryTranslationKeychain` (avoiding hot-path Keychain IPC)
///   and writes through to Keychain on change.
/// - DemoMode strictly reads/writes an isolated in-memory slot and NEVER touches or deletes the real Keychain.
public final class SecondaryTranslationKeyVault: @unchecked Sendable {
    public static let shared = SecondaryTranslationKeyVault()

    private let lock = NSLock()
    private let loadFromKeychain: () -> String
    private let saveToKeychain: (String) -> Bool
    private var liveLoaded = false
    private var liveCachedKey = ""
    private var demoCachedKey = ""

    public init(
        loadFromKeychain: @escaping () -> String = { SecondaryTranslationKeychain.loadAPIKey() },
        saveToKeychain: @escaping (String) -> Bool = { SecondaryTranslationKeychain.save(apiKey: $0) }
    ) {
        self.loadFromKeychain = loadFromKeychain
        self.saveToKeychain = saveToKeychain
    }

    public func load(isDemoMode: Bool) -> String {
        lock.withLock {
            if isDemoMode {
                return demoCachedKey
            }
            if !liveLoaded {
                liveCachedKey = loadFromKeychain()
                liveLoaded = true
            }
            return liveCachedKey
        }
    }

    @discardableResult
    public func save(_ apiKey: String, isDemoMode: Bool) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if isDemoMode {
            lock.withLock {
                demoCachedKey = trimmed
            }
            return true
        }
        let needsWrite: Bool = lock.withLock {
            if liveLoaded && liveCachedKey == trimmed {
                return false
            }
            return true
        }
        guard needsWrite else { return true }
        let ok = saveToKeychain(trimmed)
        if ok {
            lock.withLock {
                liveCachedKey = trimmed
                liveLoaded = true
            }
        }
        return ok
    }

    public func clearDemoKey() {
        lock.withLock {
            demoCachedKey = ""
        }
    }
}
