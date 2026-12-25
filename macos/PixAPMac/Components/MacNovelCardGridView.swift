import AppKit
import PixAPCore
import SwiftUI

/// Strict equal-height novel grid (`168pt` per card, adaptive 320–460pt columns, ZERO outer
/// `GeometryReader` and NEVER masonry). Includes cover thumbnail, optional rank badge, series
/// link, clean excerpt, up to 3 tags, reading stats, bookmark heart, hover highlight,
/// native right-click `.contextMenu`, `⌘+Click` new window, and bottom infinite scroll sentinel.
// 用户决策：全站小说双列/多列同行等高（非瀑布流）、零外层 GeometryReader。
struct MacNovelCardGridView: View {
    @EnvironmentObject private var appState: MacAppState

    let novels: [PixivNovel]
    let rankOffset: Int?
    let isLoadingMore: Bool
    let showLoadingFooter: Bool
    let enableAIFilter: Bool
    let onReachEnd: (() -> Void)?
    let onItemAppear: ((Int) -> Void)?
    let onAction: (MacNovelCardAction) -> Void

    @State private var lastTriggeredEndCount: Int = -1
    @State private var aiBlockedIDs: Set<Int> = []
    @State private var aiSubmittedIDs: Set<Int> = []
    @State private var aiFilterGeneration: UInt64 = 0
    @State private var aiFilterTasks: [UUID: (ids: Set<Int>, task: Task<Void, Never>)] = [:]
    @State private var lastDatasetHeadID: Int?
    @State private var viewportTracker = VerticalViewportVisibilityTracker()

