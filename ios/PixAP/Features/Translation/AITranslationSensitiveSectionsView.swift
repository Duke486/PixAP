import PixAPCore
import SwiftUI

/// Translation settings extension adding the two confirmed 3.0 specific-content AI controls:
/// 1. Toggle 「允许 AI 翻译特定内容」 (subtitle: 「您将承担服务商风险」; fresh install OFF, upgrade ON).
/// 2. Toggle 「特定内容发至另一个 AI 服务」 below the primary AI provider disclosure group,
///    which reveals a new collapsed `DisclosureGroup` 「特定内容 AI 服务商」 directly underneath.
// 用户决策：翻译设置新增「允许 AI 翻译特定内容」（小字：您将承担服务商风险）与「特定内容发至另一个 AI 服务」（开启后在下方显示折叠的「特定内容 AI 服务商」）。
struct AITranslationSensitiveSectionsView: View {
    @ObservedObject var settings: TranslationSettingsStore
    let l10n: (String, String) -> String

    @State private var showSecondaryProvider = false
    @State private var secondaryAPIKeyInput: String = ""
    @State private var isHydratingSecondaryKey = false
    @State private var isTestingSecondary = false
    @State private var secondaryTestMessage: String?
    @State private var secondaryTestOK = false

    var body: some View {
        Group {
            Toggle(
                isOn: Binding(
                    get: { settings.allowSensitiveAI },
                    set: { settings.allowSensitiveAI = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n("translation_allow_specific_content", "允许 AI 翻译特定内容"))
                    Text(l10n("translation_allow_specific_subtitle", "您将承担服务商风险"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.pixapCardBackground)
            .accessibilityIdentifier("settings-translation-allow-specific")

            if settings.allowSensitiveAI {
                Toggle(
                    isOn: Binding(
                        get: { settings.routeSensitiveToSecondary },
                        set: { settings.routeSensitiveToSecondary = $0 }
                    )
                ) {
                    Text(l10n("translation_route_specific_secondary", "特定内容发至另一个 AI 服务"))
                }
                .listRowBackground(Color.pixapCardBackground)
                .accessibilityIdentifier("settings-translation-route-secondary")

                if settings.routeSensitiveToSecondary {
                    DisclosureGroup(
                        l10n("translation_secondary_provider_title", "特定内容 AI 服务商"),
                        isExpanded: $showSecondaryProvider
                    ) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n("translation_endpoint_url", "服务地址"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(
                                TranslationConfigSnapshot.defaultBaseURL,
                                text: Binding(
                                    get: { settings.secondaryBaseURL },
                                    set: { settings.secondaryBaseURL = $0 }
                                )
                            )
                            .macCleanTextField()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.callout.monospaced())
                        }
                        .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n("translation_model_name", "模型名称"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(
                                TranslationConfigSnapshot.defaultModel,
                                text: Binding(
                                    get: { settings.secondaryModel },
                                    set: { settings.secondaryModel = $0 }
                                )
                            )
                            .macCleanTextField()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.callout.monospaced())
                        }
                        .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n("translation_secondary_api_key", "独立服务商 API 密钥"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            SecureField("sk-...", text: $secondaryAPIKeyInput)
                                .macCleanTextField()
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout.monospaced())
                                .onChange(of: secondaryAPIKeyInput) { _, newValue in
                                    guard !isHydratingSecondaryKey else { return }
                                    _ = settings.saveSecondaryAPIKey(newValue)
                                }
                        }
                        .padding(.vertical, 2)

                        Button {
                            runSecondaryConnectionTest()
                        } label: {
                            HStack(spacing: 8) {
                                if isTestingSecondary {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                }
                                Text(l10n("translation_test_connection", "测试连接"))
                            }
                        }
                        .disabled(
                            isTestingSecondary
                                || settings.secondaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || settings.secondaryModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || !settings.hasSecondaryAPIKey
                        )

                        if let msg = secondaryTestMessage {
                            HStack(spacing: 8) {
                                Image(systemName: secondaryTestOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(secondaryTestOK ? .green : .orange)
                                Text(msg)
                                    .font(.footnote)
                                    .foregroundStyle(secondaryTestOK ? Color.secondary : Color.orange)
                            }
                        }
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-translation-secondary-provider")
                }
            }
        }
        .onAppear {
            hydrateSecondaryAPIKey()
        }
        .onDisappear {
            // 用户决策：若用户未完整填写特定内容 AI 服务商即返回，静默关闭「特定内容发至另一个 AI 服务」开关并保留已填写内容。
            if settings.routeSensitiveToSecondary {
                let hasURL = !settings.secondaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasModel = !settings.secondaryModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasKey = settings.hasSecondaryAPIKey
                if !(hasURL && hasModel && hasKey) {
                    settings.routeSensitiveToSecondary = false
                }
            }
        }
        .onChange(of: settings.isDemoMode) { _, _ in
            hydrateSecondaryAPIKey()
        }
    }

    private func hydrateSecondaryAPIKey() {
        isHydratingSecondaryKey = true
        secondaryAPIKeyInput = settings.loadSecondaryAPIKey()
        DispatchQueue.main.async {
            isHydratingSecondaryKey = false
        }
    }

    private func runSecondaryConnectionTest() {
        isTestingSecondary = true
        secondaryTestMessage = nil
        let snap = settings.snapshot.applying(
            provider: AIProviderEndpointConfig(
                baseURL: settings.secondaryBaseURL,
                model: settings.secondaryModel,
                apiKey: settings.loadSecondaryAPIKey()
            )
        )
        Task {
            do {
                let res = try await OpenAICompatibleClient.shared.testConnection(config: snap)
                await MainActor.run {
                    isTestingSecondary = false
                    secondaryTestOK = true
                    secondaryTestMessage = "\(res.latencyMs) ms"
                }
            } catch {
                await MainActor.run {
                    isTestingSecondary = false
                    secondaryTestOK = false
                    secondaryTestMessage = error.localizedDescription
                }
            }
        }
    }
}
