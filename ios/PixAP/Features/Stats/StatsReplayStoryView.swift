import PixAPCore
import SwiftUI
import UIKit

// MARK: - Immersive Full-Screen Story Recap

struct StatsReplayStoryView: View {
    let snapshot: StatsSnapshot
    let accountDisplayName: String
    let language: AppLanguage
    let onOpenPoster: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage: Int = 0
    @State private var slideAppeared: Bool = false
    @State private var revealTask: Task<Void, Never>?

    private let totalPages = 7

    private func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private var accentColor: Color {
        StatsPalette.accentFromSettings()
    }

    private var ambientColors: [Color] {
        switch currentPage {
        case 0:
            return [accentColor.opacity(0.65), Color(red: 0.14, green: 0.18, blue: 0.36), Color.black]
        case 1:
            return [Color(red: 0.28, green: 0.22, blue: 0.62), Color(red: 0.08, green: 0.14, blue: 0.28), Color.black]
        case 2:
            return [Color(red: 0.10, green: 0.24, blue: 0.44), Color(red: 0.24, green: 0.14, blue: 0.40), Color.black]
        case 3:
            return [Color(red: 0.08, green: 0.34, blue: 0.38), Color(red: 0.12, green: 0.18, blue: 0.34), Color.black]
        case 4:
            return [Color(red: 0.44, green: 0.18, blue: 0.48), Color(red: 0.16, green: 0.12, blue: 0.28), Color.black]
        case 5:
            return [Color(red: 0.38, green: 0.24, blue: 0.14), Color(red: 0.18, green: 0.12, blue: 0.24), Color.black]
        default:
            return [accentColor.opacity(0.55), Color(red: 0.16, green: 0.14, blue: 0.28), Color.black]
        }
    }

