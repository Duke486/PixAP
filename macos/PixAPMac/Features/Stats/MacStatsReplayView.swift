import AppKit
import Charts
import PixAPCore
import SwiftUI

// MARK: - Shared Palette & Formatters for Native macOS Statistics

enum MacStatsPalette {
    static let illust = Color(red: 0.20, green: 0.56, blue: 0.98)
    static let manga = Color(red: 0.97, green: 0.56, blue: 0.18)
    static let ugoira = Color(red: 0.66, green: 0.40, blue: 0.96)
    static let novel = Color(red: 0.16, green: 0.74, blue: 0.68)
    static let handDrawn = Color(red: 0.18, green: 0.74, blue: 0.58)
    static let aiGenerated = Color(red: 0.64, green: 0.44, blue: 0.96)

    static func accentColor(settings: AppSettingsStore) -> Color {
        let rgb = UInt32(truncatingIfNeeded: settings.seedColorARGB)
        return Color(
            red: Double((rgb >> 16) & 255) / 255.0,
            green: Double((rgb >> 8) & 255) / 255.0,
            blue: Double(rgb & 255) / 255.0
        )
    }
}

enum MacStatsFormatters {
    static func l10n(_ key: String, language: AppLanguage, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    static func pick(_ language: AppLanguage, en: String, zhCN: String, zhTW: String, ja: String, ko: String) -> String {
        switch language {
        case .enUS: return en
        case .zhCN: return zhCN
        case .zhTW: return zhTW
        case .ja: return ja
        case .ko: return ko
        }
    }

    static func localized(_ key: String, language: AppLanguage, en: String, zhCN: String, zhTW: String, ja: String, ko: String) -> String {
        PixAPL10n.text(key, language: language, fallback: pick(language, en: en, zhCN: zhCN, zhTW: zhTW, ja: ja, ko: ko))
    }

    static func durationShort(seconds: Int, language: AppLanguage) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600, mins = (safe % 3600) / 60
        let hU = l10n("stats_unit_hour_short", language: language, fallback: "时")
        let mU = l10n("stats_unit_min_short", language: language, fallback: "分")
        if hours > 0 {
            if mins == 0 { return language == .enUS ? "\(hours)h" : "\(hours)\(hU)" }
            return language == .enUS ? "\(hours)h \(mins)m" : "\(hours)\(hU)\(mins)\(mU)"
        }
        if mins > 0 { return language == .enUS ? "\(mins)m" : "\(mins)\(mU)" }
        if safe > 0 { return language == .enUS ? "<1m" : "<1\(mU)" }
        return language == .enUS ? "0m" : "0\(mU)"
    }

    static func compactCount(_ value: Int, language: AppLanguage) -> String {
        if value >= 100_000 {
            if language == .zhCN || language == .zhTW || language == .ja {
                return String(format: "%.1f%@", Double(value) / 10_000.0, language == .zhTW ? "萬" : "万")
            }
            return String(format: "%.1fK", Double(value) / 1_000.0)
        }
        return value.formatted(.number)
    }

    static func scopeSegmentTitle(_ scope: StatsTimeScope, language: AppLanguage) -> String {
        switch scope {
        case .week: return language == .enUS ? "Week" : (language == .ja ? "今週" : (language == .ko ? "이번 주" : (language == .zhTW ? "本週" : "本周")))
        case .month: return language == .enUS ? "Month" : (language == .ja ? "今月" : (language == .ko ? "이번 달" : "本月"))
        case .year: return language == .enUS ? "Year" : (language == .ja ? "今年" : (language == .ko ? "올해" : "本年"))
        case .all: return l10n("stats_scope_all", language: language, fallback: "全部")
        }
    }