    private static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 320, maximum: 460), spacing: MacLayoutTokens.gridSpacing),
    ]

    init(
        novels: [PixivNovel],
        rankOffset: Int? = nil,
        isLoadingMore: Bool = false,
        showLoadingFooter: Bool = true,
        enableAIFilter: Bool = true,
        onReachEnd: (() -> Void)? = nil,
        onItemAppear: ((Int) -> Void)? = nil,
        onAction: @escaping (MacNovelCardAction) -> Void
    ) {
        self.novels = novels
        self.rankOffset = rankOffset
        self.isLoadingMore = isLoadingMore
        self.showLoadingFooter = showLoadingFooter
        self.enableAIFilter = enableAIFilter
        self.onReachEnd = onReachEnd
        self.onItemAppear = onItemAppear
        self.onAction = onAction
    }

    private var displayedEntries: [(originalIndex: Int, novel: PixivNovel)] {
        if aiBlockedIDs.isEmpty {
            return novels.enumerated().map { (originalIndex: $0.offset, novel: $0.element) }
        }
        return novels.enumerated().compactMap { offset, novel in
            aiBlockedIDs.contains(novel.id) ? nil : (originalIndex: offset, novel: novel)
        }
    }

    var body: some View {
        let currentEntries = displayedEntries
        VStack(spacing: 16) {
            LazyVGrid(columns: Self.gridColumns, spacing: MacLayoutTokens.gridSpacing) {
                ForEach(currentEntries, id: \.novel.id) { entry in
                    MacNovelGridCard(
                        novel: entry.novel,
                        rank: rankOffset.map { $0 + entry.originalIndex },
                        onAction: onAction
                    )
                    .onAppear {
                        viewportTracker.didAppear(entry.novel.id)
                        onItemAppear?(entry.originalIndex)
                    }
                    .onDisappear {
                        viewportTracker.didDisappear(entry.novel.id)
                    }
                }
            }

            if !currentEntries.isEmpty && (onReachEnd != nil || (isLoadingMore && showLoadingFooter)) {
                HStack {
                    Spacer()
                    if isLoadingMore {
                        if showLoadingFooter {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.vertical, 10)
                        }
                    } else {
                        Color.clear
                            .frame(height: 12)
                            .onAppear {
                                guard lastTriggeredEndCount != novels.count else { return }
                                lastTriggeredEndCount = novels.count
                                onReachEnd?()
                            }
                    }
                    Spacer()
                }
                .id("novel-sentinel-\(novels.count)")
            }
        }
        .onAppear {
            lastDatasetHeadID = novels.first?.id
            scheduleAIFilterForNovels(novels)
        }
        .onDisappear {
            cancelPendingAIFilterTasks(releaseUnfinishedSubmissions: true)
        }
        .onChange(of: novels.map(\.id)) { _, newIDs in
            if newIDs.count != lastTriggeredEndCount {
                lastTriggeredEndCount = -1
            }
            if newIDs.first != lastDatasetHeadID {
                lastDatasetHeadID = newIDs.first
                viewportTracker.reset()
                cancelPendingAIFilterTasks(releaseUnfinishedSubmissions: true)
            }
            scheduleAIFilterForNovels(novels)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            resetAllAIFilterStateAndReschedule()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            resetAllAIFilterStateAndReschedule()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            resetAllAIFilterStateAndReschedule()
        }
    }

    private func cancelPendingAIFilterTasks(releaseUnfinishedSubmissions: Bool) {
        aiFilterGeneration &+= 1
        for (_, entry) in aiFilterTasks {
            entry.task.cancel()
            if releaseUnfinishedSubmissions {
                aiSubmittedIDs.subtract(entry.ids)
            }
        }
        aiFilterTasks.removeAll()
    }

    private func resetAllAIFilterStateAndReschedule() {
        cancelPendingAIFilterTasks(releaseUnfinishedSubmissions: false)
        aiBlockedIDs.removeAll()
        aiSubmittedIDs.removeAll()
        viewportTracker.reset()
        scheduleAIFilterForNovels(novels)
    }

    private func scheduleAIFilterForNovels(_ sourceNovels: [PixivNovel]) {
        guard enableAIFilter else { return }
        let settings = appState.runtime.settings
        guard settings.filterJunkContentEnabled else { return }
        let transSnap = TranslationSettingsStore.shared.snapshot
        guard settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else { return }

        let fresh = sourceNovels.filter { !aiSubmittedIDs.contains($0.id) && !aiBlockedIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let batchIDs = Set(fresh.map(\.id))
        aiSubmittedIDs.formUnion(batchIDs)

        let candidates = fresh.map { AIFilterWorkCandidate(novel: $0) }
        let wantTitleTrans = TranslationService.shared.canTranslate
        let expectedGen = aiFilterGeneration
        let taskId = UUID()

        let task = Task {
            let outcome = await AIContentFilterEngine.shared.evaluateWorks(
                candidates,
                wantTitleTranslation: wantTitleTrans,
                config: transSnap
            )
            await MainActor.run {
                aiFilterTasks.removeValue(forKey: taskId)
                guard !Task.isCancelled, aiFilterGeneration == expectedGen else {
                    aiSubmittedIDs.subtract(batchIDs)
                    return
                }
                let blocked = outcome.blockedIDs
                guard !blocked.isEmpty else { return }
                let ordered = displayedEntries.map(\.novel.id)
                let plan = viewportTracker.planRemoval(blockedIDs: blocked, orderedIDs: ordered)
                let removable = plan.allRemovable
                guard !removable.isEmpty else { return }
                if plan.shouldAnimate {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        aiBlockedIDs.formUnion(removable)
                    }
                } else {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        aiBlockedIDs.formUnion(removable)
                    }
                }
            }
        }
        aiFilterTasks[taskId] = (ids: batchIDs, task: task)
    }
}

// MARK: - Equal-Height Novel Card

