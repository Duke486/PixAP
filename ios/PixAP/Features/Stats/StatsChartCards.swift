import Charts
import PixAPCore
import SwiftUI

// MARK: - Shared Apple-Grade Card Container

struct StatsCardContainer<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 18, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pixapCardBackground, in: shape)
            .overlay(
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    lineWidth: 0.75
                )
            )
    }
}

struct StatsCardHeader: View {
    let title: String
    var subtitle: String? = nil
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
        }
    }
}

// MARK: - 1. Core Metrics Bento Grid

struct StatsBentoGridView: View {
    let snapshot: StatsSnapshot
    let language: AppLanguage
    let isWide: Bool

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: isWide ? 4 : 2
        )
        LazyVGrid(columns: columns, spacing: 12) {
            metricTile(
                title: l10n("stats_metric_works", "浏览作品"),
                value: StatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language),
                footnote: snapshot.totalViews > snapshot.totalUniqueWorks
                    ? String(format: l10n("stats_metric_views_sub", "共 %@ 次浏览"), StatsFormatters.compactCount(snapshot.totalViews, language: language))
                    : l10n("stats_metric_unique_sub", "独立作品数"),
                symbol: "photo.stack.fill",
                tint: StatsPalette.illust
            )
            metricTile(
                title: l10n("stats_metric_duration", "使用时长"),
                value: StatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language),
                footnote: snapshot.activeDays > 0
                    ? String(format: l10n("stats_metric_daily_avg", "日均 %.0f 分钟"), max(1, snapshot.averageDailyMinutes))
                    : l10n("stats_metric_foreground_sub", "前台活跃累计"),
                symbol: "hourglass",
                tint: StatsPalette.ugoira
            )
            metricTile(
                title: l10n("stats_metric_active_days", "活跃天数"),
                value: "\(snapshot.activeDays)",
                footnote: l10n("stats_metric_days_unit", "天"),
                symbol: "calendar",
                tint: StatsPalette.novel
            )
            metricTile(
                title: l10n("stats_metric_streak", "最长连续"),
                value: "\(snapshot.longestStreakDays)",
                footnote: l10n("stats_metric_streak_sub", "天连续浏览"),
                symbol: "flame.fill",
                tint: StatsPalette.manga
            )
        }
    }

    private func metricTile(
        title: String,
        value: String,
        footnote: String,
        symbol: String,
        tint: Color
    ) -> some View {
        StatsCardContainer(padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }

                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .contentTransition(.numericText())

                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - 2. Browsing Trend Chart Card (Interactive Swift Charts Scrubbing)

struct StatsTrendChartCard: View {
    let snapshot: StatsSnapshot
    let language: AppLanguage

    @State private var selectedIndex: Int?

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private var selectedPoint: StatsTrendPoint? {
        guard let selectedIndex, snapshot.trendPoints.indices.contains(selectedIndex) else { return nil }
        return snapshot.trendPoints[selectedIndex]
    }

    private var accent: Color { Color.accentColor }

    var body: some View {
        StatsCardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    StatsCardHeader(
                        title: l10n("stats_trend_title", "浏览趋势"),
                        subtitle: selectedPoint.map { point in
                            let mins = Int(point.usageMinutes.rounded())
                            return "\(point.detailLabel) · \(point.views) \(l10n("stats_unit_views", "次")) · \(mins)\(l10n("stats_unit_min_short", "分"))"
                        } ?? trendSummarySubtitle,
                        symbol: "chart.xyaxis.line",
                        tint: accent
                    )
                }

                if snapshot.trendPoints.isEmpty || snapshot.trendPoints.allSatisfy({ $0.views == 0 }) {
                    emptyInlineChartHint
                } else {
                    chartBody
                        .frame(height: 176)
                        .chartXSelection(value: $selectedIndex)
                        .onChange(of: selectedIndex) { oldVal, newVal in
                            if newVal != nil && newVal != oldVal {
                                PixAPHaptics.selection()
                            }
                        }
                }
            }
        }
        .onChange(of: snapshot) { _, _ in
            selectedIndex = nil
        }
    }

    private var trendSummarySubtitle: String {
        if let peakKey = snapshot.peakDayKey, snapshot.peakDayViews > 0 {
            return String(
                format: l10n("stats_trend_peak_sub", "峰值 %@（%d 次）"),
                peakKey,
                snapshot.peakDayViews
            )
        }
        return l10n("stats_trend_hint", "按住图表滑动查看每日明细")
    }

    private func sparseTickIndices(count: Int) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        if count <= 7 {
            return Array(0..<count)
        }
        if count == 12 {
            return [0, 2, 4, 6, 8, 10, 11]
        }
        let targetTicks = 6
        var result: [Int] = []
        let step = Double(count - 1) / Double(targetTicks - 1)
        for i in 0..<targetTicks {
            let idx = Int((Double(i) * step).rounded())
            if result.last != idx {
                result.append(min(max(0, idx), count - 1))
            }
        }
        return result
    }

    @ViewBuilder
    private var chartBody: some View {
        let points = snapshot.trendPoints
        let useBars = (snapshot.scope == .week || points.count <= 8)
        let tickIndices = sparseTickIndices(count: points.count)

        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { idx, point in
                if useBars {
                    BarMark(
                        x: .value("Index", idx),
                        y: .value("Views", point.views)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .opacity(selectedIndex == nil || selectedIndex == idx ? 1.0 : 0.35)
                    .cornerRadius(7)
                } else {
                    AreaMark(
                        x: .value("Index", idx),
                        y: .value("Views", point.views)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [accent.opacity(0.28), accent.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Index", idx),
                        y: .value("Views", point.views)
                    )
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(accent)
                }
            }

            if let idx = selectedIndex, points.indices.contains(idx) {
                let selected = points[idx]
                RuleMark(x: .value("Selected", idx))
                    .foregroundStyle(accent.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                PointMark(
                    x: .value("Selected", idx),
                    y: .value("Views", selected.views)
                )
                .symbolSize(64)
                .foregroundStyle(accent)
            }
        }
        .chartXScale(domain: (useBars ? -0.5 : 0)...(useBars ? Double(max(0, points.count - 1)) + 0.5 : Double(max(1, points.count - 1))))
        .chartXAxis {
            AxisMarks(values: tickIndices) { val in
                if let idx = val.as(Int.self), points.indices.contains(idx) {
                    AxisValueLabel {
                        Text(points[idx].label)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Color.primary.opacity(0.10))
                AxisValueLabel()
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var emptyInlineChartHint: some View {
        HStack {
            Spacer()
            Text(l10n("stats_no_chart_data", "该时段暂无浏览曲线"))
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.vertical, 42)
            Spacer()
        }
    }
}

// MARK: - 3. 24-Hour Active Rhythm Card

struct StatsHourlyRhythmCard: View {
    let snapshot: StatsSnapshot
    let language: AppLanguage

    @State private var selectedHour: Int?

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private func isPeakHour(_ hour: Int) -> Bool {
        let s = snapshot.peakWindowStartHour
        return hour == s || hour == (s + 1) % 24 || hour == (s + 2) % 24
    }

    private var accent: Color { Color.accentColor }

    var body: some View {
        let chronoTitle = StatsFormatters.chronotypeTitle(snapshot.chronotype, language: language)
        let chronoIcon = StatsFormatters.chronotypeSymbol(snapshot.chronotype)

        StatsCardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 10) {
                    StatsCardHeader(
                        title: l10n("stats_rhythm_title", "活跃时段"),
                        subtitle: selectedHourSubtitle ?? String(
                            format: l10n("stats_rhythm_peak_desc", "最常在 %@ 浏览"),
                            snapshot.peakWindowFormatted
                        ),
                        symbol: chronoIcon,
                        tint: accent
                    )
                    Text(chronoTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }

                Chart(snapshot.hourlyActivity) { bucket in
                    BarMark(
                        x: .value("Hour", bucket.hour),
                        y: .value("Intensity", max(bucket.score, bucket.views > 0 || bucket.usageSeconds > 0 ? 0.08 : 0.02))
                    )
                    .foregroundStyle(
                        isPeakHour(bucket.hour)
                            ? accent
                            : Color.primary.opacity(0.16)
                    )
                    .opacity(selectedHour == nil || selectedHour == bucket.hour ? 1.0 : 0.4)
                    .cornerRadius(4)
                }
                .frame(height: 118)
                .chartYAxis(.hidden)
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18, 23]) { val in
                        if let h = val.as(Int.self) {
                            AxisValueLabel {
                                Text(String(format: "%02d", h))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartXSelection(value: $selectedHour)
                .onChange(of: selectedHour) { oldVal, newVal in
                    if newVal != nil && newVal != oldVal {
                        PixAPHaptics.selection()
                    }
                }
            }
        }
        .onChange(of: snapshot) { _, _ in
            selectedHour = nil
        }
    }

    private var selectedHourSubtitle: String? {
        guard let h = selectedHour, snapshot.hourlyActivity.indices.contains(h) else { return nil }
        let b = snapshot.hourlyActivity[h]
        let mins = Int((Double(b.usageSeconds) / 60.0).rounded())
        return String(format: "%02d:00–%02d:00 · %d %@ · %d%@", h, (h + 1) % 24, b.views, l10n("stats_unit_views", "次"), mins, l10n("stats_unit_min_short", "分"))
    }
}

// MARK: - 4. Content Mix & Hand-Drawn vs AI Breakdown Card

struct StatsContentBreakdownCard: View {
    let snapshot: StatsSnapshot
    let language: AppLanguage

    /// Computes non-overflowing horizontal segment widths for breakdown bars.
    /// Reserves `base = min(minSegmentWidth, usable / k)` for each of the `k` non-zero segments,
    /// then distributes `remainder = max(0, usable - base * k)` proportionally so all positive widths
    /// plus inter-segment spacing sum to exactly `totalWidth` (never overflowing container edges).
    static func proportionalSegmentWidths(
        values: [Int],
        totalWidth: CGFloat,
        spacing: CGFloat,
        minSegmentWidth: CGFloat = 8
    ) -> [CGFloat] {
        let clampedValues = values.map { max(0, $0) }
        let activeCount = clampedValues.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        guard activeCount > 0, totalWidth > 0 else {
            return Array(repeating: 0, count: values.count)
        }
        let usable = max(0, totalWidth - CGFloat(max(0, activeCount - 1)) * max(0, spacing))
        guard usable > 0 else {
            return Array(repeating: 0, count: values.count)
        }
        let positiveSum = clampedValues.reduce(0, +)
        guard positiveSum > 0 else {
            return Array(repeating: 0, count: values.count)
        }
        let base = min(max(0, minSegmentWidth), usable / CGFloat(activeCount))
        let remainder = max(0, usable - base * CGFloat(activeCount))
        return clampedValues.map { value in
            guard value > 0 else { return 0 }
            return base + remainder * (CGFloat(value) / CGFloat(positiveSum))
        }
    }

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        let mix = snapshot.contentBreakdown
        let ai = snapshot.aiBreakdown
        let segments: [(title: String, count: Int, color: Color, symbol: String)] = [
            (l10n("illust", "插画"), mix.illustCount, StatsPalette.illust, "paintbrush.pointed.fill"),
            (l10n("manga", "漫画"), mix.mangaCount, StatsPalette.manga, "book.fill"),
            (l10n("stats_type_ugoira", "动图"), mix.ugoiraCount, StatsPalette.ugoira, "sparkles.tv.fill"),
            (l10n("novel", "小说"), mix.novelCount, StatsPalette.novel, "text.book.closed.fill"),
        ]

        StatsCardContainer {
            VStack(alignment: .leading, spacing: 16) {
                StatsCardHeader(
                    title: l10n("stats_content_mix_title", "内容构成"),
                    subtitle: mix.novelWordsRead > 0
                        ? String(format: l10n("stats_novel_words_summary", "小说累计阅读 %@"), StatsFormatters.novelWords(mix.novelWordsRead, language: language))
                        : nil,
                    symbol: "square.grid.2x2.fill",
                    tint: StatsPalette.illust
                )

                // Segmented continuous bar
                GeometryReader { geo in
                    let widths = Self.proportionalSegmentWidths(
                        values: segments.map(\.count),
                        totalWidth: geo.size.width,
                        spacing: 3
                    )
                    HStack(spacing: 3) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { idx, seg in
                            if seg.count > 0 {
                                Capsule(style: .continuous)
                                    .fill(seg.color)
                                    .frame(width: widths[idx])
                            }
                        }
                        if mix.total == 0 {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        }
                    }
                }
                .frame(height: 11)

                // 2x2 crisp legend
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 10) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        let pct = mix.total > 0 ? Int((Double(seg.count) * 100.0 / Double(mix.total)).rounded()) : 0
                        HStack(spacing: 8) {
                            Circle()
                                .fill(seg.color)
                                .frame(width: 8, height: 8)
                            Text(seg.title)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(seg.count)")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .layoutPriority(1)
                            Text("\(pct)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .frame(minWidth: 36, alignment: .trailing)
                                .layoutPriority(1)
                        }
                    }
                }

                if ai.total > 0 {
                    Divider().opacity(0.45)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(l10n("stats_ai_ratio_title", "手绘与 AI 占比"))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(l10n("stats_hand_drawn", "手绘")) \(Int((ai.handDrawnShare * 100).rounded()))% · AI \(Int((ai.aiShare * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }

                        GeometryReader { geo in
                            let widths = Self.proportionalSegmentWidths(
                                values: [ai.handDrawnCount, ai.aiCount],
                                totalWidth: geo.size.width,
                                spacing: 3
                            )
                            HStack(spacing: 3) {
                                if ai.handDrawnCount > 0 {
                                    Capsule(style: .continuous)
                                        .fill(StatsPalette.handDrawn)
                                        .frame(width: widths[0])
                                }
                                if ai.aiCount > 0 {
                                    Capsule(style: .continuous)
                                        .fill(StatsPalette.aiGenerated)
                                        .frame(width: widths[1])
                                }
                            }
                        }
                        .frame(height: 8)
                    }
                }
            }
        }
    }
}