    static func periodTitle(scope: StatsTimeScope, anchorDate: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        let locale = language == .enUS ? Locale(identifier: "en_US_POSIX") : Locale(identifier: language.localeIdentifier)
        switch scope {
        case .week:
            var cal = calendar; cal.firstWeekday = 2
            guard let interval = cal.dateInterval(of: .weekOfYear, for: anchorDate),
                  let end = cal.date(byAdding: .day, value: 6, to: interval.start) else {
                return scopeSegmentTitle(.week, language: language)
            }
            let fmt = DateFormatter()
            fmt.locale = locale
            fmt.dateFormat = language == .enUS ? "MMM d" : (language == .ko ? "M월 d일" : "M月d日")
            return "\(fmt.string(from: interval.start)) – \(fmt.string(from: end))"
        case .month:
            let fmt = DateFormatter()
            fmt.locale = locale
            fmt.dateFormat = language == .enUS ? "MMMM yyyy" : (language == .ko ? "yyyy년 M월" : "yyyy年M月")
            return fmt.string(from: anchorDate)
        case .year:
            let y = calendar.component(.year, from: anchorDate)
            return language == .enUS ? "\(y)" : (language == .ko ? "\(y)년" : "\(y)年")
        case .all:
            return l10n("stats_scope_all_title", language: language, fallback: "全部时期")
        }
    }

    static func replayTitle(scope: StatsTimeScope, anchorDate: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        switch scope {
        case .year:
            return String(format: l10n("stats_replay_year_title", language: language, fallback: "%d 年度回忆"), calendar.component(.year, from: anchorDate))
        case .all:
            return l10n("stats_replay_all_title", language: language, fallback: "全部回忆")
        case .month, .week:
            let period = periodTitle(scope: scope, anchorDate: anchorDate, language: language, calendar: calendar)
            return String(format: l10n("stats_replay_month_title", language: language, fallback: "%@ 回忆"), period)
        }
    }

    static func chronotypeTitle(_ type: StatsChronotype, language: AppLanguage) -> String {
        switch type {
        case .earlyBird: return l10n("stats_chrono_early_bird", language: language, fallback: "晨光探索者")
        case .daylight: return l10n("stats_chrono_daylight", language: language, fallback: "午后漫游者")
        case .twilight: return l10n("stats_chrono_twilight", language: language, fallback: "暮色收藏家")
        case .nightOwl: return l10n("stats_chrono_night_owl", language: language, fallback: "深夜画廊漫游者")
        }
    }

    static func chronotypeSymbol(_ type: StatsChronotype) -> String {
        switch type {
        case .earlyBird: return "sunrise.fill"
        case .daylight: return "sun.max.fill"
        case .twilight: return "sunset.fill"
        case .nightOwl: return "moon.stars.fill"
        }
    }

    // 用户决策：自动过滤 users入り 等热度噪音标签，确保统计、Replay 与海报均纯净可读。
    static func filteredTags(_ tags: [StatsTagRank]) -> [StatsTagRank] {
        tags.filter { !BrowsingStatsNoiseFilter.isUsersNoiseTag($0.name) }
    }

    @MainActor
    static func brandIconNSImage() -> NSImage? {
        NSImage(named: "PixAPBrandIcon") ?? NSApp.applicationIconImage
    }
}

// MARK: - 7-Page Interactive macOS Replay Story Sheet

/// Interactive 7-page Replay Story (`760 × 580`) with smooth transitions, step indicator pills,
/// Back / Next buttons, `← / → / Esc` keyboard support, and direct CTA to `MacStatsPosterStudioView`.
struct MacStatsReplayView: View {
    let snapshot: StatsSnapshot
    let accountDisplayName: String
    let isDemoMode: Bool
    let language: AppLanguage
    let accentColor: Color
    let onOpenPoster: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage: Int = 0
    @State private var transitionForward: Bool = true
    @FocusState private var isKeyboardFocused: Bool

