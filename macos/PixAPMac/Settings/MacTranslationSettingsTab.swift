import AppKit
import PixAPCore
import SwiftUI
import Translation

// MARK: - AI Translation Settings Tab (Round 7 1:1 Parity)

struct MacTranslationSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState
    @ObservedObject private var settings = TranslationSettingsStore.shared
    @ObservedObject private var usage = TranslationUsageTracker.shared

    @State private var apiKeyInput: String = TranslationSettingsStore.shared.snapshot.apiKey
    @State private var lastPersistedAPIKey: String = TranslationSettingsStore.shared.snapshot.apiKey
    @State private var apiKeySaveTask: Task<Void, Never>?

    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var isTestingVision = false
    @State private var visionTestMessage: String?
    @State private var visionTestSucceeded = false

    @State private var cacheEntryCount = 0
    @State private var showClearCacheConfirm = false
    @State private var isRecheckingPacks = false
    @State private var appleDownloadConfig: TranslationSession.Configuration?
    @State private var activeDownloadPairID: String?
    @State private var activeDownloadToken = UUID()

    private var language: AppLanguage { appState.runtime.settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private var hasCustomAI: Bool {
        settings.hasAPIKey
            || !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || settings.isDemoMode
    }

    private var applePairs: [AppleTranslationPair] {
        AppleTranslationPair.keyPairs(for: settings.currentLanguage)
    }

    var body: some View {
        let _ = appState.settingsRevision

        Group {
            if !settings.isFeatureAvailable {
                ContentUnavailableView(
                    t("translation_title", "翻译"),
                    systemImage: "translate",
                    description: Text(t("translation_unavailable_in_japanese", "当前界面语言为日语，无需启用翻译。"))
                )
            } else {
                Form {
                    masterSection
                    if settings.isEnabled {
                        appleOfflineSection
                        customAIProviderSection
                        MacTranslationSpecificRoutingSection(
                            settings: settings,
                            l10n: { t($0, $1) },
                            onCopy: { appState.showToast(t("copied_to_clipboard", "已复制到剪贴板")) }
                        )
                        translationScopeSection
                        usageAndCacheSection
                    } else if cacheEntryCount > 0 {
                        disabledCacheSection
                    }
                }
                .formStyle(.grouped)
            }
        }
        .task {
            hydratePrimaryKey()
            cacheEntryCount = await TranslationService.shared.cacheEntryCount()
            await settings.refreshAppleOfflineAvailability()
        }
        .onChange(of: settings.baseURL) { _, _ in
            testStatusMessage = nil
            visionTestMessage = nil
        }
        .onChange(of: settings.model) { _, _ in
            testStatusMessage = nil
            visionTestMessage = nil
        }
        .onChange(of: settings.isDemoMode) { _, _ in
            hydratePrimaryKey()
        }
        .onDisappear {
            flushAPIKeyInputIfNeeded()
        }
        .translationTask(appleDownloadConfig) { session in
            let token = await MainActor.run { activeDownloadToken }
            var prepareError: Error?
            do {
                try await session.prepareTranslation()
            } catch {
                prepareError = error
            }
            await settings.refreshAppleOfflineAvailability()
            await MainActor.run {
                guard activeDownloadToken == token else { return }
                activeDownloadPairID = nil
                appleDownloadConfig = nil
                if let prepareError, !Task.isCancelled {
                    appState.showToast(prepareError.localizedDescription, isError: true)
                }
            }
        }
        .confirmationDialog(
            t("translation_clear_cache_confirm_title", "清空翻译缓存？"),
            isPresented: $showClearCacheConfirm,
            titleVisibility: .visible
        ) {
            Button(t("translation_clear_cache_confirm_action", "清空缓存"), role: .destructive) {
                Task {
                    await TranslationService.shared.clearCache()
                    cacheEntryCount = await TranslationService.shared.cacheEntryCount()
                    appState.showToast(t("translation_clear_cache", "已清空翻译缓存"))
                }
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        }
    }

    // MARK: - Master Switch

    private var masterSection: some View {
        Section {
            Toggle(t("translation_enable", "启用翻译"), isOn: $settings.isEnabled)
        } footer: {
            if let broken = settings.circuitBrokenMessage {
                Text(broken).foregroundStyle(.orange)
            } else if !settings.isEnabled {
                Text(t("translation_enable_footer", "自动翻译外语标题、简介、评论与小说"))
            }
        }
    }

    // MARK: - Apple Native Offline Translation

    private var appleOfflineSection: some View {
        // 用户决策：接入 Apple 原生离线翻译作为默认离线引擎，并在自定义 AI 不可用时自动切换；底部保持精简说明。
        Section {
            Toggle(t("translation_apple_offline", "Apple 离线翻译"), isOn: $settings.appleNativeFallbackEnabled)

            if settings.appleNativeFallbackEnabled {
                ForEach(applePairs) { pair in
                    let status = settings.applePairStatuses[pair.id] ?? .unknown
                    LabeledContent("\(localizedLang(pair.sourceCode, pair.sourceDisplayName)) → \(localizedTargetName)") {
                        HStack(spacing: 8) {
                            if status == .supported {
                                if activeDownloadPairID == pair.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button(t("translation_pack_download", "下载")) {
                                        activeDownloadToken = UUID()
                                        activeDownloadPairID = pair.id
                                        appleDownloadConfig = TranslationSession.Configuration(
                                            source: pair.sourceLanguage,
                                            target: pair.targetLanguage
                                        )
                                    }
                                    .controlSize(.small)
                                    .disabled(activeDownloadPairID != nil)
                                }
                            }
                            statusBadge(for: status)
                        }
                    }
                }

                Button {
                    Task {
                        isRecheckingPacks = true
                        await settings.refreshAppleOfflineAvailability()
                        isRecheckingPacks = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(t("translation_recheck_language_packs", "重新检测语言包"))
                        if isRecheckingPacks {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isRecheckingPacks)
            }
        } header: {
            Text(t("translation_system_offline_section", "系统离线翻译"))
        } footer: {
            Text(t("translation_system_offline_footer", "AI 不可用时使用"))
        }
    }

    // MARK: - Flat Primary AI Provider (Round 7 Exact Order)

    private var customAIProviderSection: some View {
        // 用户决策：AI 翻译配置平铺展示（移除「服务与模型」折叠与「恢复默认」），严格按「API 服务商地址 → API Key → 模型名称 → 最大并发数」排序。
        Section(t("translation_custom_ai_section", "AI 翻译")) {
            MacAIProviderURLRow(
                title: t("translation_provider_endpoint_title", "API 服务商地址"),
                placeholder: TranslationConfigSnapshot.defaultBaseURL,
                baseURL: $settings.baseURL,
                l10n: { t($0, $1) }
            )

            MacAIProviderAPIKeyRow(
                title: t("translation_api_key_label", "API Key"),
                placeholder: t("translation_api_key_placeholder", "输入 API 密钥"),
                apiKey: $apiKeyInput,
                l10n: { t($0, $1) },
                onCopy: { appState.showToast(t("copied_to_clipboard", "已复制到剪贴板")) },
                onCommit: { flushAPIKeyInputIfNeeded() }
            )
            .onChange(of: apiKeyInput) { _, newValue in
                testStatusMessage = nil
                visionTestMessage = nil
                scheduleAPIKeySave(newValue)
            }

            MacAIProviderModelRow(
                title: t("translation_model_name", "模型名称"),
                placeholder: TranslationConfigSnapshot.defaultModel,
                model: $settings.model,
                baseURL: settings.baseURL,
                apiKey: apiKeyInput,
                isDemoMode: settings.isDemoMode,
                l10n: { t($0, $1) },
                onBeforeFetch: { flushAPIKeyInputIfNeeded() }
            )

            Stepper(
                value: $settings.maxConcurrency,
                in: 2...TranslationConfigSnapshot.maxAllowedConcurrency
            ) {
                LabeledContent(t("translation_max_concurrency", "最大并发数")) {
                    Text("\(settings.maxConcurrency)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    runConnectionTest()
                } label: {
                    HStack(spacing: 6) {
                        if isTesting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        Text(t("translation_test_connection", "测试连接"))
                    }
                }
                .disabled(isTesting || isTestingVision || !hasCustomAI)

                if let msg = testStatusMessage {
                    Label(msg, systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(testSucceeded ? Color.secondary : Color.orange)
                        .lineLimit(2)
                }
            }
        }
    }

    // MARK: - Translation Scope

    private var translationScopeSection: some View {
        let isPendingVision = settings.isImageTranslationPendingVerification
        let daysFormat = t("translation_retention_days_format", "%d 天")

        return Section(t("translation_scope_section", "翻译范围")) {
            Toggle(t("translation_translate_comments", "翻译评论区"), isOn: $settings.translateComments)

            if hasCustomAI {
                // 用户决策：切换服务商期间「翻译图片」呈灰态（等同关闭）而非静默关闭，测试通过后自动亮色恢复生效。
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        isOn: Binding(
                            get: { settings.translateImages },
                            set: { handleTranslateImagesToggle($0) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("translation_translate_images", "翻译图片"))
                            Text(t("translation_translate_images_subtitle", "查看大图时，底部显示翻译按钮"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(isPendingVision ? Color.gray : nil)
                    .opacity(isPendingVision ? 0.55 : 1.0)
                    .disabled(isTestingVision || isTesting)

                    if isTestingVision || visionTestMessage != nil || isPendingVision {
                        HStack(spacing: 8) {
                            if isTestingVision {
                                ProgressView().controlSize(.small)
                                Text(t("translation_vision_checking", "正在检测图片支持…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                let resolvedMsg = visionTestMessage ?? (
                                    settings.effectiveVisionSupportStatus == .unsupported
                                        ? t("translation_vision_check_unsupported", "当前模型不支持图片输入")
                                        : t("translation_vision_pending_retest", "服务商已变更，请先测试连接以恢复生效")
                                )
                                let isPositive = visionTestMessage != nil && visionTestSucceeded && !isPendingVision
                                Label(resolvedMsg, systemImage: isPositive ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(isPositive ? Color.secondary : Color.orange)
                                Spacer()
                                Button(t("translation_retest_vision", "重新检测")) {
                                    runVisionSupportCheck(enableOnSuccess: true)
                                }
                                .controlSize(.small)
                                .disabled(isTestingVision || isTesting)
                            }
                        }
                    }
                }

                if settings.translateImages {
                    Toggle(
                        t("translation_auto_translate_images", "翻页自动翻译"),
                        isOn: $settings.autoTranslateImagesOnSwipe
                    )
                    .disabled(isPendingVision)
                    .opacity(isPendingVision ? 0.45 : 1.0)

                    Picker(selection: $settings.imagePrefetchPages) {
                        Text(t("translation_image_prefetch_none", "无")).tag(0)
                        ForEach(1...TranslationSettingsStore.maxImagePrefetchPages, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("translation_image_prefetch_pages", "预先翻译页数"))
                            Text(t("translation_image_prefetch_subtitle", "提前翻译后续页面，翻页更流畅"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isPendingVision || !settings.autoTranslateImagesOnSwipe)
                    .opacity((isPendingVision || !settings.autoTranslateImagesOnSwipe) ? 0.45 : 1.0)
                }

                Toggle(isOn: $settings.novelAdvancedTranslationEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("translation_novel_context_title", "小说上下文增强"))
                        Text(t("translation_novel_context_subtitle", "统一长文人名与专有名词"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(
                    t("translation_memory_retention", "小说上下文缓存"),
                    selection: $settings.novelMemoryRetentionDays
                ) {
                    Text(String(format: daysFormat, 7)).tag(7)
                    Text(String(format: daysFormat, 14)).tag(14)
                    Text(String(format: daysFormat, 30)).tag(30)
                    Text(String(format: daysFormat, 90)).tag(90)
                    Text(t("translation_retention_forever", "永久")).tag(0)
                }
                .disabled(!settings.novelAdvancedTranslationEnabled)
                .opacity(settings.novelAdvancedTranslationEnabled ? 1.0 : 0.45)
                .onChange(of: settings.novelMemoryRetentionDays) { _, newDays in
                    Task { await NovelMemoryStore.shared.pruneExpired(retentionDays: newDays) }
                }
            }
        }
    }

    // MARK: - Usage Stats & Cache Management

    private var usageAndCacheSection: some View {
        Section(t("translation_cache_and_stats_section", "用量统计与缓存管理")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                MacTranslationStatCard(
                    title: t("translation_stat_total_usage", "累计用量"),
                    value: formatCount(usage.totalTokens),
                    subtitle: String(format: t("translation_stat_requests_format", "请求 %@ 次"), formatCount(usage.apiRequests)),
                    symbol: "sparkles",
                    tint: .blue
                )
                MacTranslationStatCard(
                    title: t("translation_stat_input_output", "输入 / 输出"),
                    value: formatCount(usage.promptTokens),
                    subtitle: String(format: t("translation_stat_output_format", "输出 %@"), formatCount(usage.completionTokens)),
                    symbol: "arrow.left.arrow.right.circle.fill",
                    tint: .indigo
                )
                MacTranslationStatCard(
                    title: t("translation_stat_cache_hit_rate", "缓存命中率"),
                    value: "\(usage.prefixCacheHitRatePercent)%",
                    subtitle: String(format: t("translation_stat_hits_format", "命中 %@"), formatCount(usage.promptCacheHitTokens)),
                    symbol: "bolt.circle.fill",
                    tint: .teal
                )
                MacTranslationStatCard(
                    title: t("translation_stat_local_cache", "本地缓存"),
                    value: formatCount(usage.localCacheHits),
                    subtitle: String(format: t("translation_cache_count_format", "%d 条"), cacheEntryCount),
                    symbol: "checkmark.seal.fill",
                    tint: .green
                )
            }
            .padding(.vertical, 4)

            HStack(spacing: 12) {
                Button(role: .destructive) {
                    showClearCacheConfirm = true
                } label: {
                    Label(t("translation_clear_cache", "清空翻译缓存"), systemImage: "trash")
                }

                Spacer()

                if usage.totalTokens > 0 || usage.localCacheHits > 0 {
                    Button {
                        usage.reset()
                        appState.showToast(t("translation_reset_usage", "已重置用量统计"))
                    } label: {
                        Label(t("translation_reset_usage", "重置用量统计"), systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
    }

    private var disabledCacheSection: some View {
        Section(t("translation_cache_section", "缓存")) {
            LabeledContent(t("translation_local_cache", "本地译文缓存")) {
                Text(String(format: t("translation_cache_count_format", "%d 条"), cacheEntryCount))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Button(role: .destructive) {
                showClearCacheConfirm = true
            } label: {
                Label(t("translation_clear_cache", "清空翻译缓存"), systemImage: "trash")
            }
        }
    }

    // MARK: - Actions & Helpers

    private func hydratePrimaryKey() {
        let key = settings.snapshot.apiKey
        apiKeyInput = key
        lastPersistedAPIKey = key
    }

    private func scheduleAPIKeySave(_ rawValue: String) {
        apiKeySaveTask?.cancel()
        apiKeySaveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            commitAPIKeyInput(rawValue)
        }
    }

    private func flushAPIKeyInputIfNeeded() {
        apiKeySaveTask?.cancel()
        apiKeySaveTask = nil
        commitAPIKeyInput(apiKeyInput)
    }

    private func commitAPIKeyInput(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastPersistedAPIKey || settings.circuitBrokenMessage != nil else { return }
        if settings.updateAPIKey(trimmed) {
            lastPersistedAPIKey = trimmed
        } else {
            testSucceeded = false
            testStatusMessage = t("translation_api_key_save_failed", "密钥保存失败，请重试")
        }
    }

    private func runConnectionTest() {
        flushAPIKeyInputIfNeeded()
        isTesting = true
        testStatusMessage = nil
        visionTestMessage = nil
        Task {
            do {
                let res = try await TranslationService.shared.testConnection()
                testSucceeded = true
                switch res.visionSupport {
                case .supported:
                    testStatusMessage = String(format: t("translation_test_success_vision_format", "连接成功 · %d ms · 支持图片"), res.latencyMs)
                case .unsupported:
                    testStatusMessage = String(format: t("translation_test_success_text_only_format", "连接成功 · %d ms · 仅支持文本"), res.latencyMs)
                case .unknown:
                    testStatusMessage = String(format: t("translation_test_success_simple_format", "连接成功 · %d ms"), res.latencyMs)
                }
            } catch let err as TranslationClientError {
                testSucceeded = false
                testStatusMessage = localizedClientError(err)
            } catch {
                testSucceeded = false
                testStatusMessage = String(format: t("translation_test_failed_format", "连接失败：%@"), error.localizedDescription)
            }
            isTesting = false
        }
    }

    private func handleTranslateImagesToggle(_ desiredOn: Bool) {
        guard desiredOn else {
            settings.translateImages = false
            visionTestMessage = nil
            return
        }
        flushAPIKeyInputIfNeeded()
        guard hasCustomAI else {
            settings.translateImages = false
            return
        }
        if settings.effectiveVisionSupportStatus == .supported {
            visionTestMessage = nil
            settings.translateImages = true
            return
        }
        settings.translateImages = false
        runVisionSupportCheck(enableOnSuccess: true)
    }

    private func runVisionSupportCheck(enableOnSuccess: Bool) {
        flushAPIKeyInputIfNeeded()
        guard !isTestingVision, hasCustomAI else { return }
        let wasAlreadyEnabled = settings.translateImages
        isTestingVision = true
        visionTestMessage = nil
        Task {
            do {
                let status = try await TranslationService.shared.testVisionSupport()
                if status == .supported {
                    visionTestSucceeded = true
                    visionTestMessage = t("translation_vision_check_passed", "当前模型支持图片输入")
                    if enableOnSuccess { settings.translateImages = true }
                } else {
                    visionTestSucceeded = false
                    if !wasAlreadyEnabled { settings.translateImages = false }
                    visionTestMessage = t("translation_vision_check_unsupported", "当前模型不支持图片输入")
                }
            } catch let err as TranslationClientError {
                visionTestSucceeded = false
                if enableOnSuccess && !wasAlreadyEnabled { settings.translateImages = false }
                visionTestMessage = localizedClientError(err)
            } catch {
                visionTestSucceeded = false
                if enableOnSuccess && !wasAlreadyEnabled { settings.translateImages = false }
                visionTestMessage = String(format: t("translation_test_failed_format", "连接失败：%@"), error.localizedDescription)
            }
            isTestingVision = false
        }
    }

    private func localizedClientError(_ err: TranslationClientError) -> String {
        switch err {
        case .unauthorized(_, let msg): return String(format: t("translation_error_invalid_key_format", "密钥无效：%@"), msg)
        case .rateLimited: return t("translation_error_rate_limited", "请求过于频繁，请稍后再试")
        case .invalidConfiguration(let msg): return msg
        case .contentFiltered(let msg): return String(format: t("translation_error_content_filtered_format", "内容被服务拦截：%@"), msg)
        case .visionUnsupported: return t("translation_vision_check_unsupported", "当前模型不支持图片输入")
        case .transientNetwork(let msg): return String(format: t("translation_error_network_format", "网络错误：%@"), msg)
        case .invalidResponse(let msg): return String(format: t("translation_error_invalid_response_format", "返回格式异常：%@"), msg)
        }
    }

    private var localizedTargetName: String {
        switch settings.currentLanguage {
        case .enUS: return localizedLang("en", "英语")
        case .zhCN: return localizedLang("zh-Hans", "中文")
        case .zhTW: return localizedLang("zh-Hant", "繁体中文")
        case .ja: return localizedLang("ja", "日语")
        case .ko: return localizedLang("ko", "韩语")
        }
    }

    private func localizedLang(_ code: String, _ fallback: String) -> String {
        switch code {
        case "ja": return t("translation_lang_ja", "日语")
        case "en": return t("translation_lang_en", "英语")
        case "ko": return t("translation_lang_ko", "韩语")
        case "zh-Hans": return t("translation_lang_zh_hans", "中文")
        case "zh-Hant": return t("translation_lang_zh_hant", "繁体中文")
        default: return fallback
        }
    }

    private func statusBadge(for status: AppleLanguagePackStatus) -> some View {
        let (title, color): (String, Color) = {
            switch status {
            case .installed: return (t("translation_pack_installed", "已安装"), .green)
            case .supported: return (t("translation_pack_available", "可下载"), .accentColor)
            case .unsupported: return (t("translation_pack_unsupported", "不支持"), .secondary)
            case .unknown: return (t("translation_pack_checking", "检测中"), .secondary)
            }
        }()
        return Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func formatCount(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.2fM", Double(value) / 1_000_000.0) }
        if value >= 10_000 { return String(format: "%.1fK", Double(value) / 1_000.0) }
        return "\(value)"
    }
}
