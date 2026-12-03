import SwiftUI

/// Native SwiftUI settings screen for DeepSeek Flash AI Translation hosted inside `MoreRootView`.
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

    var body: some View {
        List {
            // MARK: - Main Switch & Comments Toggle
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Label("启用 AI 翻译", systemImage: "translate")
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("ai-translation-master-toggle")

                if settings.isEnabled {
                    Toggle(isOn: $settings.translateComments) {
                        Label("翻译评论区", systemImage: "bubble.left.and.bubble.right")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("ai-translation-comments-toggle")
                }
            } footer: {
                if let broken = settings.circuitBrokenMessage {
                    Text("⚠️ \(broken)")
                        .foregroundStyle(.orange)
                } else if settings.isDemoMode && !settings.hasAPIKey {
                    Text("演示模式已开启：未填写 API Key 时将使用本地模拟翻译进行预览。")
                } else {
                    Text("自动翻译所有原生页面中的外语内容（目标语言跟随客户端：\(settings.currentLanguage.promptTargetName)）。切换为日语时功能自动隐藏并停用。")
                }
            }

            // MARK: - Novel Translation (Exactly 2 Options per Spec)
            Section {
                Toggle(isOn: $settings.novelAdvancedTranslationEnabled) {
                    Label("小说高级翻译", systemImage: "book.pages")
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("ai-translation-novel-advanced-toggle")

                Picker(selection: $settings.novelMemoryRetentionDays) {
                    Text("7 天").tag(7)
                    Text("14 天").tag(14)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("永久").tag(0)
                } label: {
                    Label("小说关键信息缓存", systemImage: "clock.arrow.circlepath")
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("ai-translation-novel-retention-picker")
                .onChange(of: settings.novelMemoryRetentionDays) { _, newDays in
                    Task {
                        await NovelMemoryStore.shared.pruneExpired(retentionDays: newDays)
                    }
                }
            } header: {
                Text("小说翻译")
            } footer: {
                Text("自动记录人名与专有名词以统一长文译法，首译略慢并多耗约 15%–25% Token。")
            }

            // MARK: - DeepSeek API Key & Connection Test
            Section {
                HStack(spacing: 8) {
                    Group {
                        if showAPIKey {
                            TextField("输入 DeepSeek API Key (sk-...)", text: $apiKeyInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout.monospaced())
                        } else {
                            SecureField("输入 DeepSeek API Key (sk-...)", text: $apiKeyInput)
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
                    .accessibilityLabel(showAPIKey ? "隐藏 API Key" : "显示 API Key")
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
                .disabled(isTesting || (!settings.hasAPIKey && !settings.isDemoMode))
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
            } header: {
                Text("DeepSeek API")
            } footer: {
                Text("API Key 仅保存在本机系统钥匙串（Keychain），直连接口，不经过任何第三方中转。")
            }

            // MARK: - Collapsible Advanced Settings
            Section {
                DisclosureGroup("高级接口与并发设置", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Base URL（兼容 OpenAI 协议）")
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
                            Text("最大并发请求数")
                            Spacer()
                            Text("\(settings.maxConcurrency)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }

                    Button("恢复默认参数") {
                        settings.resetAdvancedDefaults()
                    }
                    .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.pixapCardBackground)
            }

            // MARK: - Local Cache & Aesthetic Usage Metric Cards
            Section {
                usageStatsCardGrid
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                Text("用量统计")
            }

            Section {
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

                Button {
                    usage.reset()
                } label: {
                    Label("重置用量统计", systemImage: "arrow.counterclockwise")
                }
                .foregroundStyle(.secondary)
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text("缓存与管理")
            } footer: {
                Text("译文缓存跨模型共享，二次打开同一作品或高频标签零延迟、零 Token 消耗。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle("AI 翻译")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-page-translation")
        .task {
            cacheEntryCount = await TranslationService.shared.cacheEntryCount()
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
                    testStatusMessage = "鉴权失败：\(msg)"
                case .rateLimited:
                    testStatusMessage = "请求过于频繁（HTTP 429），请稍后再试"
                case .invalidConfiguration(let msg):
                    testStatusMessage = msg
                case .contentFiltered(let msg):
                    testStatusMessage = "内容审核拦截：\(msg)"
                case .transientNetwork(let msg):
                    testStatusMessage = "网络错误：\(msg)"
                case .invalidResponse(let msg):
                    testStatusMessage = "响应解析失败：\(msg)"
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
                title: "累计 Token",
                value: formatNumber(usage.totalTokens),
                subtitle: "已请求 \(formatNumber(usage.apiRequests)) 次",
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
                title: "前缀缓存命中",
                value: "\(usage.prefixCacheHitRatePercent)%",
                subtitle: "命中 \(formatNumber(usage.promptCacheHitTokens))",
                symbol: "bolt.circle.fill",
                tint: .teal
            )
            UsageStatCard(
                title: "本地零费命中",
                value: formatNumber(usage.localCacheHits),
                subtitle: "0 Token 消耗",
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
