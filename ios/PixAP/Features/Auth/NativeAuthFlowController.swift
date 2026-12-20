import AuthenticationServices
import PixAPCore
import SwiftUI
import UIKit
import WebKit

// MARK: - Native OOBE Controller (Language + Network Setup)

final class NativeOOBEViewController: UIHostingController<NativeOOBEView>, UIAdaptivePresentationControllerDelegate {
    let model: NativeOOBEModel

    // 用户决策：OOBE 采用 Apple 原生自下向上模态弹出（iPhone 全屏上升、iPad/Mac 居中弹窗+背景暗化），
    // 非预览模式下严禁点击空白处或手势下滑关闭，未完成前无法使用 App。
    init(
        steps: [OOBEStep]? = nil,
        dryRun: Bool = false,
        onComplete: @escaping () -> Void
    ) {
        let model = NativeOOBEModel(steps: steps, dryRun: dryRun, onComplete: onComplete)
        self.model = model
        super.init(rootView: NativeOOBEView(model: model))
        view.backgroundColor = .pixapGroupedBackground
        modalTransitionStyle = .coverVertical
        if UIDevice.current.isPadOrMac {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: 560, height: 740)
        } else {
            modalPresentationStyle = .fullScreen
        }
        isModalInPresentation = !dryRun
        presentationController?.delegate = self
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        isModalInPresentation = !model.dryRun
        presentationController?.delegate = self
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isModalInPresentation = !model.dryRun
        presentationController?.delegate = self
    }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        model.dryRun
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("Use init(steps:dryRun:onComplete:)")
    }
}

@MainActor
final class NativeOOBEModel: ObservableObject {
    struct LanguageOption: Identifiable {
        let language: AppLanguage
        var index: Int { language.rawValue }
        var title: String { language.displayName }
        var id: Int { index }
    }

    struct NetworkOption: Identifiable {
        let code: String
        let title: String
        let detail: String
        let symbol: String
        var id: String { code }
    }

    static let languages: [LanguageOption] = [
        .init(language: .zhCN),
        .init(language: .zhTW),
        .init(language: .enUS),
        .init(language: .ja),
        .init(language: .ko),
    ]

    // 用户决策：按页记录每个 OOBE 页是否已完成；老用户升级后仅自动补跑所有未完成页，未来新增 OOBE 页统一复用本步骤引擎。
    let steps: [OOBEStep]
    @Published var step = 0
    @Published var movingForward = true
    @Published var selectedLanguage: Int
    @Published var selectedNetworkMode: String
    @Published var enableBrowsingStats = false
    @Published var isBusy = false

    /// When `true`, OOBE runs in pure UI preview mode from the Debug Menu without mutating any persisted settings or completed OOBE steps.
    let dryRun: Bool
    private let onComplete: () -> Void
    private var networkModeTask: Task<Void, Never>?

    init(steps: [OOBEStep]? = nil, dryRun: Bool = false, onComplete: @escaping () -> Void) {
        self.dryRun = dryRun
        self.onComplete = onComplete
        let settings = PixAPRuntime.shared.settings
        if let steps, !steps.isEmpty {
            self.steps = steps
        } else if dryRun {
            self.steps = OOBEStep.allCases
        } else {
            let pending = settings.pendingOOBESteps
            self.steps = pending.isEmpty ? OOBEStep.allCases : pending
        }
        self.selectedLanguage = settings.languageNum
        self.selectedNetworkMode = settings.networkMode.rawValue
        self.enableBrowsingStats = false
    }

    var currentStep: OOBEStep {
        steps.indices.contains(step) ? steps[step] : (steps.last ?? .browsingStats)
    }

    var hasPreviousStep: Bool { step > 0 }
    var isLastStep: Bool { step >= steps.count - 1 }