// MARK: - 5. Favorite Tags Leaderboard Card

struct StatsTopTagsCard: View {
    let tags: [StatsTagRank]
    let language: AppLanguage
    let onSelectTag: (String) -> Void
    let onHideTag: (String) -> Void

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        StatsCardContainer {
            VStack(alignment: .leading, spacing: 14) {
                StatsCardHeader(
                    title: l10n("stats_top_tags_title", "最爱标签"),
                    subtitle: l10n("stats_top_tags_hint", "轻点直达搜索，长按可从统计中隐藏"),
                    symbol: "tag.fill",
                    tint: .accentColor
                )

                if tags.isEmpty {
                    Text(l10n("stats_empty_tags", "暂无标签记录"))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 11) {
                        ForEach(Array(tags.prefix(8).enumerated()), id: \.element.id) { idx, tag in
                            tagRow(rank: idx + 1, tag: tag)
                        }
                    }
                }
            }
        }
    }

    private func tagRow(rank: Int, tag: StatsTagRank) -> some View {
        let isTopThree = rank <= 3
        let barColor = isTopThree ? Color.accentColor : Color.secondary.opacity(0.45)

        return Button {
            PixAPHaptics.impact(.light)
            onSelectTag(tag.name)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(rank)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(isTopThree ? Color.accentColor : .secondary)
                        .frame(width: 18, alignment: .leading)
                        .layoutPriority(1)

                    Text(tag.displayTitle)
                        .font(.subheadline.weight(isTopThree ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .layoutPriority(0.5)

                    if let secondary = tag.secondarySubtitle {
                        Text(secondary)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Text("\(tag.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [barColor, barColor.opacity(0.55)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(12, geo.size.width * CGFloat(tag.share)))
                    }
                }
                .frame(height: 5)
                .padding(.leading, 26)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onSelectTag(tag.name)
            } label: {
                Label(l10n("search", "搜索"), systemImage: "magnifyingglass")
            }
            Button(role: .destructive) {
                onHideTag(tag.name)
            } label: {
                Label(l10n("stats_hide_tag_action", "在统计中隐藏此标签"), systemImage: "eye.slash")
            }
        }
    }
}