    var body: some View {
        ZStack {
            // Soft editorial ambient gradient backdrop (pure dark contrast)
            ambientBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Stories Progress Bar & Close Button
                topChrome
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                // Main Story Stage
                GeometryReader { geo in
                    ZStack {
                        slideContent
                            .id(currentPage)
                            .frame(maxWidth: min(geo.size.width - 44, 520), maxHeight: .infinity)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                                        removal: .opacity
                                    )
                            )
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        if location.x < geo.size.width * 0.32 {
                            stepPage(-1)
                        } else if currentPage < totalPages - 1 {
                            stepPage(1)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(currentPage + 1) / \(totalPages)")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment:
                            stepPage(1)
                        case .decrement:
                            stepPage(-1)
                        @unknown default:
                            break
                        }
                    }
                    .accessibilityAction(named: Text(l10n("next_page", "下一页"))) {
                        stepPage(1)
                    }
                    .accessibilityAction(named: Text(l10n("previous_page", "上一页"))) {
                        stepPage(-1)
                    }
                    #if targetEnvironment(macCatalyst)
                    .overlay {
                        if geo.size.width >= 640 {
                            HStack {
                                Button {
                                    stepPage(-1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 40, height: 40)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .opacity(currentPage > 0 ? 1 : 0)
                                .disabled(currentPage == 0)
                                .accessibilityLabel(l10n("previous_page", "上一页"))

                                Spacer()

                                Button {
                                    stepPage(1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 40, height: 40)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .opacity(currentPage < totalPages - 1 ? 1 : 0)
                                .disabled(currentPage >= totalPages - 1)
                                .accessibilityLabel(l10n("next_page", "下一页"))
                            }
                            .padding(.horizontal, 28)
                        }
                    }
                    #endif
                }

                // Bottom subtle navigation cue or Poster CTA
                bottomFooter
                    .padding(.horizontal, 24)
                    .padding(.bottom, 26)
            }
        }
        .preferredColorScheme(.dark)
        .gesture(
            // 用户决策：统计全屏回忆保持 Stories 风格（下滑或右上角关闭退出），但在第 0 页向右滑直接退出避免死区。
            DragGesture(minimumDistance: 36)
                .onEnded { val in
                    let dx = val.translation.width
                    let dy = val.translation.height
                    if abs(dy) > abs(dx) && dy > 110 {
                        onDismiss()
                    } else if abs(dx) >= abs(dy) {
                        if dx < -44 {
                            stepPage(1)
                        } else if dx > 44 {
                            if currentPage == 0 {
                                onDismiss()
                            } else {
                                stepPage(-1)
                            }
                        }
                    }
                }
        )
        .onAppear {
            triggerSlideReveal()
        }
        .onDisappear {
            revealTask?.cancel()
            revealTask = nil
        }
        #if targetEnvironment(macCatalyst)
        .background(
            MacReplayKeyHandlerRepresentable(
                onPrev: { stepPage(-1) },
                onNext: { stepPage(1) },
                onDismiss: { onDismiss() }
            )
            .frame(width: 0, height: 0)
        )
        #endif
        .accessibilityIdentifier("stats-replay-story-view")
    }

    private var ambientBackdrop: some View {
        ZStack {
            Color.black
            RadialGradient(
                colors: [ambientColors[0], ambientColors[1].opacity(0.65), .clear],
                center: UnitPoint(x: 0.25 + Double(currentPage % 3) * 0.25, y: 0.18),
                startRadius: 20,
                endRadius: 520
            )
            RadialGradient(
                colors: [ambientColors[1], .clear],
                center: UnitPoint(x: 0.82 - Double(currentPage % 2) * 0.25, y: 0.82),
                startRadius: 20,
                endRadius: 460
            )
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.65), value: currentPage)
    }

    private var topChrome: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(0..<totalPages, id: \.self) { idx in
                    Capsule()
                        .fill(idx <= currentPage ? Color.white : Color.white.opacity(0.24))
                        .frame(height: 3)
                        .animation(.easeOut(duration: 0.25), value: currentPage)
                }
            }

            HStack {
                Text(StatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))

                Spacer()

                Button {
                    PixAPHaptics.impact(.light)
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n("close", "关闭"))
                .accessibilityIdentifier("stats-replay-close")
            }
        }
    }

    @ViewBuilder
    private var slideContent: some View {
        switch currentPage {
        case 0: coverSlide
        case 1: durationSlide
        case 2: rhythmSlide
        case 3: worksSlide
        case 4: topTagsSlide
        case 5: tagEvolutionSlide
        default: topAuthorsFinaleSlide
        }
    }

    // Slide 0: Cover
    private var coverSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                Text(l10n("stats_recap_brand_badge", "PixAP Recap"))
                    .font(.subheadline.weight(.semibold))
                    .tracking(0.6)
            }
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.12), in: Capsule())

            Text(StatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineSpacing(4)

            Text(
                String(
                    format: l10n("stats_replay_cover_sub", "属于 %@ 的纯本地浏览轨迹"),
                    accountDisplayName
                )
            )
            .font(.title3.weight(.medium))
            .foregroundStyle(.white.opacity(0.72))

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 1: Time & Consistency
    private var durationSlide: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text(l10n("stats_replay_duration_kicker", "这段时光里，你停留了"))
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))

            Text(StatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .minimumScaleFactor(0.65)
                .lineLimit(1)

            HStack(spacing: 14) {
                storyMiniStat(
                    title: l10n("stats_metric_active_days", "活跃天数"),
                    value: "\(snapshot.activeDays) \(l10n("stats_metric_days_unit", "天"))"
                )
                storyMiniStat(
                    title: l10n("stats_metric_streak", "最长连续"),
                    value: "\(snapshot.longestStreakDays) \(l10n("stats_metric_days_unit", "天"))"
                )
            }

            if let peakKey = snapshot.peakDayKey, snapshot.peakDayViews > 0 {
                Text(
                    String(
                        format: l10n("stats_replay_peak_day_line", "最投入的一天是 %@，共浏览了 %d 次作品。"),
                        peakKey,
                        snapshot.peakDayViews
                    )
                )
                .font(.callout)
                .foregroundStyle(.white.opacity(0.76))
                .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 2: 24h Rhythm Persona
    private var rhythmSlide: some View {
        let title = StatsFormatters.chronotypeTitle(snapshot.chronotype, language: language)
        let symbol = StatsFormatters.chronotypeSymbol(snapshot.chronotype)

        return VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .padding(16)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Text(l10n("stats_replay_rhythm_kicker", "你的浏览节律是"))
                .font(.headline)
                .foregroundStyle(.white.opacity(0.72))

            Text(title)
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text(
                String(
                    format: l10n("stats_rhythm_peak_desc", "最常在 %@ 浏览"),
                    snapshot.peakWindowFormatted
                )
            )
            .font(.title3.weight(.medium))
            .foregroundStyle(.white.opacity(0.84))

            HStack(alignment: .bottom, spacing: 4) {
                ForEach(snapshot.hourlyActivity) { bucket in
                    let isPeak = bucket.hour == snapshot.peakWindowStartHour
                        || bucket.hour == (snapshot.peakWindowStartHour + 1) % 24
                        || bucket.hour == (snapshot.peakWindowStartHour + 2) % 24
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(isPeak ? Color.white : Color.white.opacity(0.24))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(6, 78 * CGFloat(bucket.score)))
                }
            }
            .frame(height: 82, alignment: .bottom)
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 3: Works, Categories & AI Ratio
    private var worksSlide: some View {
        let mix = snapshot.contentBreakdown
        let ai = snapshot.aiBreakdown

        return VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(l10n("stats_replay_works_kicker", "你一共遇见了"))
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(StatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language))
                    .font(.system(size: 58, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(l10n("stats_unit_works", "件作品"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }

            VStack(spacing: 10) {
                storyBreakdownRow(label: l10n("illust", "插画"), count: mix.illustCount, total: mix.total, color: StatsPalette.illust)
                storyBreakdownRow(label: l10n("manga", "漫画"), count: mix.mangaCount, total: mix.total, color: StatsPalette.manga)
                storyBreakdownRow(label: l10n("stats_type_ugoira", "动图"), count: mix.ugoiraCount, total: mix.total, color: StatsPalette.ugoira)
                storyBreakdownRow(label: l10n("novel", "小说"), count: mix.novelCount, total: mix.total, color: StatsPalette.novel)
            }
            .padding(16)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            HStack(spacing: 12) {
                if mix.novelWordsRead > 0 {
                    Label(
                        StatsFormatters.novelWords(mix.novelWordsRead, language: language),
                        systemImage: "text.book.closed.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
                if ai.total > 0 {
                    Text("\(l10n("stats_hand_drawn", "手绘")) \(Int((ai.handDrawnShare * 100).rounded()))% · AI \(Int((ai.aiShare * 100).rounded()))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 4: Soul Tags
    private var topTagsSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(l10n("stats_replay_tags_kicker", "最打动你的灵感标签"))
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))

            if snapshot.topTags.isEmpty {
                Text(l10n("stats_empty_tags", "暂无标签记录"))
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
            } else {
                if let first = snapshot.topTags.first {
                    Text("#\(first.displayTitle)")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }

                VStack(spacing: 10) {
                    ForEach(Array(snapshot.topTags.prefix(5).enumerated()), id: \.element.id) { idx, tag in
                        HStack(spacing: 12) {
                            Text("0\(idx + 1)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                                .layoutPriority(1)
                            Text(tag.displayTitle)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer()
                            Text("\(tag.count)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(idx == 0 ? 0.18 : 0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 5: Monthly Favorite Tag Evolution
    private var tagEvolutionSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(l10n("stats_replay_evolution_kicker", "你的审美随季节迁徙"))
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))

            Text(l10n("stats_monthly_tag_shift_title", "每月最爱标签变化"))
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            let recentShifts = Array(snapshot.monthlyTopTags.suffix(6))
            if recentShifts.isEmpty {
                Text(l10n("stats_empty_monthly_shift", "持续浏览后将呈现月度偏好演变"))
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
            } else {
                VStack(spacing: 10) {
                    ForEach(recentShifts) { shift in
                        HStack(spacing: 12) {
                            Text(StatsFormatters.monthBadgeLabel(shift.monthKey, language: language))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.7))
                                .frame(width: 52, alignment: .leading)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 6, height: 6)
                            Text("#\(shift.displayTopTag)")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer()
                            Text("\(shift.topTagCount)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    // Slide 6: Top Authors + Finale Poster CTA
    private var topAuthorsFinaleSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(l10n("stats_replay_authors_kicker", "一路陪伴你的创作者"))
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))

            Text(l10n("stats_top_authors_title", "最常看画师"))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            if snapshot.topAuthors.isEmpty {
                Text(l10n("stats_empty_authors", "暂无画师统计"))
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(snapshot.topAuthors.prefix(3).enumerated()), id: \.element.id) { idx, author in
                        HStack(spacing: 14) {
                            StatsLocalAuthorAvatarView(
                                authorId: author.authorId,
                                authorName: author.authorName,
                                avatarUrl: author.avatarUrl,
                                size: 46
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(author.authorName)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(
                                    String(
                                        format: l10n("stats_author_works_count", "%d 件作品"),
                                        author.uniqueWorkCount
                                    )
                                )
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.72))
                            }
                            Spacer()
                            Text("#\(idx + 1)")
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                                .layoutPriority(1)
                        }
                        .padding(14)
                        .background(Color.white.opacity(idx == 0 ? 0.18 : 0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(slideAppeared ? 1 : 0)
        .offset(y: slideAppeared || reduceMotion ? 0 : 14)
    }

    private var bottomFooter: some View {
        VStack(spacing: 12) {
            if currentPage == totalPages - 1 {
                Button {
                    PixAPHaptics.impact(.medium)
                    onOpenPoster()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.artframe")
                            .font(.body.weight(.semibold))
                        Text(l10n("stats_generate_poster_cta", "生成我的专属海报"))
                            .font(.headline.weight(.semibold))
                    }
                    .frame(maxWidth: 360)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("stats-replay-open-poster")
            } else {
                HStack {
                    Text("\(currentPage + 1) / \(totalPages)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Text(l10n("stats_replay_tap_next", "轻点继续"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: 520)
            }
        }
    }

    private func storyMiniStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func storyBreakdownRow(label: String, count: Int, total: Int, color: Color) -> some View {
        let ratio = total > 0 ? Double(count) / Double(total) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(count) (\(Int((ratio * 100).rounded()))%)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.72))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color)
                        .frame(width: count > 0 ? max(8, geo.size.width * CGFloat(ratio)) : 0)
                }
            }
            .frame(height: 6)
        }
    }

    private func stepPage(_ delta: Int) {
        let next = currentPage + delta
        // 用户决策：Replay 末页禁止背景轻点或左滑误跳至海报工坊，仅允许点击明确 CTA 按钮进入。
        guard next >= 0, next < totalPages else { return }
        revealTask?.cancel()
        revealTask = nil
        PixAPHaptics.selection()
        slideAppeared = false
        withAnimation(reduceMotion ? .none : .spring(duration: 0.34, bounce: 0.06)) {
            currentPage = next
        }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .pageScrolled, argument: "\(next + 1) / \(totalPages)")
        }
        triggerSlideReveal()
    }

    private func triggerSlideReveal() {
        revealTask?.cancel()
        revealTask = nil
        if reduceMotion {
            slideAppeared = true
            return
        }
        let targetPage = currentPage
        revealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard !Task.isCancelled, currentPage == targetPage else { return }
            withAnimation(.easeOut(duration: 0.32)) {
                slideAppeared = true
            }
        }
    }
}

#if targetEnvironment(macCatalyst)
private struct MacReplayKeyHandlerRepresentable: UIViewControllerRepresentable {
    let onPrev: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> MacReplayKeyHandlerViewController {
        let vc = MacReplayKeyHandlerViewController()
        vc.onPrev = onPrev
        vc.onNext = onNext
        vc.onDismiss = onDismiss
        return vc
    }

    func updateUIViewController(_ uiViewController: MacReplayKeyHandlerViewController, context: Context) {
        uiViewController.onPrev = onPrev
        uiViewController.onNext = onNext
        uiViewController.onDismiss = onDismiss
    }
}

private final class MacReplayKeyHandlerViewController: UIViewController {
    var onPrev: (() -> Void)?
    var onNext: (() -> Void)?
    var onDismiss: (() -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if view.window != nil {
            becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(handlePrev)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(handleNext)),
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(handleNext)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleDismiss)),
        ]
    }

    @objc private func handlePrev() {
        onPrev?()
    }

    @objc private func handleNext() {
        onNext?()
    }

    @objc private func handleDismiss() {
        onDismiss?()
    }
}
#endif