    private let totalPages = 7
    private var cleanTopTags: [StatsTagRank] { MacStatsFormatters.filteredTags(snapshot.topTags) }
    private func t(_ key: String, _ fallback: String) -> String { MacStatsFormatters.l10n(key, language: language, fallback: fallback) }
    private func p(_ key: String, en: String, zhCN: String, zhTW: String, ja: String, ko: String) -> String {
        MacStatsFormatters.localized(key, language: language, en: en, zhCN: zhCN, zhTW: zhTW, ja: ja, ko: ko)
    }

    private var ambientColors: (Color, Color) {
        switch currentPage {
        case 0: return (accentColor.opacity(0.62), Color(red: 0.14, green: 0.18, blue: 0.36))
        case 1: return (Color(red: 0.28, green: 0.22, blue: 0.62), Color(red: 0.08, green: 0.16, blue: 0.32))
        case 2: return (Color(red: 0.10, green: 0.26, blue: 0.46), Color(red: 0.24, green: 0.14, blue: 0.42))
        case 3: return (Color(red: 0.42, green: 0.20, blue: 0.38), Color(red: 0.14, green: 0.14, blue: 0.32))
        case 4: return (Color(red: 0.10, green: 0.36, blue: 0.40), Color(red: 0.14, green: 0.18, blue: 0.34))
        case 5: return (Color(red: 0.38, green: 0.24, blue: 0.14), Color(red: 0.18, green: 0.12, blue: 0.28))
        default: return (accentColor.opacity(0.56), Color(red: 0.18, green: 0.14, blue: 0.32))
        }
    }

