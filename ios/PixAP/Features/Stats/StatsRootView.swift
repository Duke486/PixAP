import Combine
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Main Statistics Dashboard (Mandatory Biometric Gate + Apple Health Aesthetic)

struct StatsRootView: View {
    @ObservedObject var model: MoreSettingsModel
    @StateObject private var viewModel = StatsViewModel()

    @State private var showReplayStory = false
    @State private var showPosterStudio = false
    @State private var pendingOpenPosterAfterReplay = false
    @State private var showHiddenTagsSheet = false
    @State private var showClearOptions = false
    @State private var pendingClearAllConfirm = false
    @State private var didTriggerDemoPresentation = false
    @State private var showOOBEPrivacyTip = false
    @State private var showTemporaryPrivacyBlur = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    private var language: AppLanguage {
        _ = model.settingsRevision
        return model.settings.language
    }

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private var scopeBinding: Binding<Int> {
        Binding(
            get: { viewModel.scope.rawValue },
            set: { raw in
                if let next = StatsTimeScope(rawValue: raw) {
                    viewModel.selectScope(next)
                }
            }
        )
    }

    var body: some View {
        let _ = model.settingsRevision
        ZStack {
            Color.pixapGroupedBackground.ignoresSafeArea()

            if viewModel.lockState == .checking {
                Color.clear
            } else if viewModel.lockState != .unlocked {
                lockedOverlayView
                    .transition(.opacity)
            } else {
                unlockedDashboardView
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }

            if showTemporaryPrivacyBlur && viewModel.lockState == .unlocked {
                StatsTemporaryPrivacyBlurOverlay()
                    .accessibilityHidden(true)
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.06), value: viewModel.lockState)
        .navigationTitle(l10n("stats_title", "统计"))
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
        .toolbar {
            if viewModel.lockState == .unlocked {
                let hasRawData = viewModel.snapshot?.hasAnyRawDataInAccount == true
                let isShowingActiveDashboard = viewModel.isTrackingEnabled && hasRawData
                ToolbarItemGroup(placement: .primaryAction) {
                    if isShowingActiveDashboard, let snap = viewModel.snapshot, !snap.isEmptyInScope {
                        Button {
                            PixAPHaptics.impact(.light)
                            showPosterStudio = true
                        } label: {
                            Image(systemName: "photo.artframe")
                        }
                        .accessibilityLabel(l10n("stats_poster_studio_title", "分享海报"))
                        .accessibilityIdentifier("stats-toolbar-poster")
                    }

                    if viewModel.isTrackingEnabled || hasRawData {
                        Menu {
                            Button {
                                viewModel.setTrackingEnabled(!viewModel.isTrackingEnabled)
                            } label: {
                                Label(
                                    viewModel.isTrackingEnabled
                                        ? l10n("stats_pause_tracking", "暂停统计")
                                        : l10n("stats_paused_resume_button", "重新开启"),
                                    systemImage: viewModel.isTrackingEnabled ? "pause.circle" : "play.circle"
                                )
                            }

                            if viewModel.isTrackingEnabled {
                                Button {
                                    viewModel.setHideR18(!viewModel.hideR18)
                                } label: {
                                    Label(
                                        l10n("stats_hide_r18", "隐藏限制级内容"),
                                        systemImage: viewModel.hideR18 ? "checkmark.circle.fill" : "eye.slash"
                                    )
                                }

                                Button {
                                    showHiddenTagsSheet = true
                                } label: {
                                    Label(
                                        l10n("stats_manage_hidden_tags", "管理隐藏标签"),
                                        systemImage: "tag.slash"
                                    )
                                }
                            }

                            if hasRawData {
                                Divider()
                                Button(role: .destructive) {
                                    showClearOptions = true
                                } label: {
                                    Label(l10n("stats_clear_data", "清除统计数据"), systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityIdentifier("stats-toolbar-menu")
                    }
                }
            }
        }
        .onAppear {
            viewModel.handleAppear()
        }
        .onDisappear {
            let hasPresentedUIKitModal = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .contains { scene in
                    scene.windows.contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
                }
            if !showReplayStory && !showPosterStudio && !showHiddenTagsSheet && !pendingOpenPosterAfterReplay && !hasPresentedUIKitModal {
                showTemporaryPrivacyBlur = false
                viewModel.handleDisappear()
            }
        }
        .onChange(of: viewModel.lockState) { _, newState in
            if newState != .unlocked {
                showTemporaryPrivacyBlur = false
                dismissPresentedModals()
            }
        }
        // 用户决策：与历史记录多任务切换防窥策略一致，仅在已解锁态失活期间叠加临时模糊遮罩（绝不干扰 Face ID 鉴权弹窗），退后台仍立即重锁。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            guard viewModel.lockState == .unlocked else { return }
            showTemporaryPrivacyBlur = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            showTemporaryPrivacyBlur = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            showTemporaryPrivacyBlur = false
            dismissPresentedModals()
        }
        .onChange(of: viewModel.snapshot) { _, newSnap in
            triggerDemoModalIfRequested(snapshot: newSnap)
        }
        .fullScreenCover(
            isPresented: $showReplayStory,
            onDismiss: {
                if pendingOpenPosterAfterReplay {
                    pendingOpenPosterAfterReplay = false
                    if viewModel.lockState == .unlocked {
                        showPosterStudio = true
                    }
                }
            }
        ) {
            if viewModel.lockState == .unlocked {
                StatsReplayStoryContainerView(
                    viewModel: viewModel,
                    targetScope: viewModel.scope == .week ? .month : viewModel.scope,
                    language: language,
                    onOpenPoster: {
                        pendingOpenPosterAfterReplay = true
                        showReplayStory = false
                    },
                    onDismiss: {
                        pendingOpenPosterAfterReplay = false
                        showReplayStory = false
                    }
                )
                .overlay {
                    if showTemporaryPrivacyBlur && viewModel.lockState == .unlocked {
                        StatsTemporaryPrivacyBlurOverlay()
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .sheet(isPresented: $showPosterStudio) {
            Group {
                if viewModel.lockState == .unlocked {
                    StatsPosterStudioView(
                        viewModel: viewModel,
                        initialScope: viewModel.scope == .week ? .month : viewModel.scope
                    ) {
                        showPosterStudio = false
                    }
                }
            }
            .overlay {
                if showTemporaryPrivacyBlur && viewModel.lockState == .unlocked {
                    StatsTemporaryPrivacyBlurOverlay()
                        .accessibilityHidden(true)
                }
            }
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showHiddenTagsSheet) {
            Group {
                if viewModel.lockState == .unlocked {
                    StatsHiddenTagsSheet(viewModel: viewModel, language: language)
                }
            }
            .overlay {
                if showTemporaryPrivacyBlur && viewModel.lockState == .unlocked {
                    StatsTemporaryPrivacyBlurOverlay()
                        .accessibilityHidden(true)
                }
            }
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            l10n("stats_clear_data", "清除统计数据"),
            isPresented: $showClearOptions,
            titleVisibility: .visible
        ) {
            Button(
                String(
                    format: l10n("stats_clear_current_account", "仅清除当前账号（%@）"),
                    viewModel.accountDisplayName
                ),
                role: .destructive
            ) {
                viewModel.clearCurrentAccountStats()
            }
            Button(l10n("stats_clear_all_accounts", "清除本机全部账号统计"), role: .destructive) {
                guard viewModel.lockState == .unlocked else { return }
                pendingClearAllConfirm = true
            }
            Button(l10n("cancel", "取消"), role: .cancel) {}
        } message: {
            Text(l10n("stats_clear_data_message", "清除后将无法恢复，仅影响本机统计记录。"))
        }
        .alert(
            l10n("stats_clear_all_confirm_title", "确认清除全部统计？"),
            isPresented: $pendingClearAllConfirm
        ) {
            Button(l10n("cancel", "取消"), role: .cancel) {}
            Button(l10n("clear", "清除"), role: .destructive) {
                viewModel.clearAllAccountsStats()
            }
        } message: {
            Text(l10n("stats_clear_all_confirm_message", "将永久清空本机所有账号与游客的全部浏览统计记录。"))
        }
        .accessibilityIdentifier("settings-page-stats")
    }

    // MARK: - Mandatory Biometric Minimal Lock View

    // 用户决策：进入统计页始终受面容 ID / 触控 ID / 密码保护，未验证前绝不露出任何数据；锁定界面移除背景卡片，极简呈现图标、单行提示与液态玻璃解锁按钮。
    private var lockedOverlayView: some View {
        VStack(spacing: 14) {
            Spacer()

            Image(systemName: "lock.fill")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            Text(viewModel.lockStatusMessage ?? l10n("lock_minimal_hint", "使用屏锁即可查看"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                PixAPHaptics.impact(.light)
                viewModel.authenticateToUnlock()
            } label: {
                HStack(spacing: 6) {
                    if viewModel.lockState == .authenticating {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(l10n("lock_minimal_unlock", "解锁"))
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(viewModel.lockState == .authenticating)
            .padding(.top, 4)
            .accessibilityIdentifier("stats-unlock-button")

            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("stats-locked-overlay")
    }

    // MARK: - Unlocked Dashboard

    // 用户决策：
    // 1. 无统计数据且未开启统计：展示类 OOBE 的询问开启界面，底部仅保留一个「开启」按钮；
    // 2. 已暂停且有历史数据：不显示任何统计图表，居中显示大图标与「统计已暂停」，下方提供「重新开启」与「清除统计数据」按钮；
    // 3. 已开启但无数据：展示等待态；4. 已开启且有数据：展示完整仪表盘。
    private var unlockedDashboardView: some View {
        GeometryReader { geo in
            let isWide = horizontalSizeClass == .regular && geo.size.width >= 680

            if let snap = viewModel.snapshot {
                let hasRawData = snap.hasAnyRawDataInAccount
                if !viewModel.isTrackingEnabled && hasRawData {
                    pausedStatsView
                } else if !viewModel.isTrackingEnabled && !hasRawData {
                    disabledEmptyWelcomeView(isWide: isWide)
                } else if !hasRawData {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 14) {
                            enabledWaitingEmptyView
                        }
                        .frame(maxWidth: 680) // 用户决策：iPad 横屏限宽 680pt 避免卡片与图表过度拉宽
                        .padding(.horizontal, isWide ? 24 : 16)
                        .padding(.top, 8)
                        .padding(.bottom, isWide ? 44 : 96)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 14) {
                            if !viewModel.deviceHasPasscode {
                                passcodeAdvisoryBanner
                            }

                            periodControlsSection

                            if !snap.isEmptyInScope {
                                replayHeroBanner(snapshot: snap)
                            }

                            accountAndPrivacyRibbon

                            if snap.isEmptyInScope {
                                periodEmptyCard
                            } else {
                                dashboardCards(snapshot: snap, isWide: isWide)
                            }
                        }
                        .frame(maxWidth: 680) // 用户决策：iPad 横屏限宽 680pt 避免卡片与图表过度拉宽
                        .padding(.horizontal, isWide ? 24 : 16)
                        .padding(.top, 8)
                        .padding(.bottom, isWide ? 44 : 96)
                        .frame(maxWidth: .infinity)
                    }
                }
            } else if viewModel.isLoading {
                VStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Controls & Banners

    private var periodControlsSection: some View {
        VStack(spacing: 10) {
            LiquidGlassSegmentedBar(
                titles: [
                    l10n("stats_scope_week", "周"),
                    l10n("stats_scope_month", "月"),
                    l10n("stats_scope_year", "年"),
                    l10n("stats_scope_all", "全部"),
                ],
                selectedIndex: scopeBinding,
                height: 38,
                apportionsByContent: false,
                fillsProposedWidth: true,
                selectionAnimation: .spring(duration: 0.30, bounce: 0.08)
            )
            .frame(maxWidth: 420)
            .accessibilityIdentifier("stats-scope-segmented")

            if viewModel.scope != .all {
                HStack(spacing: 14) {
                    Button {
                        viewModel.stepPeriod(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Text(StatsFormatters.periodTitle(scope: viewModel.scope, anchorDate: viewModel.anchorDate, language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .frame(minWidth: 120)

                    Button {
                        viewModel.stepPeriod(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(viewModel.canStepForward ? .primary : .quaternary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.canStepForward)
                }
            }
        }
    }

    private var accountAndPrivacyRibbon: some View {
        HStack(spacing: 8) {
            Label(viewModel.accountDisplayName, systemImage: "person.crop.circle")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if viewModel.isUsingMockData {
                Text(l10n("stats_mock_data_badge", "模拟数据"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }

            Spacer()

            Button {
                viewModel.setHideR18(!viewModel.hideR18)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.hideR18 ? "eye.slash.fill" : "eye")
                        .font(.caption2)
                    Text(
                        viewModel.hideR18
                            ? l10n("stats_r18_hidden_pill", "已隐藏特定内容")
                            : l10n("stats_r18_shown_pill", "含特定内容")
                    )
                    .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(viewModel.hideR18 ? Color.accentColor : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .glassEffect(
                    viewModel.hideR18 ? .regular.tint(Color.accentColor.opacity(0.14)).interactive() : .regular.interactive(),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("stats-r18-toggle-pill")
        }
        .padding(.horizontal, 4)
    }

    private var passcodeAdvisoryBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.open.trianglebadge.exclamationmark")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(l10n("stats_passcode_advisory", "开启系统密码或面容 ID 后可自动锁定本页"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func replayHeroBanner(snapshot: StatsSnapshot) -> some View {
        let accent = StatsPalette.accentFromSettings()
        let replayScope: StatsTimeScope = (snapshot.scope == .week) ? .month : snapshot.scope
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        return Button {
            PixAPHaptics.impact(.light)
            showReplayStory = true
        } label: {
            ZStack {
                LinearGradient(
                    colors: [
                        accent.opacity(colorScheme == .dark ? 0.52 : 0.88),
                        Color(red: 0.24, green: 0.20, blue: 0.56).opacity(colorScheme == .dark ? 0.72 : 0.92),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [Color.white.opacity(0.22), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 240
                )

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.caption2.weight(.bold))
                            Text(l10n("stats_recap_brand_badge", "PixAP Recap"))
                                .font(.caption2.weight(.bold))
                                .tracking(0.5)
                        }
                        .foregroundStyle(.white.opacity(0.84))

                        Text(StatsFormatters.replayTitle(scope: replayScope, anchorDate: snapshot.anchorDate, language: language))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(l10n("stats_replay_banner_sub", "回顾浏览轨迹与年度口味变迁，一键生成分享海报"))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            .shadow(color: accent.opacity(colorScheme == .dark ? 0.18 : 0.22), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("stats-replay-banner")
    }

    // MARK: - Responsive Dashboard Grid

    @ViewBuilder
    private func dashboardCards(snapshot: StatsSnapshot, isWide: Bool) -> some View {
        StatsBentoGridView(snapshot: snapshot, language: language, isWide: isWide)

        StatsTrendChartCard(snapshot: snapshot, language: language)

        if isWide {
            HStack(alignment: .top, spacing: 14) {
                StatsHourlyRhythmCard(snapshot: snapshot, language: language)
                StatsContentBreakdownCard(snapshot: snapshot, language: language)
            }
        } else {
            StatsHourlyRhythmCard(snapshot: snapshot, language: language)
            StatsContentBreakdownCard(snapshot: snapshot, language: language)
        }

        StatsMonthlyTagEvolutionCard(
            shifts: snapshot.monthlyTopTags,
            language: language
        ) { tag in
            PixAPNavigationBus.navigate(.searchResult(word: tag))
        }

        if isWide {
            HStack(alignment: .top, spacing: 14) {
                StatsTopTagsCard(
                    tags: snapshot.topTags,
                    language: language,
                    onSelectTag: { PixAPNavigationBus.navigate(.searchResult(word: $0)) },
                    onHideTag: { viewModel.hideTag($0) }
                )
                StatsTopAuthorsCard(
                    authors: snapshot.topAuthors,
                    language: language
                ) { authorId in
                    PixAPNavigationBus.navigate(.userProfile(id: authorId))
                }
            }
        } else {
            StatsTopTagsCard(
                tags: snapshot.topTags,
                language: language,
                onSelectTag: { PixAPNavigationBus.navigate(.searchResult(word: $0)) },
                onHideTag: { viewModel.hideTag($0) }
            )
            StatsTopAuthorsCard(
                authors: snapshot.topAuthors,
                language: language
            ) { authorId in
                PixAPNavigationBus.navigate(.userProfile(id: authorId))
            }
        }
    }

    // MARK: - Empty, Paused & Onboarding States

    // 用户决策：暂停统计后隐藏全部统计图表，仅居中展示大图标、「统计已暂停」以及「重新开启 / 清除统计数据」两个液态玻璃按钮。
    private var pausedStatsView: some View {
        VStack(spacing: 16) {
            Spacer()

            OOBEStepIconBadge(
                symbol: "pause.fill",
                colors: [
                    Color(red: 0.96, green: 0.56, blue: 0.22),
                    Color(red: 0.92, green: 0.38, blue: 0.34),
                ],
                size: 72
            )
            .padding(.bottom, 4)

            Text(l10n("stats_paused_title", "统计已暂停"))
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)

            Text(l10n("stats_paused_subtitle", "已保留本机历史统计，暂停期间不会记录新数据"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            VStack(spacing: 12) {
                Button {
                    PixAPHaptics.impact(.light)
                    viewModel.setTrackingEnabled(true)
                } label: {
                    Text(l10n("stats_paused_resume_button", "重新开启"))
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("stats-paused-resume-button")

                Button(role: .destructive) {
                    PixAPHaptics.impact(.light)
                    showClearOptions = true
                } label: {
                    Text(l10n("stats_clear_data", "清除统计数据"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("stats-paused-clear-button")
            }
            .frame(maxWidth: 280)
            .padding(.top, 10)

            Spacer()
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("stats-paused-overlay")
    }

    // 用户决策：无统计数据且未开启统计时打开统计页，呈现类 OOBE 的统计开启引导，底部仅保留一个「开启」按钮。
    private func disabledEmptyWelcomeView(isWide: Bool) -> some View {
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

                    Text(l10n("oobe_stats_question_title", "要开启浏览统计吗？"))
                        .font(.system(size: 29, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 3) {
                            Text(l10n("oobe_stats_privacy_prefix", "数据仅保存在本机，隐私"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                            oobePrivacyHighlightButton
                        }

                        VStack(spacing: 4) {
                            Text(l10n("oobe_stats_privacy_prefix", "数据仅保存在本机，隐私"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            oobePrivacyHighlightButton
                        }
                    }
                    .popover(isPresented: $showOOBEPrivacyTip, arrowEdge: .top) {
                        OOBEStatsPrivacyTipView(language: language)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .padding(.top, 8)

                StatsOOBEPreviewGraphic(language: language)
                    .frame(maxWidth: 380)

                Button {
                    PixAPHaptics.impact(.light)
                    viewModel.setTrackingEnabled(true)
                } label: {
                    Text(l10n("oobe_stats_enable_button", "开启"))
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(maxWidth: 340)
                .padding(.top, 6)
                .accessibilityIdentifier("stats-enable-button")
            }
            .padding(.horizontal, isWide ? 24 : 20)
            .padding(.bottom, isWide ? 44 : 104)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("stats-empty-off-welcome")
    }

    private var oobePrivacyHighlightButton: some View {
        Button {
            PixAPHaptics.impact(.light)
            showOOBEPrivacyTip = true
        } label: {
            HStack(spacing: 3) {
                Text(l10n("oobe_stats_privacy_highlight", "安全无虞"))
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "questionmark.circle")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
    }

    private var enabledWaitingEmptyView: some View {
        StatsCardContainer(padding: 26) {
            VStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(l10n("stats_waiting_title", "已开启本地统计"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                Text(l10n("stats_waiting_subtitle", "浏览作品或小说后，这里会自动展示你的浏览趋势与偏好。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .padding(.top, 20)
    }

    private var periodEmptyCard: some View {
        StatsCardContainer(padding: 28) {
            VStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
                Text(l10n("stats_period_empty", "该时间范围内暂无记录"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    private func dismissPresentedModals() {
        guard showReplayStory
            || showPosterStudio
            || pendingOpenPosterAfterReplay
            || showHiddenTagsSheet
            || showClearOptions
            || pendingClearAllConfirm
            || showOOBEPrivacyTip else {
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pendingOpenPosterAfterReplay = false
            showReplayStory = false
            showPosterStudio = false
            showHiddenTagsSheet = false
            showClearOptions = false
            pendingClearAllConfirm = false
            showOOBEPrivacyTip = false
        }
    }

    private func triggerDemoModalIfRequested(snapshot: StatsSnapshot?) {
        #if targetEnvironment(simulator)
        guard !didTriggerDemoPresentation,
              PixAPRuntime.shared.isDemoMode,
              let snapshot, !snapshot.isEmptyInScope,
              let page = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] else {
            return
        }
        if page == "stats_replay" {
            didTriggerDemoPresentation = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard viewModel.lockState == .unlocked else { return }
                showReplayStory = true
            }
        } else if page == "stats_poster" {
            didTriggerDemoPresentation = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard viewModel.lockState == .unlocked else { return }
                showPosterStudio = true
            }
        }
        #endif
    }
}

// MARK: - Temporary App-Switcher Privacy Blur Overlay

private struct StatsTemporaryPrivacyBlurOverlay: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.thickMaterial)
            Color.pixapGroupedBackground.opacity(0.72)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Async Replay Snapshot Loader Container

private struct StatsReplayStoryContainerView: View {
    @ObservedObject var viewModel: StatsViewModel
    let targetScope: StatsTimeScope
    let language: AppLanguage
    let onOpenPoster: () -> Void
    let onDismiss: () -> Void

    @State private var cachedSnapshot: StatsSnapshot?
    @State private var didFinishLoading = false

    init(
        viewModel: StatsViewModel,
        targetScope: StatsTimeScope,
        language: AppLanguage,
        onOpenPoster: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.targetScope = targetScope
        self.language = language
        self.onOpenPoster = onOpenPoster
        self.onDismiss = onDismiss

        let reusableInitial: StatsSnapshot? = {
            guard viewModel.lockState == .unlocked,
                  let existing = viewModel.snapshot,
                  existing.accountKey == viewModel.accountKey,
                  existing.scope == targetScope,
                  existing.anchorDate == viewModel.anchorDate,
                  existing.hideR18 == viewModel.hideR18 else {
                return nil
            }
            return existing
        }()
        _cachedSnapshot = State(initialValue: reusableInitial)
        _didFinishLoading = State(initialValue: reusableInitial != nil)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let snapshot = cachedSnapshot {
                StatsReplayStoryView(
                    snapshot: snapshot,
                    accountDisplayName: viewModel.accountDisplayName,
                    language: language,
                    onOpenPoster: onOpenPoster,
                    onDismiss: onDismiss
                )
                .transition(.opacity)
            } else {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            onDismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)

                    Spacer()
                    ProgressView()
                        .tint(.white)
                    Spacer()
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            guard !didFinishLoading else { return }
            let loaded = await viewModel.loadCustomSnapshot(
                scope: targetScope,
                hideR18: viewModel.hideR18
            )
            guard !Task.isCancelled else { return }
            didFinishLoading = true
            if let snapshot = loaded ?? viewModel.snapshot {
                withAnimation(.easeOut(duration: 0.2)) {
                    cachedSnapshot = snapshot
                }
            } else {
                onDismiss()
            }
        }
    }
}

// MARK: - Hidden Tags Management Sheet

private struct StatsHiddenTagsSheet: View {
    @ObservedObject var viewModel: StatsViewModel
    let language: AppLanguage
    @Environment(\.dismiss) private var dismiss

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if viewModel.hiddenTags.isEmpty {
                        Text(l10n("stats_hidden_tags_empty", "尚未手动隐藏任何标签"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.pixapCardBackground)
                    } else {
                        ForEach(viewModel.hiddenTags) { item in
                            HStack {
                                Text(item.tagName)
                                    .font(.body)
                                Spacer()
                                Button(l10n("stats_restore_tag", "恢复")) {
                                    viewModel.unhideTag(item.tagName)
                                }
                                .font(.footnote.weight(.semibold))
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        }
                    }
                } footer: {
                    Text(l10n("stats_hidden_tags_footer", "系统会自动忽略类似 users入り 的热度标签；你也可以在「最爱标签」中长按任意标签将其隐藏。"))
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(l10n("stats_manage_hidden_tags", "管理隐藏标签"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n("done", "完成")) {
                        dismiss()
                    }
                }
            }
        }
    }
}