    // 用户决策：OOBE 界面选择语言后立即按所选语言实时刷新界面文案（含调试预览模式）。
    var currentLanguage: AppLanguage {
        AppLanguage(rawValue: selectedLanguage) ?? .zhCN
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: currentLanguage, fallback: fallback)
    }

    func languageSubtitle(for option: AppLanguage) -> String {
        switch option {
        case .zhCN:
            return l10n("oobe_language_name_zh_hans", fallback: "中文（简体）")
        case .zhTW:
            return l10n("oobe_language_name_zh_hant", fallback: "中文（繁体）")
        case .enUS:
            return l10n("oobe_language_name_en_us", fallback: "英语（美国）")
        case .ja:
            return l10n("oobe_language_name_ja", fallback: "日语")
        case .ko:
            return l10n("oobe_language_name_ko", fallback: "韩语")
        }
    }

    // 用户决策：OOBE 保留网络连接方式页并收敛为「普通模式（推荐）」与「兼容模式（实验性功能）」两档，默认选中普通模式。
    var networkOptions: [NetworkOption] {
        [
            .init(
                code: NetworkMode.standard.rawValue,
                title: l10n("oobe_network_standard_title", fallback: "普通模式"),
                detail: l10n("oobe_network_standard_detail", fallback: "推荐"),
                symbol: "network"
            ),
            .init(
                code: NetworkMode.ech.rawValue,
                title: l10n("oobe_network_ech_title", fallback: "兼容模式"),
                detail: l10n("oobe_network_ech_detail", fallback: "实验性功能"),
                symbol: "lock.shield"
            ),
        ]
    }

    func selectLanguage(_ index: Int) {
        let clamped = min(max(0, index), 4)
        if selectedLanguage != clamped {
            PixAPHaptics.selection()
        }
        selectedLanguage = clamped
        guard !dryRun else { return }
        NativeCoreService.shared.setLanguage(index: clamped)
    }

    func selectNetworkMode(_ code: String) {
        if selectedNetworkMode != code {
            PixAPHaptics.selection()
        }
        selectedNetworkMode = code
        guard !dryRun else { return }
        if let mode = NetworkMode(rawValue: code) {
            networkModeTask?.cancel()
            networkModeTask = Task {
                guard !Task.isCancelled else { return }
                await NativeCoreService.shared.setNetworkMode(mode)
            }
        }
    }

    func goBack() {
        guard !isBusy, step > 0 else { return }
        movingForward = false
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            step = max(0, step - 1)
        }
    }

    // 用户决策：OOBE 浏览统计页默认关闭，底部提供「开启」或「以后」按钮明确选择。
    func finishStatsStep(enable: Bool) {
        guard !isBusy else { return }
        PixAPHaptics.impact(.light)
        enableBrowsingStats = enable
        if !dryRun {
            NativeCoreService.shared.setBrowsingStatsEnabled(enable)
        }
        advance()
    }

    func advance() {
        guard !isBusy else { return }
        let activeStep = currentStep
        if !dryRun {
            switch activeStep {
            case .language:
                NativeCoreService.shared.setLanguage(index: selectedLanguage)
            case .network:
                break
            case .browsingStats:
                NativeCoreService.shared.setBrowsingStatsEnabled(enableBrowsingStats)
            }
        }

        if !isLastStep {
            movingForward = true
            withAnimation(.spring(duration: 0.34, bounce: 0.08)) {
                step += 1
            }
            return
        }

        if dryRun {
            onComplete()
            return
        }

        isBusy = true
        let includesLanguage = steps.contains(.language)
        let includesNetwork = steps.contains(.network)
        let includesStats = steps.contains(.browsingStats)
        let chosenLanguage = selectedLanguage
        let chosenMode = NetworkMode(rawValue: selectedNetworkMode) ?? .standard
        let chosenStats = enableBrowsingStats
        let completedList = steps

        Task { @MainActor [weak self] in
            guard let self else { return }
            if includesLanguage {
                NativeCoreService.shared.setLanguage(index: chosenLanguage)
            }
            if includesNetwork {
                await NativeCoreService.shared.setNetworkMode(chosenMode)
            }
            if includesStats {
                NativeCoreService.shared.setBrowsingStatsEnabled(chosenStats)
            }
            NativeCoreService.shared.completeOOBESteps(completedList)
            self.isBusy = false
            self.onComplete()
        }
    }

    func closePreview() {
        onComplete()
    }
}

// 用户决策：App 图标、README、OOBE 欢迎页与登录界面统一采用 V4 精修版自适应亮暗色品牌图标；
// OOBE 网络选择页与浏览统计页顶部大图标使用对应主题的功能图标，而非重复使用 App Logo。
private struct PixAPBrandIconBadge: View {
    let size: CGFloat

    var body: some View {
        let radius = size * 0.225
        Image("PixAPBrandIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.16), radius: size * 0.16, y: size * 0.07)
    }
}

struct OOBEStepIconBadge: View {
    let symbol: String
    let colors: [Color]
    let size: CGFloat