// MARK: - 6. Monthly Favorite Tag Evolution Timeline Card

struct StatsMonthlyTagEvolutionCard: View {
    let shifts: [StatsMonthlyTagShift]
    let language: AppLanguage
    let onSelectTag: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        StatsCardContainer {
            VStack(alignment: .leading, spacing: 14) {
                StatsCardHeader(
                    title: l10n("stats_monthly_tag_shift_title", "每月最爱标签变化"),
                    subtitle: l10n("stats_monthly_tag_shift_sub", "追踪你的审美偏好随时间演变"),
                    symbol: "timeline.selection",
                    tint: StatsPalette.ugoira
                )

                if shifts.isEmpty {
                    Text(l10n("stats_empty_monthly_shift", "持续浏览后将呈现月度偏好演变"))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 12)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(shifts.enumerated()), id: \.element.id) { idx, shift in
                                monthShiftPill(shift: shift, isLatest: idx == shifts.count - 1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func monthShiftPill(shift: StatsMonthlyTagShift, isLatest: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            PixAPHaptics.impact(.light)
            onSelectTag(shift.topTagName)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isLatest ? Color.accentColor : StatsPalette.ugoira.opacity(0.75))
                        .frame(width: 7, height: 7)
                    Text(StatsFormatters.monthBadgeLabel(shift.monthKey, language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isLatest ? Color.accentColor : .secondary)
                    Spacer(minLength: 4)
                    Text("\(shift.topTagCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }

                Text("#\(shift.displayTopTag)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let runner = shift.displayRunnerUpTag {
                    Text(runner)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .frame(width: 132, alignment: .leading)
            .background(
                isLatest
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)
                    : Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isLatest ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.06),
                    lineWidth: 0.75
                )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 7. Top Viewed Authors Card (Strictly Local Cached Avatars)

struct StatsTopAuthorsCard: View {
    let authors: [StatsAuthorRank]
    let language: AppLanguage
    let onSelectAuthor: (Int) -> Void

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        StatsCardContainer {
            VStack(alignment: .leading, spacing: 14) {
                StatsCardHeader(
                    title: l10n("stats_top_authors_title", "最常看画师"),
                    subtitle: l10n("stats_top_authors_sub", "按本机浏览频次排序"),
                    symbol: "person.2.fill",
                    tint: StatsPalette.novel
                )

                if authors.isEmpty {
                    Text(l10n("stats_empty_authors", "暂无画师统计"))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(authors.prefix(6).enumerated()), id: \.element.id) { idx, author in
                            if idx > 0 {
                                Divider().padding(.leading, 52).opacity(0.35)
                            }
                            Button {
                                PixAPHaptics.impact(.light)
                                onSelectAuthor(author.authorId)
                            } label: {
                                HStack(spacing: 12) {
                                    Text("\(idx + 1)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(idx < 3 ? Color.accentColor : Color.secondary.opacity(0.6))
                                        .frame(width: 16, alignment: .leading)

                                    StatsLocalAuthorAvatarView(
                                        authorId: author.authorId,
                                        authorName: author.authorName,
                                        avatarUrl: author.avatarUrl,
                                        size: 38
                                    )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(author.authorName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(
                                            String(
                                                format: l10n("stats_author_works_count", "%d 件作品"),
                                                author.uniqueWorkCount
                                            )
                                        )
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 8)

                                    Text(
                                        String(
                                            format: l10n("stats_author_views_count", "%d 次"),
                                            author.viewCount
                                        )
                                    )
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .layoutPriority(1)

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.quaternary)
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 8. OOBE Adaptive High-Craft Stats Preview Illustration

/// Realistic, Light & OLED-Dark adaptive live SwiftUI preview of a user's personal statistics
/// screen crafted specifically for the OOBE Local Statistics consent page.
struct StatsOOBEPreviewGraphic: View {
    let language: AppLanguage
    @Environment(\.colorScheme) private var colorScheme

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private struct SamplePoint: Identifiable {
        let id: Int
        let value: Double
    }

    private static let trendSamples: [SamplePoint] = [
        .init(id: 0, value: 18), .init(id: 1, value: 26), .init(id: 2, value: 22),
        .init(id: 3, value: 39), .init(id: 4, value: 34), .init(id: 5, value: 52),
        .init(id: 6, value: 48), .init(id: 7, value: 64), .init(id: 8, value: 58),
        .init(id: 9, value: 78), .init(id: 10, value: 71), .init(id: 11, value: 86),
    ]

    private static let rhythmSamples: [Double] = [
        0.58, 0.34, 0.14, 0.08, 0.06, 0.08, 0.14, 0.22,
        0.30, 0.36, 0.32, 0.28, 0.44, 0.50, 0.46, 0.38,
        0.34, 0.42, 0.52, 0.64, 0.78, 0.90, 1.00, 0.86,
    ]

    var body: some View {
        let frameShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let innerBg = colorScheme == .dark
            ? Color(red: 0.04, green: 0.04, blue: 0.05)
            : Color(uiColor: .systemGroupedBackground)
        let cardBg = Color.pixapCardBackground
        let accent = Color.accentColor

        ZStack(alignment: .bottom) {
            VStack(spacing: 10) {
                // Simulated sleek navigation bar + period pill
                HStack(spacing: 8) {
                    Text(l10n("stats_title", "统计"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(l10n("stats_oobe_preview_period", "2026年11月"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                .padding(.horizontal, 4)

                // Top 2 KPI Bento cards
                HStack(spacing: 10) {
                    previewMetricTile(
                        title: l10n("stats_metric_works", "浏览作品"),
                        value: "1,284",
                        symbol: "photo.stack.fill",
                        tint: StatsPalette.illust,
                        cardBg: cardBg
                    )
                    previewMetricTile(
                        title: l10n("stats_metric_duration", "使用时长"),
                        value: StatsFormatters.durationShort(seconds: 38 * 3600 + 24 * 60, language: language),
                        symbol: "hourglass",
                        tint: StatsPalette.ugoira,
                        cardBg: cardBg
                    )
                }

                // Mini smooth Swift Charts trend curve card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                        Text(l10n("stats_trend_title", "浏览趋势"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("+24%")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(StatsPalette.handDrawn)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(StatsPalette.handDrawn.opacity(0.14), in: Capsule())
                    }

                    Chart(Self.trendSamples) { pt in
                        AreaMark(
                            x: .value("X", pt.id),
                            y: .value("Y", pt.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [accent.opacity(0.32), accent.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        LineMark(
                            x: .value("X", pt.id),
                            y: .value("Y", pt.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .foregroundStyle(accent)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: 62)
                }
                .padding(12)
                .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), lineWidth: 0.6)
                )

                // Bottom split: 24h Rhythm + Favorite Tags
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "moon.stars.fill")
                                .font(.caption2)
                                .foregroundStyle(accent)
                            Text(l10n("stats_rhythm_title", "活跃时段"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        HStack(alignment: .bottom, spacing: 2.2) {
                            ForEach(0..<24, id: \.self) { h in
                                let isPeak = (21...23).contains(h)
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(isPeak ? accent : Color.primary.opacity(0.16))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: max(4, 34 * Self.rhythmSamples[h]))
                            }
                        }
                        .frame(height: 36, alignment: .bottom)
                        Text("21:00–00:00")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), lineWidth: 0.6)
                    )

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 4) {
                            Image(systemName: "tag.fill")
                                .font(.caption2)
                                .foregroundStyle(StatsPalette.ugoira)
                            Text(l10n("stats_top_tags_title", "最爱标签"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                            previewTagBarRow(title: l10n("stats_oobe_sample_tag_1", "晴空"), fraction: 1.0, tint: accent)
                            previewTagBarRow(title: l10n("stats_oobe_sample_tag_2", "星空"), fraction: 0.78, tint: StatsPalette.ugoira)
                            previewTagBarRow(title: l10n("stats_oobe_sample_tag_3", "风景"), fraction: 0.62, tint: StatsPalette.novel)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), lineWidth: 0.6)
                    )
                }
            }
            .padding(14)
            .background(innerBg)

            // Soft editorial fade at bottom edge to evoke a cropped real screen peek
            LinearGradient(
                colors: [innerBg.opacity(0), innerBg.opacity(0.65), innerBg],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 36)
            .allowsHitTesting(false)
        }
        .clipShape(frameShape)
        .overlay(
            frameShape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.12),
                        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.09),
            radius: 22,
            y: 10
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func previewMetricTile(
        title: String,
        value: String,
        symbol: String,
        tint: Color,
        cardBg: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), lineWidth: 0.6)
        )
    }

    private func previewTagBarRow(title: String, fraction: CGFloat, tint: Color) -> some View {
        GridRow(alignment: .center) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 34, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule()
                        .fill(tint.opacity(0.85))
                        .frame(width: max(8, geo.size.width * fraction))
                }
            }
            .frame(minWidth: 28, maxWidth: .infinity, minHeight: 5, maxHeight: 5)
        }
    }
}
