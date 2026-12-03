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

    private var activeEngineSummary: String {
        if settings.hasAPIKey {
            if settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack {
                return "当前：自定义 AI（不可用时切换系统离线翻译）"
            }
            return "当前：自定义 AI"
        }
        if settings.appleNativeFallbackEnabled && settings.hasInstalledAppleOfflinePack {
            return "当前：Apple 系统离线翻译"
        }
        if settings.isDemoMode {
            return "当前：演示模式"
        }
        return "请下载系统离线语言包或填写 AI 密钥"
    }

    var body: some View {
        List {
            // MARK: - Section 1: Master Switch
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Label("启用翻译", systemImage: "translate")
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("ai-translation-master-toggle")
            } footer: {
                if let broken = settings.circuitBrokenMessage {
                    Text(broken)
                        .foregroundStyle(.orange)
                } else if !settings.isEnabled {
                    Text("自动翻译外语标题、简介、评论与小说")
                } else {
                    Text(activeEngineSummary)
                }
            }

            if settings.isEnabled {
                // MARK: - Section 2: System Offline Translation
                // 用户决策：接入 Apple 原生离线翻译作为默认离线引擎，并在自定义 AI 不可用时自动切换。
                Section {
                    Toggle(isOn: $settings.appleNativeFallbackEnabled) {
                        Label("Apple 离线翻译", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("ai-translation-apple-native-toggle")

                    if settings.appleNativeFallbackEnabled {
                        ForEach(applePairs) { pair in
                            let status = settings.applePairStatuses[pair.id] ?? .unknown
                            HStack(spacing: 10) {
                                Text(pair.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                appleStatusBadge(for: status)
                                if status == .supported {
                                    Button("下载") {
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
                                    firstDownloadablePair != nil ? "下载离线语言包" : "重新检测语言包",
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
                    Text("系统离线翻译")
                } footer: {
                    Text("下载语言包后即可离线翻译；自定义 AI 不可用时也会自动切换。")
                }

                // MARK: - Section 3: Custom AI
                Section {
                    HStack(spacing: 8) {
                        Group {
                            if showAPIKey {
                                TextField("输入 API 密钥（可选）", text: $apiKeyInput)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.callout.monospaced())
                            } else {
                                SecureField("输入 API 密钥（可选）", text: $apiKeyInput)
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
                        .accessibilityLabel(showAPIKey ? "隐藏密钥" : "显示密钥")
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Label("测试连接", systemImage: "bolt.horizontal.circle")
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

                    DisclosureGroup("接口与模型", isExpanded: $showAdvanced) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("接口地址")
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
                            Text("模型名称")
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
                                Text("最大并发数")
                                Spacer()
                                Text("\(settings.maxConcurrency)")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }

                        Button("恢复默认") {
                            settings.resetAdvancedDefaults()
                        }
                        .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.pixapCardBackground)
                } header: {
                    Text("自定义 AI")
                } footer: {
                    Text("填写后优先使用，密钥仅保存在本机钥匙串。")
                }

                // MARK: - Section 4: Translation Scope
                Section(header: Text("翻译范围")) {
                    Toggle(isOn: $settings.translateComments) {
                        Label("翻译评论区", systemImage: "bubble.left.and.bubble.right")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("ai-translation-comments-toggle")

                    if hasCustomAI {
                        Toggle(isOn: $settings.novelAdvancedTranslationEnabled) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("小说上下文增强")
                                    Text("统一长文人名与专有名词")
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
                            Picker(selection: $settings.novelMemoryRetentionDays) {
                                Text("7 天").tag(7)
                                Text("14 天").tag(14)
                                Text("30 天").tag(30)
                                Text("90 天").tag(90)
                                Text("永久").tag(0)
                            } label: {
                                Label("记忆保留时长", systemImage: "clock.arrow.circlepath")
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
                    Section(header: Text("用量统计")) {
                        usageStatsCardGrid
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                Section(header: Text(showUsageCards ? "缓存管理" : "缓存与统计")) {
                    HStack {
                        Label("本地译文缓存", systemImage: "internaldrive")
                        Spacer()
                        Text("\(cacheEntryCount) 条")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label("清空翻译缓存", systemImage: "trash")
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    if usage.totalTokens > 0 || usage.localCacheHits > 0 {
                        Button {
                            usage.reset()
                        } label: {
                            Label("重置用量统计", systemImage: "arrow.counterclockwise")
                        }
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.pixapCardBackground)
                    }
                }
            } else if cacheEntryCount > 0 {
                Section(header: Text("缓存")) {
                    HStack {
                        Label("本地译文缓存", systemImage: "internaldrive")
                        Spacer()
                        Text("\(cacheEntryCount) 条")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label("清空翻译缓存", systemImage: "trash")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle("翻译")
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
        .confirmationDialog("清空所有本地翻译缓存？", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
            Button("清空缓存", role: .destructive) {
                Task {
                    await TranslationService.shared.clearCache()
                    cacheEntryCount = await TranslationService.shared.cacheEntryCount()
                }
            }
            Button("取消", role: .cancel) {}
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
            Text(status.badgeTitle)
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
                testStatusMessage = "连接成功 · \(res.latencyMs) ms · \(res.model)（「\(res.sampleOutput)」）"
            } catch let err as TranslationClientError {
                testSucceeded = false
                switch err {
                case .unauthorized(_, let msg):
                    testStatusMessage = "密钥无效：\(msg)"
                case .rateLimited:
                    testStatusMessage = "请求过于频繁，请稍后再试"
                case .invalidConfiguration(let msg):
                    testStatusMessage = msg
                case .contentFiltered(let msg):
                    testStatusMessage = "内容被服务拦截：\(msg)"
                case .transientNetwork(let msg):
                    testStatusMessage = "网络错误：\(msg)"
                case .invalidResponse(let msg):
                    testStatusMessage = "返回格式异常：\(msg)"
                }
            } catch {
                testSucceeded = false
                testStatusMessage = "连接失败：\(error.localizedDescription)"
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
                title: "累计用量",
                value: formatNumber(usage.totalTokens),
                subtitle: "请求 \(formatNumber(usage.apiRequests)) 次",
                symbol: "sparkles",
                tint: .blue
            )
            UsageStatCard(
                title: "输入 / 输出",
                value: formatNumber(usage.promptTokens),
                subtitle: "输出 \(formatNumber(usage.completionTokens))",
                symbol: "arrow.left.arrow.right.circle.fill",
                tint: .indigo
            )
            UsageStatCard(
                title: "缓存命中率",
                value: "\(usage.prefixCacheHitRatePercent)%",
                subtitle: "命中 \(formatNumber(usage.promptCacheHitTokens))",
                symbol: "bolt.circle.fill",
                tint: .teal
            )
            UsageStatCard(
                title: "本地缓存",
                value: formatNumber(usage.localCacheHits),
                subtitle: "免重复请求",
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
