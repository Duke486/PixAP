import AppKit
import Charts
import PixAPCore
import SwiftUI

// MARK: - Local Browsing Statistics Dashboard View

/// Pure native macOS 26.0+ Local Browsing Statistics Dashboard.
/// 100% local SQLite isolated per account, OLED `#000000` dark surface, centered `1080pt` layout.
struct MacStatsDashboardView: View {
    @EnvironmentObject var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var scope: StatsTimeScope = .month
    @State private var anchorDate: Date = Date()
    @State private var snapshot: StatsSnapshot?
    @State private var accountKey: String = BrowsingStatsAccountScope.guestKey
    @State private var accountDisplayName: String = ""
    @State private var isLoading: Bool = true
    @State private var isClearing: Bool = false
    @State private var reloadToken: UUID = UUID()

    @State private var showReplaySheet: Bool = false
    @State private var showPosterSheet: Bool = false
    @State private var pendingOpenPosterAfterReplay: Bool = false
    @State private var showClearConfirmAlert: Bool = false

    private var settings: AppSettingsStore {
        _ = appState.settingsRevision
        return appState.runtime.settings
    }
    private var lang: AppLanguage { settings.language }
    private var accentColor: Color { MacStatsPalette.accentColor(settings: settings) }
    // 用户决策：深色模式采用纯黑 OLED（#000000）背景。
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }
    private var cardBorder: Color { colorScheme == .dark ? Color.white.opacity(0.09) : Color.primary.opacity(0.07) }
    private var isTrackingEnabled: Bool { settings.browsingStatsEnabled }
    private var hasAnyRawData: Bool { snapshot?.hasAnyRawDataInAccount ?? false }
    private var hasActivePeriodData: Bool { snapshot.map { !$0.isEmptyInScope } ?? false }
    private var resolvedDisplayName: String {
        !accountDisplayName.isEmpty ? accountDisplayName : (appState.activeAccount?.name ?? t("stats_guest_account", "游客"))
    }
    private var loadTriggerID: String {
        "\(scope.rawValue)|\(Int(anchorDate.timeIntervalSince1970 / 60))|\(appState.settingsRevision)|\(appState.refreshRevision)|\(appState.activeAccount?.userId ?? "guest")|\(reloadToken.uuidString)"
    }
    private func t(_ key: String, _ fallback: String) -> String {
        MacStatsFormatters.l10n(key, language: lang, fallback: fallback)
    }
    private func p(_ key: String, en: String, zhCN: String, zhTW: String, ja: String, ko: String) -> String {
        MacStatsFormatters.localized(key, language: lang, en: en, zhCN: zhCN, zhTW: zhTW, ja: ja, ko: ko)
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            if !isLoading && !isTrackingEnabled && !hasAnyRawData {
                onboardingOptInView
            } else {
                dashboardScrollContent
            }
        }
        .task(id: loadTriggerID) { await loadSnapshot() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapBrowsingStatsDidChange)) { _ in reloadToken = UUID() }
        .onChange(of: appState.appLockManager.isHistoryStatsUnlocked) { _, unlocked in
            if !unlocked {
                pendingOpenPosterAfterReplay = false
                showReplaySheet = false
                showPosterSheet = false
            }
        }
        .sheet(isPresented: $showReplaySheet, onDismiss: {
            if pendingOpenPosterAfterReplay {
                pendingOpenPosterAfterReplay = false
                showPosterSheet = true
            }
        }) {
            if let snapshot, !snapshot.isEmptyInScope {
                MacStatsReplayView(
                    snapshot: snapshot, accountDisplayName: resolvedDisplayName,
                    isDemoMode: appState.isDemoMode, language: lang, accentColor: accentColor,
                    onOpenPoster: { pendingOpenPosterAfterReplay = true; showReplaySheet = false },
                    onDismiss: { pendingOpenPosterAfterReplay = false; showReplaySheet = false }
                )
                .environmentObject(appState)
            }
        }
        .sheet(isPresented: $showPosterSheet) {
            if let snapshot, !snapshot.isEmptyInScope {
                MacStatsPosterStudioView(
                    snapshot: snapshot, accountDisplayName: resolvedDisplayName,
                    language: lang, onDismiss: { showPosterSheet = false }
                )
                .environmentObject(appState)
            }
        }
        .alert(t("stats_clear_data", "清除统计数据"), isPresented: $showClearConfirmAlert) {
            Button(t("cancel", "取消"), role: .cancel) {}
            Button(t("stats_clear_data", "清除统计数据"), role: .destructive) { clearCurrentAccountStats() }
        } message: {
            Text(String(format: t("stats_clear_current_account", "仅清除当前账号（%@）"), resolvedDisplayName)
                 + " — " + t("stats_clear_data_message", "清除后将无法恢复，仅影响本机统计记录。"))
        }
    }

    // MARK: - Opt-In Onboarding (Default OFF on Fresh Install)

    // 用户决策：本地统计默认关闭，100% 纯本地 SQLite 按账号隔离，经用户明确开启后才开始记录。
    private var onboardingOptInView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 44)
                VStack(spacing: 20) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12))
                            .frame(width: 72, height: 72)
                        Image(systemName: "chart.bar.xaxis.ascending.badge.clock")
                            .font(.system(size: 32, weight: .semibold)).foregroundStyle(accentColor)
                    }
                    VStack(spacing: 8) {
                        Text(t("oobe_stats_question_title", "要开启浏览统计吗？")).font(.title.weight(.bold))
                        Text(t("oobe_stats_tip_local_detail", "所有浏览轨迹与时长仅存于本机，绝不上传至任何服务器。"))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    }
                    HStack(spacing: 14) {
                        onboardingFeatureTile("internaldrive.fill", t("oobe_stats_tip_local_title", "纯本地 SQLite"), p("stats_onboarding_local_sub", en: "100% offline storage, isolated per account & guest", zhCN: "100% 离线存储，按账号与游客独立隔离", zhTW: "100% 離線儲存，依帳號與訪客獨立隔離", ja: "100% オフライン保存・アカウント別に分離", ko: "100% 오프라인 저장, 계정·게스트별 분리"))
                        onboardingFeatureTile("touchid", t("oobe_stats_tip_touchid_title", "触控 ID 保护"), t("oobe_stats_tip_touchid_detail", "每次进入「统计」页均需触控 ID 或系统密码验证。"))
                        onboardingFeatureTile("sparkles.rectangle.stack", p("stats_onboarding_replay_title", en: "7-Page Replay & Poster Studio", zhCN: "7 页 Replay & 海报工坊", zhTW: "7 頁 Replay & 海報工坊", ja: "7ページ Replay & ポスター工房", ko: "7페이지 Replay & 포스터 스튜디오"), p("stats_onboarding_replay_sub", en: "Auto-filters users入り tags; pause or clear anytime", zhCN: "自动过滤 users入り 标签，随时暂停或一键清空", zhTW: "自動過濾 users入り 標籤，隨時暫停或一鍵清空", ja: "users入りタグを自動除外、いつでも一時停止・消去可能", ko: "users入り 태그 자동 제외, 언제든 일시정지·삭제"))
                    }
                    Button {
                        appState.runtime.settings.browsingStatsEnabled = true
                        appState.settingsRevision &+= 1
                        reloadToken = UUID()
                    } label: {
                        Label(t("oobe_stats_enable_button", "开启本地统计"), systemImage: "chart.line.uptrend.xyaxis")
                            .font(.headline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent).controlSize(.large).padding(.top, 6)
                }
                .padding(32).frame(maxWidth: 780)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                Spacer(minLength: 44)
            }
            .padding(28).frame(maxWidth: 1080).frame(maxWidth: .infinity)
        }
    }

    private func onboardingFeatureTile(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(accentColor)
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Main Dashboard Canvas

    private var dashboardScrollContent: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        let content = VStack(alignment: .leading, spacing: 20) {
            headerControlBar
            if !isTrackingEnabled && hasAnyRawData { pausedBanner }
            if isLoading && snapshot == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 320)
            } else if let snapshot, !snapshot.isEmptyInScope {
                kpiCardsRow(snapshot: snapshot)
                chartsRow(snapshot: snapshot)
                leaderboardsRow(snapshot: snapshot)
            } else {
                emptyPeriodCard
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 22)
        .frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)

        return Group {
            if isSnapshotRun {
                VStack(spacing: 0) {
                    content
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    content
                }
            }
        }
    }

    private var headerControlBar: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        return HStack(spacing: 12) {
            if isSnapshotRun {
                HStack(spacing: 2) {
                    ForEach(StatsTimeScope.allCases) { item in
                        let selected = scope == item
                        Text(MacStatsFormatters.scopeSegmentTitle(item, language: lang))
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(selected ? Color.accentColor : Color.clear, in: Capsule())
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(0.065), in: Capsule())

                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                    Text(MacStatsFormatters.periodTitle(scope: scope, anchorDate: anchorDate, language: lang))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 100)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.04), in: Circle())
                }

                Spacer(minLength: 8)

                HStack(spacing: 7) {
                    Text(p("stats_show_specific_content", en: "Show Specific Content", zhCN: "显示特定内容", zhTW: "顯示特定內容", ja: "特定コンテンツを表示", ko: "특정 콘텐츠 표시"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 30, height: 17)
                        .overlay(alignment: .leading) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 13, height: 13)
                                .padding(.leading, 2)
                        }
                }

                HStack(spacing: 5) {
                    Image(systemName: "sparkles").font(.caption.weight(.semibold))
                    Text("Replay").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(Color.accentColor, in: Capsule())

                HStack(spacing: 5) {
                    Image(systemName: "photo.artframe").font(.caption.weight(.medium))
                    Text(p("stats_poster_button", en: "Poster", zhCN: "海报", zhTW: "海報", ja: "ポスター", ko: "포스터")).font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.065), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75))

                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                Picker("", selection: $scope) {
                    ForEach(StatsTimeScope.allCases) { item in
                        Text(MacStatsFormatters.scopeSegmentTitle(item, language: lang)).tag(item)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)

                if scope != .all {
                    HStack(spacing: 4) {
                        Button { stepPeriod(by: -1) } label: { Image(systemName: "chevron.left").font(.caption.weight(.semibold)) }
                            .buttonStyle(.bordered).controlSize(.small)
                        Text(MacStatsFormatters.periodTitle(scope: scope, anchorDate: anchorDate, language: lang))
                            .font(.subheadline.weight(.semibold).monospacedDigit()).frame(minWidth: 104).multilineTextAlignment(.center)
                        Button { stepPeriod(by: 1) } label: { Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                            .buttonStyle(.bordered).controlSize(.small).disabled(!canStepForward)
                    }
                } else {
                    Text(MacStatsFormatters.periodTitle(scope: .all, anchorDate: anchorDate, language: lang))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Toggle(isOn: Binding(
                    get: { !settings.browsingStatsHideR18 },
                    set: { showSpecific in
                        appState.runtime.settings.browsingStatsHideR18 = !showSpecific
                        appState.settingsRevision &+= 1
                        reloadToken = UUID()
                    }
                )) {
                    Text(p("stats_show_specific_content", en: "Show Specific Content", zhCN: "显示特定内容", zhTW: "顯示特定內容", ja: "特定コンテンツを表示", ko: "특정 콘텐츠 표시")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .toggleStyle(.switch).controlSize(.small)

                Button { showReplaySheet = true } label: { Label("Replay", systemImage: "sparkles") }
                    .buttonStyle(.glassProminent).disabled(!hasActivePeriodData)

                Button { showPosterSheet = true } label: { Label(p("stats_poster_button", en: "Poster", zhCN: "海报", zhTW: "海報", ja: "ポスター", ko: "포스터"), systemImage: "photo.artframe") }
                    .buttonStyle(.glass).disabled(!hasActivePeriodData)

                Menu {
                    Button {
                        appState.runtime.settings.browsingStatsEnabled = !isTrackingEnabled
                        appState.settingsRevision &+= 1
                        reloadToken = UUID()
                    } label: {
                        Label(
                            isTrackingEnabled
                                ? p("stats_stop_recording", en: "Stop Recording", zhCN: "停止记录", zhTW: "停止記錄", ja: "記録を停止", ko: "기록 중지")
                                : p("stats_resume_recording", en: "Resume Recording", zhCN: "继续记录", zhTW: "繼續記錄", ja: "記録を再開", ko: "기록 재개"),
                            systemImage: isTrackingEnabled ? "pause.circle" : "record.circle"
                        )
                    }
                    if hasAnyRawData {
                        Divider()
                        Button(role: .destructive) { showClearConfirmAlert = true } label: {
                            Label(t("stats_clear_data", "清除当前账号统计"), systemImage: "trash")
                        }
                        .disabled(isClearing)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 28)
            }
        }
    }

    private var pausedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill").font(.title3).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("stats_paused_title", "统计已暂停")).font(.subheadline.weight(.semibold))
                Text(t("stats_paused_subtitle", "已保留本机历史统计，暂停期间不会记录新数据")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(t("stats_paused_resume_button", "重新开启")) {
                appState.runtime.settings.browsingStatsEnabled = true
                appState.settingsRevision &+= 1
                reloadToken = UUID()
            }
            .buttonStyle(.borderedProminent).controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.orange.opacity(0.32), lineWidth: 1))
    }

    // MARK: - 4 KPI Cards, Swift Charts & Leaderboards

    private func kpiCardsRow(snapshot: StatsSnapshot) -> some View {
        let mix = snapshot.contentBreakdown
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            kpiCard(p("stats_metric_total_views", en: "Total Views", zhCN: "总浏览次数", zhTW: "總瀏覽次數", ja: "総閲覧数", ko: "총 열람 횟수"), MacStatsFormatters.compactCount(snapshot.totalViews, language: lang),
                    "\(t("stats_metric_duration", "使用时长")) \(MacStatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: lang))",
                    "eye.fill", MacStatsPalette.illust)
            kpiCard(t("stats_metric_works", "浏览作品"), MacStatsFormatters.compactCount(snapshot.totalUniqueWorks, language: lang),
                    "\(t("illust", "插画")) \(mix.illustCount) · \(t("manga", "漫画")) \(mix.mangaCount) · \(t("novel", "小说")) \(mix.novelCount)",
                    "photo.stack.fill", MacStatsPalette.manga)
            kpiCard(p("stats_metric_artists", en: "Artists Explored", zhCN: "探索画师", zhTW: "探索畫師", ja: "出会った作者", ko: "탐색한 작가"), MacStatsFormatters.compactCount(snapshot.uniqueAuthorsCount, language: lang),
                    String(format: p("stats_metric_unique_tags_fmt", en: "%@ unique tags", zhCN: "涵盖 %@ 个独特标签", zhTW: "涵蓋 %@ 個獨特標籤", ja: "%@ 件のタグを探索", ko: "%@개 고유 태그"), MacStatsFormatters.compactCount(snapshot.uniqueTagsCount, language: lang)),
                    "person.2.fill", MacStatsPalette.ugoira)
            kpiCard(t("stats_metric_active_days", "活跃天数"), "\(snapshot.activeDays) \(t("stats_metric_days_unit", "天"))",
                    "\(t("stats_metric_streak", "最长连续")) \(snapshot.longestStreakDays) \(t("stats_metric_days_unit", "天"))",
                    "flame.fill", MacStatsPalette.novel)
        }
    }

    private func kpiCard(_ title: String, _ value: String, _ subtitle: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            }
            Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
    }

    private func chartsRow(snapshot: StatsSnapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            statsCardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("stats_trend_title", "浏览趋势")).font(.headline.weight(.semibold))
                            if let peakKey = snapshot.peakDayKey, snapshot.peakDayViews > 0 {
                                Text(String(format: t("stats_trend_peak_sub", "峰值 %@（%d 次）"), peakKey, snapshot.peakDayViews))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        let dailyAvgMins = snapshot.activeDays > 0 ? max(1.0, snapshot.averageDailyMinutes) : 0.0
                        Text(String(format: t("stats_metric_daily_avg", "日均 %.0f 分钟"), dailyAvgMins))
                            .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 4).background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    if snapshot.trendPoints.isEmpty {
                        Text(t("stats_no_chart_data", "该时段暂无浏览曲线")).font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 190)
                    } else {
                        let points = snapshot.trendPoints
                        let useBars = (snapshot.scope == .week || points.count <= 14)
                        let tickIndices = sparseTrendTickIndices(count: points.count)
                        Chart {
                            ForEach(Array(points.enumerated()), id: \.offset) { idx, point in
                                if useBars {
                                    BarMark(x: .value("Index", idx), y: .value("Views", point.views))
                                        .foregroundStyle(accentColor.gradient).cornerRadius(4)
                                } else {
                                    AreaMark(x: .value("Index", idx), y: .value("Views", point.views))
                                        .interpolationMethod(.monotone)
                                        .foregroundStyle(LinearGradient(colors: [accentColor.opacity(0.32), accentColor.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                                    LineMark(x: .value("Index", idx), y: .value("Views", point.views))
                                        .interpolationMethod(.monotone)
                                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                        .foregroundStyle(accentColor)
                                }
                            }
                        }
                        .chartXScale(domain: (useBars ? -0.5 : 0.0)...Double(max(1, points.count - 1)) + (useBars ? 0.5 : 0.0))
                        .chartXAxis {
                            AxisMarks(values: tickIndices) { value in
                                if let idx = value.as(Int.self), points.indices.contains(idx) {
                                    AxisValueLabel {
                                        Text(points[idx].label)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.secondary.opacity(0.24))
                                AxisValueLabel().font(.caption2)
                            }
                        }
                        .frame(height: 195)
                    }
                }
            }

            statsCardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(MacStatsFormatters.chronotypeTitle(snapshot.chronotype, language: lang),
                                  systemImage: MacStatsFormatters.chronotypeSymbol(snapshot.chronotype))
                                .font(.headline.weight(.semibold))
                            Text(String(format: t("stats_rhythm_peak_desc", "最常在 %@ 浏览"), snapshot.peakWindowFormatted))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(t("stats_rhythm_title", "活跃时段")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Chart(snapshot.hourlyActivity) { bucket in
                        let isPeak = bucket.hour == snapshot.peakWindowStartHour
                            || bucket.hour == (snapshot.peakWindowStartHour + 1) % 24
                            || bucket.hour == (snapshot.peakWindowStartHour + 2) % 24
                        BarMark(x: .value("Hour", bucket.hour), y: .value("Intensity", max(0.04, bucket.score)))
                            .foregroundStyle(isPeak ? accentColor : Color.secondary.opacity(colorScheme == .dark ? 0.34 : 0.25))
                            .cornerRadius(3)
                    }
                    .chartXScale(domain: -0.5...23.5)
                    .chartXAxis {
                        AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                            if let hour = value.as(Int.self) {
                                AxisValueLabel {
                                    Text(String(format: "%02d", hour))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .chartYAxis(.hidden).frame(height: 195)
                }
            }
        }
    }

    private func sparseTrendTickIndices(count: Int) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        if count <= 7 { return Array(0..<count) }
        if count == 12 { return [0, 2, 4, 6, 8, 10, 11] }
        let targetTicks = 6
        var result: [Int] = []
        let step = Double(count - 1) / Double(targetTicks - 1)
        for i in 0..<targetTicks {
            let idx = Int((Double(i) * step).rounded())
            if result.last != idx { result.append(min(max(0, idx), count - 1)) }
        }
        return result
    }

    private func leaderboardsRow(snapshot: StatsSnapshot) -> some View {
        let topTags = MacStatsFormatters.filteredTags(snapshot.topTags)
        let maxAuthorViews = max(1, snapshot.topAuthors.first?.viewCount ?? 1)
        let maxTagCount = max(1, topTags.first?.count ?? 1)

        return HStack(alignment: .top, spacing: 16) {
            statsCardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(t("stats_top_authors_title", "最常看画师")).font(.headline.weight(.semibold))
                        Spacer()
                        Text(p("stats_click_artist_profile", en: "Click to view artist", zhCN: "点击进入画师主页", zhTW: "點擊進入畫師主頁", ja: "クリックして作者ページへ", ko: "클릭하여 작가 페이지 보기")).font(.caption).foregroundStyle(.secondary)
                    }
                    if snapshot.topAuthors.isEmpty {
                        Text(t("stats_empty_authors", "暂无画师统计")).font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(snapshot.topAuthors.prefix(8).enumerated()), id: \.element.id) { idx, author in
                                Button { appState.openArtist(userId: author.authorId, name: author.authorName) } label: {
                                    HStack(spacing: 12) {
                                        Text("\(idx + 1)").font(.caption.weight(.bold).monospacedDigit())
                                            .foregroundStyle(idx < 3 ? accentColor : .secondary).frame(width: 18, alignment: .trailing)
                                        ZStack {
                                            Circle().fill(accentColor.opacity(0.16))
                                            Text(String(author.authorName.prefix(1)).uppercased()).font(.caption.weight(.bold)).foregroundStyle(accentColor)
                                            if !author.avatarUrl.isEmpty { MacAsyncImageView(urlString: author.avatarUrl, maxPixelSize: 96) }
                                        }
                                        .frame(width: 34, height: 34).clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                Text(author.authorName.isEmpty ? "ID \(author.authorId)" : author.authorName)
                                                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                                                Spacer()
                                                Text("\(author.viewCount) \(t("stats_unit_views", "次")) · \(author.uniqueWorkCount) \(t("stats_unit_works", "件"))")
                                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                            }
                                            progressBar(ratio: Double(author.viewCount) / Double(maxAuthorViews), tint: idx == 0 ? accentColor : accentColor.opacity(0.58))
                                        }
                                    }
                                    .padding(.vertical, 5).padding(.horizontal, 8)
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            statsCardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(t("stats_top_tags_title", "最爱标签")).font(.headline.weight(.semibold))
                        Spacer()
                        Text(p("stats_click_to_search", en: "Click to search", zhCN: "点击直达搜索", zhTW: "點擊直達搜尋", ja: "クリックして検索", ko: "클릭하여 검색")).font(.caption).foregroundStyle(.secondary)
                    }
                    if topTags.isEmpty {
                        Text(t("stats_empty_tags", "暂无标签记录")).font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        VStack(spacing: 9) {
                            ForEach(Array(topTags.prefix(8).enumerated()), id: \.element.id) { idx, tag in
                                Button {
                                    appState.searchQuery = tag.name
                                    appState.submitSearch()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text("#\(idx + 1)").font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle(idx < 3 ? accentColor : .secondary).frame(width: 22, alignment: .leading)
                                            Text(tag.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                                            if let sub = tag.secondarySubtitle {
                                                Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer()
                                            Text("\(tag.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        progressBar(ratio: Double(tag.count) / Double(maxTagCount), tint: idx == 0 ? MacStatsPalette.illust : MacStatsPalette.illust.opacity(0.56))
                                    }
                                    .padding(.vertical, 4).padding(.horizontal, 8)
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func progressBar(ratio: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().fill(tint).frame(width: max(8, geo.size.width * CGFloat(min(1, max(0, ratio)))))
            }
        }
        .frame(height: 5)
    }

    private var emptyPeriodCard: some View {
        statsCardContainer {
            VStack(spacing: 12) {
                Image(systemName: hasAnyRawData ? "calendar.badge.exclamationmark" : "chart.bar.doc.horizontal")
                    .font(.system(size: 34, weight: .medium)).foregroundStyle(.secondary)
                Text(hasAnyRawData ? t("stats_period_empty", "该时间范围内暂无记录") : t("stats_waiting_title", "已开启本地统计"))
                    .font(.headline.weight(.semibold))
                Text(hasAnyRawData ? p("stats_period_empty_hint", en: "Try switching the time range or adjusting the filter toggle above.", zhCN: "可以切换上方时间范围，或在上方调整过滤开关。", zhTW: "可切換上方時間範圍，或在上方調整過濾開關。", ja: "上の期間切替またはフィルター設定を変更してください。", ko: "상단의 기간이나 필터 설정을 변경해 보세요.")
                     : t("stats_waiting_subtitle", "浏览作品或小说后，这里会自动展示你的浏览趋势与偏好。"))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 44)
        }
    }

    private func statsCardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
    }

    // MARK: - Period Navigation & Async SQLite Queries

    private var canStepForward: Bool {
        guard scope != .all, let next = steppedDate(by: 1, calendar: .current) else { return false }
        return !isPeriodInFuture(next, calendar: .current)
    }

    private func stepPeriod(by delta: Int) {
        guard let next = steppedDate(by: delta, calendar: .current) else { return }
        if delta > 0 && isPeriodInFuture(next, calendar: .current) { return }
        anchorDate = min(next, Date())
    }

    private func steppedDate(by delta: Int, calendar: Calendar) -> Date? {
        switch scope {
        case .week: return calendar.date(byAdding: .weekOfYear, value: delta, to: anchorDate)
        case .month: return calendar.date(byAdding: .month, value: delta, to: anchorDate)
        case .year: return calendar.date(byAdding: .year, value: delta, to: anchorDate)
        case .all: return nil
        }
    }

    private func isPeriodInFuture(_ date: Date, calendar: Calendar) -> Bool {
        let now = Date()
        switch scope {
        case .week:
            var cal = calendar; cal.firstWeekday = 2
            guard let tInt = cal.dateInterval(of: .weekOfYear, for: date),
                  let nInt = cal.dateInterval(of: .weekOfYear, for: now) else { return false }
            return tInt.start > nInt.start
        case .month:
            let a = calendar.dateComponents([.year, .month], from: date)
            let b = calendar.dateComponents([.year, .month], from: now)
            return (a.year ?? 0, a.month ?? 0) > (b.year ?? 0, b.month ?? 0)
        case .year:
            return calendar.component(.year, from: date) > calendar.component(.year, from: now)
        case .all:
            return false
        }
    }

    @MainActor
    private func loadSnapshot() async {
        isLoading = true
        let runtime = appState.runtime
        let key = await runtime.currentStatsAccountKey()
        guard !Task.isCancelled else { return }
        let activeAccount = await runtime.auth.activeAccount()
        guard !Task.isCancelled else { return }

        let displayName = activeAccount?.name ?? t("stats_guest_account", "游客")
        let store = runtime.activeStatsDisplayStore
        let useMock = runtime.settings.debugMockBrowsingStatsEnabled
        let targetScope = scope, targetAnchor = anchorDate, targetHide = runtime.settings.browsingStatsHideR18

        let built: StatsSnapshot? = await Task.detached(priority: .userInitiated) {
            if useMock { store.seedDemoStatsIfNeeded(targetAccountKey: key) }
            return try? store.buildSnapshot(accountKey: key, scope: targetScope, anchorDate: targetAnchor, hideR18: targetHide)
        }.value

        guard !Task.isCancelled else { return }
        accountKey = key; accountDisplayName = displayName; snapshot = built; isLoading = false
    }

    // 用户决策：隐私数据删除必须等待 SQLite 事务成功提交后再弹成功提示，失败时显式报错，严禁吞错。
    private func clearCurrentAccountStats() {
        guard !isClearing else { return }
        isClearing = true
        let key = accountKey
        let store = appState.runtime.activeStatsDisplayStore
        Task { @MainActor in
            defer { isClearing = false }
            do {
                try await Task.detached(priority: .userInitiated) { try store.clearAccount(key) }.value
                if appState.runtime.settings.debugMockBrowsingStatsEnabled {
                    appState.runtime.settings.debugMockBrowsingStatsEnabled = false
                }
                snapshot = nil
                reloadToken = UUID()
                NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
                appState.showToast(t("stats_cleared_toast", "已清除统计数据"))
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
