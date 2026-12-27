import PixAPCore
import SwiftUI
import Translation
import UIKit

// 用户决策：翻译设置页采用层级递进布局，文案极简克制，不出现开发者文档术语。
/// Native SwiftUI settings screen for Translation hosted inside `MoreRootView`.
/// Automatically hidden when the client language is Japanese (`ja`).
struct AITranslationSettingsView: View {
    @ObservedObject private var settings = TranslationSettingsStore.shared
    @ObservedObject private var usage = TranslationUsageTracker.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var apiKeyInput: String = TranslationSettingsStore.shared.snapshot.apiKey
    @State private var lastPersistedAPIKey: String = TranslationSettingsStore.shared.snapshot.apiKey
    @State private var apiKeySaveTask: Task<Void, Never>?
    @State private var secondaryAPIKeyInput: String = TranslationSettingsStore.shared.loadSecondaryAPIKey()
    @State private var lastPersistedSecondaryAPIKey: String = TranslationSettingsStore.shared.loadSecondaryAPIKey()
    @State private var secondaryAPIKeySaveTask: Task<Void, Never>?
    @State private var isHydratingSecondaryKey = false
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var isTestingVision = false
    @State private var visionTestMessage: String?
    @State private var visionTestSucceeded = false
    @State private var cacheEntryCount = 0
    @State private var showClearCacheConfirm = false
    @State private var appleDownloadConfig: TranslationSession.Configuration?
    @State private var activeDownloadPairID: String?
    @State private var activeDownloadToken: UInt64 = 0
    @State private var downloadWatchdogTask: Task<Void, Never>?
    @State private var backgroundPollingTask: Task<Void, Never>?
    @State private var isRecheckingPacks = false

    private var applePairs: [AppleTranslationPair] {
        AppleTranslationPair.keyPairs(for: settings.currentLanguage)
    }

    private var firstDownloadablePair: AppleTranslationPair? {
        applePairs.first { pair in
            let st = settings.applePairStatuses[pair.id] ?? .unknown
            let dl = settings.applePackDownloadState(for: pair.id)
            return (st == .supported || st == .unknown) && !dl.isActive
        }
    }

    private var hasCustomAI: Bool {
        settings.hasAPIKey
            || !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || settings.isDemoMode
    }

