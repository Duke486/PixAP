import PixAPCore
import SwiftUI
import Translation

// 用户决策：翻译设置页采用层级递进布局，文案极简克制，不出现开发者文档术语。
/// Native SwiftUI settings screen for Translation hosted inside `MoreRootView`.
/// Automatically hidden when the client language is Japanese (`ja`).
struct AITranslationSettingsView: View {
    @ObservedObject private var settings = TranslationSettingsStore.shared
    @ObservedObject private var usage = TranslationUsageTracker.shared

    @State private var apiKeyInput: String = TranslationKeychain.loadAPIKey()
    @State private var showAPIKey = false
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var showAdvanced = false
    @State private var cacheEntryCount = 0
    @State private var showClearCacheConfirm = false
    @State private var appleDownloadConfig: TranslationSession.Configuration?
    @State private var isPreparingApplePack = false

    private var applePairs: [AppleTranslationPair] {
        AppleTranslationPair.keyPairs(for: settings.currentLanguage)
    }

    private var firstDownloadablePair: AppleTranslationPair? {
        applePairs.first { pair in
            let st = settings.applePairStatuses[pair.id] ?? .unknown
            return st == .supported || st == .unknown
        }
    }

    private var hasCustomAI: Bool {
        settings.hasAPIKey || settings.isDemoMode
    }

