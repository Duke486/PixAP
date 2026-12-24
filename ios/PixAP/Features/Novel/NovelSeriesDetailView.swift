import Combine
import PixAPCore
import SwiftUI
import UIKit

private func novelSeriesL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelSeriesL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelSeriesL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Novel Series Detail Editorial Content (Spotlight maxWidth: 700, Top-Left Cover Light)

struct NovelSeriesDetailContentView: View {
    @Environment(\.colorScheme) private var colorScheme

    let detail: PixivNovelSeriesDetail
    let novels: [PixivNovel]
    let heroCoverMaskMode: String
    let episodeOrderById: [Int: Int]
    let hasMore: Bool
    let nextCursorId: String
    let loadingMore: Bool
    let loadMoreFailed: Bool
    let ascendingScanPaused: Bool
    let reverseSyncing: Bool
    let reverseDrainFailed: Bool
    let resolvingContinue: Bool
    let lastReadNovelId: Int?
    @Binding var sortAscending: Bool
    let onOpenAuthor: (Int) -> Void
    let onOpenNovel: (PixivNovel, Bool) -> Void
    let onContinueReading: (Int, PixivNovel?) -> Void
    let onToggleWatchlist: () -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onLoadMore: (Bool) -> Void
    let onRetryReverseLoad: () -> Void

    @State private var coverTint: Color = Color.accentColor
    @State private var coverTintToken: UInt64 = 0
    @State private var translatedSeriesTitle: String?
    @State private var translatedSeriesCaption: String?
    @State private var translatedEpisodeTitles: [Int: String] = [:]
    @State private var showingOriginal = false
    @State private var dispatchedSeriesTitle = false
    @State private var dispatchedSeriesCaption = false
    @State private var dispatchedEpisodeIds: Set<Int> = []
    @State private var settledEpisodeIds: Set<Int> = []
    @State private var visibleEpisodeIds: Set<Int> = []
    @State private var activeTranslationHandles: [String: TranslationHandle] = [:]
    @State private var translationRequestToken: UInt64 = 0

    private var hasAnyTranslation: Bool {
        guard TranslationService.shared.isFeatureAvailable else { return false }
        return translatedSeriesTitle != nil || translatedSeriesCaption != nil || !translatedEpisodeTitles.isEmpty
    }

    private var heroCoverSource: String? { novels.first?.imageUrls.medium }
    private var hasPrimaryReadTarget: Bool { lastReadNovelId != nil || novels.first != nil }