    private var isDemoScopeShowcase: Bool { ProcessInfo.processInfo.environment["PIXAP_DEMO_TRANSLATION_SCOPE_ONLY"] == "1" }
    private var showUsageCards: Bool {
        usage.totalTokens > 0 || settings.hasAPIKey || isDemoScopeShowcase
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

    var body: some View {
        List {
            // MARK: - Section 1: Master Switch
            // 用户决策：启用翻译开关下方不显示「当前：自定义 AI」等引擎状态副文案，仅在熔断警告或关闭状态展示说明。
            if !isDemoScopeShowcase {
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
                }
            }
            } // !isDemoScopeShowcase

            if settings.isEnabled {
                if !isDemoScopeShowcase {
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
                            let dlState = settings.applePackDownloadState(for: pair.id)
                            HStack(spacing: 10) {
                                Text(localizedPairTitle(pair))
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                appleStatusBadge(for: status, downloadState: dlState)
                                if status != .installed && status != .unsupported {
                                    switch dlState {
                                    case .requestingSheet:
                                        Button(l10n("cancel", fallback: "取消")) {
                                            cancelActiveApplePackRequest(pairID: pair.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    case .downloadingInBackground:
                                        Button(l10n("retry", fallback: "重试")) {
                                            requestAppleLanguagePackDownload(pair: pair)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(settings.isRequestingAnyApplePackSheet)
                                    case .idle:
                                        if status == .supported {
                                            Button(l10n("translation_download_button", fallback: "下载")) {
                                                requestAppleLanguagePackDownload(pair: pair)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .disabled(settings.isRequestingAnyApplePackSheet)
                                        }
                                    }
                                }
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        }

                        if let feedback = settings.applePackFeedbackMessage, !feedback.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(
                                    systemName: settings.applePackFeedbackIsError
                                        ? "exclamationmark.triangle.fill"
                                        : ((settings.isRequestingAnyApplePackSheet || settings.hasBackgroundDownloadingApplePacks)
                                            ? "arrow.down.circle.fill"
                                            : "checkmark.circle.fill")
                                )
                                .foregroundStyle(
                                    settings.applePackFeedbackIsError
                                        ? Color.orange
                                        : ((settings.isRequestingAnyApplePackSheet || settings.hasBackgroundDownloadingApplePacks) ? Color.accentColor : Color.green)
                                )
                                .padding(.top, 1)
                                Text(feedback)
                                    .font(.footnote)
                                    .foregroundStyle(settings.applePackFeedbackIsError ? Color.orange : Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        }

                        Button {
                            if settings.hasBackgroundDownloadingApplePacks || firstDownloadablePair == nil {
                                refreshAppleLanguagePacks()
                            } else if let targetPair = firstDownloadablePair {
                                requestAppleLanguagePackDownload(pair: targetPair)
                            }
                        } label: {
                            HStack {
                                let showRecheckAction = settings.hasBackgroundDownloadingApplePacks || firstDownloadablePair == nil
                                Label(
                                    settings.hasBackgroundDownloadingApplePacks
                                        ? l10n("translation_refresh_download_status", fallback: "刷新下载状态")
                                        : (showRecheckAction
                                            ? l10n("translation_recheck_language_packs", fallback: "重新检测语言包")
                                            : l10n("translation_download_offline_pack", fallback: "下载离线语言包")),
                                    systemImage: showRecheckAction ? "arrow.clockwise.circle" : "arrow.down.circle"
                                )
                                Spacer()
                                if isRecheckingPacks {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                        }
                        .disabled(isRecheckingPacks || settings.isRequestingAnyApplePackSheet)
                        .listRowBackground(Color.pixapCardBackground)
                        .accessibilityIdentifier("ai-translation-apple-download-button")
                    }
                } header: {
                    Text(l10n("translation_system_offline_section", fallback: "系统离线翻译"))
                } footer: {
                    // 用户决策：系统离线翻译底部说明保持精简，不被下载提示替换。
                    Text(
                        l10n(
                            "translation_system_offline_footer",
                            fallback: "AI 不可用时使用"
                        )
                    )
                }

                // MARK: - Section 3: Custom AI
                // 用户决策：AI 翻译配置平铺展示（移除「服务与模型」折叠与「恢复默认」），严格按「API 服务商地址 → API Key → 模型名称 → 最大并发数」排序。
                Section {
                    AIProviderURLFieldRow(
                        title: l10n("translation_provider_endpoint_title", fallback: "API 服务商地址"),
                        placeholder: TranslationConfigSnapshot.defaultBaseURL,
                        baseURL: $settings.baseURL,
                        l10n: { l10n($0, fallback: $1) }
                    )
                    .listRowBackground(Color.pixapCardBackground)

                    AIProviderAPIKeyRow(
                        title: l10n("translation_api_key_label", fallback: "API Key"),
                        placeholder: l10n("translation_api_key_placeholder", fallback: "输入 API 密钥"),
                        apiKey: $apiKeyInput,
                        l10n: { l10n($0, fallback: $1) },
                        onCommit: { flushAPIKeyInputIfNeeded() }
                    )
                    .onChange(of: apiKeyInput) { _, newValue in
                        testStatusMessage = nil
                        visionTestMessage = nil
                        scheduleAPIKeySave(newValue)
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    AIProviderModelFieldRow(
                        title: l10n("translation_model_name", fallback: "模型名称"),
                        placeholder: TranslationConfigSnapshot.defaultModel,
                        model: $settings.model,
                        baseURL: settings.baseURL,
                        apiKey: apiKeyInput,
                        isDemoMode: settings.isDemoMode,
                        l10n: { l10n($0, fallback: $1) },
                        onBeforeFetch: { flushAPIKeyInputIfNeeded() }
                    )
                    .listRowBackground(Color.pixapCardBackground)

                    Stepper(value: $settings.maxConcurrency, in: 2...TranslationConfigSnapshot.maxAllowedConcurrency) {
                        HStack {
                            Text(l10n("translation_max_concurrency", fallback: "最大并发数"))
                            Spacer()
                            Text("\(settings.maxConcurrency)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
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
                    .disabled(isTesting || isTestingVision || !hasCustomAI)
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

                    AITranslationSensitiveSectionsView(
                        settings: settings,
                        secondaryAPIKeyInput: $secondaryAPIKeyInput,
                        onScheduleSecondaryKeySave: { scheduleSecondaryAPIKeySave($0) },
                        onFlushSecondaryKey: { flushSecondaryAPIKeyIfNeeded() },
                        formatClientError: { localizedClientErrorMessage($0) },
                        l10n: { l10n($0, fallback: $1) }
                    )
                } header: {
                    Text(l10n("translation_custom_ai_section", fallback: "AI翻译"))
                }
                } // !isDemoScopeShowcase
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
                        // 用户决策：图片翻译必须使用支持图片输入的自定义 AI；切换服务商期间已开启的开关保持灰态（等同关闭），测试通过后自动亮色恢复生效。
                        let isPendingVision = settings.isImageTranslationPendingVerification
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(
                                isOn: Binding(
                                    get: { settings.translateImages },
                                    set: { handleTranslateImagesToggle($0) }
                                )
                            ) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(l10n("translation_translate_images", fallback: "翻译图片"))
                                        Text(
                                            l10n(
                                                "translation_translate_images_subtitle",
                                                fallback: "查看大图时，底部显示翻译按钮"
                                            )
                                        )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "text.viewfinder")
                                }
                            }
                            .tint(isPendingVision ? Color.gray : nil)
                            .opacity(isPendingVision ? 0.58 : 1.0)
                            .disabled(isTestingVision || isTesting)
                            .accessibilityIdentifier("ai-translation-images-toggle")

                            if isTestingVision || visionTestMessage != nil || isPendingVision {
                                HStack(alignment: .center, spacing: 8) {
                                    if isTestingVision {
                                        Label {
                                            Text(l10n("translation_vision_checking", fallback: "正在检测图片支持…"))
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        } icon: {
                                            ProgressView()
                                                .controlSize(.mini)
                                        }
                                        Spacer(minLength: 0)
                                    } else {
                                        let resolvedMessage: String = {
                                            if let visionTestMessage { return visionTestMessage }
                                            if settings.effectiveVisionSupportStatus == .unsupported {
                                                return l10n("translation_vision_check_unsupported", fallback: "当前模型不支持图片输入")
                                            }
                                            return l10n("translation_vision_pending_retest", fallback: "服务商已变更，请先测试连接以恢复生效")
                                        }()
                                        let isPositive = visionTestMessage != nil && visionTestSucceeded && !isPendingVision
                                        Label {
                                            Text(resolvedMessage)
                                                .font(.footnote)
                                                .foregroundStyle(isPositive ? Color.secondary : Color.orange)
                                                .fixedSize(horizontal: false, vertical: true)
                                        } icon: {
                                            Image(systemName: isPositive ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                                .font(.footnote)
                                                .foregroundStyle(isPositive ? .green : .orange)
                                        }
                                        Spacer(minLength: 8)
                                        Button(l10n("translation_retest_vision", fallback: "重新检测")) {
                                            runVisionSupportCheck(enableOnSuccess: true)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(isTestingVision || isTesting)
                                        .accessibilityIdentifier("ai-translation-retest-vision-button")
                                    }
                                }
                            }

                            // 用户决策：开启「翻译图片」后在其内部无横向分割线内联两个无图标子项：
                            // 「翻页自动翻译」开关（不加副文案）与「预先翻译页数」（无 / 1~5）下拉菜单，文字左侧与带图标设置项严格对齐，且后者依赖前者开启（未开启或灰态时置灰禁用）。
                            if settings.translateImages {
                                VStack(alignment: .leading, spacing: 16) {
                                    Toggle(isOn: $settings.autoTranslateImagesOnSwipe) {
                                        Label {
                                            Text(l10n("translation_auto_translate_images", fallback: "翻页自动翻译"))
                                        } icon: {
                                            Image(systemName: "text.viewfinder")
                                                .hidden()
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .accessibilityIdentifier("ai-translation-auto-images-toggle")

                                    HStack(alignment: .center, spacing: 12) {
                                        Label {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(l10n("translation_image_prefetch_pages", fallback: "预先翻译页数"))
                                                Text(
                                                    l10n(
                                                        "translation_image_prefetch_pages_subtitle",
                                                        fallback: "增加 Token 消耗"
                                                    )
                                                )
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            }
                                        } icon: {
                                            Image(systemName: "text.viewfinder")
                                                .hidden()
                                                .accessibilityHidden(true)
                                        }
                                        Spacer(minLength: 8)
                                        Picker("", selection: $settings.imagePrefetchPages) {
                                            Text(l10n("translation_image_prefetch_none", fallback: "无")).tag(0)
                                            ForEach(1...TranslationSettingsStore.maxImagePrefetchPages, id: \.self) { count in Text("\(count)").tag(count) }
                                        }
                                        .pickerStyle(.menu).labelsHidden().tint(.secondary).fixedSize(horizontal: true, vertical: false)
                                        .accessibilityIdentifier("ai-translation-image-prefetch-picker")
                                    }
                                    .disabled(!settings.autoTranslateImagesOnSwipe)
                                    .opacity(settings.autoTranslateImagesOnSwipe ? 1.0 : 0.45)
                                }
                                .disabled(isPendingVision)
                                .opacity(isPendingVision ? 0.45 : 1.0)
                                .padding(.top, 8)
                                .padding(.bottom, 2)
                            }
                        }
                        .listRowBackground(Color.pixapCardBackground)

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

                        // 用户决策：「小说上下文缓存」仅控制小说上下文增强写入的专属记忆（NovelMemoryStore），未开启「小说上下文增强」时保持展示但置灰禁用。
                        let daysFormat = l10n("translation_retention_days_format", fallback: "%d 天")
                        MacCleanMenuPickerRow(
                            title: l10n("translation_memory_retention", fallback: "小说上下文缓存"),
                            symbol: "clock.arrow.circlepath",
                            options: [
                                (7, String(format: daysFormat, 7)),
                                (14, String(format: daysFormat, 14)),
                                (30, String(format: daysFormat, 30)),
                                (90, String(format: daysFormat, 90)),
                                (0, l10n("translation_retention_forever", fallback: "永久")),
                            ],
                            selection: $settings.novelMemoryRetentionDays
                        )
                        .disabled(!settings.novelAdvancedTranslationEnabled)
                        .opacity(settings.novelAdvancedTranslationEnabled ? 1.0 : 0.45)
                        .listRowBackground(Color.pixapCardBackground)
                        .accessibilityIdentifier("ai-translation-novel-retention-picker")
                        .onChange(of: settings.novelMemoryRetentionDays) { _, newDays in
                            Task {
                                await NovelMemoryStore.shared.pruneExpired(retentionDays: newDays)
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
        .listSectionSpacing(PixAPLayoutTokens.settingsSectionSpacing)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .macSettingsDetailContainer()
        .navigationTitle(l10n("translation_title", fallback: "翻译"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-page-translation")
        .task {
            cacheEntryCount = await TranslationService.shared.cacheEntryCount()
            await settings.refreshAppleOfflineAvailability()
            if settings.hasBackgroundDownloadingApplePacks {
                startBackgroundPollingIfNeeded()
            }
        }
        .onChange(of: settings.baseURL) { _, _ in
            testStatusMessage = nil
            visionTestMessage = nil
        }
        .onChange(of: settings.model) { _, _ in
            testStatusMessage = nil
            visionTestMessage = nil
        }
        .background(
            AITranslationSettingsPopObserver {
                handleSettingsPagePopped()
            }
        )
        .onChange(of: settings.isDemoMode) { _, _ in
            hydrateSecondaryAPIKey()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await settings.refreshAppleOfflineAvailability()
            }
        }
        .onDisappear {
            flushAPIKeyInputIfNeeded()
            flushSecondaryAPIKeyIfNeeded()
            downloadWatchdogTask?.cancel()
            downloadWatchdogTask = nil
            backgroundPollingTask?.cancel()
            backgroundPollingTask = nil
            if let pairID = activeDownloadPairID,
               settings.applePackDownloadState(for: pairID) == .requestingSheet {
                settings.markApplePackDownloadingInBackground(
                    pairID: pairID,
                    feedbackMessage: applePackDownloadingNotice
                )
            }
        }
        .translationTask(appleDownloadConfig) { session in
            let (pairID, token) = await MainActor.run { (activeDownloadPairID, activeDownloadToken) }
            let startedAt = Date()
            var prepareError: Error?
            do {
                try await session.prepareTranslation()
            } catch {
                prepareError = error
            }

            if Task.isCancelled {
                await MainActor.run {
                    guard activeDownloadToken == token else { return }
                    if let pairID,
                       settings.applePackDownloadState(for: pairID) == .requestingSheet {
                        settings.markApplePackDownloadingInBackground(
                            pairID: pairID,
                            feedbackMessage: applePackDownloadingNotice
                        )
                    }
                }
                return
            }

            await TranslationSettingsStore.shared.refreshAppleOfflineAvailability()

            await MainActor.run {
                guard activeDownloadToken == token else { return }
                downloadWatchdogTask?.cancel()
                downloadWatchdogTask = nil
                appleDownloadConfig = nil
                activeDownloadPairID = nil

                guard let pairID else { return }
                let liveStatus = settings.applePairStatuses[pairID] ?? .unknown
                if liveStatus == .installed {
                    let msg = l10n("translation_pack_installed_success", fallback: "离线语言包安装完成，可供使用")
                    settings.finishApplePackRequest(
                        pairID: pairID,
                        installed: true,
                        feedbackMessage: msg,
                        isError: false
                    )
                    NativeHUD.showSuccess(msg)
                    return
                }

                if let err = prepareError {
                    let nsErr = err as NSError
                    let isUserCancel = (err is CancellationError)
                        || (nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError)
                        || nsErr.localizedDescription.localizedCaseInsensitiveContains("cancel")
                    if isUserCancel {
                        settings.finishApplePackRequest(
                            pairID: pairID,
                            installed: false,
                            feedbackMessage: l10n(
                                "translation_pack_download_cancelled_hint",
                                fallback: "未完成下载，如已在后台继续，稍后刷新状态即可。"
                            ),
                            isError: false
                        )
                    } else {
                        let msg = String(
                            format: l10n("translation_pack_download_failed_format", fallback: "离线语言包下载失败：%@"),
                            nsErr.localizedDescription
                        )
                        settings.finishApplePackRequest(
                            pairID: pairID,
                            installed: false,
                            feedbackMessage: msg,
                            isError: true
                        )
                        NativeHUD.showError(msg)
                    }
                    return
                }

                // `prepareTranslation()` returned without throwing while status is still `.supported`:
                // user either closed the system sheet while download runs in background, or dismissed it early.
                let elapsed = Date().timeIntervalSince(startedAt)
                if elapsed >= 2.0 {
                    settings.markApplePackDownloadingInBackground(
                        pairID: pairID,
                        feedbackMessage: applePackDownloadingNotice
                    )
                    startBackgroundPollingIfNeeded()
                } else {
                    settings.finishApplePackRequest(
                        pairID: pairID,
                        installed: false,
                        feedbackMessage: l10n(
                            "translation_pack_download_cancelled_hint",
                            fallback: "未完成下载，如已在后台继续，稍后刷新状态即可。"
                        ),
                        isError: false
                    )
                }
            }
        }
        .confirmationDialog(
            l10n("translation_clear_cache_confirm_title", fallback: "清空翻译缓存？"),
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
    private func appleStatusBadge(
        for status: AppleLanguagePackStatus,
        downloadState: ApplePackDownloadState
    ) -> some View {
        if status != .installed && downloadState.isActive {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text(
                    downloadState == .requestingSheet
                        ? l10n("translation_pack_preparing", fallback: "准备中")
                        : l10n("translation_pack_downloading", fallback: "后台下载中")
                )
                .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
        } else {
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
    }

    private func refreshAppleLanguagePacks() {
        Task {
            isRecheckingPacks = true
            await settings.refreshAppleOfflineAvailability()
            isRecheckingPacks = false
            if settings.hasBackgroundDownloadingApplePacks {
                startBackgroundPollingIfNeeded()
            } else {
                backgroundPollingTask?.cancel()
                backgroundPollingTask = nil
            }
        }
    }

    private func cancelActiveApplePackRequest(pairID: String) {
        activeDownloadToken &+= 1
        downloadWatchdogTask?.cancel()
        downloadWatchdogTask = nil
        appleDownloadConfig = nil
        activeDownloadPairID = nil
        settings.clearApplePackDownloadState(pairID: pairID)
        Task {
            await settings.refreshAppleOfflineAvailability()
        }
    }

    private func startBackgroundPollingIfNeeded() {
        guard backgroundPollingTask == nil else { return }
        backgroundPollingTask = Task { @MainActor in
            defer { backgroundPollingTask = nil }
            for _ in 0..<45 {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                await settings.refreshAppleOfflineAvailability()
                if !settings.hasBackgroundDownloadingApplePacks {
                    return
                }
            }
        }
    }

    private var applePackDownloadingNotice: String {
        l10n(
            "translation_pack_background_hint",
            fallback: "下载任务由系统翻译组件进行，PixAP 无法干预。可在系统「翻译」App 右上角「语言管理」中查看进度。"
        )
    }

    private func requestAppleLanguagePackDownload(pair: AppleTranslationPair) {
        activeDownloadToken &+= 1
        let token = activeDownloadToken
        activeDownloadPairID = pair.id
        settings.beginApplePackRequest(pairID: pair.id, feedbackMessage: applePackDownloadingNotice)

        // 用户决策：当系统离线语言包弹窗被关闭转入后台下载或系统服务响应缓慢时，12 秒后自动转为可交互的「后台下载中」状态并开启轮询，避免永久锁死界面。
        downloadWatchdogTask?.cancel()
        downloadWatchdogTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled, activeDownloadToken == token else { return }
            await settings.refreshAppleOfflineAvailability()
            guard !Task.isCancelled, activeDownloadToken == token else { return }
            if settings.applePairStatuses[pair.id] == .installed {
                let msg = l10n("translation_pack_installed_success", fallback: "离线语言包安装完成，可供使用")
                settings.finishApplePackRequest(
                    pairID: pair.id,
                    installed: true,
                    feedbackMessage: msg,
                    isError: false
                )
                appleDownloadConfig = nil
                activeDownloadPairID = nil
                return
            }
            settings.markApplePackDownloadingInBackground(
                pairID: pair.id,
                feedbackMessage: applePackDownloadingNotice
            )
            startBackgroundPollingIfNeeded()
        }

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

    // 用户决策：API 密钥输入采用 400ms 防抖写入，并在提交、测试连接与页面退出时立即落盘，避免逐字触发安全存储 IPC 与全局刷新风暴。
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
        guard trimmed != lastPersistedAPIKey || settings.circuitBrokenMessage != nil else {
            return
        }
        if settings.updateAPIKey(trimmed) {
            lastPersistedAPIKey = trimmed
        } else {
            testSucceeded = false
            testStatusMessage = l10n("translation_api_key_save_failed", fallback: "密钥保存失败，请解锁设备后重试")
        }
    }

    private func hydrateSecondaryAPIKey() {
        secondaryAPIKeySaveTask?.cancel()
        secondaryAPIKeySaveTask = nil
        isHydratingSecondaryKey = true
        let loaded = settings.loadSecondaryAPIKey()
        secondaryAPIKeyInput = loaded
        lastPersistedSecondaryAPIKey = loaded.trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.main.async {
            isHydratingSecondaryKey = false
        }
    }

    private func scheduleSecondaryAPIKeySave(_ rawValue: String) {
        guard !isHydratingSecondaryKey else { return }
        secondaryAPIKeySaveTask?.cancel()
        secondaryAPIKeySaveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            commitSecondaryAPIKeyInput(rawValue)
        }
    }

    private func flushSecondaryAPIKeyIfNeeded() {
        secondaryAPIKeySaveTask?.cancel()
        secondaryAPIKeySaveTask = nil
        guard !isHydratingSecondaryKey else { return }
        commitSecondaryAPIKeyInput(secondaryAPIKeyInput)
    }

    private func commitSecondaryAPIKeyInput(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastPersistedSecondaryAPIKey else { return }
        if settings.saveSecondaryAPIKey(trimmed) {
            lastPersistedSecondaryAPIKey = trimmed
        }
    }

    private func handleSettingsPagePopped() {
        flushAPIKeyInputIfNeeded()
        flushSecondaryAPIKeyIfNeeded()
        // 用户决策：仅在真正退出翻译设置页（排除 List 回收、弹键盘或弹出模型选择 Sheet）且未完整填写二级服务商时，静默关闭开关并保留已填内容。
        if settings.routeSensitiveToSecondary {
            let hasURL = !settings.secondaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasModel = !settings.secondaryModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasKey = settings.hasSecondaryAPIKey
            if !(hasURL && hasModel && hasKey) {
                settings.routeSensitiveToSecondary = false
            }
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
        // Keep switch OFF while probing; turn ON only if the model passes the vision test.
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
                    visionTestMessage = l10n(
                        "translation_vision_check_passed",
                        fallback: "当前模型支持图片输入"
                    )
                    if enableOnSuccess {
                        settings.translateImages = true
                    }
                    PixAPHaptics.notification(.success)
                } else {
                    visionTestSucceeded = false
                    if !wasAlreadyEnabled {
                        settings.translateImages = false
                    }
                    visionTestMessage = l10n(
                        "translation_vision_check_unsupported",
                        fallback: "当前模型不支持图片输入"
                    )
                    PixAPHaptics.notification(.warning)
                }
            } catch let err as TranslationClientError {
                visionTestSucceeded = false
                if enableOnSuccess && !wasAlreadyEnabled {
                    settings.translateImages = false
                }
                visionTestMessage = localizedClientErrorMessage(err)
                PixAPHaptics.notification(.error)
            } catch {
                visionTestSucceeded = false
                if enableOnSuccess && !wasAlreadyEnabled {
                    settings.translateImages = false
                }
                visionTestMessage = String(
                    format: l10n("translation_test_failed_format", fallback: "连接失败：%@"),
                    error.localizedDescription
                )
                PixAPHaptics.notification(.error)
            }
            isTestingVision = false
        }
    }

    private func localizedClientErrorMessage(_ err: TranslationClientError) -> String {
        switch err {
        case .unauthorized(_, let msg):
            return String(format: l10n("translation_error_invalid_key_format", fallback: "密钥无效：%@"), msg)
        case .rateLimited:
            return l10n("translation_error_rate_limited", fallback: "请求过于频繁，请稍后再试")
        case .invalidConfiguration(let msg):
            return msg
        case .contentFiltered(let msg):
            return String(format: l10n("translation_error_content_filtered_format", fallback: "内容被服务拦截：%@"), msg)
        case .visionUnsupported:
            return l10n("translation_vision_check_unsupported", fallback: "当前模型不支持图片输入")
        case .transientNetwork(let msg):
            return String(format: l10n("translation_error_network_format", fallback: "网络错误：%@"), msg)
        case .invalidResponse(let msg):
            return String(format: l10n("translation_error_invalid_response_format", fallback: "返回格式异常：%@"), msg)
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
                    let fmt = l10n("translation_test_success_vision_format", fallback: "连接成功 · %d ms · 支持图片")
                    testStatusMessage = String(format: fmt, res.latencyMs)
                case .unsupported:
                    let fmt = l10n("translation_test_success_text_only_format", fallback: "连接成功 · %d ms · 仅支持文本")
                    testStatusMessage = String(format: fmt, res.latencyMs)
                case .unknown:
                    let fmt = l10n("translation_test_success_simple_format", fallback: "连接成功 · %d ms")
                    testStatusMessage = String(format: fmt, res.latencyMs)
                }
            } catch let err as TranslationClientError {
                testSucceeded = false
                testStatusMessage = localizedClientErrorMessage(err)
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
                value: formatNumber(isDemoScopeShowcase ? 48_260 : usage.totalTokens),
                subtitle: String(
                    format: l10n("translation_stat_requests_format", fallback: "请求 %@ 次"),
                    formatNumber(isDemoScopeShowcase ? 126 : usage.apiRequests)
                ),
                symbol: "sparkles",
                tint: .blue
            )
            UsageStatCard(
                title: l10n("translation_stat_input_output", fallback: "输入 / 输出"),
                value: formatNumber(isDemoScopeShowcase ? 31_420 : usage.promptTokens),
                subtitle: String(
                    format: l10n("translation_stat_output_format", fallback: "输出 %@"),
                    formatNumber(isDemoScopeShowcase ? 16_840 : usage.completionTokens)
                ),
                symbol: "arrow.left.arrow.right.circle.fill",
                tint: .indigo
            )
            UsageStatCard(
                title: l10n("translation_stat_cache_hit_rate", fallback: "缓存命中率"),
                value: "\(isDemoScopeShowcase ? 86 : usage.prefixCacheHitRatePercent)%",
                subtitle: String(
                    format: l10n("translation_stat_hits_format", fallback: "命中 %@"),
                    formatNumber(isDemoScopeShowcase ? 27_020 : usage.promptCacheHitTokens)
                ),
                symbol: "bolt.circle.fill",
                tint: .teal
            )
            UsageStatCard(
                title: l10n("translation_stat_local_cache", fallback: "本地缓存"),
                value: formatNumber(isDemoScopeShowcase ? 518 : usage.localCacheHits),
                subtitle: l10n("translation_stat_saved_requests", fallback: "直接使用缓存"),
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

// MARK: - Navigation Pop Observer

/// Lightweight UIKit lifecycle probe attached to the settings page root so we only trigger
/// exit validation when the page actually pops/dismisses (never on List cell recycling or sheet presentation).
private struct AITranslationSettingsPopObserver: UIViewControllerRepresentable {
    let onPop: () -> Void

    func makeUIViewController(context: Context) -> ObserverViewController {
        let vc = ObserverViewController()
        vc.onPop = onPop
        return vc
    }

    func updateUIViewController(_ uiViewController: ObserverViewController, context: Context) {
        uiViewController.onPop = onPop
    }

    final class ObserverViewController: UIViewController {
        var onPop: (() -> Void)?
        private var hasTriggeredForCurrentVisit = false
        private var wasMovingOut = false
        private var hadNavigationController = false

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            hasTriggeredForCurrentVisit = false
            wasMovingOut = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if navigationController != nil {
                hadNavigationController = true
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            wasMovingOut = isHostMovingOut()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            guard !hasTriggeredForCurrentVisit else { return }
            // Exclude modal presentations (e.g., model picker sheet or system translation pack dialog).
            if hasActivePresentedChild() { return }
            let detachedFromNav = hadNavigationController && navigationController == nil
            if wasMovingOut || isHostMovingOut() || parent == nil || detachedFromNav {
                hasTriggeredForCurrentVisit = true
                onPop?()
            }
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil, !hasTriggeredForCurrentVisit, !hasActivePresentedChild() {
                hasTriggeredForCurrentVisit = true
                onPop?()
            }
        }

        private func isHostMovingOut() -> Bool {
            var cursor: UIViewController? = self
            while let vc = cursor {
                if vc.isMovingFromParent || vc.isBeingDismissed {
                    return true
                }
                if vc is UINavigationController || vc is UITabBarController {
                    break
                }
                cursor = vc.parent
            }
            return false
        }

        private func hasActivePresentedChild() -> Bool {
            var cursor: UIViewController? = self
            while let vc = cursor {
                if vc.presentedViewController != nil {
                    return true
                }
                if vc is UINavigationController || vc is UITabBarController {
                    break
                }
                cursor = vc.parent
            }
            return false
        }
    }
}