    var body: some View {
        ZStack {
            ambientBackdrop
            VStack(spacing: 0) {
                topChrome.padding(.horizontal, 24).padding(.top, 20)
                ZStack {
                    slideContent.id(currentPage).transition(slideTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 36).padding(.vertical, 12)
                bottomControls.padding(.horizontal, 24).padding(.bottom, 22)
            }
        }
        .frame(width: 760, height: 580)
        .preferredColorScheme(.dark)
        .focusable()
        .focused($isKeyboardFocused)
        .onAppear { isKeyboardFocused = true }
        .onKeyPress(.leftArrow) { stepPage(-1); return .handled }
        .onKeyPress(.rightArrow) { stepPage(1); return .handled }
        .onKeyPress(.space) {
            if currentPage < totalPages - 1 { stepPage(1); return .handled }
            return .ignored
        }
        .onKeyPress(.escape) { onDismiss(); return .handled }
        .background(keyboardShortcutHooks)
    }

    private var keyboardShortcutHooks: some View {
        HStack(spacing: 0) {
            Button("") { stepPage(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { stepPage(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { onDismiss() }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001).frame(width: 1, height: 1).accessibilityHidden(true)
    }

    private var slideTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .move(edge: transitionForward ? .trailing : .leading)),
            removal: .opacity.combined(with: .move(edge: transitionForward ? .leading : .trailing))
        )
    }

    // 用户决策：Replay 深色画布以 OLED 纯黑（#000000）为基底叠加柔和环境光晕。
    private var ambientBackdrop: some View {
        let pair = ambientColors
        return ZStack {
            Color.black
            RadialGradient(
                colors: [pair.0, pair.1.opacity(0.58), .clear],
                center: UnitPoint(x: 0.22 + Double(currentPage % 3) * 0.22, y: 0.18),
                startRadius: 20, endRadius: 460
            )
            RadialGradient(
                colors: [pair.1, .clear],
                center: UnitPoint(x: 0.84 - Double(currentPage % 2) * 0.22, y: 0.84),
                startRadius: 20, endRadius: 420
            )
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.55), value: currentPage)
    }

    // MARK: - Top Chrome

    private var topChrome: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(0..<totalPages, id: \.self) { idx in
                    Button { jumpToPage(idx) } label: {
                        Capsule()
                            .fill(idx <= currentPage ? Color.white : Color.white.opacity(0.24))
                            .frame(height: 4)
                            .contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Slide \(idx + 1)")
                }
            }
            HStack {
                Label(MacStatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language), systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.82))
                Spacer()
                Text("\(currentPage + 1) / \(totalPages)")
                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.56)).padding(.trailing, 8)
                Button { onDismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain).help(t("close", "关闭"))
            }
        }
    }

    // MARK: - 7 Replay Slides

    @ViewBuilder
    private var slideContent: some View {
        switch currentPage {
        case 0: coverSlide
        case 1: volumeAndStreakSlide
        case 2: rhythmSlide
        case 3: topArtistSpotlightSlide
        case 4: topTagsConstellationSlide
        case 5: discoveryAndVarietySlide
        default: finaleSummarySlide
        }
    }

    // Slide 1: Cover
    private var coverSlide: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Label(t("stats_recap_brand_badge", "PixAP Replay"), systemImage: "sparkles")
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: Capsule())
                Label(isDemoMode ? "\(accountDisplayName) · \(t("demo_mode_title", "演示模式"))" : accountDisplayName,
                      systemImage: isDemoMode ? "wand.and.stars" : "person.crop.circle")
                    .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 12).padding(.vertical, 6).background(Color.white.opacity(0.10), in: Capsule())
            }
            Text(MacStatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                .font(.system(size: 46, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text(String(format: t("stats_replay_cover_sub", "属于 %@ 的纯本地浏览轨迹"), accountDisplayName))
                .font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.76))
            HStack(spacing: 14) {
                footprintBadge(p("stats_replay_footprint", en: "Footprint", zhCN: "累计足迹", zhTW: "累計足跡", ja: "累計の足跡", ko: "누적 발자취"),
                               String(format: t("stats_metric_views_sub", "共 %@ 次浏览"), MacStatsFormatters.compactCount(snapshot.totalViews, language: language)), "eye.fill")
                footprintBadge(t("stats_metric_duration", "使用时长"), MacStatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language), "clock.fill")
                footprintBadge(t("stats_metric_works", "浏览作品"), "\(MacStatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language)) \(t("stats_unit_works", "件作品"))", "photo.stack.fill")
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 2: Volume & Streak
    private var volumeAndStreakSlide: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 0)
            Text(t("stats_replay_duration_kicker", "这段时光里，你一共留下了")).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.76))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(MacStatsFormatters.compactCount(snapshot.totalViews, language: language))
                    .font(.system(size: 62, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                Text(String(format: p("stats_replay_views_works_fmt", en: "views · %@ unique works", zhCN: "次浏览 · %@ 件独立作品", zhTW: "次瀏覽 · %@ 件獨立作品", ja: "回閲覧 · %@ 作品", ko: "회 열람 · %@개 고유 작품"), MacStatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language)))
                    .font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.82))
            }
            HStack(spacing: 14) {
                replayMetricTile(t("stats_metric_active_days", "活跃天数"), "\(snapshot.activeDays) \(t("stats_metric_days_unit", "天"))")
                replayMetricTile(t("stats_metric_streak", "最长连续"), "\(snapshot.longestStreakDays) \(t("stats_metric_days_unit", "天"))")
                replayMetricTile(t("stats_metric_duration", "累计停留"), MacStatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language))
            }
            if let peakKey = snapshot.peakDayKey, snapshot.peakDayViews > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "flame.fill").foregroundStyle(.orange)
                    Text(String(format: t("stats_replay_peak_day_line", "最投入的一天是 %@，共浏览了 %d 次作品。"), peakKey, snapshot.peakDayViews))
                        .font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.88))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 3: 24-Hour Rhythm & Chronotype Persona
    private var rhythmSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                Image(systemName: MacStatsFormatters.chronotypeSymbol(snapshot.chronotype))
                    .font(.system(size: 36, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 66, height: 66).background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("stats_replay_rhythm_kicker", "你的浏览节律是")).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.72))
                    Text(MacStatsFormatters.chronotypeTitle(snapshot.chronotype, language: language))
                        .font(.system(size: 36, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
            }
            Text(String(format: t("stats_rhythm_peak_desc", "最常在 %@ 浏览"), snapshot.peakWindowFormatted))
                .font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.86))
            Chart(snapshot.hourlyActivity) { bucket in
                let isPeak = bucket.hour == snapshot.peakWindowStartHour
                    || bucket.hour == (snapshot.peakWindowStartHour + 1) % 24
                    || bucket.hour == (snapshot.peakWindowStartHour + 2) % 24
                BarMark(x: .value("Hour", bucket.hour), y: .value("Score", max(0.06, bucket.score)))
                    .foregroundStyle(isPeak ? Color.white : Color.white.opacity(0.24)).cornerRadius(4)
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                    if let hour = value.as(Int.self) {
                        AxisValueLabel { Text(String(format: "%02d:00", hour)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.66)) }
                    }
                }
            }
            .chartYAxis(.hidden).frame(height: 140).padding(16)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 4: Top Artist Spotlight
    private var topArtistSpotlightSlide: some View {
        let totalViews = max(1, snapshot.totalViews)
        return VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Text(t("stats_replay_authors_kicker", "最常驻足欣赏的创作者")).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.75))
            if let top = snapshot.topAuthors.first {
                let sharePercent = Int((Double(top.viewCount) / Double(totalViews) * 100.0).rounded())
                HStack(spacing: 20) {
                    ZStack {
                        Circle().fill(accentColor.opacity(0.28))
                        Text(String(top.authorName.prefix(1)).uppercased()).font(.title.weight(.bold)).foregroundStyle(.white)
                        if !top.avatarUrl.isEmpty { MacAsyncImageView(urlString: top.avatarUrl, maxPixelSize: 180) }
                    }
                    .frame(width: 84, height: 84).clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 2))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(p("stats_replay_top1_artist", en: "TOP 1 ARTIST", zhCN: "TOP 1 画师", zhTW: "TOP 1 畫師", ja: "TOP 1 作者", ko: "TOP 1 작가")).font(.caption.weight(.bold)).foregroundStyle(accentColor)
                            .padding(.horizontal, 10).padding(.vertical, 3).background(Color.white.opacity(0.14), in: Capsule())
                        Text(top.authorName.isEmpty ? "ID \(top.authorId)" : top.authorName)
                            .font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                        Text(String(format: p("stats_replay_top_artist_fmt", en: "%d views · %d works · %d%% of total", zhCN: "%d 次浏览 · %d 件作品 · 占总浏览 %d%%", zhTW: "%d 次瀏覽 · %d 件作品 · 佔總瀏覽 %d%%", ja: "%d 回閲覧 · %d 作品 · 全体の %d%%", ko: "%d회 열람 · %d개 작품 · 전체의 %d%%"), top.viewCount, top.uniqueWorkCount, sharePercent))
                            .font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(.white.opacity(0.80))
                    }
                    Spacer()
                }
                .padding(20).background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                if snapshot.topAuthors.count > 1 {
                    HStack(spacing: 12) {
                        ForEach(Array(snapshot.topAuthors.dropFirst().prefix(2).enumerated()), id: \.element.id) { idx, runnerUp in
                            HStack(spacing: 10) {
                                Text("#\(idx + 2)").font(.headline.weight(.bold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(runnerUp.authorName).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                    Text("\(String(format: t("stats_author_views_count", "%d 次"), runnerUp.viewCount)) · \(String(format: t("stats_author_works_count", "%d 件作品"), runnerUp.uniqueWorkCount))").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.68))
                                }
                                Spacer()
                            }
                            .padding(14).frame(maxWidth: .infinity)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
            } else {
                Text(t("stats_empty_authors", "暂无画师统计")).font(.body).foregroundStyle(.white.opacity(0.72))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 5: Top Tags Constellation (Top 6 excluding users入り)
    private var topTagsConstellationSlide: some View {
        let tags = Array(cleanTopTags.prefix(6))
        return VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Text(t("stats_replay_tags_kicker", "最打动你的灵感标签")).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.75))
            if let heroTag = tags.first {
                Text("#\(heroTag.displayTitle)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            }
            if tags.isEmpty {
                Text(t("stats_empty_tags", "暂无标签记录")).font(.body).foregroundStyle(.white.opacity(0.72))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(Array(tags.enumerated()), id: \.element.id) { idx, tag in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("0\(idx + 1)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white.opacity(0.58))
                                Spacer()
                                Text("\(tag.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.84))
                            }
                            Text("#\(tag.displayTitle)").font(.headline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.14))
                                    Capsule().fill(idx == 0 ? Color.white : Color.white.opacity(0.68))
                                        .frame(width: max(8, geo.size.width * CGFloat(tag.share)))
                                }
                            }
                            .frame(height: 5)
                        }
                        .padding(14)
                        .background(Color.white.opacity(idx == 0 ? 0.18 : 0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 6: Discovery & Variety
    private var discoveryAndVarietySlide: some View {
        let mix = snapshot.contentBreakdown
        let avgViewsPerDay = snapshot.activeDays > 0 ? Double(snapshot.totalViews) / Double(snapshot.activeDays) : 0.0
        return VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Text(p("stats_replay_variety_kicker", en: "Discovery & Content Taste", zhCN: "探索广度与内容口味", zhTW: "探索廣度與內容品味", ja: "探索の幅とコンテンツの傾向", ko: "탐색 범위와 콘텐츠 취향")).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.75))
            HStack(spacing: 14) {
                replayMetricTile(p("stats_metric_artists", en: "Artists Explored", zhCN: "探索画师", zhTW: "探索畫師", ja: "出会った作者", ko: "탐색한 작가"), String(format: p("stats_unit_artists_fmt", en: "%@ artists", zhCN: "%@ 位", zhTW: "%@ 位", ja: "%@ 人", ko: "%@명"), MacStatsFormatters.compactCount(snapshot.uniqueAuthorsCount, language: language)))
                replayMetricTile(p("stats_replay_daily_pace", en: "Daily Pace", zhCN: "日均浏览节奏", zhTW: "日均瀏覽節奏", ja: "1日平均閲覧", ko: "일일 열람 페이스"), String(format: p("stats_replay_views_per_day_fmt", en: "%.1f / day", zhCN: "%.1f 次 / 天", zhTW: "%.1f 次 / 天", ja: "%.1f 回 / 日", ko: "%.1f회 / 일"), avgViewsPerDay))
                replayMetricTile(p("stats_replay_daily_time", en: "Daily Time", zhCN: "日均停留时长", zhTW: "日均停留時長", ja: "1日平均時間", ko: "일일 평균 시간"), String(format: t("stats_metric_daily_avg", "日均 %.0f 分钟"), snapshot.averageDailyMinutes))
            }
            VStack(spacing: 10) {
                contentMixRow(t("illust", "插画"), mix.illustCount, mix.total, MacStatsPalette.illust)
                contentMixRow(t("manga", "漫画"), mix.mangaCount, mix.total, MacStatsPalette.manga)
                contentMixRow(t("stats_type_ugoira", "动图"), mix.ugoiraCount, mix.total, MacStatsPalette.ugoira)
                contentMixRow(t("novel", "小说"), mix.novelCount, mix.total, MacStatsPalette.novel)
            }
            .padding(16).background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Slide 7: Finale Summary Card + Poster Studio CTA
    private var finaleSummarySlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Text(p("stats_replay_finale_kicker", en: "Your personal recap is ready", zhCN: "这一程的专属回顾已就绪", zhTW: "這一程的專屬回顧已就緒", ja: "あなただけの振り返りが完成しました", ko: "나만의 리캡이 준비되었습니다")).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.76))
            Text(MacStatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                .font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(.white)
            HStack(spacing: 12) {
                replayMetricTile(p("stats_replay_views_works_label", en: "Views / Works", zhCN: "总浏览 / 独立作品", zhTW: "總瀏覽 / 獨立作品", ja: "閲覧数 / 作品数", ko: "총 열람 / 고유 작품"), "\(MacStatsFormatters.compactCount(snapshot.totalViews, language: language)) / \(MacStatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language))")
                replayMetricTile(p("stats_replay_chronotype_label", en: "Rhythm Persona", zhCN: "节律画像", zhTW: "節律畫像", ja: "閲覧リズムタイプ", ko: "열람 리듬 유형"), MacStatsFormatters.chronotypeTitle(snapshot.chronotype, language: language))
            }
            HStack(spacing: 12) {
                replayMetricTile("\(t("stats_top_tags_title", "最爱标签")) #1", cleanTopTags.first.map { "#\($0.displayTitle)" } ?? "—")
                replayMetricTile("\(t("stats_top_authors_title", "最常看画师")) #1", snapshot.topAuthors.first?.authorName ?? "—")
            }
            HStack {
                Spacer()
                Button { onOpenPoster() } label: {
                    Label(t("stats_generate_poster_cta", "打开海报工坊生成专属海报"), systemImage: "photo.artframe")
                        .font(.headline.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent).controlSize(.large)
                Spacer()
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Bottom Controls & Helpers

    private var bottomControls: some View {
        HStack {
            Button { stepPage(-1) } label: { Label(p("stats_replay_prev", en: "Previous", zhCN: "上一页", zhTW: "上一頁", ja: "前へ", ko: "이전"), systemImage: "chevron.left") }
                .buttonStyle(.glass)
                .focusEffectDisabled()
                .disabled(currentPage == 0)
            Spacer()
            Text(p("stats_replay_key_hint", en: "← / → Navigate · Esc Close", zhCN: "← / → 翻页 · Esc 关闭", zhTW: "← / → 翻頁 · Esc 關閉", ja: "← / → ページ移動 · Esc 閉じる", ko: "← / → 이동 · Esc 닫기")).font(.caption).foregroundStyle(.white.opacity(0.48))
            Spacer()
            if currentPage < totalPages - 1 {
                Button { stepPage(1) } label: { Label(p("stats_replay_next", en: "Next", zhCN: "下一页", zhTW: "下一頁", ja: "次へ", ko: "다음"), systemImage: "chevron.right") }
                    .buttonStyle(.glassProminent)
                    .focusEffectDisabled()
            } else {
                Button { onDismiss() } label: { Text(t("done", "完成")) }
                    .buttonStyle(.glass)
                    .focusEffectDisabled()
            }
        }
    }

    private func footprintBadge(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.white.opacity(0.68))
            Text(value).font(.headline.weight(.bold).monospacedDigit()).foregroundStyle(.white).lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func replayMetricTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.66))
            Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func contentMixRow(_ label: String, _ count: Int, _ total: Int, _ color: Color) -> some View {
        let ratio = total > 0 ? Double(count) / Double(total) : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.90))
                Spacer()
                Text("\(count) (\(Int((ratio * 100).rounded()))%)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.74))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color).frame(width: count > 0 ? max(8, geo.size.width * CGFloat(ratio)) : 0)
                }
            }
            .frame(height: 6)
        }
    }

    private func stepPage(_ delta: Int) {
        let next = currentPage + delta
        guard next >= 0, next < totalPages else { return }
        transitionForward = delta >= 0
        withAnimation(reduceMotion ? .none : .spring(duration: 0.34, bounce: 0.06)) { currentPage = next }
    }

    private func jumpToPage(_ index: Int) {
        guard index >= 0, index < totalPages, index != currentPage else { return }
        transitionForward = index > currentPage
        withAnimation(reduceMotion ? .none : .spring(duration: 0.32, bounce: 0.06)) { currentPage = index }
    }
}
