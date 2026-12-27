import Foundation

// MARK: - Translation Sensitive Policy Bridge (keeps monolithic Translation files under line ceilings)

public extension TranslationSettingsStore {
    private func notifySensitiveRoutingDidChange() {
        TranslationCircuitBreaker.shared.reset(for: .secondary)
        if publishesToBridge {
            _ = self.snapshot
        }
        objectWillChange.send()
        Task {
            await TranslationCacheStore.shared.clearNegativeEntries()
            await MainActor.run {
                NotificationCenter.default.post(name: .pixapTranslationStateDidChange, object: self)
            }
        }
    }

    var allowSensitiveAI: Bool {
        get { PixAPRuntime.shared.settings.aiAllowSensitiveTranslation }
        set {
            guard newValue != PixAPRuntime.shared.settings.aiAllowSensitiveTranslation else { return }
            PixAPRuntime.shared.settings.aiAllowSensitiveTranslation = newValue
            notifySensitiveRoutingDidChange()
        }
    }

    var routeSensitiveToSecondary: Bool {
        get { PixAPRuntime.shared.settings.aiRouteSensitiveToSecondary }
        set {
            guard newValue != PixAPRuntime.shared.settings.aiRouteSensitiveToSecondary else { return }
            PixAPRuntime.shared.settings.aiRouteSensitiveToSecondary = newValue
            notifySensitiveRoutingDidChange()
        }
    }

    var secondaryBaseURL: String {
        get { PixAPRuntime.shared.settings.aiSecondaryBaseURL }
        set {
            guard newValue != PixAPRuntime.shared.settings.aiSecondaryBaseURL else { return }
            PixAPRuntime.shared.settings.aiSecondaryBaseURL = newValue
            notifySensitiveRoutingDidChange()
        }
    }

    var secondaryModel: String {
        get { PixAPRuntime.shared.settings.aiSecondaryModel }
        set {
            guard newValue != PixAPRuntime.shared.settings.aiSecondaryModel else { return }
            PixAPRuntime.shared.settings.aiSecondaryModel = newValue
            notifySensitiveRoutingDidChange()
        }
    }

    var hasSecondaryAPIKey: Bool {
        !loadSecondaryAPIKey().isEmpty
    }

    @discardableResult
    func saveSecondaryAPIKey(_ key: String) -> Bool {
        let previous = loadSecondaryAPIKey()
        let ok = SecondaryTranslationKeyVault.shared.save(key, isDemoMode: isDemoMode)
        if ok && loadSecondaryAPIKey() != previous {
            notifySensitiveRoutingDidChange()
        }
        return ok
    }

    func loadSecondaryAPIKey() -> String {
        SecondaryTranslationKeyVault.shared.load(isDemoMode: isDemoMode)
    }
}

public extension OpenAICompatibleClient {
    enum ResolvedBatchRoute: Sendable {
        case proceed(TranslationConfigSnapshot)
        case earlyReturn(TranslationBatchResponse)
    }

    enum ResolvedStreamRoute: Sendable {
        case proceed(TranslationConfigSnapshot)
        case earlyReturn(content: String, usage: TranslationUsageMetrics, usedAppleOffline: Bool)
    }

    func resolveStreamRoute(
        excerpt: String,
        isSensitive: Bool,
        config: TranslationConfigSnapshot,
        onDelta: @Sendable (String) -> Void
    ) async throws -> ResolvedStreamRoute {
        switch config.routeDecision(isSensitive: isSensitive) {
        case .usePrimary:
            return .proceed(config)
        case .useSecondary(let secondary):
            return .proceed(config.applying(provider: secondary))
        case .blockedByPolicy:
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack,
               let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                onDelta(local)
                return .earlyReturn(content: local, usage: .zero, usedAppleOffline: true)
            }
            throw TranslationClientError.invalidConfiguration("当前设置不允许远程 AI 翻译特定内容")
        case .secondaryNotConfigured:
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack,
               let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                onDelta(local)
                return .earlyReturn(content: local, usage: .zero, usedAppleOffline: true)
            }
            throw TranslationClientError.invalidConfiguration("未完整配置独立 AI 服务商")
        }
    }

    func resolveBatchRoute(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        isSensitive: Bool,
        config: TranslationConfigSnapshot,
        onPartialItem: (@Sendable (Int, String) -> Void)?
    ) async -> ResolvedBatchRoute {
        switch config.routeDecision(isSensitive: isSensitive) {
        case .usePrimary:
            return .proceed(config)
        case .useSecondary(let secondary):
            return .proceed(config.applying(provider: secondary))
        case .blockedByPolicy, .secondaryNotConfigured:
            if config.appleNativeFallbackEnabled && config.hasInstalledAppleOfflinePack {
                let translated = await AppleNativeTranslationEngine.shared.translateBatch(
                    items: items,
                    targetLanguage: targetLanguage,
                    onPartialItem: onPartialItem
                )
                return .earlyReturn(
                    TranslationBatchResponse(
                        translationsByID: translated,
                        refusedIDs: [],
                        usage: .zero,
                        appleFallbackIDs: Set(translated.keys)
                    )
                )
            }
            return .earlyReturn(
                TranslationBatchResponse(
                    translationsByID: [:],
                    refusedIDs: [],
                    usage: .zero,
                    policyBlockedIDs: Set(items.map(\.id))
                )
            )
        }
    }

    func resolveImageRoute(
        isSensitive: Bool,
        config: TranslationConfigSnapshot
    ) throws -> TranslationConfigSnapshot {
        switch config.routeDecision(isSensitive: isSensitive) {
        case .usePrimary:
            return config
        case .useSecondary(let secondary):
            return config.applying(provider: secondary)
        case .blockedByPolicy:
            throw TranslationClientError.invalidConfiguration("当前设置不允许远程 AI 翻译特定内容")
        case .secondaryNotConfigured:
            throw TranslationClientError.invalidConfiguration("未完整配置独立 AI 服务商")
        }
    }
}