    var body: some View {
        let isDark = colorScheme == .dark
        let cardShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let cleanCaption = NovelTextMetadataHelper.cleanSynopsis(from: detail.caption)
        let showTr = !showingOriginal && TranslationService.shared.isFeatureAvailable
        let displaySeriesTitle = (showTr ? translatedSeriesTitle : nil) ?? detail.title
        let displaySeriesCaption = (showTr ? translatedSeriesCaption : nil) ?? cleanCaption
        // Zero-copy O(1) lazy view avoids allocating a reversed array copy on every SwiftUI body evaluation.
        let orderedNovels: AnyRandomAccessCollection<PixivNovel> = sortAscending
            ? AnyRandomAccessCollection(novels)
            : AnyRandomAccessCollection(novels.reversed())

        VStack(alignment: .leading, spacing: 18) {
            // Series Header Card with scroll-bound top-left stacked cover ambient light
            ZStack(alignment: .topLeading) {
                NovelCoverAmbientHaloView(
                    tint: coverTint,
                    center: UnitPoint(x: 0.17, y: 0.28),
                    endRadius: 220
                )
                .clipShape(cardShape)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 16) {
                        NovelStackedSeriesCoverView(
                            source: heroCoverSource,
                            coverMaskMode: heroCoverMaskMode,
                            seed: novels.first?.id ?? detail.id,
                            width: 88,
                            height: 124,
                            cornerRadius: 12,
                            onImageLoaded: { img in
                                guard heroCoverMaskMode != "replace", let expectedKey = heroCoverSource else { return }
                                let expectedToken = coverTintToken
                                NovelCoverColorCache.shared.extractAndCache(from: img, key: expectedKey) { color in
                                    guard self.coverTintToken == expectedToken else { return }
                                    withAnimation(.easeInOut(duration: 0.35)) { coverTint = color }
                                }
                            }
                        )

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(novelSeriesL10nFormat("novel_series_episode_count_format", fallback: "%d 话", detail.contentCount))
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())

                                let statusColor: Color = detail.isConcluded ? .green : .accentColor
                                Text(detail.isConcluded ? novelSeriesL10n("novel_series_concluded", fallback: "已完结") : novelSeriesL10n("novel_series_ongoing", fallback: "连载中"))
                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(statusColor)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(statusColor.opacity(0.13), in: Capsule())
                            }

                            ZStack(alignment: .topLeading) {
                                Group {
                                    if hasAnyTranslation {
                                        Text("\(Image(uiImage: PixAPTranslateIcon.inlineIndentSpacer(width: 22)))\(displaySeriesTitle)")
                                    } else {
                                        Text(displaySeriesTitle)
                                    }
                                }
                                .font(.system(size: 19.5, weight: .bold)).foregroundStyle(.primary).lineLimit(3).textSelection(.enabled)

                                if hasAnyTranslation {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) { showingOriginal.toggle() }
                                    } label: {
                                        PixAPTranslateIcon(size: 16, lineWidth: 1.55)
                                            .foregroundStyle(showingOriginal ? Color.accentColor : Color(uiColor: .secondaryLabel))
                                            .frame(width: 26, height: 24, alignment: .leading).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).offset(y: 1)
                                    .accessibilityLabel(showingOriginal ? novelSeriesL10n("novel_show_translation", fallback: "显示译文") : novelSeriesL10n("novel_show_original", fallback: "显示原文"))
                                }
                            }

                            Button { onOpenAuthor(detail.user.id) } label: {
                                HStack(spacing: 6) {
                                    NovelAsyncImageView(source: detail.user.profileImageUrls.medium, contentMode: .fill)
                                        .frame(width: 20, height: 20).clipShape(Circle())
                                    Text(detail.user.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)

                            Text(novelSeriesL10nFormat("novel_word_count_format", fallback: "%d 字", detail.totalCharacterCount))
                                .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !displaySeriesCaption.isEmpty {
                        Text(displaySeriesCaption).font(.system(size: 13.5)).foregroundStyle(.secondary).lineSpacing(4).textSelection(.enabled)
                    }

                    // 用户决策：连载页按钮严格单行排布，禁止折行。
                    HStack(spacing: 10) {
                        if hasPrimaryReadTarget {
                            Button {
                                if let lastId = lastReadNovelId {
                                    onContinueReading(lastId, novels.first(where: { $0.id == lastId }))
                                } else if let first = novels.first {
                                    // Primary CTA enters reading mode directly rather than forcing a second tap on Book Detail.
                                    onOpenNovel(first, true)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "book.fill").font(.system(size: 13.5, weight: .semibold))
                                    Text(novelSeriesL10n(lastReadNovelId != nil ? "novel_continue_reading" : "novel_start_reading", fallback: lastReadNovelId != nil ? "继续阅读" : "开始阅读"))
                                        .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 44)
                                .background(Color.accentColor, in: Capsule())
                                .shadow(color: Color.accentColor.opacity(0.24), radius: 7, x: 0, y: 3)
                            }
                            .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.98))
                            .disabled(resolvingContinue).opacity(resolvingContinue ? 0.72 : 1)
                        }

                        Button(action: onToggleWatchlist) {
                            HStack(spacing: 5) {
                                Image(systemName: detail.watchlistAdded ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 13.5, weight: .semibold))
                                Text(detail.watchlistAdded ? novelSeriesL10n("watchlist_added", fallback: "已追更") : novelSeriesL10n("watchlist_add", fallback: "加入追更"))
                                    .font(.system(size: 14.5, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            }
                            .foregroundStyle(detail.watchlistAdded ? Color.primary : Color.accentColor)
                            .padding(.horizontal, 18).frame(height: 44)
                            .background(detail.watchlistAdded ? Color(uiColor: .tertiarySystemFill) : Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.97))
                    }
                }
                .padding(16)
            }
            .background(Color.pixapCardBackground, in: cardShape)
            .overlay(cardShape.strokeBorder(isDark ? Color.white.opacity(0.085) : Color.black.opacity(0.06), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.04), radius: 10, x: 0, y: 3)

            // Episode list header with clean 正序 / 倒序 toggle (ZERO parentheses)
            HStack(spacing: 8) {
                Text(novelSeriesL10n("novel_series_episode_list", fallback: "章节列表"))
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(.primary)

                if reverseSyncing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(novelSeriesL10n("novel_series_syncing_latest", fallback: "正在同步最新章节…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else if !sortAscending && hasMore {
                    Button(action: onRetryReverseLoad) {
                        HStack(spacing: 4) {
                            Image(systemName: reverseDrainFailed ? "arrow.clockwise" : "arrow.down.circle")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(
                                reverseDrainFailed
                                    ? novelSeriesL10n("retry", fallback: "重试")
                                    : novelSeriesL10n("novel_series_continue_sync_latest", fallback: "继续同步最新章节")
                            )
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    PixAPHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        sortAscending.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(
                            sortAscending
                                ? novelSeriesL10n("novel_series_sort_asc", fallback: "正序")
                                : novelSeriesL10n("novel_series_sort_desc", fallback: "倒序")
                        )
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.pixapCardBackground, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06),
                            lineWidth: 0.5
                        )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            // Clean grouped episode list
            let listShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            let lastNovelId = orderedNovels.last?.id
            LazyVStack(spacing: 0) {
                ForEach(orderedNovels, id: \.id) { novel in
                    // Use pre-filter 1-based episode index so content filtering & reverse sorting never shift chapter numbers.
                    let orderNumber = episodeOrderById[novel.id] ?? 1
                    let isLastRead = (lastReadNovelId == novel.id)
                    let readMin = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)

                    // Keep row navigation and bookmark button as siblings (no nested `Button`) for clean hit-testing & VoiceOver.
                    HStack(alignment: .center, spacing: 6) {
                        Button {
                            onOpenNovel(novel, false)
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                Text(String(format: "%02d", orderNumber))
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(isLastRead ? Color.accentColor : Color(uiColor: .tertiaryLabel))
                                    .frame(minWidth: 26, alignment: .leading)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        let displayEpisodeTitle = (showTr ? translatedEpisodeTitles[novel.id] : nil) ?? novel.title
                                        Text(displayEpisodeTitle)
                                            .font(.system(size: 15, weight: isLastRead ? .semibold : .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)

                                        if isLastRead {
                                            Text(novelSeriesL10n("novel_series_last_read", fallback: "上次读到"))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Color.accentColor)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                                                .fixedSize()
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        Text(novelSeriesL10nFormat("novel_word_count_format", fallback: "%d 字", novel.textLength))
                                        Text("·")
                                        Text(novelSeriesL10nFormat("novel_read_minutes_format", fallback: "%d 分钟", readMin))
                                        if !novel.createDate.isEmpty {
                                            Text("·")
                                            Text(String(novel.createDate.prefix(10)))
                                        }
                                    }
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                }

                                Spacer(minLength: 4)
                            }
                            .padding(.vertical, 12.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            onToggleBookmark(novel, PixAPRuntime.shared.settings.defaultPrivateLike)
                        } label: {
                            Image(systemName: novel.isBookmarked ? "heart.fill" : "heart")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(novel.isBookmarked ? .pink : .secondary)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 15)
                    .padding(.trailing, 7)
                    .onAppear {
                        visibleEpisodeIds.insert(novel.id)
                        translateEpisodeTitleIfNeeded(novel)
                    }
                    .onDisappear {
                        visibleEpisodeIds.remove(novel.id)
                        if let inFlight = activeTranslationHandles.removeValue(forKey: "ep_\(novel.id)") {
                            inFlight.cancel()
                            dispatchedEpisodeIds.remove(novel.id)
                        }
                    }

                    if novel.id != lastNovelId {
                        Divider().padding(.leading, 53)
                    }
                }

                // Keep the ascending pagination sentinel INSIDE `LazyVStack` so SwiftUI only materializes it when
                // scrolled to the bottom (or immediately if an entire page was filtered out), never eagerly loading all pages.
                if sortAscending && hasMore && !loadingMore && !loadMoreFailed && !ascendingScanPaused {
                    Color.clear
                        .frame(height: 1)
                        .id("asc_tail_\(nextCursorId)")
                        .onAppear { onLoadMore(false) }
                }
            }
            .background(Color.pixapCardBackground, in: listShape)
            .overlay(
                listShape.strokeBorder(
                    isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                    lineWidth: 0.5
                )
            )

            if orderedNovels.isEmpty && hasMore && !loadingMore && !reverseSyncing && (!sortAscending || loadMoreFailed || ascendingScanPaused) {
                NovelFilteredPageContinueView(
                    errorMessage: (sortAscending ? loadMoreFailed : reverseDrainFailed) ? novelSeriesL10n("loading_failed_retry_message", fallback: "加载失败，点击重试") : nil
                ) {
                    if sortAscending { onLoadMore(true) } else { onRetryReverseLoad() }
                }
            }

            if sortAscending && hasMore && !orderedNovels.isEmpty {
                NovelPaginationFooterView(hasMore: true, isLoading: loadingMore, isRetry: loadMoreFailed) { onLoadMore(true) }
            } else if !sortAscending && hasMore && !reverseSyncing && !orderedNovels.isEmpty {
                NovelPaginationFooterView(
                    hasMore: true,
                    isLoading: false,
                    isRetry: reverseDrainFailed,
                    customContinueTitle: reverseDrainFailed ? nil : novelSeriesL10n("novel_series_continue_sync_latest", fallback: "继续同步最新章节"),
                    onContinue: onRetryReverseLoad
                )
            }
        }
        .onAppear {
            resetCoverTint()
            triggerSeriesHeaderTranslations(reset: false)
            for ep in novels where visibleEpisodeIds.contains(ep.id) && translatedEpisodeTitles[ep.id] == nil {
                translateEpisodeTitleIfNeeded(ep)
            }
        }
        .onChange(of: detail.id) { _, _ in resetCoverTint(); resetAndRetranslate() }
        .onChange(of: heroCoverSource) { _, _ in resetCoverTint() }
        .onChange(of: heroCoverMaskMode) { _, _ in resetCoverTint() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndRetranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndRetranslate() }
        .onDisappear { coverTintToken &+= 1; cancelSeriesTranslations() }
    }

    private func resetCoverTint() {
        coverTintToken &+= 1
        if heroCoverMaskMode == "replace" {
            coverTint = Color.accentColor
        } else if let key = heroCoverSource, let cached = NovelCoverColorCache.shared.cachedColor(for: key) {
            coverTint = cached
        } else {
            coverTint = Color.accentColor
        }
    }

    private func resetAndRetranslate() {
        translatedSeriesTitle = nil
        translatedSeriesCaption = nil
        translatedEpisodeTitles = [:]
        showingOriginal = false
        triggerSeriesHeaderTranslations(reset: true)
        // Re-translate only currently visible rows instead of dispatching all episodes in a 1,000-chapter series.
        for episode in novels where visibleEpisodeIds.contains(episode.id) {
            translateEpisodeTitleIfNeeded(episode)
        }
    }

    private func cancelSeriesTranslations() {
        translationRequestToken &+= 1
        for (_, h) in activeTranslationHandles { h.cancel() }
        activeTranslationHandles.removeAll()
        dispatchedSeriesTitle = false
        dispatchedSeriesCaption = false
        dispatchedEpisodeIds.removeAll()
        settledEpisodeIds.removeAll()
    }

    private func triggerSeriesHeaderTranslations(reset: Bool) {
        if reset {
            cancelSeriesTranslations()
        }
        guard TranslationService.shared.canTranslate else { return }
        let token = translationRequestToken
        let origTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = TranslationContext(artworkTitle: origTitle.isEmpty ? nil : origTitle, knownTags: [], isR18: false)

        if !dispatchedSeriesTitle, translatedSeriesTitle == nil, !origTitle.isEmpty {
            dispatchedSeriesTitle = true
            let key = "series_title"
            var completedSync = false
            let h = TranslationService.shared.translate(text: origTitle, priority: .high, context: ctx, debounceMs: 20) { result in
                completedSync = true
                guard self.translationRequestToken == token else { return }
                self.activeTranslationHandles.removeValue(forKey: key)
                if case .translated(let out, _) = result, out != origTitle { translatedSeriesTitle = out }
            }
            if !completedSync { activeTranslationHandles[key] = h }
        }
        let origCaption = NovelTextMetadataHelper.cleanSynopsis(from: detail.caption)
        if !dispatchedSeriesCaption, translatedSeriesCaption == nil, !origCaption.isEmpty {
            dispatchedSeriesCaption = true
            let key = "series_caption"
            var completedSync = false
            let h = TranslationService.shared.translate(text: origCaption, priority: .normal, context: ctx, debounceMs: 30) { result in
                completedSync = true
                guard self.translationRequestToken == token else { return }
                self.activeTranslationHandles.removeValue(forKey: key)
                if case .translated(let out, _) = result, out != origCaption { translatedSeriesCaption = out }
            }
            if !completedSync { activeTranslationHandles[key] = h }
        }
    }

    /// Lazily translates an episode title when its row enters the viewport (cancels on scroll-off; retries on prior failure).
    private func translateEpisodeTitleIfNeeded(_ episode: PixivNovel) {
        guard TranslationService.shared.canTranslate else { return }
        guard !settledEpisodeIds.contains(episode.id), !dispatchedEpisodeIds.contains(episode.id) else { return }
        let epTitle = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !epTitle.isEmpty else {
            settledEpisodeIds.insert(episode.id)
            return
        }
        dispatchedEpisodeIds.insert(episode.id)
        let token = translationRequestToken
        let origTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = TranslationContext(artworkTitle: origTitle.isEmpty ? nil : origTitle, knownTags: [], isR18: false)
        let epId = episode.id
        let key = "ep_\(epId)"
        var completedSync = false
        let h = TranslationService.shared.translate(text: epTitle, priority: .normal, context: ctx, debounceMs: 35) { result in
            completedSync = true
            guard self.translationRequestToken == token else { return }
            self.activeTranslationHandles.removeValue(forKey: key)
            switch result {
            case .translated(let out, _):
                settledEpisodeIds.insert(epId)
                if out != epTitle { translatedEpisodeTitles[epId] = out }
            case .skipped:
                settledEpisodeIds.insert(epId)
            case .fallbackOriginal:
                // Allow a controlled retry if the row scrolls back into view later.
                dispatchedEpisodeIds.remove(epId)
            }
        }
        if !completedSync { activeTranslationHandles[key] = h }
    }
}