    var body: some View {
        let radius = size * 0.225
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            LinearGradient(
                colors: colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.white.opacity(0.32), .clear],
                center: .topLeading,
                startRadius: 2,
                endRadius: size * 0.85
            )
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.16), radius: 3, y: 1)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
        )
        .shadow(color: (colors.first ?? .accentColor).opacity(0.28), radius: size * 0.18, y: size * 0.08)
    }
}

// 用户决策：OOBE 所有步骤（语言 / 网络 / 浏览统计）统一采用一致的 Apple 液态玻璃风格、统一顶部液态玻璃返回与底部悬浮操作区、统一左右翻页转场。
struct NativeOOBEView: View {
    @ObservedObject var model: NativeOOBEModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showStatsPrivacyTip = false

    private var stepTransition: AnyTransition {
        if model.movingForward {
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

    var body: some View {
        ZStack {
            Color.pixapGroupedBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                topNavigationChrome

                Group {
                    switch model.currentStep {
                    case .language:
                        languageStep
                    case .network:
                        networkStep
                    case .browsingStats:
                        browsingStatsStep
                    }
                }
                .id(model.currentStep)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(stepTransition)

                bottomActionDock
            }
        }
        .environment(\.locale, Locale(identifier: model.currentLanguage.localeIdentifier))
    }

    private var topNavigationChrome: some View {
        ZStack {
            if model.steps.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<model.steps.count, id: \.self) { idx in
                        Capsule(style: .continuous)
                            .fill(idx == model.step ? Color.accentColor : Color.primary.opacity(0.16))
                            .frame(width: idx == model.step ? 20 : 7, height: 6)
                            .animation(.spring(duration: 0.30, bounce: 0.1), value: model.step)
                    }
                }
            }

