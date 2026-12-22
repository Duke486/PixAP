import PixAPCore
import SwiftUI

/// Native macOS 26 OOBE sheet following `AppSettingsStore.pendingOOBESteps`
/// in strict order: Language -> Network (Standard / Compatibility) -> Local Browsing Statistics.
struct MacOOBEView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let dryRun: Bool

    @State private var steps: [OOBEStep] = OOBEStep.allCases
    @State private var currentIndex: Int = 0
    @State private var movingForward: Bool = true
    @State private var selectedLanguage: Int = AppLanguage.zhCN.rawValue
    @State private var selectedNetworkMode: NetworkMode = .standard
    @State private var enableBrowsingStats: Bool = false
    @State private var isBusy: Bool = false
    @State private var showPrivacyPopover: Bool = false

    private static let languageOrder: [AppLanguage] = [.zhCN, .zhTW, .enUS, .ja, .ko]

    private var currentStep: OOBEStep {
        steps.indices.contains(currentIndex) ? steps[currentIndex] : (steps.last ?? .browsingStats)
    }

    private var activeLanguage: AppLanguage {
        AppLanguage(rawValue: selectedLanguage) ?? .zhCN
    }

    private var isLastStep: Bool {
        currentIndex >= steps.count - 1
    }

    private var stepTransition: AnyTransition {
        if movingForward {
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        } else {
            return .asymmetric(
                insertion: .move(edge: .leading).combined(with: .opacity),
                removal: .move(edge: .trailing).combined(with: .opacity)
            )
        }
    }

    private func t(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: activeLanguage, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Group {
                switch currentStep {
                case .language:
                    languageStepView
                case .network:
                    networkStepView
                case .browsingStats:
                    browsingStatsStepView
                }
            }
            .id(currentStep)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(stepTransition)

            Divider().opacity(0.35)
            bottomActionBar
        }
        .frame(width: 540, height: 620)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(!dryRun)
        .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
        .onAppear {
            let settings = appState.runtime.settings
            let pending = settings.pendingOOBESteps
            steps = (dryRun || pending.isEmpty) ? OOBEStep.allCases : pending
            currentIndex = 0
            selectedLanguage = settings.languageNum
            selectedNetworkMode = settings.networkMode
            enableBrowsingStats = false
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            if steps.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<steps.count, id: \.self) { idx in
                        Capsule(style: .continuous)
                            .fill(idx == currentIndex ? Color.accentColor : Color.primary.opacity(0.18))
                            .frame(width: idx == currentIndex ? 22 : 7, height: 6)
                            .animation(.spring(duration: 0.28, bounce: 0.08), value: currentIndex)
                    }
                }
            }

            HStack {
                if currentIndex > 0 {
                    Button {
                        movingForward = false
                        withAnimation(.spring(duration: 0.30, bounce: 0.08)) {
                            currentIndex = max(0, currentIndex - 1)
                        }
                    } label: {
                        Label(t("oobe_previous_step", fallback: "上一步"), systemImage: "chevron.left")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(isBusy)
                }

                Spacer()

                if dryRun {
                    Button(t("close", fallback: "关闭")) {
                        finishDismiss()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    // MARK: - Step 1: Language

    private var languageStepView: some View {
        ScrollView {
            VStack(spacing: 20) {
                stepHeader(
                    symbol: "globe",
                    gradient: [.blue, .cyan],
                    title: t("oobe_language_title", fallback: "选择语言"),
                    subtitle: t("oobe_language_subtitle", fallback: "选择后将立即应用于界面与翻译")
                )

                cardContainer {
                    VStack(spacing: 0) {
                        ForEach(Array(Self.languageOrder.enumerated()), id: \.element.rawValue) { idx, option in
                            if idx > 0 {
                                Divider().padding(.leading, 16).opacity(0.45)
                            }
                            Button {
                                selectedLanguage = option.rawValue
                                if !dryRun {
                                    appState.runtime.settings.languageNum = option.rawValue
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.displayName)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(languageSubtitle(for: option))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedLanguage == option.rawValue {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Step 2: Network (Standard / Compatibility ONLY)

    private var networkStepView: some View {
        ScrollView {
            VStack(spacing: 20) {
                stepHeader(
                    symbol: "network",
                    gradient: [Color(red: 0.14, green: 0.56, blue: 0.99), Color(red: 0.20, green: 0.76, blue: 0.96)],
                    title: t("oobe_network_title", fallback: "网络连接方式"),
                    subtitle: t("oobe_network_subtitle", fallback: "随时可以在偏好设置中调整")
                )

                // 用户决策：对外网络模式仅称「普通模式（推荐）」与「兼容模式（实验性功能）」。
                cardContainer {
                    VStack(spacing: 0) {
                        networkOptionRow(
                            mode: .standard,
                            symbol: "network",
                            title: t("oobe_network_standard_title", fallback: "普通模式"),
                            detail: t("oobe_network_standard_detail", fallback: "推荐")
                        )
                        Divider().padding(.leading, 52).opacity(0.45)
                        networkOptionRow(
                            mode: .ech,
                            symbol: "lock.shield",
                            title: t("oobe_network_ech_title", fallback: "兼容模式"),
                            detail: t("oobe_network_ech_detail", fallback: "实验性功能")
                        )
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 12)
        }
    }

    private func networkOptionRow(mode: NetworkMode, symbol: String, title: String, detail: String) -> some View {
        Button {
            selectedNetworkMode = mode
            if !dryRun {
                applyNetworkMode(mode)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if selectedNetworkMode == mode {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 3: Local Browsing Statistics

    private var browsingStatsStepView: some View {
        ScrollView {
            VStack(spacing: 20) {
                stepHeader(
                    symbol: "chart.bar.xaxis",
                    gradient: [Color(red: 0.34, green: 0.44, blue: 0.98), Color(red: 0.58, green: 0.36, blue: 0.96)],
                    title: t("oobe_stats_question_title", fallback: "要开启浏览统计吗？"),
                    subtitle: ""
                )

                HStack(spacing: 4) {
                    Text(t("oobe_stats_privacy_prefix", fallback: "数据仅保存在本机，隐私"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button {
                        showPrivacyPopover = true
                    } label: {
                        HStack(spacing: 3) {
                            Text(t("oobe_stats_privacy_highlight", fallback: "安全无虞"))
                                .font(.subheadline.weight(.semibold))
                            Image(systemName: "questionmark.circle")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showPrivacyPopover, arrowEdge: .top) {
                        privacyPopoverContent
                    }
                }

                cardContainer {
                    VStack(alignment: .leading, spacing: 14) {
                        featureRow(
                            symbol: "internaldrive.fill",
                            tint: .blue,
                            title: t("oobe_stats_tip_local_title", fallback: "纯本地存储"),
                            detail: t("oobe_stats_tip_local_detail", fallback: "所有浏览轨迹与时长仅存于本机，绝不上传至任何服务器。")
                        )
                        Divider().opacity(0.35)
                        featureRow(
                            symbol: "touchid",
                            tint: .green,
                            title: t("history_stats_lock_title", fallback: "历史与统计锁"),
                            detail: t("mac_oobe_stats_lock_detail", fallback: "支持通过触控 ID 或登录密码保护本地历史与统计。")
                        )
                        Divider().opacity(0.35)
                        featureRow(
                            symbol: "checkmark.seal.fill",
                            tint: .purple,
                            title: t("oobe_stats_tip_oss_title", fallback: "源码公开可审查"),
                            detail: t("oobe_stats_tip_oss_detail", fallback: "应用代码完全开源透明，你也可随时暂停记录或清空全部数据。")
                        )
                    }
                    .padding(18)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 12)
        }
    }

    private var privacyPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("oobe_stats_tip_title", fallback: "隐私安全说明"))
                .font(.headline)
            Text(t("oobe_stats_tip_local_detail", fallback: "所有浏览轨迹与时长仅存于本机，绝不上传至任何服务器。"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(t("oobe_stats_tip_oss_detail", fallback: "应用代码完全开源透明，你也可随时暂停记录或清空全部数据。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            if currentStep == .browsingStats {
                Button {
                    finishStatsChoice(enable: false)
                } label: {
                    Text(t("oobe_stats_later_button", fallback: "以后"))
                        .frame(minWidth: 110)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .disabled(isBusy)

                Button {
                    finishStatsChoice(enable: true)
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small) }
                        Text(t("oobe_stats_enable_button", fallback: "开启"))
                    }
                    .frame(minWidth: 140)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(isBusy)
            } else {
                Button {
                    advanceStep()
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small) }
                        Text(isLastStep ? t("done", fallback: "完成") : t("oobe_next_step", fallback: "下一步"))
                        if !isBusy {
                            Image(systemName: isLastStep ? "checkmark" : "arrow.right")
                                .font(.caption.weight(.bold))
                        }
                    }
                    .frame(minWidth: 180)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(isBusy)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: - Actions

    private func finishStatsChoice(enable: Bool) {
        enableBrowsingStats = enable
        if !dryRun {
            appState.runtime.settings.browsingStatsEnabled = enable
        }
        advanceStep()
    }

    private func advanceStep() {
        guard !isBusy else { return }
        if !isLastStep {
            movingForward = true
            withAnimation(.spring(duration: 0.30, bounce: 0.08)) {
                currentIndex += 1
            }
            return
        }

        if dryRun {
            finishDismiss()
            return
        }

        isBusy = true
        let rt = appState.runtime
        let chosenLang = selectedLanguage
        let chosenNet = selectedNetworkMode
        let chosenStats = enableBrowsingStats
        let completedSteps = steps

        Task { @MainActor in
            if completedSteps.contains(.language) {
                rt.settings.languageNum = chosenLang
            }
            if completedSteps.contains(.network) {
                rt.settings.networkMode = chosenNet
                rt.settings.oauthNetworkMode = chosenNet
                await rt.network.invalidateConnections()
            }
            if completedSteps.contains(.browsingStats) {
                rt.settings.browsingStatsEnabled = chosenStats
            }
            rt.settings.markOOBEStepsCompleted(completedSteps)
            isBusy = false
            finishDismiss()
        }
    }

    private func applyNetworkMode(_ mode: NetworkMode) {
        let rt = appState.runtime
        rt.settings.networkMode = mode
        rt.settings.oauthNetworkMode = mode
        Task {
            await rt.network.invalidateConnections()
        }
    }

    private func finishDismiss() {
        appState.isPresentingOOBE = false
        dismiss()
    }

    // MARK: - Helpers

    private func stepHeader(symbol: String, gradient: [Color], title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 60, height: 60)
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(title)
                .font(.system(size: 24, weight: .bold, design: .rounded))
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content()
            .background(
                colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor),
                in: shape
            )
            .overlay(
                shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
            )
    }

    private func featureRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func languageSubtitle(for option: AppLanguage) -> String {
        switch option {
        case .zhCN: return t("oobe_language_name_zh_hans", fallback: "中文（简体）")
        case .zhTW: return t("oobe_language_name_zh_hant", fallback: "中文（繁体）")
        case .enUS: return t("oobe_language_name_en_us", fallback: "英语（美国）")
        case .ja: return t("oobe_language_name_ja", fallback: "日语")
        case .ko: return t("oobe_language_name_ko", fallback: "韩语")
        }
    }
}