struct NovelSeriesRootView: View {
    let seriesId: Int
    var allowAI: Bool = false
    @ObservedObject var refreshCoordinator: NovelSeriesRefreshCoordinator
    let onBack: () -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenNovel: (PixivNovel, Bool) -> Void
    let onShare: (String) -> Void
    var onScrollTopChanged: ((Bool) -> Void)? = nil

    @State private var detail: PixivNovelSeriesDetail?
    @State private var rawNovels: [PixivNovel] = []
    @State private var novels: [PixivNovel] = []
    @State private var loadedNovelIds: Set<Int> = []
    @State private var episodeOrderById: [Int: Int] = [:]
    @State private var rawLoadedCount = 0
    @State private var nextURL: String?
    @State private var loading = true
    @State private var loadingMore = false
    @State private var loadMoreFailed = false
    @State private var reverseSyncing = false
    @State private var reverseDrainFailed = false
    @State private var resolvingContinue = false
    @State private var loadError: String?
    @State private var sortAscending = true
    @State private var lastReadNovelId: Int?
    @State private var isViewVisible = true
    @State private var seriesLoadGeneration: UInt64 = 0
    /// Separate data-reset generation (only bumped on full reload, never on `onDisappear`) so in-flight optimistic
    /// bookmark/watchlist requests still roll back accurately if the user temporarily pushes into the reader.
    @State private var dataResetGeneration: UInt64 = 0
    @State private var paginationGeneration: UInt64 = 0
    @State private var consumedAscendingCursors: Set<String> = []
    @State private var inFlightAscendingCursor: String?
    @State private var consecutiveEmptyFilteredPages = 0
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var reverseDrainTask: Task<Void, Never>?
    @State private var continueReadingTask: Task<Void, Never>?
    @State private var watchlistInFlightToken: UUID?
    @State private var bookmarkInFlightTokens: [Int: UUID] = [:]
    @State private var lastAccountScope = NovelSeriesLastReadStore.currentScopeSnapshot()
    @State private var filterRevision: UInt64 = 0