private struct MacNovelGridCard: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let novel: PixivNovel
    let rank: Int?
    let onAction: (MacNovelCardAction) -> Void

    @State private var isHovered: Bool = false

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var coverURL: String {
        if !novel.imageUrls.medium.isEmpty { return novel.imageUrls.medium }
        if !novel.imageUrls.large.isEmpty { return novel.imageUrls.large }
        return novel.imageUrls.squareMedium
    }

    private var coverFilterDecision: ContentFilterDecision {
        guard novel.isR18 else { return .show }
        switch appState.runtime.settings.r18FilterRule {
        case .hide, .replace: return .replace
        case .mask: return .mask
        case .show: return .show
        }
    }

    private var cleanExcerpt: String {
        NovelTextMetadataHelper.cleanExcerpt(from: novel.caption)
    }

    private var visibleTags: [PixivTag] {
        Array(novel.tags.prefix(3))
    }

    private var cardBackground: Color {
        colorScheme == .dark ? Color(white: 0.09) : Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        if isHovered {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.65 : 0.55)
        }
        return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            coverView
                .frame(width: 92, height: 136)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                            lineWidth: 0.75
                        )
                )

            VStack(alignment: .leading, spacing: 5) {
                topMetaRow

                if novel.title.isEmpty {
                    Text("#\(novel.id)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else {
                    MacTranslatedText(
                        novel.title,
                        priority: .normal,
                        context: TranslationContext(
                            artworkTitle: nil,
                            knownTags: novel.tags.map(\.name),
                            isR18: novel.isR18
                        ),
                        debounceMs: 30
                    )
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                }

                Button {
                    onAction(.openArtist(userId: novel.user.id, name: novel.user.name))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.circle")
                            .font(.system(size: 11))
                        Text(novel.user.name.isEmpty ? "Pixiv" : novel.user.name)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                if !cleanExcerpt.isEmpty {
                    MacTranslatedText(
                        cleanExcerpt,
                        priority: .normal,
                        context: TranslationContext(
                            artworkTitle: novel.title,
                            knownTags: novel.tags.map(\.name),
                            isR18: novel.isR18
                        ),
                        debounceMs: 40
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                if !visibleTags.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(visibleTags, id: \.name) { tag in
                            let officialTranslation = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                            Group {
                                if let officialTranslation, !officialTranslation.isEmpty {
                                    Text("#\(officialTranslation)")
                                } else {
                                    MacTranslatedText(
                                        tag.name,
                                        prefix: "#",
                                        priority: .normal,
                                        context: TranslationContext(
                                            artworkTitle: novel.title,
                                            knownTags: [],
                                            isR18: novel.isR18
                                        ),
                                        debounceMs: 40
                                    )
                                }
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.08)
                                            : Color.black.opacity(0.05)
                                    )
                            )
                        }
                    }
                }

                Spacer(minLength: 2)

                bottomStatsRow
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(14)
        .frame(height: 168)
        .background {
            RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous)
                .fill(cardBackground)
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark
                        ? (isHovered ? MacLayoutTokens.cardHoverShadowOpacityDark : MacLayoutTokens.cardShadowOpacityDark)
                        : (isHovered ? MacLayoutTokens.cardHoverShadowOpacityLight : MacLayoutTokens.cardShadowOpacityLight)),
                    radius: isHovered ? MacLayoutTokens.cardHoverShadowRadius : MacLayoutTokens.cardShadowRadius,
                    y: isHovered ? MacLayoutTokens.cardHoverShadowYOffset : MacLayoutTokens.cardShadowYOffset
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            let openInNewWindow = NSEvent.modifierFlags.contains(.command)
            onAction(.open(novel, openInNewWindow: openInNewWindow))
        }
        .contextMenu {
            contextMenuItems
        }
    }

    @ViewBuilder
    private var coverView: some View {
        ZStack {
            if coverFilterDecision == .replace {
                Rectangle()
                    .fill(colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.90))
                    .overlay {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
            } else {
                MacAsyncImageView(urlString: coverURL, maxPixelSize: coverFilterDecision == .mask ? 160 : 360, contentMode: .fill)
                    .frame(width: 92, height: 136)
                    .blur(radius: coverFilterDecision == .mask ? 14 : 0, opaque: true)

                if coverFilterDecision == .mask {
                    Rectangle()
                        .fill(Color.black.opacity(0.32))
                        .overlay {
                            Image(systemName: "sparkles")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var topMetaRow: some View {
        let hasRank = (rank ?? 0) > 0
        let hasSeries = novel.series.hasValidSeries && !(novel.series.title?.isEmpty ?? true)
        if hasRank || hasSeries {
            HStack(spacing: 6) {
                if let rank, rank > 0 {
                    rankBadge(rank)
                }
                if hasSeries, let seriesId = novel.series.id, let seriesTitle = novel.series.title {
                    Button {
                        onAction(.openSeries(id: seriesId, title: seriesTitle))
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "books.vertical")
                                .font(.system(size: 9.5, weight: .semibold))
                            MacTranslatedText(
                                seriesTitle,
                                priority: .normal,
                                context: TranslationContext(
                                    artworkTitle: novel.title,
                                    knownTags: novel.tags.map(\.name),
                                    isR18: novel.isR18
                                ),
                                debounceMs: 30
                            )
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rankBadge(_ rank: Int) -> some View {
        let bg: Color
        switch rank {
        case 1: bg = Color(red: 0.85, green: 0.65, blue: 0.12)
        case 2: bg = Color(red: 0.58, green: 0.62, blue: 0.68)
        case 3: bg = Color(red: 0.76, green: 0.45, blue: 0.22)
        default: bg = colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
        }
        return Text("#\(rank)")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(rank <= 3 ? .white : .primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(bg, in: Capsule())
    }

    private var bottomStatsRow: some View {
        let charCount = NovelTextMetadataHelper.formattedCount(novel.textLength)
        let readMinutes = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        let bookmarkCount = NovelTextMetadataHelper.formattedCount(novel.totalBookmarks)

        return HStack(spacing: 8) {
            HStack(spacing: 3) {
                Image(systemName: "doc.text")
                    .font(.system(size: 10))
                Text("\(charCount) \(charsUnit)")
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)

            HStack(spacing: 3) {
                Image(systemName: "clock")
                    .font(.system(size: 10))
                Text("\(readMinutes) \(minutesUnit)")
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Text(bookmarkCount)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Button {
                    onAction(.toggleBookmark(novel, forcePrivate: nil))
                } label: {
                    Image(systemName: novel.isBookmarked ? "heart.fill" : "heart")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(novel.isBookmarked ? Color.pink : Color.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var charsUnit: String {
        switch lang {
        case .enUS: return "chars"
        case .zhCN, .zhTW: return "字"
        case .ja: return "文字"
        case .ko: return "자"
        }
    }

    private var minutesUnit: String {
        switch lang {
        case .enUS: return "min"
        case .zhCN, .zhTW: return "分钟"
        case .ja: return "分"
        case .ko: return "분"
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button {
            onAction(.open(novel, openInNewWindow: false))
        } label: {
            Label(l10n("mac_open", fallback: "打开小说"), systemImage: "book")
        }

        Button {
            onAction(.open(novel, openInNewWindow: true))
        } label: {
            Label(l10n("mac_open_in_new_window", fallback: "在新窗口打开"), systemImage: "macwindow.badge.plus")
        }

        Divider()

        Button {
            onAction(.toggleBookmark(novel, forcePrivate: nil))
        } label: {
            Label(
                novel.isBookmarked
                    ? l10n("remove_bookmark", fallback: "取消收藏")
                    : l10n("bookmark", fallback: "收藏"),
                systemImage: novel.isBookmarked ? "heart.slash" : "heart"
            )
        }

        Button {
            onAction(.toggleBookmark(novel, forcePrivate: true))
        } label: {
            Label(l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart")
        }

        Divider()

        Button {
            onAction(.openArtist(userId: novel.user.id, name: novel.user.name))
        } label: {
            Label(l10n("history_view_artist_profile", fallback: "查看画师主页"), systemImage: "person.crop.circle")
        }

        if novel.series.hasValidSeries,
           let seriesId = novel.series.id,
           let seriesTitle = novel.series.title,
           !seriesTitle.isEmpty {
            Button {
                onAction(.openSeries(id: seriesId, title: seriesTitle))
            } label: {
                Label(l10n("open_series", fallback: "查看系列"), systemImage: "books.vertical")
            }
        }

        Button {
            onAction(.copyLink(novel))
        } label: {
            Label(l10n("copy_link", fallback: "复制链接"), systemImage: "link")
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
