import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Home → Novel (`小说`) tab featuring a desktop horizontal Continue Reading
/// shelf (`novelHistoryStore` / `NovelSeriesResumeStore`), Recommended / Latest toggle,
/// and scrollable equal-height `MacNovelCardGridView`.
// 用户决策：3.0 首页「小说」Tab 顶部内置继续阅读横滑栏（宽卡含封面、标题、作者、进度与继续阅读按钮），下接推荐/最新切换与等高小说网格。
struct MacHomeNovelTabView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct ContinueNovelCard: Identifiable, Equatable {
        let id: Int
        let title: String
        let authorName: String
        let coverURL: String
        let progress: Double?
        var progressLabel: String? {
            progress.map { "\(max(1, min(100, Int(round($0 * 100)))))%" }
        }
    }

    @State private var mode: MacHomeFeedMode = .recommended
    @State private var continueCards: [ContinueNovelCard] = []
    @State private var hasLoadedContinue = false
    @State private var hasPendingContinueReorder = false
    @State private var reorderTask: Task<Void, Never>?

    @State private var novels: [PixivNovel] = []
    @State private var nextURLByMode: [MacHomeFeedMode: String?] = [:]
    @State private var cachedByMode: [MacHomeFeedMode: [PixivNovel]] = [:]
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?
    @State private var hoveredContinueId: Int?
    @State private var needsRefreshOnBecomeActive = false

    private var isVisiblyActive: Bool {
        appState.isSectionVisiblyActive(.home) && appState.homeTab == .novel
    }

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        Group {
            if novels.isEmpty {
                VStack(spacing: 0) {
                    novelHeaderView
                    MacStatusPlaceholderView(
                        state: isLoading
                            ? .loading(message: macL10n("loading", language: lang, fallback: "加载中…"))
                            : (errorMessage.map { .error(message: $0, onRetry: { loadNovels(reset: true) }, prominent: true) }
                                ?? .empty(symbol: nil, message: macL10n("empty_state_generic", language: lang, fallback: "这里什么也没有喵"), onRefresh: { loadNovels(reset: true) })),
                        language: lang
                    )
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        novelHeaderView
                        MacNovelCardGridView(
                            novels: novels,
                            rankOffset: nil,
                            isLoadingMore: isLoadingMore,
                            onReachEnd: { loadNovels(reset: false) },
                            onAction: handleNovelAction
                        )
                        .padding(.horizontal, MacLayoutTokens.pageSideInset)
                        .padding(.top, MacLayoutTokens.gridTopInset)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .onAppear {
            if !hasLoadedContinue {
                reloadContinueReading(preserveOrder: false, animated: false)
            } else if hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
            if novels.isEmpty && !isLoading { loadNovels(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
            reorderTask?.cancel()
        }
        .onChange(of: appState.navigationPath.count) { oldCount, newCount in
            if oldCount > 0 && newCount == 0 && hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                reloadContinueReading(preserveOrder: false, animated: false)
                loadNovels(reset: true)
            } else {
                needsRefreshOnBecomeActive = true
            }
        }
        .onChange(of: appState.selectedSection) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                reloadContinueReading(preserveOrder: false, animated: false)
                loadNovels(reset: true)
            }
        }
        .onChange(of: appState.homeTab) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                reloadContinueReading(preserveOrder: false, animated: false)
                loadNovels(reset: true)
            }
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            cachedByMode.removeAll()
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: false, runtime: appState.runtime)
            if !novels.isEmpty { cachedByMode[mode] = novels }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            cachedByMode.removeAll()
            nextURLByMode.removeAll()
            hasLoadedContinue = false
            reloadContinueReading(preserveOrder: false, animated: false)
            loadNovels(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapHistoryDidClear)) { _ in
            hasLoadedContinue = false
            hasPendingContinueReorder = false
            reloadContinueReading(preserveOrder: false, animated: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            cachedByMode.removeAll()
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: false, runtime: appState.runtime)
            if !novels.isEmpty { cachedByMode[mode] = novels }
        }
    }

    private var novelHeaderView: some View {
        VStack(alignment: .leading, spacing: MacLayoutTokens.homeHeaderBlockSpacing) {
            if !continueCards.isEmpty {
                VStack(alignment: .leading, spacing: MacLayoutTokens.shelfTitleToCardsSpacing) {
                    Text(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"))
                        .font(.headline)
                        .padding(.horizontal, MacLayoutTokens.pageSideInset)

                    MacHorizontalScrollView(stepWidth: 360, showsIndicators: false) {
                        LazyHStack(spacing: MacLayoutTokens.shelfTileSpacing) {
                            ForEach(continueCards) { card in
                                continueNovelCardView(card)
                            }
                        }
                        .padding(.horizontal, MacLayoutTokens.pageSideInset)
                    }
                }
            }

            HStack {
                MacGlassSegmentedCapsule(
                    options: MacHomeFeedMode.allCases,
                    selection: $mode,
                    spacing: MacLayoutTokens.segmentItemSpacing,
                    font: .system(size: MacLayoutTokens.segmentFontSize),
                    horizontalPadding: MacLayoutTokens.segmentItemHorizontalPadding,
                    verticalPadding: MacLayoutTokens.segmentItemVerticalPadding,
                    animation: .spring(duration: 0.24, bounce: 0.12),
                    title: {
                        $0 == .recommended
                            ? macL10n("recommend", language: lang, fallback: "推荐")
                            : macL10n("home_novel_tab_newest", language: lang, fallback: "最新")
                    },
                    onSelect: { switchMode(to: $0) }
                )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacLayoutTokens.pageSideInset)
        }
        .padding(.top, MacLayoutTokens.homeHeaderTopPadding)
        .padding(.bottom, MacLayoutTokens.homeHeaderBottomPadding)
    }

    private func continueNovelCardView(_ card: ContinueNovelCard) -> some View {
        let isHovered = hoveredContinueId == card.id
        return HStack(spacing: 12) {
            MacAsyncImageView(urlString: card.coverURL, maxPixelSize: 480, contentMode: .fill)
                .frame(width: 148, height: 198)
                .clipShape(RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                MacTranslatedText(card.title, priority: .normal, debounceMs: 30)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text(card.authorName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                HStack(spacing: 8) {
                    if let progress = card.progress {
                        ProgressView(value: progress)
                            .tint(Color.accentColor)
                            .frame(maxWidth: 92)
                        if let label = card.progressLabel {
                            Text(label)
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 4)

                    Button {
                        hasPendingContinueReorder = true
                        appState.openNovel(
                            id: card.id,
                            title: card.title,
                            forceNewWindow: NSEvent.modifierFlags.contains(.command)
                        )
                    } label: {
                        Text(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(Color.accentColor).interactive(), in: .capsule)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: MacLayoutTokens.continueReadingNovelCardWidth, height: MacLayoutTokens.continueReadingCardHeight)
        .background(
            colorScheme == .dark ? Color.white.opacity(isHovered ? 0.09 : 0.06) : Color.primary.opacity(isHovered ? 0.065 : 0.04),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                    lineWidth: isHovered ? 1.1 : 0.75
                )
        )
        .offset(y: isHovered ? -2 : 0)
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in
            if hovering { hoveredContinueId = card.id }
            else if hoveredContinueId == card.id { hoveredContinueId = nil }
        }
        .onTapGesture {
            hasPendingContinueReorder = true
            appState.openNovel(
                id: card.id,
                title: card.title,
                forceNewWindow: NSEvent.modifierFlags.contains(.command)
            )
        }
        .contextMenu {
            Button {
                hasPendingContinueReorder = true
                appState.openNovel(id: card.id, title: card.title, forceNewWindow: false)
            } label: {
                Label(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"), systemImage: "book")
            }
            Button {
                hasPendingContinueReorder = true
                appState.openNovel(id: card.id, title: card.title, forceNewWindow: true)
            } label: {
                Label(PixAPL10n.text("mac_open_in_new_window", language: lang, fallback: "在新窗口中打开"), systemImage: "macwindow.badge.plus")
            }
            Button {
                let link = "https://www.pixiv.net/novel/show.php?id=\(card.id)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                appState.showToast(PixAPL10n.text("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(PixAPL10n.text("copy_link", language: lang, fallback: "复制作品链接"), systemImage: "link")
            }
            Divider()
            Button(role: .destructive) {
                removeNovelFromContinueReading(card.id)
            } label: {
                Label(
                    PixAPL10n.text("remove_from_continue_reading", language: lang, fallback: "从继续阅读中移除"),
                    systemImage: "trash"
                )
            }
        }
    }

    private func removeNovelFromContinueReading(_ novelId: Int) {
        let rt = appState.runtime
        try? rt.novelHistoryStore.delete(novelId: novelId)
        try? rt.novelViewerStore.delete(novelId: novelId)
        MacNovelProgressHelper.removeProgress(novelId: novelId, runtime: rt)
        withAnimation(.easeInOut(duration: 0.22)) {
            continueCards.removeAll { $0.id == novelId }
        }
    }

    private func reloadContinueReading(preserveOrder: Bool, animated: Bool) {
        let rt = appState.runtime
        let recent = Array(((try? rt.novelHistoryStore.all()) ?? []).prefix(10))

        let fresh: [ContinueNovelCard] = recent.map { item in
            let savedRatio = MacNovelProgressHelper.loadProgressRatio(novelId: item.novelId, runtime: rt)
                ?? (MacNovelProgressHelper.loadSavedBlockOffset(novelId: item.novelId, runtime: rt) != nil ? 0.05 : nil)
            return ContinueNovelCard(
                id: item.novelId,
                title: item.title,
                authorName: item.userName,
                coverURL: item.pictureUrl,
                progress: savedRatio
            )
        }

        let resolved: [ContinueNovelCard]
        if preserveOrder && hasLoadedContinue {
            let byId = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0) })
            resolved = continueCards.compactMap { byId[$0.id] }
        } else {
            hasLoadedContinue = true
            resolved = fresh
        }

        if resolved != continueCards {
            if animated {
                withAnimation(.spring(duration: 0.44, bounce: 0.14)) { continueCards = resolved }
            } else {
                continueCards = resolved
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

    private func switchMode(to next: MacHomeFeedMode) {
        fetchTask?.cancel()
        if let cached = cachedByMode[next], !cached.isEmpty {
            novels = cached
            isLoading = false
            isLoadingMore = false
            errorMessage = nil
            return
        }
        novels = []
        loadNovels(reset: true)
    }

    private func loadNovels(reset: Bool) {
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
                let resp: PixivNovelListResponse = activeMode == .recommended
                    ? try await runtime.api.getNovelRecommended(nextURL: cursor)
                    : try await runtime.api.getNewNovels(nextURL: cursor)
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                let visible = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: false, runtime: runtime)

                isLoading = false
                isLoadingMore = false
                nextURLByMode[activeMode] = resp.nextUrl
                if reset {
                    novels = visible
                } else {
                    let seen = Set(novels.map(\.id))
                    novels.append(contentsOf: visible.filter { !seen.contains($0.id) })
                }
                cachedByMode[activeMode] = novels
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                if novels.isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func handleNovelAction(_ action: MacNovelCardAction) {
        appState.handleNovelAction(action) { novelId, bookmarked in
            for idx in novels.indices where novels[idx].id == novelId {
                novels[idx].isBookmarked = bookmarked
            }
            cachedByMode[mode] = novels
        }
    }
}
