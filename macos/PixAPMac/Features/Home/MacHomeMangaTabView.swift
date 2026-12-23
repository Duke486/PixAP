import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Home → Manga (`漫画`) tab featuring an optional Infuse-style
/// Continue Reading shelf (with canonical remote cover self-healing and `0.38s` delayed
/// animated reorder on return), Recommended / Latest toggle, and `MacWaterfallCollectionView`.
// 用户决策：漫画继续阅读仅存规范远端封面（旧损坏路径自动自愈），返回先保持原位，约 0.38s 后再以流畅动画更新顺序。
struct MacHomeMangaTabView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var mode: MacHomeFeedMode = .recommended
    @State private var continueEntries: [MangaContinueReadingStore.Entry] = []
    @State private var hasLoadedContinue = false
    @State private var hasPendingContinueReorder = false
    @State private var reorderTask: Task<Void, Never>?
    @State private var coverRepairTask: Task<Void, Never>?
    @State private var repairedIds: Set<Int> = []

    @State private var illusts: [PixivIllust] = []
    @State private var nextURLByMode: [MacHomeFeedMode: String?] = [:]
    @State private var cachedByMode: [MacHomeFeedMode: [PixivIllust]] = [:]
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        Group {
            if illusts.isEmpty {
                VStack(spacing: 0) {
                    mangaHeaderView
                    MacHomeStatusCanvas(
                        isLoading: isLoading,
                        errorMessage: errorMessage,
                        language: lang,
                        onRetry: { loadFeed(reset: true) }
                    )
                }
            } else {
                MacWaterfallCollectionView(
                    illusts: illusts,
                    rankOffset: nil,
                    isLoadingMore: isLoadingMore,
                    allowAI: false,
                    headerView: AnyView(mangaHeaderView),
                    onReachEnd: { loadFeed(reset: false) },
                    onAction: handleArtworkAction
                )
            }
        }
        .onAppear {
            if !hasLoadedContinue {
                reloadContinueReading(preserveOrder: false, animated: false)
            } else if hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
            if illusts.isEmpty && !isLoading { loadFeed(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
            reorderTask?.cancel()
            coverRepairTask?.cancel()
        }
        .onChange(of: appState.navigationPath.count) { oldCount, newCount in
            if oldCount > 0 && newCount == 0 && hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            cachedByMode.removeAll()
            reloadContinueReading(preserveOrder: false, animated: false)
            loadFeed(reset: true)
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            reloadContinueReading(preserveOrder: true, animated: false)
            refilterCachedIllusts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            cachedByMode.removeAll()
            nextURLByMode.removeAll()
            hasLoadedContinue = false
            repairedIds.removeAll()
            reloadContinueReading(preserveOrder: false, animated: false)
            loadFeed(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            reloadContinueReading(preserveOrder: true, animated: false)
            refilterCachedIllusts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapHistoryDidClear)) { _ in
            hasLoadedContinue = false
            hasPendingContinueReorder = false
            reloadContinueReading(preserveOrder: false, animated: false)
        }
    }

    private var mangaHeaderView: some View {
        VStack(alignment: .leading, spacing: MacLayoutTokens.homeHeaderBlockSpacing) {
            if appState.runtime.settings.mangaContinueReadingEnabled && !continueEntries.isEmpty {
                continueReadingShelf
            }

            HStack {
                MacHomeModeToggleBar(
                    mode: $mode,
                    recommendedTitle: PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                    newestTitle: PixAPL10n.text("manga_tab_newest", language: lang, fallback: "最新")
                ) { next in
                    switchMode(to: next)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacLayoutTokens.pageSideInset)
        }
        .padding(.top, MacLayoutTokens.homeHeaderTopPadding)
        .padding(.bottom, MacLayoutTokens.homeHeaderBottomPadding)
    }

    private var continueReadingShelf: some View {
        VStack(alignment: .leading, spacing: MacLayoutTokens.shelfTitleToCardsSpacing) {
            Text(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"))
                .font(.headline)
                .padding(.horizontal, MacLayoutTokens.pageSideInset)

            MacHorizontalScrollView(stepWidth: 360, showsIndicators: false) {
                LazyHStack(spacing: MacLayoutTokens.shelfTileSpacing) {
                    ForEach(continueEntries) { entry in
                        continueMangaCard(entry)
                    }
                }
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
            }
        }
    }

    private func continueMangaCard(_ entry: MangaContinueReadingStore.Entry) -> some View {
        let decision = appState.runtime.settings.evaluateContentFilter(
            isR18: entry.isNsfw,
            isR18G: entry.isR18G,
            isSpoiler: entry.isSpoiler,
            isAI: entry.isAI,
            allowAI: false
        )
        let coverDecision: ContentFilterDecision = decision == .hide ? .replace : decision

        return Button {
            hasPendingContinueReorder = true
            appState.openIllust(id: entry.illustId, title: entry.title, initialPageIndex: entry.pageIndex)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if coverDecision == .replace {
                            Color.clear
                        } else {
                            MacAsyncImageView(urlString: entry.coverURL ?? "", maxPixelSize: 480, contentMode: .fill)
                        }
                    }
                    .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 196)
                    .clipped()
                    .macContentFilterOverlay(decision: coverDecision, seed: entry.illustId)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.68)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("P\(entry.pageIndex + 1) / \(entry.pageCount)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())

                        ProgressView(value: entry.progress)
                            .tint(Color.accentColor)
                            .scaleEffect(x: 1, y: 0.75, anchor: .center)
                    }
                    .padding(8)
                }
                .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 196)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                )

                MacTranslatedText(entry.seriesTitle ?? entry.title, priority: .normal, debounceMs: 30)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 16, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                let scope = appState.runtime.auth.activeScopeSnapshot
                appState.runtime.mangaContinueReadingStore.remove(illustId: entry.illustId, for: scope)
                withAnimation(.easeInOut(duration: 0.22)) {
                    continueEntries.removeAll { $0.illustId == entry.illustId }
                }
            } label: {
                Label(PixAPL10n.text("remove_from_continue_reading", language: lang, fallback: "移出继续阅读"), systemImage: "trash")
            }
        }
    }

    private func scheduleDelayedContinueReorder() {
        reorderTask?.cancel()
        reorderTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            hasPendingContinueReorder = false
            reloadContinueReading(preserveOrder: false, animated: true)
        }
    }

    private func reloadContinueReading(preserveOrder: Bool, animated: Bool) {
        let rt = appState.runtime
        let scope = rt.auth.activeScopeSnapshot
        let mute = rt.muteStore.snapshot()
        let raw = rt.mangaContinueReadingStore.recentEntries(for: scope, limit: 12)
            .filter(\.hasContentMetadata)

        let brokenIds = raw.compactMap { entry -> Int? in
            guard let url = entry.coverURL, !url.isEmpty, !url.hasPrefix("/") else { return entry.illustId }
            return nil
        }
        var repairedMap: [Int: String] = [:]
        if !brokenIds.isEmpty {
            let brokenSet = Set(brokenIds)
            if let rows = try? rt.historyStore.all() {
                for row in rows where brokenSet.contains(row.illustId) {
                    let pic = row.pictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pic.isEmpty && !pic.hasPrefix("/") {
                        repairedMap[row.illustId] = pic
                        rt.mangaContinueReadingStore.updateCoverURL(pic, forIllustId: row.illustId, liveScope: scope)
                    }
                }
            }
            let stillMissing = brokenIds.filter { repairedMap[$0] == nil && !repairedIds.contains($0) }
            if !stillMissing.isEmpty {
                repairMissingCovers(stillMissing, scope: scope)
            }
        }

        let filtered: [MangaContinueReadingStore.Entry] = raw.compactMap { entry in
            let decision = rt.settings.evaluateContentFilter(
                isR18: entry.isNsfw,
                isR18G: entry.isR18G,
                isSpoiler: entry.isSpoiler,
                isAI: entry.isAI,
                allowAI: false
            )
            guard decision != .hide else { return nil }
            let muted = mute.isMuted(
                illustId: entry.illustId,
                userId: entry.authorId,
                tags: entry.tags.map { ($0, nil) },
                isAI: entry.isAI,
                banAIEnabled: rt.settings.banAIIllust
            )
            guard !muted else { return nil }
            guard let fixedURL = repairedMap[entry.illustId] else { return entry }
            return MangaContinueReadingStore.Entry(
                illustId: entry.illustId, seriesId: entry.seriesId, seriesTitle: entry.seriesTitle,
                title: entry.title, authorId: entry.authorId, authorName: entry.authorName,
                coverURL: fixedURL, pageIndex: entry.pageIndex, pageCount: entry.pageCount,
                isNsfw: entry.isNsfw, isR18G: entry.isR18G, isSpoiler: entry.isSpoiler,
                isAI: entry.isAI, tags: entry.tags, hasContentMetadata: entry.hasContentMetadata,
                updatedAtMs: entry.updatedAtMs
            )
        }

        let resolved: [MangaContinueReadingStore.Entry]
        if preserveOrder && hasLoadedContinue {
            let byId = Dictionary(uniqueKeysWithValues: filtered.map { ($0.illustId, $0) })
            resolved = continueEntries.compactMap { byId[$0.illustId] }
        } else {
            hasLoadedContinue = true
            resolved = filtered
        }

        if resolved != continueEntries {
            if animated {
                withAnimation(.spring(duration: 0.44, bounce: 0.14)) { continueEntries = resolved }
            } else {
                continueEntries = resolved
            }
        }
    }

    private func repairMissingCovers(_ ids: [Int], scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        for id in ids { repairedIds.insert(id) }
        coverRepairTask?.cancel()
        let rt = appState.runtime
        coverRepairTask = Task { @MainActor in
            var anyRepaired = false
            for id in ids.prefix(8) {
                guard !Task.isCancelled else { return }
                if let ill = try? await rt.api.getIllustDetail(id: id, preferCache: true, expectedScope: scope) {
                    let remote = ill.cardPreviewURL(feedPreviewQuality: rt.settings.feedPreviewQuality)
                    if !remote.isEmpty && !remote.hasPrefix("/") {
                        rt.mangaContinueReadingStore.updateCoverURL(remote, forIllustId: id, liveScope: scope)
                        anyRepaired = true
                    }
                }
            }
            if anyRepaired, !Task.isCancelled, rt.auth.activeScopeSnapshot.matchesActiveSession(scope) {
                reloadContinueReading(preserveOrder: true, animated: false)
            }
        }
    }

    private func switchMode(to next: MacHomeFeedMode) {
        fetchTask?.cancel()
        if let cached = cachedByMode[next], !cached.isEmpty {
            illusts = cached
            isLoading = false
            isLoadingMore = false
            errorMessage = nil
            return
        }
        illusts = []
        loadFeed(reset: true)
    }

    private func loadFeed(reset: Bool) {
        let activeMode = mode
        if reset {
            fetchTask?.cancel()
            fetchGeneration &+= 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURLByMode[activeMode] ?? nil, !cursor.isEmpty else {
                return
            }
            isLoadingMore = true
        }

        let gen = fetchGeneration
        let cursor = reset ? nil : (nextURLByMode[activeMode] ?? nil)
        let runtime = appState.runtime

        fetchTask = Task { @MainActor in
            do {
                let resp: PixivIllustsResponse = activeMode == .recommended
                    ? try await runtime.api.getMangaRecommend(nextURL: cursor)
                    : try await runtime.api.getNewIllusts(contentType: "manga", nextURL: cursor)
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                let visible = await runtime.filterMuted(resp.illusts, allowAI: false)
                guard !Task.isCancelled, gen == fetchGeneration else { return }

                isLoading = false
                isLoadingMore = false
                nextURLByMode[activeMode] = resp.nextUrl
                if reset {
                    illusts = visible
                } else {
                    let seen = Set(illusts.map(\.id))
                    illusts.append(contentsOf: visible.filter { !seen.contains($0.id) })
                }
                cachedByMode[activeMode] = illusts
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                if illusts.isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func refilterCachedIllusts() {
        let runtime = appState.runtime
        Task { @MainActor in
            let filtered = await runtime.filterMuted(illusts, allowAI: false)
            if filtered != illusts {
                illusts = filtered
                cachedByMode[mode] = filtered
            }
        }
    }

    private func handleArtworkAction(_ action: MacArtworkCardAction) {
        appState.handleArtworkAction(
            action,
            onBookmarkChanged: { illustId, bookmarked in
                for idx in illusts.indices where illusts[idx].id == illustId {
                    illusts[idx].isBookmarked = bookmarked
                }
                cachedByMode[mode] = illusts
            },
            onMuted: { mutedId in
                illusts.removeAll { $0.id == mutedId || $0.user.id == mutedId }
                cachedByMode[mode] = illusts
            }
        )
    }
}