    private var showUsageCards: Bool {
        usage.totalTokens > 0 || settings.hasAPIKey
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    private func localizedLanguageName(code: String, fallback: String) -> String {
        switch code {
        case "ja": return l10n("translation_lang_ja", fallback: "日语")
        case "en": return l10n("translation_lang_en", fallback: "英语")
        case "ko": return l10n("translation_lang_ko", fallback: "韩语")
        case "zh-Hans": return l10n("translation_lang_zh_hans", fallback: "中文")
        case "zh-Hant": return l10n("translation_lang_zh_hant", fallback: "繁体中文")
        default: return fallback
        }
    }

    private func localizedPairTitle(_ pair: AppleTranslationPair) -> String {
        let source = localizedLanguageName(code: pair.sourceCode, fallback: pair.sourceDisplayName)
        let targetCode: String
        switch settings.currentLanguage {
        case .enUS: targetCode = "en"
        case .zhCN: targetCode = "zh-Hans"
        case .zhTW: targetCode = "zh-Hant"
        case .ja: targetCode = "ja"
        case .ko: targetCode = "ko"
        }
        let target = localizedLanguageName(code: targetCode, fallback: pair.targetDisplayName)
        return "\(source) → \(target)"
    }

    private func localizedStatusBadgeTitle(for status: AppleLanguagePackStatus) -> String {
        switch status {
        case .installed: return l10n("translation_pack_installed", fallback: "已安装")
        case .supported: return l10n("translation_pack_available", fallback: "可下载")
        case .unsupported: return l10n("translation_pack_unsupported", fallback: "不支持")
        case .unknown: return l10n("translation_pack_checking", fallback: "检测中")
        }
    }

    private var activeEngineSummary: String {
        if settings.hasAPIKey {
            if settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack {
                return l10n(
                    "translation_engine_summary_custom_with_offline",
                    fallback: "当前：自定义 AI（不可用时切换系统离线翻译）"
                )
            }
            return l10n("translation_engine_summary_custom", fallback: "当前：自定义 AI")
        }
        if settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack {
            return l10n("translation_engine_summary_apple_offline", fallback: "当前：Apple 系统离线翻译")
        }
        if settings.isDemoMode {
            return l10n("translation_engine_summary_demo", fallback: "当前：演示模式")
        }
        return l10n("translation_engine_summary_unconfigured", fallback: "请下载系统离线语言包或填写 AI 密钥")
    }

    var body: some View {
        List {
            // MARK: - Section 1: Master Switch
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Label(l10n("translation_enable", fallback: "启用翻译"), systemImage: "translate")
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("ai-translation-master-toggle")
            } footer: {
                if let broken = settings.circuitBrokenMessage {
                    Text(broken)
                        .foregroundStyle(.orange)
                } else if !settings.isEnabled {
                    Text(l10n("translation_enable_footer", fallback: "自动翻译外语标题、简介、评论与小说"))
                } else {
                    Text(activeEngineSummary)
                }
            }

            if settings.isEnabled {
                // MARK: - Section 2: System Offline Translation
                // 用户决策：接入 Apple 原生离线翻译作为默认离线引擎，并在自定义 AI 不可用时自动切换。
                Section {
                    Toggle(isOn: $settings.appleNativeFallbackEnabled) {
                        Label(
                            l10n("translation_apple_offline", fallback: "Apple 离线翻译"),
                            systemImage: "iphone.gen3.radiowaves.left.and.right"
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("ai-translation-apple-native-toggle")

                    if settings.appleNativeFallbackEnabled {
                        ForEach(applePairs) { pair in
                            let status = settings.applePairStatuses[pair.id] ?? .unknown
                            HStack(spacing: 10) {
                                Text(localizedPairTitle(pair))
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                appleStatusBadge(for: status)
                                if status == .supported {
                                    Button(l10n("translation_download_button", fallback: "下载")) {
                                        requestAppleLanguagePackDownload(pair: pair)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .disabled(isPreparingApplePack)
                                }
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        }

                        Button {
                            if let targetPair = firstDownloadablePair {
                                requestAppleLanguagePackDownload(pair: targetPair)
                            } else {
                                refreshAppleLanguagePacks()
                            }
                        } label: {
                            HStack {
                                Label(
                                    firstDownloadablePair != nil
                                        ? l10n("translation_download_offline_pack", fallback: "下载离线语言包")
                                        : l10n("translation_recheck_language_packs", fallback: "重新检测语言包"),
                                    systemImage: firstDownloadablePair != nil ? "arrow.down.circle" : "arrow.clockwise.circle"
                                )
                                Spacer()
                                if isPreparingApplePack {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                        }
                        .disabled(isPreparingApplePack)
                        .listRowBackground(Color.pixapCardBackground)
                        .accessibilityIdentifier("ai-translation-apple-download-button")
                    }
                } header: {
                    Text(l10n("translation_system_offline_section", fallback: "系统离线翻译"))
                } footer: {
                    Text(
                        l10n(
                            "translation_system_offline_footer",
                            fallback: "下载语言包后即可离线翻译；自定义 AI 不可用时也会自动切换。"
                        )
                    )
                }

                // MARK: - Section 3: Custom AI
                Section {
                    HStack(spacing: 8) {
                        Group {
                            if showAPIKey {
                                TextField(
                                    l10n("translation_api_key_placeholder", fallback: "输入 API 密钥（可选）"),
                                    text: $apiKeyInput
                                )
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.callout.monospaced())
                            } else {
                                SecureField(
                                    l10n("translation_api_key_placeholder", fallback: "输入 API 密钥（可选）"),
                                    text: $apiKeyInput
                                )
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.callout.monospaced())
                            }
                        }
                        .onChange(of: apiKeyInput) { _, newValue in
                            settings.updateAPIKey(newValue)
                            testStatusMessage = nil
                        }

                        Button {
                            showAPIKey.toggle()
                        } label: {
                            Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(
                            showAPIKey
                                ? l10n("translation_hide_api_key", fallback: "隐藏密钥")
                                : l10n("translation_show_api_key", fallback: "显示密钥")
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Label(
                                l10n("translation_test_connection", fallback: "测试连接"),
                                systemImage: "bolt.horizontal.circle"
                            )
                            Spacer()
                            if isTesting {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(isTesting || !hasCustomAI)
                    .listRowBackground(Color.pixapCardBackground)

                    if let testStatusMessage {
                        HStack(spacing: 8) {
                            Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(testSucceeded ? .green : .orange)
                            Text(testStatusMessage)
                                .font(.footnote)
                                .foregroundStyle(testSucceeded ? Color.secondary : Color.orange)
                        }
                        .listRowBackground(Color.pixapCardBackground)
                    }

                    DisclosureGroup(
                        l10n("translation_endpoint_and_model", fallback: "接口与模型"),
                        isExpanded: $showAdvanced
                    ) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n("translation_endpoint_url", fallback: "接口地址"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(TranslationConfigSnapshot.defaultBaseURL, text: $settings.baseURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.callout.monospaced())
                        }
                        .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n("translation_model_name", fallback: "模型名称"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(TranslationConfigSnapshot.defaultModel, text: $settings.model)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout.monospaced())
                        }
                        .padding(.vertical, 2)

                        Stepper(value: $settings.maxConcurrency, in: 2...TranslationConfigSnapshot.maxAllowedConcurrency) {
                            HStack {
                                Text(l10n("translation_max_concurrency", fallback: "最大并发数"))
                                Spacer()
                                Text("\(settings.maxConcurrency)")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }

                        Button(l10n("translation_reset_defaults", fallback: "恢复默认")) {
                            settings.resetAdvancedDefaults()
                        }
                        .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.pixapCardBackground)
                } header: {
                    Text(l10n("translation_custom_ai_section", fallback: "自定义 AI"))
                } footer: {
                    Text(l10n("translation_custom_ai_footer", fallback: "填写后优先使用，密钥仅保存在本机钥匙串。"))
                }

                // MARK: - Section 4: Translation Scope
                Section(header: Text(l10n("translation_scope_section", fallback: "翻译范围"))) {
                    Toggle(isOn: $settings.translateComments) {
                        Label(
                            l10n("translation_translate_comments", fallback: "翻译评论区"),
                            systemImage: "bubble.left.and.bubble.right"
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("ai-translation-comments-toggle")

                    if hasCustomAI {
                        Toggle(isOn: $settings.novelAdvancedTranslationEnabled) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n("translation_novel_context_title", fallback: "小说上下文增强"))
                                    Text(l10n("translation_novel_context_subtitle", fallback: "统一长文人名与专有名词"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "book.pages")
                            }
                        }
                        .listRowBackground(Color.pixapCardBackground)
                        .accessibilityIdentifier("ai-translation-novel-advanced-toggle")

                        if settings.novelAdvancedTranslationEnabled {
                            let daysFormat = l10n("translation_retention_days_format", fallback: "%d 天")
                            Picker(selection: $settings.novelMemoryRetentionDays) {
                                Text(String(format: daysFormat, 7)).tag(7)
                                Text(String(format: daysFormat, 14)).tag(14)
                                Text(String(format: daysFormat, 30)).tag(30)
                                Text(String(format: daysFormat, 90)).tag(90)
                                Text(l10n("translation_retention_forever", fallback: "永久")).tag(0)
                            } label: {
                                Label(
                                    l10n("translation_memory_retention", fallback: "记忆保留时长"),
                                    systemImage: "clock.arrow.circlepath"
                                )
                            }
                            .listRowBackground(Color.pixapCardBackground)
                            .accessibilityIdentifier("ai-translation-novel-retention-picker")
                            .onChange(of: settings.novelMemoryRetentionDays) { _, newDays in
                                Task {
                                    await NovelMemoryStore.shared.pruneExpired(retentionDays: newDays)
                                }
                            }
                        }
                    }
                }

                // MARK: - Section 5: Cache & Usage
                if showUsageCards {
                    Section(header: Text(l10n("translation_usage_section", fallback: "用量统计"))) {
                        usageStatsCardGrid
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                Section(
                    header: Text(
                        showUsageCards
                            ? l10n("translation_cache_management_section", fallback: "缓存管理")
                            : l10n("translation_cache_and_stats_section", fallback: "缓存与统计")
                    )
                ) {
                    HStack {
                        Label(l10n("translation_local_cache", fallback: "本地译文缓存"), systemImage: "internaldrive")
                        Spacer()
                        Text(String(format: l10n("translation_cache_count_format", fallback: "%d 条"), cacheEntryCount))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label(l10n("translation_clear_cache", fallback: "清空翻译缓存"), systemImage: "trash")
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    if usage.totalTokens > 0 || usage.localCacheHits > 0 {
                        Button {
                            usage.reset()
                        } label: {
                            Label(
                                l10n("translation_reset_usage", fallback: "重置用量统计"),
                                systemImage: "arrow.counterclockwise"
                            )
                        }
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.pixapCardBackground)
                    }
                }
            } else if cacheEntryCount > 0 {
                Section(header: Text(l10n("translation_cache_section", fallback: "缓存"))) {
                    HStack {
                        Label(l10n("translation_local_cache", fallback: "本地译文缓存"), systemImage: "internaldrive")
                        Spacer()
                        Text(String(format: l10n("translation_cache_count_format", fallback: "%d 条"), cacheEntryCount))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label(l10n("translation_clear_cache", fallback: "清空翻译缓存"), systemImage: "trash")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(l10n("translation_title", fallback: "翻译"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-page-translation")
        .task {
            cacheEntryCount = await TranslationService.shared.cacheEntryCount()
            await settings.refreshAppleOfflineAvailability()
        }
        .translationTask(appleDownloadConfig) { session in
            do {
                try await session.prepareTranslation()
            } catch {
                // User dismissed system sheet or download failed; refresh live status below.
            }
            await TranslationSettingsStore.shared.refreshAppleOfflineAvailability()
            await MainActor.run {
                isPreparingApplePack = false
                appleDownloadConfig = nil
            }
        }
        .confirmationDialog(
            l10n("translation_clear_cache_confirm_title", fallback: "清空所有本地翻译缓存？"),
            isPresented: $showClearCacheConfirm,
            titleVisibility: .visible
        ) {
            Button(l10n("translation_clear_cache_confirm_action", fallback: "清空缓存"), role: .destructive) {
                Task {
                    await TranslationService.shared.clearCache()
                    cacheEntryCount = await TranslationService.shared.cacheEntryCount()
                }
            }
            Button(l10n("cancel", fallback: "取消"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func appleStatusBadge(for status: AppleLanguagePackStatus) -> some View {
        let tint: Color = {
            switch status {
            case .installed: return .green
            case .supported: return .accentColor
            case .unsupported, .unknown: return .secondary
            }
        }()
        let symbol: String = {
            switch status {
            case .installed: return "checkmark.circle.fill"
            case .supported: return "icloud.and.arrow.down"
            case .unsupported: return "nosign"
            case .unknown: return "ellipsis.circle"
            }
        }()
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
            Text(localizedStatusBadgeTitle(for: status))
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }

    private func refreshAppleLanguagePacks() {
        Task {
            isPreparingApplePack = true
            await settings.refreshAppleOfflineAvailability()
            isPreparingApplePack = false
        }
    }

    private func requestAppleLanguagePackDownload(pair: AppleTranslationPair) {
        isPreparingApplePack = true
        let nextConfig = TranslationSession.Configuration(
            source: pair.sourceLanguage,
            target: pair.targetLanguage
        )
        if appleDownloadConfig == nextConfig {
            appleDownloadConfig?.invalidate()
        } else {
            appleDownloadConfig = nextConfig
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testStatusMessage = nil
        Task {
            do {
                let res = try await TranslationService.shared.testConnection()
                testSucceeded = true
                let fmt = l10n("translation_test_success_format", fallback: "连接成功 · %d ms · %@（「%@」）")
                testStatusMessage = String(format: fmt, res.latencyMs, res.model, res.sampleOutput)
            } catch let err as TranslationClientError {
                testSucceeded = false
                switch err {
                case .unauthorized(_, let msg):
                    testStatusMessage = String(format: l10n("translation_error_invalid_key_format", fallback: "密钥无效：%@"), msg)
                case .rateLimited:
                    testStatusMessage = l10n("translation_error_rate_limited", fallback: "请求过于频繁，请稍后再试")
                case .invalidConfiguration(let msg):
                    testStatusMessage = msg
                case .contentFiltered(let msg):
                    testStatusMessage = String(format: l10n("translation_error_content_filtered_format", fallback: "内容被服务拦截：%@"), msg)
                case .transientNetwork(let msg):
                    testStatusMessage = String(format: l10n("translation_error_network_format", fallback: "网络错误：%@"), msg)
                case .invalidResponse(let msg):
                    testStatusMessage = String(format: l10n("translation_error_invalid_response_format", fallback: "返回格式异常：%@"), msg)
                }
            } catch {
                testSucceeded = false
                testStatusMessage = String(
                    format: l10n("translation_test_failed_format", fallback: "连接失败：%@"),
                    error.localizedDescription
                )
            }
            isTesting = false
        }
    }

    private var usageStatsCardGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]
        return LazyVGrid(columns: columns, spacing: 10) {
            UsageStatCard(
                title: l10n("translation_stat_total_usage", fallback: "累计用量"),
                value: formatNumber(usage.totalTokens),
                subtitle: String(
                    format: l10n("translation_stat_requests_format", fallback: "请求 %@ 次"),
                    formatNumber(usage.apiRequests)
                ),
                symbol: "sparkles",
                tint: .blue
            )
            UsageStatCard(
                title: l10n("translation_stat_input_output", fallback: "输入 / 输出"),
                value: formatNumber(usage.promptTokens),
                subtitle: String(
                    format: l10n("translation_stat_output_format", fallback: "输出 %@"),
                    formatNumber(usage.completionTokens)
                ),
                symbol: "arrow.left.arrow.right.circle.fill",
                tint: .indigo
            )
            UsageStatCard(
                title: l10n("translation_stat_cache_hit_rate", fallback: "缓存命中率"),
                value: "\(usage.prefixCacheHitRatePercent)%",
                subtitle: String(
                    format: l10n("translation_stat_hits_format", fallback: "命中 %@"),
                    formatNumber(usage.promptCacheHitTokens)
                ),
                symbol: "bolt.circle.fill",
                tint: .teal
            )
            UsageStatCard(
                title: l10n("translation_stat_local_cache", fallback: "本地缓存"),
                value: formatNumber(usage.localCacheHits),
                subtitle: l10n("translation_stat_saved_requests", fallback: "免重复请求"),
                symbol: "checkmark.seal.fill",
                tint: .green
            )
        }
    }

    private func formatNumber(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.2fM", Double(value) / 1_000_000.0)
        }
        if value >= 10_000 {
            return String(format: "%.1fK", Double(value) / 1_000.0)
        }
        return "\(value)"
    }
}

private struct UsageStatCard: View {
    let title: String
    let value: String
    let subtitle: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .background(
            Color.pixapCardBackground,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
        )
    }
}
