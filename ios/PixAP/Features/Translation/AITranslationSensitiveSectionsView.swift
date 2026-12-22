import PixAPCore
import SwiftUI
import UIKit

// MARK: - Well-Known AI Provider Endpoint Presets

// 用户决策：AI 翻译「API 服务商地址」右侧提供主流服务商快捷下拉（最后一项为「自定义」），手动修改输入框地址时自动切回「自定义」。
struct AIProviderEndpointPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let baseURL: String

    static let all: [AIProviderEndpointPreset] = [
        .init(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com"),
        .init(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1"),
        .init(id: "gemini", name: "Google Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai"),
        .init(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1"),
        .init(id: "anthropic", name: "Anthropic", baseURL: "https://api.anthropic.com/v1"),
        .init(id: "xai", name: "xAI (Grok)", baseURL: "https://api.x.ai/v1"),
        .init(id: "groq", name: "Groq", baseURL: "https://api.groq.com/openai/v1"),
        .init(id: "siliconflow", name: "SiliconFlow", baseURL: "https://api.siliconflow.cn/v1"),
        .init(id: "dashscope", name: "阿里云百炼", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        .init(id: "volcengine", name: "火山方舟", baseURL: "https://ark.cn-beijing.volces.com/api/v3"),
        .init(id: "moonshot", name: "Moonshot (Kimi)", baseURL: "https://api.moonshot.cn/v1"),
        .init(id: "zhipu", name: "智谱清言 (GLM)", baseURL: "https://open.bigmodel.cn/api/paas/v4"),
        .init(id: "yi", name: "零一万物", baseURL: "https://api.lingyiwanwu.com/v1"),
        .init(id: "mistral", name: "Mistral", baseURL: "https://api.mistral.ai/v1"),
        .init(id: "together", name: "Together AI", baseURL: "https://api.together.xyz/v1"),
        .init(id: "fireworks", name: "Fireworks AI", baseURL: "https://api.fireworks.ai/inference/v1"),
        .init(id: "cerebras", name: "Cerebras", baseURL: "https://api.cerebras.ai/v1"),
        .init(id: "ollama", name: "Ollama (Local)", baseURL: "http://127.0.0.1:11434/v1"),
        .init(id: "lmstudio", name: "LM Studio (Local)", baseURL: "http://127.0.0.1:1234/v1"),
    ]

    static func normalizedURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    static func matching(url: String) -> AIProviderEndpointPreset? {
        let target = normalizedURL(url)
        guard !target.isEmpty else { return nil }
        return all.first { normalizedURL($0.baseURL) == target }
    }
}

// MARK: - Provider URL Row (Input + Right Preset Menu, Last Item Custom)

struct AIProviderURLFieldRow: View {
    let title: String
    let placeholder: String
    @Binding var baseURL: String
    let l10n: (String, String) -> String

    @State private var forceCustomMode = false
    @FocusState private var isURLFocused: Bool

    private var matchedPreset: AIProviderEndpointPreset? {
        forceCustomMode ? nil : AIProviderEndpointPreset.matching(url: baseURL)
    }

    private var activeSelectionLabel: String {
        matchedPreset?.name ?? l10n("translation_provider_custom", "自定义")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Menu {
                    ForEach(AIProviderEndpointPreset.all) { preset in
                        Button {
                            forceCustomMode = false
                            baseURL = preset.baseURL
                            isURLFocused = false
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
                        forceCustomMode = true
                        isURLFocused = true
                    } label: {
                        if matchedPreset == nil {
                            Label(l10n("translation_provider_custom", "自定义"), systemImage: "checkmark")
                        } else {
                            Text(l10n("translation_provider_custom", "自定义"))
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeSelectionLabel)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.11), in: Capsule())
                }
                .macCleanMenuButton()
            }

            TextField(placeholder, text: $baseURL)
                .macCleanTextField()
                .focused($isURLFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.callout.monospaced())
                .onChange(of: baseURL) { _, newValue in
                    if AIProviderEndpointPreset.matching(url: newValue) == nil {
                        forceCustomMode = true
                    } else if !isURLFocused {
                        forceCustomMode = false
                    }
                }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - API Key Row (Inline Copy / View / Edit; Edit Auto-Reveals Key)

// 用户决策：API Key 输入框右侧内置「复制」「查看」「编辑」按钮，点击编辑时自动展开明文查看。
struct AIProviderAPIKeyRow: View {
    let title: String
    let placeholder: String
    @Binding var apiKey: String
    let l10n: (String, String) -> String
    var onCommit: () -> Void = {}

    @State private var isRevealed = false
    @State private var isEditing = false
    @State private var copiedRecently = false
    @FocusState private var isFieldFocused: Bool

    private var trimmedKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var maskedDisplayText: String {
        guard !trimmedKey.isEmpty else { return "" }
        if trimmedKey.count <= 8 {
            return String(repeating: "•", count: max(6, trimmedKey.count))
        }
        let prefix = trimmedKey.prefix(4)
        let suffix = trimmedKey.suffix(4)
        return "\(prefix)••••••••\(suffix)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Group {
                    if isEditing {
                        TextField(placeholder, text: $apiKey)
                            .macCleanTextField()
                            .focused($isFieldFocused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.callout.monospaced())
                            .onSubmit { finishEditing() }
                    } else if trimmedKey.isEmpty {
                        Text(placeholder)
                            .font(.callout.monospaced())
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { beginEditing() }
                    } else {
                        Text(isRevealed ? trimmedKey : maskedDisplayText)
                            .font(.callout.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { beginEditing() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Copy button
                Button {
                    guard !trimmedKey.isEmpty else { return }
                    UIPasteboard.general.string = trimmedKey
                    PixAPHaptics.impact(.light)
                    copiedRecently = true
                    NativeHUD.showSuccess(l10n("copied_to_clipboard", "已复制到剪贴板"))
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedRecently = false
                    }
                } label: {
                    Image(systemName: copiedRecently ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(copiedRecently ? Color.green : (trimmedKey.isEmpty ? Color.secondary.opacity(0.35) : Color.secondary))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(trimmedKey.isEmpty)
                .accessibilityLabel(l10n("copy", "复制"))

                // View / Hide button
                Button {
                    if isEditing {
                        finishEditing()
                        isRevealed = false
                    } else {
                        isRevealed.toggle()
                    }
                } label: {
                    Image(systemName: (isEditing || isRevealed) ? "eye.slash" : "eye")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle((isEditing || isRevealed) ? Color.accentColor : Color.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(trimmedKey.isEmpty && !isEditing)
                .accessibilityLabel(
                    (isEditing || isRevealed)
                        ? l10n("translation_hide_api_key", "隐藏密钥")
                        : l10n("translation_show_api_key", "显示密钥")
                )

                // Edit / Done button (entering edit always reveals key)
                Button {
                    if isEditing {
                        finishEditing()
                    } else {
                        beginEditing()
                    }
                } label: {
                    Image(systemName: isEditing ? "checkmark.circle.fill" : "pencil")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isEditing ? Color.accentColor : Color.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isEditing ? l10n("done", "完成") : l10n("edit", "编辑"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Color(uiColor: .secondarySystemFill).opacity(0.65),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .onChange(of: isFieldFocused) { _, focused in
                if !focused && isEditing {
                    finishEditing()
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func beginEditing() {
        isRevealed = true
        isEditing = true
        DispatchQueue.main.async {
            isFieldFocused = true
        }
    }

    private func finishEditing() {
        isEditing = false
        isFieldFocused = false
        onCommit()
    }
}

// MARK: - Model Name Row (Input + Right Fetch Models Button + Searchable Picker Sheet)

// 用户决策：模型名称右侧支持一键拉取服务商模型列表并直接选择。
struct AIProviderModelFieldRow: View {
    let title: String
    let placeholder: String
    @Binding var model: String
    let baseURL: String
    let apiKey: String
    let isDemoMode: Bool
    let l10n: (String, String) -> String
    var onBeforeFetch: () -> Void = {}

    @State private var isFetching = false
    @State private var fetchedModels: [String] = []
    @State private var showPickerSheet = false
    @State private var fetchError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField(placeholder, text: $model)
                    .macCleanTextField()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                Button {
                    fetchModels()
                } label: {
                    HStack(spacing: 4) {
                        if isFetching {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text(l10n("translation_fetch_models", "拉取"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.borderless)
                .disabled(isFetching)
            }

            if let fetchError, !fetchError.isEmpty {
                Text(fetchError)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .sheet(isPresented: $showPickerSheet) {
            AIModelPickerSheet(
                models: fetchedModels,
                selectedModel: model,
                l10n: l10n,
                onSelect: { chosen in
                    model = chosen
                    showPickerSheet = false
                },
                onDismiss: { showPickerSheet = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .macSheetSize(width: 440, height: 520)
        }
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
                await MainActor.run {
                    isFetching = false
                    fetchedModels = models
                    showPickerSheet = true
                }
            } catch let err as TranslationClientError {
                await MainActor.run {
                    isFetching = false
                    switch err {
                    case .unauthorized(_, let msg): fetchError = msg
                    case .invalidConfiguration(let msg): fetchError = msg
                    case .transientNetwork(let msg): fetchError = msg
                    case .invalidResponse(let msg): fetchError = msg
                    default: fetchError = l10n("translation_fetch_models_failed", "拉取模型失败")
                    }
                }
            } catch {
                await MainActor.run {
                    isFetching = false
                    fetchError = error.localizedDescription
                }
            }
        }
    }
}

private struct AIModelPickerSheet: View {
    let models: [String]
    let selectedModel: String
    let l10n: (String, String) -> String
    let onSelect: (String) -> Void
    let onDismiss: () -> Void

    @State private var query = ""

    private var filteredModels: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return models }
        return models.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredModels, id: \.self) { item in
                    Button {
                        PixAPHaptics.selection()
                        onSelect(item)
                    } label: {
                        HStack(spacing: 10) {
                            Text(item)
                                .font(.callout.monospaced())
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if item == selectedModel {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, prompt: l10n("translation_search_models_placeholder", "筛选模型名称"))
            .navigationTitle(l10n("translation_select_model_title", "选择模型"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("cancel", "取消"), action: onDismiss)
                }
            }
        }
    }
}

// MARK: - Specific-Content AI Routing Section

/// Translation settings extension adding the two confirmed 3.0 specific-content AI controls:
/// 1. Toggle 「允许 AI 翻译特定内容」 (subtitle: 「您将承担服务商风险」; fresh install OFF, upgrade ON).
/// 2. Toggle 「特定内容发至另一个 AI 服务」, revealing 「特定内容 AI 服务商」 expanded by default.
// 用户决策：翻译设置新增「允许 AI 翻译特定内容」（小字：您将承担服务商风险）与「特定内容发至另一个 AI 服务」（开启后下方默认展开「特定内容 AI 服务商」）。
struct AITranslationSensitiveSectionsView: View {
    @ObservedObject var settings: TranslationSettingsStore
    let l10n: (String, String) -> String

    @State private var showSecondaryProvider = true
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
                        set: { newValue in
                            if newValue { showSecondaryProvider = true }
                            settings.routeSensitiveToSecondary = newValue
                        }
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
                        AIProviderURLFieldRow(
                            title: l10n("translation_provider_endpoint_title", "API 服务商地址"),
                            placeholder: TranslationConfigSnapshot.defaultBaseURL,
                            baseURL: Binding(
                                get: { settings.secondaryBaseURL },
                                set: { settings.secondaryBaseURL = $0 }
                            ),
                            l10n: l10n
                        )

                        AIProviderAPIKeyRow(
                            title: l10n("translation_secondary_api_key", "独立服务商 API 密钥"),
                            placeholder: "sk-...",
                            apiKey: $secondaryAPIKeyInput,
                            l10n: l10n,
                            onCommit: {
                                guard !isHydratingSecondaryKey else { return }
                                _ = settings.saveSecondaryAPIKey(secondaryAPIKeyInput)
                            }
                        )
                        .onChange(of: secondaryAPIKeyInput) { _, newValue in
                            guard !isHydratingSecondaryKey else { return }
                            _ = settings.saveSecondaryAPIKey(newValue)
                        }

                        AIProviderModelFieldRow(
                            title: l10n("translation_model_name", "模型名称"),
                            placeholder: TranslationConfigSnapshot.defaultModel,
                            model: Binding(
                                get: { settings.secondaryModel },
                                set: { settings.secondaryModel = $0 }
                            ),
                            baseURL: settings.secondaryBaseURL,
                            apiKey: secondaryAPIKeyInput,
                            isDemoMode: settings.isDemoMode,
                            l10n: l10n
                        )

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

// MARK: - Provider Model Discovery (`GET /models`)

extension OpenAICompatibleClient {
    /// Fetches available model IDs from any OpenAI-compatible `/models` endpoint.
    // 用户决策：AI 翻译设置模型名称行右侧支持拉取服务商可用模型列表供用户直接点选。
    func fetchModels(baseURL: String, apiKey: String, isDemoMode: Bool = false) async throws -> [String] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if isDemoMode && trimmedKey.isEmpty {
            try? await Task.sleep(nanoseconds: 220_000_000)
            return ["deepseek-flash", "deepseek-chat", "gpt-4o-mini", "gemini-2.5-flash", "qwen-plus"]
        }
        guard let url = TranslationConfigSnapshot.resolvedModelsURL(for: baseURL) else {
            throw TranslationClientError.invalidConfiguration("无效的服务地址")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 18
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TranslationClientError.invalidResponse("服务器返回异常")
        }
        if http.statusCode == 401 || http.statusCode == 402 || http.statusCode == 403 {
            let msg = Self.extractModelsAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.unauthorized(statusCode: http.statusCode, message: msg)
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = Self.extractModelsAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.invalidResponse(msg)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw TranslationClientError.invalidResponse("无法解析模型列表")
        }
        var rawIDs: [String] = []
        if let dict = json as? [String: Any] {
            if let arr = dict["data"] as? [[String: Any]] {
                for item in arr {
                    if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
                    else if let name = item["name"] as? String, !name.isEmpty { rawIDs.append(name) }
                }
            } else if let arr = dict["models"] as? [[String: Any]] {
                for item in arr {
                    if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
                    else if let name = item["name"] as? String, !name.isEmpty {
                        rawIDs.append(name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name)
                    }
                }
            }
        } else if let arr = json as? [[String: Any]] {
            for item in arr {
                if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
            }
        }
        var seen = Set<String>()
        let unique = rawIDs.compactMap { id -> String? in
            let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { return nil }
            return cleaned
        }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        guard !unique.isEmpty else {
            throw TranslationClientError.invalidResponse("该服务商未返回可用模型")
        }
        return unique
    }

    private static func extractModelsAPIErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty { return msg }
        if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        return nil
    }
}