    private var hasMorePages: Bool {
        guard let nextURL else { return false }
        return !nextURL.isEmpty
    }

    /// Excludes any episode already fetched from the server (`episodeOrderById`) yet filtered out by `NovelContentFilter`,
    /// or absent once all pages have loaded, while still allowing genuinely unloaded cross-page resume targets.
    private var effectiveLastReadNovelId: Int? {
        guard let id = lastReadNovelId else { return nil }
        if novels.contains(where: { $0.id == id }) {
            return id
        }
        if episodeOrderById[id] != nil {
            return nil
        }
        return hasMorePages ? id : nil
    }

    var body: some View {
        let isPad = UIDevice.current.isPadOrMac
        let _ = filterRevision
        let heroMask = novels.first.map { NovelContentFilter.coverMaskMode(for: $0, allowAI: allowAI) } ?? "show"
        return ZStack(alignment: .top) {
            Color.pixapGroupedBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let detail {
                        NovelSeriesDetailContentView(
                            detail: detail, novels: novels, heroCoverMaskMode: heroMask,
                            episodeOrderById: episodeOrderById, hasMore: hasMorePages, nextCursorId: nextURL ?? "",
                            loadingMore: loadingMore, loadMoreFailed: loadMoreFailed, ascendingScanPaused: consecutiveEmptyFilteredPages >= 8,
                            reverseSyncing: reverseSyncing, reverseDrainFailed: reverseDrainFailed, resolvingContinue: resolvingContinue,
                            lastReadNovelId: effectiveLastReadNovelId,
                            sortAscending: $sortAscending, onOpenAuthor: onOpenAuthor, onOpenNovel: onOpenNovel,
                            onContinueReading: { handleContinueReading(novelId: $0, preloaded: $1) },
                            onToggleWatchlist: { Task { await toggleWatchlist() } },
                            onToggleBookmark: { novel, isPriv in Task { await toggleBookmark(novel: novel, isPrivate: isPriv) } },
                            onLoadMore: { isManual in triggerLoadMore(isManualRetry: isManual) }, onRetryReverseLoad: { startReverseDrainIfNeeded() }
                        )
                    } else if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        NovelNativeErrorStateView(message: loadError ?? novelSeriesL10n("novel_series_load_failed", fallback: "无法加载系列详情")) {
                            Task { await loadSeries() }
                        }
                        .frame(maxWidth: .infinity, minHeight: 320).padding(.top, 36)
                    }
                }
                .padding(.horizontal, isPad ? 24 : 16).padding(.bottom, 32)
                // 用户决策：遵循亮点详情页限宽经验，iPad 横竖屏连载主体严格收窄居中至 700pt。
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .safeAreaPadding(.top, 58)
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) <= 4
            } action: { _, atTop in
                onScrollTopChanged?(atTop)
            }

            ZStack(alignment: .top) {
                NovelFloatingTopScrim(height: 64)

                HStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.backward").font(.system(size: PixAPLayoutTokens.circleGlassButtonIconPointSize, weight: .semibold)).foregroundStyle(.primary).frame(width: PixAPLayoutTokens.circleGlassButtonSizeList, height: PixAPLayoutTokens.circleGlassButtonSizeList)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)

                    Spacer()

                    Button {
                        onShare(detail?.title ?? novelSeriesL10n("novel_series_default_title", fallback: "Pixiv 小说系列"))
                    } label: {
                        Image(systemName: "square.and.arrow.up").font(.system(size: PixAPLayoutTokens.circleGlassButtonIconPointSize, weight: .semibold)).foregroundStyle(.primary).frame(width: PixAPLayoutTokens.circleGlassButtonSizeList, height: PixAPLayoutTokens.circleGlassButtonSizeList)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                }
                .padding(.horizontal, 16).padding(.top, 8)
            }
        }
        // Only perform initial load when `detail == nil`; returning from the reader preserves loaded pages & scroll position.
        .task { if detail == nil { await loadSeries() } }
        .onAppear { isViewVisible = true }
        .onChange(of: refreshCoordinator.appearTick) { _, _ in
            isViewVisible = true
            refreshLastReadNovelId()
            // Resume interrupted reverse-sort draining automatically when returning from the reader.
            if !sortAscending && hasMorePages && !loading && !reverseSyncing && detail != nil {
                startReverseDrainIfNeeded()
            }
        }
        .onChange(of: sortAscending) { _, ascending in
            cancelPaginationTasks()
            if !ascending { startReverseDrainIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapNovelBookmarkDidChange)) { note in
            guard let nid = note.userInfo?["novelId"] as? Int, let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            patchBookmarkLocally(novelId: nid, bookmarked: bookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            let live = NovelSeriesLastReadStore.currentScopeSnapshot()
            guard !live.matchesActiveSession(lastAccountScope) else { return }
            // Synchronously invalidate generations and wipe previous account's series state before starting async reload.
            lastAccountScope = live; seriesLoadGeneration &+= 1; dataResetGeneration &+= 1
            detail = nil; rawNovels = []; novels = []; loadedNovelIds = []; episodeOrderById = [:]
            rawLoadedCount = 0; lastReadNovelId = nil; nextURL = nil; loadError = nil; loadMoreFailed = false; reverseDrainFailed = false
            bookmarkInFlightTokens.removeAll(); watchlistInFlightToken = nil
            cancelPaginationTasks()
            continueReadingTask?.cancel(); continueReadingTask = nil; resolvingContinue = false
            Task { await loadSeries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            guard AppSettingsStore.changeCategory(from: note).contains(.contentFilter) else { return }
            refilterLoadedEpisodes()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in refilterLoadedEpisodes() }
        .onDisappear {
            isViewVisible = false; loading = false; seriesLoadGeneration &+= 1
            cancelPaginationTasks()
            continueReadingTask?.cancel(); continueReadingTask = nil; resolvingContinue = false
        }
    }

    private func patchBookmarkLocally(novelId: Int, bookmarked: Bool) {
        if let idx = rawNovels.firstIndex(where: { $0.id == novelId }), rawNovels[idx].isBookmarked != bookmarked {
            rawNovels[idx].isBookmarked = bookmarked
            rawNovels[idx].totalBookmarks = max(0, rawNovels[idx].totalBookmarks + (bookmarked ? 1 : -1))
        }
        if let idx = novels.firstIndex(where: { $0.id == novelId }), novels[idx].isBookmarked != bookmarked {
            novels[idx].isBookmarked = bookmarked
            novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (bookmarked ? 1 : -1))
        }
    }

    private func refilterLoadedEpisodes() {
        novels = NovelContentFilter.filterNovels(rawNovels, allowAI: allowAI)
        loadedNovelIds = Set(novels.map(\.id))
        filterRevision &+= 1
        refreshLastReadNovelId()
    }

    private func cancelPaginationTasks() {
        paginationGeneration &+= 1
        loadMoreTask?.cancel(); loadMoreTask = nil; inFlightAscendingCursor = nil; loadingMore = false
        reverseDrainTask?.cancel(); reverseDrainTask = nil; reverseSyncing = false
    }

    @discardableResult
    private func recordRawOrdersAndAppend(_ incoming: [PixivNovel], replace: Bool, commitDisplay: Bool = true) -> Int {
        if replace {
            rawNovels = []; episodeOrderById.removeAll(); loadedNovelIds.removeAll(); rawLoadedCount = 0
        }
        var newlyAddedRaw: [PixivNovel] = []
        for item in incoming where episodeOrderById[item.id] == nil {
            rawLoadedCount += 1
            episodeOrderById[item.id] = rawLoadedCount
            rawNovels.append(item)
            newlyAddedRaw.append(item)
        }
        guard commitDisplay else { return newlyAddedRaw.count }
        let filtered = NovelContentFilter.filterNovels(replace ? rawNovels : newlyAddedRaw, allowAI: allowAI)
        if replace {
            novels = filtered; loadedNovelIds = Set(filtered.map(\.id))
            return filtered.count
        }
        let newlyAdded = filtered.filter { loadedNovelIds.insert($0.id).inserted }
        novels.append(contentsOf: newlyAdded)
        return newlyAdded.count
    }

    /// Re-verifies unloaded cross-page resume targets against account scope, series membership, and `NovelContentFilter`
    /// before entering reading mode directly so moved, hidden, or cross-account episodes can never be opened.
    private func handleContinueReading(novelId: Int, preloaded: PixivNovel?) {
        if let preloaded {
            guard NovelContentFilter.shouldDisplay(preloaded, allowAI: allowAI) else {
                lastReadNovelId = nil
                NativeHUD.showInfo(novelSeriesL10n("novel_content_filtered", fallback: "该章节已被当前内容过滤规则隐藏"))
                return
            }
            onOpenNovel(preloaded, true)
            return
        }
        guard !resolvingContinue else { return }
        resolvingContinue = true
        let expectedGen = seriesLoadGeneration
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        continueReadingTask?.cancel()
        continueReadingTask = Task {
            defer {
                if self.seriesLoadGeneration == expectedGen {
                    self.resolvingContinue = false
                    self.continueReadingTask = nil
                }
            }
            do {
                let fetched = try await PixAPRuntime.shared.api.getNovelDetail(id: novelId)
                guard !Task.isCancelled,
                      self.seriesLoadGeneration == expectedGen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                guard fetched.series.id == self.seriesId else {
                    NovelSeriesLastReadStore.removeSeries(seriesId: self.seriesId, scope: expectedScope, expectedNovelId: novelId)
                    if self.lastReadNovelId == novelId { self.lastReadNovelId = nil }
                    return
                }
                guard NovelContentFilter.shouldDisplay(fetched, allowAI: self.allowAI) else {
                    self.lastReadNovelId = nil
                    NativeHUD.showInfo(novelSeriesL10n("novel_content_filtered", fallback: "该章节已被当前内容过滤规则隐藏"))
                    return
                }
                self.onOpenNovel(fetched, true)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.seriesLoadGeneration == expectedGen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    // History biometric lock protects the full history list screen; in-series "继续阅读" intentionally follows
    // standard reader UX (consistent with restoring reading progress when opening an individual novel).
    private func refreshLastReadNovelId() {
        let scope = NovelSeriesLastReadStore.currentScopeSnapshot()
        lastReadNovelId = NovelSeriesLastReadStore.lastReadEntry(forSeriesId: seriesId, scope: scope)?.novelId
    }

    private func loadSeries() async {
        seriesLoadGeneration &+= 1; dataResetGeneration &+= 1
        let expectedGen = seriesLoadGeneration
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        cancelPaginationTasks()
        continueReadingTask?.cancel(); continueReadingTask = nil; resolvingContinue = false
        loadMoreFailed = false; reverseDrainFailed = false; consumedAscendingCursors.removeAll(); consecutiveEmptyFilteredPages = 0
        loadError = nil; loading = true
        defer { if self.seriesLoadGeneration == expectedGen { self.loading = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId)
            guard !Task.isCancelled, seriesLoadGeneration == expectedGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            detail = resp.novelSeriesDetail
            recordRawOrdersAndAppend(NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer), replace: true)
            nextURL = resp.nextUrl
            loadError = nil
            // Clear `loading` before triggering reverse drain so `startReverseDrainIfNeeded()`'s `!loading` guard passes.
            loading = false
            refreshLastReadNovelId()
            if !sortAscending { startReverseDrainIfNeeded() }
        } catch is CancellationError {
            return
        } catch {
            guard seriesLoadGeneration == expectedGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            loadError = error.localizedDescription
        }
    }

    private func triggerLoadMore(isManualRetry: Bool = false) {
        guard sortAscending, hasMorePages, !loading, !loadingMore, !reverseSyncing else { return }
        loadMoreFailed = false
        if isManualRetry { consecutiveEmptyFilteredPages = 0 }
        paginationGeneration &+= 1
        let expectedGen = seriesLoadGeneration, expectedPageGen = paginationGeneration
        loadMoreTask?.cancel()
        loadMoreTask = Task { await loadMoreSeries(generation: expectedGen, paginationGen: expectedPageGen) }
    }

    private func loadMoreSeries(generation expectedGen: UInt64, paginationGen expectedPageGen: UInt64) async {
        guard let next = nextURL, !next.isEmpty, !loading, !loadingMore, inFlightAscendingCursor != next,
              seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen else { return }
        guard !consumedAscendingCursors.contains(next) else { nextURL = nil; return }
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        inFlightAscendingCursor = next
        loadingMore = true
        defer {
            if self.seriesLoadGeneration == expectedGen && self.paginationGeneration == expectedPageGen {
                self.loadingMore = false
                if self.inFlightAscendingCursor == next { self.inFlightAscendingCursor = nil }
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId, nextURL: next)
            guard !Task.isCancelled, seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            // Mark cursor consumed only after the page actually commits so cancellations never truncate the series.
            consumedAscendingCursors.insert(next)
            let added = recordRawOrdersAndAppend(NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer), replace: false)
            nextURL = resp.nextUrl
            if added == 0 {
                // Pause auto-advancing once `consecutiveEmptyFilteredPages >= 8` without marking `loadMoreFailed`,
                // so the UI accurately displays "继续加载" rather than a false error retry state.
                consecutiveEmptyFilteredPages += 1
            } else {
                consecutiveEmptyFilteredPages = 0
                loadMoreFailed = false
            }
        } catch is CancellationError {
            return
        } catch {
            guard seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            loadMoreFailed = true
            NativeHUD.showError(error.localizedDescription)
        }
    }

    /// Pixiv's `/v2/novel/series` API only exposes ascending `last_order` pagination (no server-side reverse sort).
    /// When the user switches to descending order, drain remaining pages sequentially with cancellation & generation
    /// guards so long series (>30 episodes) display true latest-first order without prepending above the viewport.
    private func startReverseDrainIfNeeded() {
        guard !sortAscending, hasMorePages, !loading, !reverseSyncing else { return }
        loadMoreTask?.cancel(); loadMoreTask = nil; inFlightAscendingCursor = nil; loadingMore = false
        reverseDrainTask?.cancel()
        paginationGeneration &+= 1
        let expectedGen = seriesLoadGeneration, expectedPageGen = paginationGeneration
        reverseDrainTask = Task { await drainRemainingPagesForReverseSort(generation: expectedGen, paginationGen: expectedPageGen) }
    }

    private func drainRemainingPagesForReverseSort(generation expectedGen: UInt64, paginationGen expectedPageGen: UInt64) async {
        guard !reverseSyncing, seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen else { return }
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        reverseSyncing = true; reverseDrainFailed = false
        var pagesFetched = 0, hasUnflushedRaw = false
        defer {
            if hasUnflushedRaw, lastAccountScope.matchesActiveSession(expectedScope) {
                refilterLoadedEpisodes()
            }
            if self.seriesLoadGeneration == expectedGen && self.paginationGeneration == expectedPageGen {
                self.reverseSyncing = false
            }
        }
        // Pixiv `/v2/novel/series` provides no server-side reverse sort; commit raw orders atomically with cursor on every page
        // while batching SwiftUI display array regeneration every 4 pages across 40 pages (1,200 episodes) + guaranteed `defer` flush.
        let maxPages = 40

        while !Task.isCancelled, seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen,
              !sortAscending, pagesFetched < maxPages, let next = nextURL, !next.isEmpty {
            guard !consumedAscendingCursors.contains(next) else { nextURL = nil; break }
            let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId, nextURL: next)
                guard !Task.isCancelled, seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen,
                      !sortAscending, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                consumedAscendingCursors.insert(next)
                recordRawOrdersAndAppend(NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer), replace: false, commitDisplay: false)
                hasUnflushedRaw = true
                nextURL = resp.nextUrl
                pagesFetched += 1
                if pagesFetched % 4 == 0 || nextURL?.isEmpty != false {
                    refilterLoadedEpisodes()
                    hasUnflushedRaw = false
                }
            } catch is CancellationError {
                return
            } catch {
                guard seriesLoadGeneration == expectedGen, paginationGeneration == expectedPageGen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                reverseDrainFailed = true
                NativeHUD.showError(error.localizedDescription)
                break
            }
        }
    }

    private func toggleWatchlist() async {
        guard watchlistInFlightToken == nil, var current = detail else { return }
        let reqToken = UUID()
        watchlistInFlightToken = reqToken
        defer { if watchlistInFlightToken == reqToken { watchlistInFlightToken = nil } }
        let expectedDataGen = dataResetGeneration, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let next = !current.watchlistAdded
        current.watchlistAdded = next; detail = current
        do {
            try await PixAPRuntime.shared.api.toggleWatchlistNovel(seriesId: seriesId, add: next, expectedScope: expectedScope)
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NotificationCenter.default.post(name: .pixapNovelWatchlistDidChange, object: nil, userInfo: ["seriesId": seriesId, "added": next])
            guard dataResetGeneration == expectedDataGen, isViewVisible else { return }
            NativeHUD.showSuccess(next ? novelSeriesL10n("novel_watchlist_added_toast", fallback: "已加入追更列表") : novelSeriesL10n("novel_watchlist_removed_toast", fallback: "已移出追更列表"))
        } catch {
            // Roll back optimistic state only when the session still belongs to `expectedScope` and `expectedDataGen`.
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope),
                  dataResetGeneration == expectedDataGen else { return }
            if var latest = detail, latest.watchlistAdded == next { latest.watchlistAdded = !next; detail = latest }
            if !(error is CancellationError), isViewVisible { NativeHUD.showError(error.localizedDescription) }
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        guard bookmarkInFlightTokens[novel.id] == nil else { return }
        let reqToken = UUID()
        bookmarkInFlightTokens[novel.id] = reqToken
        defer { if bookmarkInFlightTokens[novel.id] == reqToken { bookmarkInFlightTokens.removeValue(forKey: novel.id) } }
        let expectedDataGen = dataResetGeneration, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let next = !novel.isBookmarked
        patchBookmarkLocally(novelId: novel.id, bookmarked: next)
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id, bookmarked: next, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope
            )
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            if next { NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(novelId: novel.id, tags: novel.tags, isBookmarked: true, expectedScope: expectedScope) } else { NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(novelId: novel.id, expectedScope: expectedScope) }
            NovelBookmarkSyncRegistry.postChange(novelId: novel.id, bookmarked: next, isPrivate: isPrivate)
            guard dataResetGeneration == expectedDataGen, isViewVisible else { return }
            NativeHUD.showSuccess(next ? (isPrivate ? novelSeriesL10n("novel_bookmarked_private", fallback: "已悄悄收藏") : novelSeriesL10n("novel_bookmarked_public", fallback: "已收藏小说")) : novelSeriesL10n("bookmark_removed", fallback: "已取消收藏"))
        } catch {
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope),
                  dataResetGeneration == expectedDataGen else { return }
            patchBookmarkLocally(novelId: novel.id, bookmarked: !next)
            if !(error is CancellationError), isViewVisible { NativeHUD.showError(error.localizedDescription) }
        }
    }
}

/// SwiftUI bridge around the shared Liquid Glass `NativeErrorStateView` for novel views.
struct NovelNativeErrorStateView: UIViewRepresentable {
    let message: String?
    let onRetry: () -> Void

    func makeUIView(context: Context) -> NativeErrorStateView {
        let view = NativeErrorStateView()
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.show(message: message, onRetry: onRetry)
        return view
    }

    func updateUIView(_ uiView: NativeErrorStateView, context: Context) {
        uiView.show(message: message, onRetry: onRetry)
    }
}