            HStack {
                if model.hasPreviousStep {
                    Button {
                        PixAPHaptics.impact(.light)
                        model.goBack()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.footnote.weight(.semibold))
                            Text(model.l10n("oobe_previous_step", fallback: "上一步"))
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("oobe-back-button")
                }

                Spacer()

                if model.dryRun {
                    Button {
                        PixAPHaptics.impact(.light)
                        model.closePreview()
                    } label: {
                        Text(model.l10n("close", fallback: "关闭"))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .accessibilityIdentifier("oobe-close-button")
                }
            }
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var bottomActionDock: some View {
        VStack(spacing: 10) {
            if model.currentStep == .browsingStats {
                Button {
                    model.finishStatsStep(enable: true)
                } label: {
                    HStack(spacing: 6) {
                        if model.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(model.l10n("oobe_stats_enable_button", fallback: "开启"))
                            .font(.headline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(maxWidth: 360)
                .disabled(model.isBusy)
                .accessibilityIdentifier("oobe-stats-enable-button")

                Button {
                    model.finishStatsStep(enable: false)
                } label: {
                    Text(model.l10n("oobe_stats_later_button", fallback: "以后"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(maxWidth: 360)
                .disabled(model.isBusy)
                .accessibilityIdentifier("oobe-stats-later-button")
            } else {
                Button {
                    PixAPHaptics.impact(.light)
                    model.advance()
                } label: {
                    HStack(spacing: 6) {
                        if model.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(
                            model.isLastStep
                                ? model.l10n("done", fallback: "完成")
                                : model.l10n("oobe_next_step", fallback: "下一步")
                        )
                        .font(.headline.weight(.semibold))
                        if !model.isBusy {
                            Image(systemName: model.isLastStep ? "checkmark" : "arrow.right")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(maxWidth: 360)
                .disabled(model.isBusy)
                .accessibilityIdentifier("oobe-advance-button")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 22)
    }

    private func oobeCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return content()
            .background(Color.pixapCardBackground, in: shape)
            .overlay(
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    lineWidth: 0.75
                )
            )
    }

    private var languageStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    PixAPBrandIconBadge(size: 72)
                        .padding(.bottom, 2)
                    Text(model.l10n("oobe_language_title", fallback: "选择语言"))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                    Text(model.l10n("oobe_language_subtitle", fallback: "选择后将立即应用于界面与翻译"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)
                .padding(.horizontal, 20)

                oobeCard {
                    VStack(spacing: 0) {
                        ForEach(Array(NativeOOBEModel.languages.enumerated()), id: \.element.id) { idx, option in
                            if idx > 0 {
                                Divider().padding(.leading, 18).opacity(0.45)
                            }
                            Button {
                                model.selectLanguage(option.index)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.title)
                                            .foregroundStyle(.primary)
                                            .font(.body.weight(.medium))
                                        Text(model.languageSubtitle(for: option.language))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.selectedLanguage == option.index {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                            .font(.title3)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("oobe-language-option-\(option.index)")
                        }
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)
        }
    }

    private var networkStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    OOBEStepIconBadge(
                        symbol: "network",
                        colors: [
                            Color(red: 0.14, green: 0.56, blue: 0.99),
                            Color(red: 0.20, green: 0.76, blue: 0.96),
                        ],
                        size: 72
                    )
                    .padding(.bottom, 2)
                    Text(model.l10n("oobe_network_title", fallback: "网络连接方式"))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                    Text(model.l10n("oobe_network_subtitle", fallback: "随时可以在「更多 → 偏好设置 → 网络」中调整"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)
                .padding(.horizontal, 20)

                oobeCard {
                    VStack(spacing: 0) {
                        ForEach(Array(model.networkOptions.enumerated()), id: \.element.id) { idx, option in
                            if idx > 0 {
                                Divider().padding(.leading, 56).opacity(0.45)
                            }
                            Button {
                                model.selectNetworkMode(option.code)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: option.symbol)
                                        .font(.title3)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.title)
                                            .foregroundStyle(.primary)
                                            .font(.body.weight(.medium))
                                        Text(option.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    if model.selectedNetworkMode == option.code {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                            .font(.title3)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("oobe-network-option-\(option.code)")
                        }
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)
        }
    }

    // 用户决策：OOBE 浏览统计页包含顶部统计图标、大字问句、带蓝色「安全无虞」与问号左对齐 Tip 的隐私说明、
    // 适配深浅色的美观真实感统计局部预览图，以及底部液态玻璃「开启 / 以后」双按钮。
    private var browsingStatsStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    OOBEStepIconBadge(
                        symbol: "chart.bar.xaxis",
                        colors: [
                            Color(red: 0.34, green: 0.44, blue: 0.98),
                            Color(red: 0.58, green: 0.36, blue: 0.96),
                        ],
                        size: 64
                    )
                    .padding(.bottom, 2)

                    Text(model.l10n("oobe_stats_question_title", fallback: "要开启浏览统计吗？"))
                        .font(.system(size: 29, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 3) {
                            Text(model.l10n("oobe_stats_privacy_prefix", fallback: "数据仅保存在本机，隐私"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                            statsPrivacyHighlightButton
                        }

                        VStack(spacing: 4) {
                            Text(model.l10n("oobe_stats_privacy_prefix", fallback: "数据仅保存在本机，隐私"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            statsPrivacyHighlightButton
                        }
                    }
                    .popover(isPresented: $showStatsPrivacyTip, arrowEdge: .top) {
                        OOBEStatsPrivacyTipView(language: model.currentLanguage)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, 20)

                StatsOOBEPreviewGraphic(language: model.currentLanguage)
                    .frame(maxWidth: 380)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier("oobe-step-browsing-stats")
    }

    private var statsPrivacyHighlightButton: some View {
        Button {
            PixAPHaptics.impact(.light)
            showStatsPrivacyTip = true
        } label: {
            HStack(spacing: 3) {
                Text(model.l10n("oobe_stats_privacy_highlight", fallback: "安全无虞"))
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "questionmark.circle")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("oobe-stats-privacy-tip-button")
    }
}

struct OOBEStatsPrivacyTipView: View {
    let language: AppLanguage

    private func l10n(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            tipContent
            ScrollView(showsIndicators: true) {
                tipContent
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(minWidth: 260, idealWidth: 308, maxWidth: 340, alignment: .leading)
    }

    private var tipContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n("oobe_stats_tip_title", "隐私安全说明"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)

            tipRow(
                symbol: "internaldrive.fill",
                tint: .blue,
                title: l10n("oobe_stats_tip_local_title", "纯本地存储"),
                detail: l10n("oobe_stats_tip_local_detail", "所有浏览轨迹与时长仅存于本机，绝不上传至任何服务器。")
            )
            tipRow(
                symbol: PixAPPlatformCapabilities.oobeBiometricSymbol,
                tint: .green,
                title: l10n(PixAPPlatformCapabilities.oobeBiometricTitleKey, PixAPPlatformCapabilities.oobeBiometricTitleFallback),
                detail: l10n(PixAPPlatformCapabilities.oobeBiometricDetailKey, PixAPPlatformCapabilities.oobeBiometricDetailFallback)
            )
            tipRow(
                symbol: "checkmark.seal.fill",
                tint: .purple,
                title: l10n("oobe_stats_tip_oss_title", "源码公开可审查"),
                detail: l10n("oobe_stats_tip_oss_detail", "应用代码完全开源透明，你也可随时暂停记录或清空全部数据。")
            )
        }
        .multilineTextAlignment(.leading)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tipRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Native Login Controller (OAuth + Token + ASWebAuthenticationSession)

final class NativeLoginViewController: UIHostingController<NativeLoginView> {
    init(onLoginSuccess: @escaping () -> Void) {
        let model = NativeLoginModel(onLoginSuccess: onLoginSuccess)
        super.init(rootView: NativeLoginView(model: model))
        model.presenterProvider = { [weak self] in self }
        modalPresentationStyle = UIDevice.current.isPadOrMac ? .formSheet : .pageSheet
        if UIDevice.current.isPadOrMac {
            preferredContentSize = CGSize(width: 480, height: 580)
        }
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("Use init(onLoginSuccess:)")
    }
}

@MainActor
final class NativeLoginModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var showTokenSheet = false
    @Published var tokenInput = ""
    @Published var tokenError: String?
    @Published var isSubmittingToken = false
    @Published var language: AppLanguage = PixAPRuntime.shared.settings.language

    private let onLoginSuccess: () -> Void
    private var authSession: ASWebAuthenticationSession?
    private var settingsObserver: NSObjectProtocol?
    private var pendingTokenLoginSuccess = false
    var presenterProvider: (() -> UIViewController?)?

    init(onLoginSuccess: @escaping () -> Void) {
        self.onLoginSuccess = onLoginSuccess
        super.init()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.language = PixAPRuntime.shared.settings.language
            }
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    func startOAuth(create: Bool, preferSystemSession: Bool = false) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            let hasExistingAccount = await PixAPRuntime.shared.auth.isLoggedIn()
            let urlString = await NativeCoreService.shared.generateLoginURL(create: create)
            self.isBusy = false
            guard let url = URL(string: urlString), !urlString.isEmpty else {
                self.errorMessage = self.l10n("login_generate_url_failed", fallback: "无法生成登录链接")
                return
            }
            if preferSystemSession {
                self.launchSystemAuthSession(url: url, hasExistingAccount: hasExistingAccount)
            } else {
                self.presentAuthWebView(url: url, hasExistingAccount: hasExistingAccount)
            }
        }
    }

    private func launchSystemAuthSession(url: URL, hasExistingAccount: Bool) {
        guard macHasActivePresentationWindow() else { return }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "pixiv") { [weak self] callbackURL, error in
            guard let self else { return }
            Task { @MainActor in
                self.authSession = nil
                if let callbackURL {
                    self.completeOAuth(callbackURL: callbackURL.absoluteString)
                } else if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    return
                } else if let error {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = hasExistingAccount
        authSession = session
        session.start()
    }

    private func presentAuthWebView(url: URL, hasExistingAccount: Bool) {
        guard let presenter = presenterProvider?() else { return }
        let webVC = NativeWebViewController(
            url: url,
            title: nil,
            isAuthFlow: true,
            useEphemeralDataStore: hasExistingAccount,
            onAuthCallback: { [weak self] callbackUrl in
                self?.completeOAuth(callbackURL: callbackUrl)
            },
            onOpenSystemSession: { [weak self] currentUrl in
                self?.launchSystemAuthSession(url: currentUrl, hasExistingAccount: hasExistingAccount)
            }
        )
        let nav = UINavigationController(rootViewController: webVC)
        nav.modalPresentationStyle = .pageSheet; nav.applyMacPreferredSheetSize(width: 620, height: 740)
        presenter.present(nav, animated: true)
    }

    func completeOAuth(callbackURL: String) {
        isBusy = true
        errorMessage = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await NativeCoreService.shared.completeOAuth(callbackURL: callbackURL)
            self.isBusy = false
            if outcome.ok {
                if let window = self.presenterProvider?()?.view.window {
                    NativeHUD.showSuccess(self.l10n("login_success", fallback: "登录成功"), in: window)
                }
                self.onLoginSuccess()
            } else {
                self.errorMessage = outcome.error ?? self.l10n("login_oauth_failed", fallback: "登录授权失败，请重试")
            }
        }
    }

    func clearTokenDraft() {
        tokenInput = ""
        tokenError = nil
    }

    func handleTokenSheetDismissed() {
        clearTokenDraft()
        guard pendingTokenLoginSuccess else { return }
        pendingTokenLoginSuccess = false
        if let window = presenterProvider?()?.view.window {
            NativeHUD.showSuccess(l10n("login_success", fallback: "登录成功"), in: window)
        }
        // Defer outer login modal dismissal to the next main run-loop turn after the inner
        // SwiftUI sheet finishes dismissing so UIKit never drops or collides the transition.
        DispatchQueue.main.async { [weak self] in
            self?.onLoginSuccess()
        }
    }

    func submitToken() {
        let trimmed = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmittingToken else { return }
        isSubmittingToken = true
        tokenError = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await NativeCoreService.shared.loginWithRefreshToken(trimmed)
            self.isSubmittingToken = false
            if outcome.ok {
                self.clearTokenDraft()
                self.pendingTokenLoginSuccess = true
                self.showTokenSheet = false
            } else {
                self.tokenError = outcome.error ?? self.l10n("login_token_invalid", fallback: "Token 无效或已过期")
            }
        }
    }

    func openTerms() {
        guard let url = URL(string: "https://www.pixiv.net/terms/?page=term") else { return }
        UIApplication.shared.open(url)
    }

    func dismiss() {
        presenterProvider?()?.dismiss(animated: true)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let macAnchor = macPresentationAnchor(for: session) { return macAnchor }
        if let window = presenterProvider?()?.view.window {
            return window
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        if let existingWindow = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first {
            return existingWindow
        }
        if let activeScene {
            return ASPresentationAnchor(windowScene: activeScene)
        }
        preconditionFailure("No active UIWindowScene available for ASWebAuthenticationSession presentation")
    }
}

struct NativeLoginView: View {
    @ObservedObject var model: NativeLoginModel

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 20)

                        VStack(spacing: 14) {
                            PixAPBrandIconBadge(size: 88)

                            Text("PixAP")
                                .font(.largeTitle.weight(.bold))
                            Text(model.l10n("login_subtitle", fallback: "为 Apple 生态打造的原生 Pixiv 客户端"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)

                        VStack(spacing: 12) {
                            Button {
                                model.startOAuth(create: false, preferSystemSession: false)
                            } label: {
                                HStack {
                                    if model.isBusy {
                                        ProgressView().tint(.white)
                                    } else {
                                        Image(systemName: "person.crop.circle.fill")
                                        Text(model.l10n("quick_view_login_button", fallback: "登录 Pixiv"))
                                            .fontWeight(.semibold)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                            }
                            .buttonStyle(.glassProminent)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .disabled(model.isBusy)

                            Button {
                                model.startOAuth(create: false, preferSystemSession: true)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(model.l10n("login_with_system_browser", fallback: "通过系统浏览器安全登录"))
                                        .fontWeight(.medium)
                                        .multilineTextAlignment(.center)
                                    PixAPExternalLinkIcon(size: 14.5, lineWidth: 1.5)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .disabled(model.isBusy)

                            Button {
                                model.tokenError = nil
                                model.showTokenSheet = true
                            } label: {
                                Label(
                                    model.l10n("login_with_refresh_token", fallback: "使用 Refresh Token 登录"),
                                    systemImage: "key.fill"
                                )
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .disabled(model.isBusy)

                            if let error = model.errorMessage, !error.isEmpty {
                                Text(error)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 4)
                            }
                        }
                        .frame(maxWidth: 340)
                        .padding(.horizontal, 24)

                        Spacer(minLength: 24)

                        HStack(spacing: 14) {
                            Button(model.l10n("login_register_account", fallback: "注册账号")) {
                                model.startOAuth(create: true, preferSystemSession: false)
                            }
                            .font(.footnote).macPlainButtonIfNeeded()
                            Text("|")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                            // 用户决策：登录页底部「服务条款」按钮打开外部浏览器，统一使用右上角开口外链矢量图标 PixAPExternalLinkIcon。
                            Button {
                                model.openTerms()
                            } label: {
                                HStack(spacing: 4) {
                                    Text(model.l10n("login_terms_of_service", fallback: "服务条款"))
                                    PixAPExternalLinkIcon(size: 11.5, lineWidth: 1.25)
                                }
                            }
                            .font(.footnote).macPlainButtonIfNeeded()
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("close", fallback: "关闭")) { model.dismiss() }
                }
            }
            .sheet(isPresented: $model.showTokenSheet, onDismiss: { model.handleTokenSheetDismissed() }) {
                NativeTokenSheetView(model: model)
                    .macSettingsPolish().macSheetSize(width: 480, height: 340)
                    .presentationDetents([.medium]).presentationDragIndicator(.visible)
            }
        }
        .onAppear {
            model.language = PixAPRuntime.shared.settings.language
        }
        .environment(\.locale, Locale(identifier: model.language.localeIdentifier))
    }
}

private struct NativeTokenSheetView: View {
    @ObservedObject var model: NativeLoginModel
    @State private var isTokenVisible = false

    private var toggleVisibilityLabel: String {
        if isTokenVisible {
            switch model.language {
            case .enUS: return "Hide Token"
            case .ja: return "トークンを隠す"
            case .ko: return "토큰 숨기기"
            case .zhTW: return "隱藏 Token"
            case .zhCN: return "隐藏 Token"
            }
        } else {
            switch model.language {
            case .enUS: return "Show Token"
            case .ja: return "トークンを表示"
            case .ko: return "토큰 표시"
            case .zhTW: return "顯示 Token"
            case .zhCN: return "显示 Token"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(model.l10n("login_token_section_title", fallback: "Pixiv Refresh Token")) {
                    HStack(spacing: 8) {
                        Group {
                            if isTokenVisible {
                                TextField(
                                    model.l10n("login_token_placeholder", fallback: "粘贴 Refresh Token"),
                                    text: $model.tokenInput
                                )
                            } else {
                                SecureField(
                                    model.l10n("login_token_placeholder", fallback: "粘贴 Refresh Token"),
                                    text: $model.tokenInput
                                )
                            }
                        }
                        .macCleanTextField().textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .font(.system(.body, design: .monospaced))
                        .submitLabel(.go)
                        .onSubmit {
                            model.submitToken()
                        }

                        Button {
                            isTokenVisible.toggle()
                        } label: {
                            Image(systemName: isTokenVisible ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(toggleVisibilityLabel)
                        .accessibilityIdentifier("login-token-visibility-toggle")
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
                if let err = model.tokenError, !err.isEmpty {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .listRowBackground(Color.pixapCardBackground)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(model.l10n("login_token_sheet_title", fallback: "Token 登录"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("cancel", fallback: "取消")) {
                        isTokenVisible = false
                        model.clearTokenDraft()
                        model.showTokenSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.l10n("login", fallback: "登录")) {
                        model.submitToken()
                    }
                    .fontWeight(.semibold)
                    .disabled(model.isSubmittingToken || model.tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onDisappear {
            isTokenVisible = false
            model.clearTokenDraft()
        }
        .environment(\.locale, Locale(identifier: model.language.localeIdentifier))
    }
}

// MARK: - Native WKWebView Controller (OAuth & General Web Pages)

final class NativeWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let initialURL: URL
    private let customTitle: String?
    private let isAuthFlow: Bool
    private let useEphemeralDataStore: Bool
    private let onAuthCallback: ((String) -> Void)?
    private let onOpenSystemSession: ((URL) -> Void)?

    var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let errorStateView = NativeErrorStateView()
    private var progressObservation: NSKeyValueObservation?
    private var reloadBarButtonItem: UIBarButtonItem?
    private var externalOpenBarButtonItem: UIBarButtonItem?
    private var handledAuthCallback = false
    private var lastRequestedURL: URL

    init(
        url: URL,
        title: String? = nil,
        isAuthFlow: Bool = false,
        useEphemeralDataStore: Bool = false,
        onAuthCallback: ((String) -> Void)? = nil,
        onOpenSystemSession: ((URL) -> Void)? = nil
    ) {
        self.initialURL = url
        self.lastRequestedURL = url
        self.customTitle = title
        self.isAuthFlow = isAuthFlow
        self.useEphemeralDataStore = useEphemeralDataStore
        self.onAuthCallback = onAuthCallback
        self.onOpenSystemSession = onOpenSystemSession
        super.init(nibName: nil, bundle: nil)
        applyLocalizedChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(url:...)")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )
        let reloadItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(handleReload)
        )
        // 用户决策：网页视图外部打开按钮统一使用右上角开口外链矢量图标 PixAPExternalLinkIcon，替代 safari 图标。
        let externalOpenItem = UIBarButtonItem(
            image: PixAPExternalLinkIcon.uiImage(size: 19, lineWidth: 1.75),
            style: .plain,
            target: self,
            action: #selector(handleOpenExternal)
        )
        reloadBarButtonItem = reloadItem
        externalOpenBarButtonItem = externalOpenItem
        navigationItem.rightBarButtonItems = [reloadItem, externalOpenItem]
        applyLocalizedChrome()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyLocalizedChrome),
            name: .pixapSettingsDidChange,
            object: nil
        )

        let cfg = WKWebViewConfiguration()
        // When adding a new account while an existing account is already signed in, isolate
        // cookies via `.nonPersistent()` so the previous Pixiv web session is not silently reused.
        // Short-circuit so general web pages and already-ephemeral auth flows never touch SQLite/Keychain on MainActor.
        let needsEphemeralStore: Bool
        if useEphemeralDataStore {
            needsEphemeralStore = true
        } else if isAuthFlow && !PixAPRuntime.shared.isDemoMode {
            needsEphemeralStore = (try? PixAPRuntime.shared.accountStore.allAccounts().isEmpty) == false
        } else {
            needsEphemeralStore = false
        }
        cfg.websiteDataStore = needsEphemeralStore ? .nonPersistent() : .default()
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        view.addSubview(errorStateView)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        view.addSubview(progressView)

        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            errorStateView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let p = Float(wv.estimatedProgress)
            self.progressView.setProgress(p, animated: true)
            self.progressView.isHidden = p >= 1.0
        }

        webView.load(URLRequest(url: initialURL))
    }

    @objc private func applyLocalizedChrome() {
        let lang = PixAPRuntime.shared.settings.language
        if let customTitle {
            title = customTitle
        } else {
            title = isAuthFlow
                ? PixAPL10n.text("quick_view_login_button", language: lang, fallback: "登录 Pixiv")
                : PixAPL10n.text("webview_default_title", language: lang, fallback: "网页")
        }
        reloadBarButtonItem?.accessibilityLabel = PixAPL10n.text("refresh", language: lang, fallback: "刷新")
        externalOpenBarButtonItem?.accessibilityLabel = PixAPL10n.text("webview_open_external", language: lang, fallback: "在外部打开")
    }

    @objc func handleClose() {
        dismiss(animated: true)
    }

    @objc func handleReload() {
        errorStateView.hide()
        if webView.url != nil {
            webView.reload()
        } else {
            webView.load(URLRequest(url: lastRequestedURL))
        }
    }

    @objc private func handleOpenExternal() {
        let target = webView.url ?? lastRequestedURL
        if isAuthFlow, let onOpenSystemSession {
            dismiss(animated: true) {
                onOpenSystemSession(target)
            }
        } else {
            UIApplication.shared.open(target)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        errorStateView.hide()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        errorStateView.hide()
        progressView.isHidden = true
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    private func handleNavigationError(_ error: Error) {
        guard !handledAuthCallback else { return }
        let nsError = error as NSError
        // Ignore expected cancellations (redirects, user reloads, or intercepted OAuth callbacks).
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }
        progressView.isHidden = true
        errorStateView.show(message: error.localizedDescription) { [weak self] in
            self?.handleReload()
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isAuthFlow, navigationAction.sourceFrame.isMainFrame, let callback = extractPixivAuthCallback(from: url) {
                if !handledAuthCallback {
                    handledAuthCallback = true
                    dismiss(animated: true) { [onAuthCallback] in
                        onAuthCallback?(callback)
                    }
                }
                return nil
            }
            if navigationAction.targetFrame == nil || !(navigationAction.targetFrame?.isMainFrame ?? false),
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                lastRequestedURL = url
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if isAuthFlow, navigationAction.targetFrame?.isMainFrame == true, let callback = extractPixivAuthCallback(from: url) {
            if !handledAuthCallback {
                handledAuthCallback = true
                dismiss(animated: true) { [onAuthCallback] in
                    onAuthCallback?(callback)
                }
            }
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame?.isMainFrame == true,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            lastRequestedURL = url
        }
        decisionHandler(.allow)
    }

    private func extractPixivAuthCallback(from url: URL) -> String? {
        if url.scheme?.lowercased() == "pixiv", let host = url.host?.lowercased(), host == "account" {
            return url.absoluteString
        }
        // Handle Pixiv's https redirect wrapper carrying `?code=...`
        if url.scheme?.lowercased() == "https",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let host = url.host?.lowercased(), (host == "app-api.pixiv.net" || host.hasSuffix(".pixiv.net")),
           url.path == "/web/v1/users/auth/pixiv/callback",
           let code = components.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty {
            var cb = URLComponents(string: "pixiv://account/login")
            cb?.queryItems = [URLQueryItem(name: "code", value: code)]
            return cb?.string
        }
        return nil
    }
}
