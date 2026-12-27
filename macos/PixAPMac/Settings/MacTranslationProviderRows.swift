import AppKit
import PixAPCore
import SwiftUI

// MARK: - Specific Content Routing Section (Secondary Provider Expanded by Default)

struct MacTranslationSpecificRoutingSection: View {
    @ObservedObject var settings: TranslationSettingsStore
    let l10n: (String, String) -> String
    let onCopy: () -> Void

    @State private var secondaryAPIKeyInput: String = ""
    @State private var isHydratingSecondaryKey = false
    @State private var isTestingSecondary = false
    @State private var secondaryTestMessage: String?
    @State private var secondaryTestOK = false
    @State private var isSecondaryModelPickerPresented = false

    var body: some View {
        // 用户决策：特定内容路由含「允许 AI 翻译特定内容（新装关/老用户开，提示服务商风险）」与「特定内容发至另一个 AI 服务（默认展开，未填完返回静默关闭保留内容）」。
        Section(l10n("translation_specific_routing_section", "特定内容路由")) {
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

            if settings.allowSensitiveAI {
                Toggle(
                    l10n("translation_route_specific_secondary", "特定内容发至另一个 AI 服务"),
                    isOn: Binding(
                        get: { settings.routeSensitiveToSecondary },
                        set: { settings.routeSensitiveToSecondary = $0 }
                    )
                )

                if settings.routeSensitiveToSecondary {
                    MacAIProviderURLRow(
                        title: l10n("translation_provider_endpoint_title", "API 服务商地址"),
                        placeholder: TranslationConfigSnapshot.defaultBaseURL,
                        baseURL: Binding(
                            get: { settings.secondaryBaseURL },
                            set: { settings.secondaryBaseURL = $0 }
                        ),
                        l10n: l10n
                    )

                    MacAIProviderAPIKeyRow(
                        title: l10n("translation_secondary_api_key", "独立服务商 API 密钥"),
                        placeholder: "sk-...",
                        apiKey: $secondaryAPIKeyInput,
                        l10n: l10n,
                        onCopy: onCopy,
                        onCommit: {
                            guard !isHydratingSecondaryKey else { return }
                            _ = settings.saveSecondaryAPIKey(secondaryAPIKeyInput)
                        }
                    )
                    .onChange(of: secondaryAPIKeyInput) { _, newValue in
                        guard !isHydratingSecondaryKey else { return }
                        _ = settings.saveSecondaryAPIKey(newValue)
                    }

                    MacAIProviderModelRow(
                        title: l10n("translation_model_name", "模型名称"),
                        placeholder: TranslationConfigSnapshot.defaultModel,
                        model: Binding(
                            get: { settings.secondaryModel },
                            set: { settings.secondaryModel = $0 }
                        ),
                        baseURL: settings.secondaryBaseURL,
                        apiKey: secondaryAPIKeyInput,
                        isDemoMode: settings.isDemoMode,
                        l10n: l10n,
                        onBeforeFetch: {
                            guard !isHydratingSecondaryKey else { return }
                            _ = settings.saveSecondaryAPIKey(secondaryAPIKeyInput)
                        },
                        onPickerPresentedChange: { isSecondaryModelPickerPresented = $0 }
                    )

                    HStack(spacing: 10) {
                        Button {
                            runSecondaryConnectionTest()
                        } label: {
                            HStack(spacing: 6) {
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
                            Label(msg, systemImage: secondaryTestOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(secondaryTestOK ? Color.secondary : Color.orange)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
        .onAppear {
            hydrateSecondaryKey()
        }
        .onChange(of: settings.isDemoMode) { _, _ in
            hydrateSecondaryKey()
        }
        .onDisappear {
            revertIncompleteSecondaryIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            guard !isSecondaryModelPickerPresented, !isEditingTextInKeyWindow else { return }
            revertIncompleteSecondaryIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            guard !isSecondaryModelPickerPresented, !isEditingTextInKeyWindow else { return }
            revertIncompleteSecondaryIfNeeded()
        }
    }

    private var isEditingTextInKeyWindow: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView
    }

    private func revertIncompleteSecondaryIfNeeded() {
        // 用户决策：若用户未完整填写特定内容 AI 服务商即返回，静默关闭「特定内容发至另一个 AI 服务」开关并保留已填写内容。
        guard settings.routeSensitiveToSecondary else { return }
        let hasURL = !settings.secondaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasModel = !settings.secondaryModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasKey = settings.hasSecondaryAPIKey
        if !(hasURL && hasModel && hasKey) {
            settings.routeSensitiveToSecondary = false
        }
    }

    private func hydrateSecondaryKey() {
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
                secondaryTestOK = true
                secondaryTestMessage = String(format: l10n("translation_test_success_simple_format", "连接成功 · %d ms"), res.latencyMs)
            } catch let err as TranslationClientError {
                secondaryTestOK = false
                secondaryTestMessage = macLocalizedTranslationClientError(err, l10n: l10n)
            } catch {
                secondaryTestOK = false
                secondaryTestMessage = String(format: l10n("translation_test_failed_format", "连接失败：%@"), error.localizedDescription)
            }
            isTestingSecondary = false
        }
    }
}

private func macLocalizedTranslationClientError(
    _ err: TranslationClientError,
    l10n: (String, String) -> String
) -> String {
    switch err {
    case .unauthorized(_, let msg):
        return String(format: l10n("translation_error_invalid_key_format", "密钥无效：%@"), msg)
    case .rateLimited:
        return l10n("translation_error_rate_limited", "请求过于频繁，请稍后再试")
    case .invalidConfiguration(let msg):
        return msg
    case .contentFiltered(let msg):
        return String(format: l10n("translation_error_content_filtered_format", "内容被服务拦截：%@"), msg)
    case .visionUnsupported:
        return l10n("translation_vision_check_unsupported", "当前模型不支持图片输入")
    case .transientNetwork(let msg):
        return String(format: l10n("translation_error_network_format", "网络错误：%@"), msg)
    case .invalidResponse(let msg):
        return String(format: l10n("translation_error_invalid_response_format", "返回格式异常：%@"), msg)
    }
}

// MARK: - Reusable Provider Endpoint / API Key / Model Rows

struct MacAIProviderURLRow: View {
    let title: String
    let placeholder: String
    @Binding var baseURL: String
    let l10n: (String, String) -> String

    @State private var forceCustom = false
    @FocusState private var isFocused: Bool

    private var matchedPreset: AIProviderEndpointPreset? {
        forceCustom ? nil : AIProviderEndpointPreset.matching(url: baseURL)
    }

    var body: some View {
        // 用户决策：API 服务商地址右侧内置 19 个主流服务商预设及末项「自定义」，手动修改地址自动切换为自定义。
        LabeledContent(title) {
            HStack(spacing: 8) {
                TextField("", text: $baseURL, prompt: Text(placeholder))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .frame(minWidth: 160, maxWidth: .infinity)
                    .focused($isFocused)
                    .onChange(of: baseURL) { _, newValue in
                        if AIProviderEndpointPreset.matching(url: newValue) == nil {
                            forceCustom = true
                        } else if !isFocused {
                            forceCustom = false
                        }
                    }

                Menu(matchedPreset?.name ?? l10n("translation_provider_custom", "自定义")) {
                    ForEach(AIProviderEndpointPreset.all) { preset in
                        Button {
                            forceCustom = false
                            baseURL = preset.baseURL
                            isFocused = false
                        } label: {
                            if matchedPreset?.id == preset.id {
                                Label(preset.name, systemImage: "checkmark")
                            } else {
                                Text(preset.name)
                            }
                        }
                    }
                    Divider()
                    Button {
                        forceCustom = true
                        isFocused = true
                    } label: {
                        if matchedPreset == nil {
                            Label(l10n("translation_provider_custom", "自定义"), systemImage: "checkmark")
                        } else {
                            Text(l10n("translation_provider_custom", "自定义"))
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }
}

struct MacAIProviderAPIKeyRow: View {
    let title: String
    let placeholder: String
    @Binding var apiKey: String
    let l10n: (String, String) -> String
    let onCopy: () -> Void
    var onCommit: () -> Void = {}

    @State private var isRevealed = false
    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var maskedText: String {
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= 8 { return String(repeating: "•", count: max(6, trimmed.count)) }
        return "\(trimmed.prefix(4))••••••••\(trimmed.suffix(4))"
    }

    var body: some View {
        // 用户决策：API Key 支持内联复制、查看、编辑，进入编辑态自动明文展示。
        LabeledContent(title) {
            HStack(spacing: 6) {
                if isEditing {
                    TextField("", text: $apiKey, prompt: Text(placeholder))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .frame(minWidth: 160, maxWidth: .infinity)
                        .focused($isFocused)
                        .onSubmit { finishEditing() }
                } else {
                    Text(trimmed.isEmpty ? placeholder : (isRevealed ? trimmed : maskedText))
                        .font(.callout.monospaced())
                        .foregroundStyle(trimmed.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onTapGesture { beginEditing() }
                }

                Button {
                    guard !trimmed.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(trimmed, forType: .string)
                    onCopy()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .disabled(trimmed.isEmpty)
                .help(l10n("copy", "复制"))

                Button {
                    if isEditing {
                        finishEditing()
                        isRevealed = false
                    } else {
                        isRevealed.toggle()
                    }
                } label: {
                    Image(systemName: (isEditing || isRevealed) ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .disabled(trimmed.isEmpty && !isEditing)
                .help((isEditing || isRevealed) ? l10n("translation_hide_api_key", "隐藏密钥") : l10n("translation_show_api_key", "查看密钥"))

                Button {
                    isEditing ? finishEditing() : beginEditing()
                } label: {
                    Image(systemName: isEditing ? "checkmark.circle.fill" : "pencil")
                }
                .buttonStyle(.borderless)
                .help(isEditing ? l10n("done", "完成") : l10n("edit", "编辑"))
            }
            .onChange(of: isFocused) { _, focused in
                if !focused && isEditing { finishEditing() }
            }
        }
    }

    private func beginEditing() {
        isRevealed = true
        isEditing = true
        DispatchQueue.main.async { isFocused = true }
    }

    private func finishEditing() {
        isEditing = false
        isFocused = false
        onCommit()
    }
}

struct MacAIProviderModelRow: View {
    let title: String
    let placeholder: String
    @Binding var model: String
    let baseURL: String
    let apiKey: String
    let isDemoMode: Bool
    let l10n: (String, String) -> String
    var onBeforeFetch: () -> Void = {}
    var onPickerPresentedChange: ((Bool) -> Void)? = nil

    @State private var isFetching = false
    @State private var fetchedModels: [String] = []
    @State private var showPicker = false
    @State private var fetchError: String?
    @State private var searchQuery = ""

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            LabeledContent(title) {
                HStack(spacing: 8) {
                    TextField("", text: $model, prompt: Text(placeholder))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .frame(minWidth: 160, maxWidth: .infinity)

                    Button {
                        fetchModels()
                    } label: {
                        HStack(spacing: 4) {
                            if isFetching { ProgressView().controlSize(.mini) }
                            Text(l10n("translation_fetch_models", "拉取"))
                        }
                    }
                    .controlSize(.small)
                    .disabled(isFetching)
                }
            }
            if let fetchError, !fetchError.isEmpty {
                Text(fetchError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onChange(of: showPicker) { _, presented in
            onPickerPresentedChange?(presented)
        }
        .sheet(isPresented: $showPicker) {
            VStack(spacing: 12) {
                HStack {
                    Text(l10n("translation_select_model_title", "选择模型")).font(.headline)
                    Spacer()
                    Button(l10n("cancel", "取消")) { showPicker = false }
                }
                TextField("", text: $searchQuery, prompt: Text(l10n("translation_search_models_placeholder", "筛选模型名称")))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                List(filteredModels, id: \.self) { item in
                    Button {
                        model = item
                        showPicker = false
                    } label: {
                        HStack {
                            Text(item).font(.callout.monospaced())
                            Spacer()
                            if item == model {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(width: 420, height: 460)
        }
    }

    private var filteredModels: [String] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? fetchedModels : fetchedModels.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private func fetchModels() {
        onBeforeFetch()
        isFetching = true
        fetchError = nil
        let targetURL = baseURL
        let targetKey = apiKey
        let demo = isDemoMode
        Task {
            do {
                let models = try await OpenAICompatibleClient.shared.fetchModels(
                    baseURL: targetURL,
                    apiKey: targetKey,
                    isDemoMode: demo
                )
                fetchedModels = models
                searchQuery = ""
                showPicker = true
            } catch let err as TranslationClientError {
                fetchError = macLocalizedTranslationClientError(err, l10n: l10n)
            } catch {
                fetchError = String(format: l10n("translation_test_failed_format", "连接失败：%@"), error.localizedDescription)
            }
            isFetching = false
        }
    }
}

struct MacTranslationStatCard: View {
    let title: String
    let value: String
    let subtitle: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.caption).foregroundStyle(tint)
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
