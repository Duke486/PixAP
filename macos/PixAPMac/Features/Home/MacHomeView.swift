import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Home root view switching cleanly across the 4 media tabs:
/// Illust (`插画`), Manga (`漫画`), Novel (`小说`), and Artist (`画师`).
struct MacHomeView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var mountedTabs: Set<MacHomeTab> = [.illust]

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立 AMOLED 开关。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        ZStack {
            if mountedTabs.contains(.illust) {
                MacHomeIllustTabView()
                    .opacity(appState.homeTab == .illust ? 1 : 0)
                    .allowsHitTesting(appState.homeTab == .illust)
                    .zIndex(appState.homeTab == .illust ? 1 : 0)
            }
            if mountedTabs.contains(.manga) {
                MacHomeMangaTabView()
                    .opacity(appState.homeTab == .manga ? 1 : 0)
                    .allowsHitTesting(appState.homeTab == .manga)
                    .zIndex(appState.homeTab == .manga ? 1 : 0)
            }
            if mountedTabs.contains(.novel) {
                MacHomeNovelTabView()
                    .opacity(appState.homeTab == .novel ? 1 : 0)
                    .allowsHitTesting(appState.homeTab == .novel)
                    .zIndex(appState.homeTab == .novel ? 1 : 0)
            }
            if mountedTabs.contains(.artist) {
                MacHomeArtistsView()
                    .opacity(appState.homeTab == .artist ? 1 : 0)
                    .allowsHitTesting(appState.homeTab == .artist)
                    .zIndex(appState.homeTab == .artist ? 1 : 0)
            }
        }
        .onAppear { mountedTabs.insert(appState.homeTab) }
        .onChange(of: appState.homeTab) { _, next in
            mountedTabs.insert(next)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground)
    }
}

// MARK: - Shared Home Helpers

enum MacHomeFeedMode: Int, CaseIterable, Identifiable {
    case recommended = 0
    case newest = 1
    var id: Int { rawValue }
}

/// Shared artwork feed tab (`推荐 / 最新` + paginated waterfall + cache + mute filtering)
/// reused by both `MacHomeIllustTabView` and `MacHomeMangaTabView`.
struct MacHomeArtworkFeedTabView<TopStrip: View>: View {
    @EnvironmentObject private var appState: MacAppState

    let homeTab: MacHomeTab
    let newestTitleKey: String
    var resetModeOnSectionReset: Bool = false
    let fetchPage: (_ runtime: PixAPRuntime, _ mode: MacHomeFeedMode, _ cursor: String?) async throws -> PixivIllustsResponse
    @ViewBuilder let topStrip: () -> TopStrip

    @State private var mode: MacHomeFeedMode = .recommended
    @State private var illusts: [PixivIllust] = []
    @State private var nextURLByMode: [MacHomeFeedMode: String?] = [:]
    @State private var cachedByMode: [MacHomeFeedMode: [PixivIllust]] = [:]
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?
    @State private var needsRefreshOnBecomeActive = false

    private var isVisiblyActive: Bool {
        appState.isSectionVisiblyActive(.home) && appState.homeTab == homeTab
    }

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        Group {
            if illusts.isEmpty {
                VStack(spacing: 0) {
                    feedHeaderView
                    statusCanvas
                }
            } else {
                MacWaterfallCollectionView(
                    illusts: illusts,
                    rankOffset: nil,
                    isLoadingMore: isLoadingMore,
                    allowAI: false,
                    headerView: AnyView(feedHeaderView),
                    onReachEnd: { loadFeed(reset: false) },
                    onAction: handleArtworkAction
                )
            }
        }
        .onAppear {
            if illusts.isEmpty && !isLoading { loadFeed(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                loadFeed(reset: true)
            } else {
                needsRefreshOnBecomeActive = true
            }
        }
        .onChange(of: appState.selectedSection) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                loadFeed(reset: true)
            }
        }
        .onChange(of: appState.selectedPinnedSubscriptionId) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                loadFeed(reset: true)
            }
        }
        .onChange(of: appState.homeTab) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                cachedByMode.removeAll()
                loadFeed(reset: true)
            }
        }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard resetModeOnSectionReset, appState.selectedSection == .home else { return }
            if mode != .recommended {
                mode = .recommended
                if let cached = cachedByMode[.recommended], !cached.isEmpty {
                    illusts = cached
                } else {
                    loadFeed(reset: true)
                }
            }
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            refilterCachedIllusts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            cachedByMode.removeAll()
            nextURLByMode.removeAll()
            loadFeed(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterCachedIllusts()
        }
    }

    private var statusCanvas: some View {
        let state: MacPlaceholderState = if isLoading {
            .loading(message: macL10n("loading", language: lang, fallback: "加载中…"))
        } else if let errorMessage {
            .error(message: errorMessage, onRetry: { loadFeed(reset: true) }, prominent: true)
        } else {
            .empty(
                symbol: nil,
                message: macL10n("empty_state_generic", language: lang, fallback: "这里什么也没有喵"),
                onRefresh: { loadFeed(reset: true) }
            )
        }
        return MacStatusPlaceholderView(state: state, language: lang)
    }

    private var feedHeaderView: some View {
        VStack(alignment: .leading, spacing: 14) {
            topStrip()

            HStack(spacing: 10) {
                MacGlassSegmentedCapsule(
                    options: MacHomeFeedMode.allCases,
                    selection: $mode,
                    spacing: 4,
                    font: .system(size: 13),
                    horizontalPadding: 14,
                    verticalPadding: 5.5,
                    animation: .spring(duration: 0.24, bounce: 0.12),
                    title: {
                        $0 == .recommended
                            ? macL10n("recommend", language: lang, fallback: "推荐")
                            : macL10n(newestTitleKey, language: lang, fallback: "最新")
                    },
                    onSelect: { switchMode(to: $0) }
                )
                .layoutPriority(1)

                if let holidayWindow = appState.runtime.settings.resolvedPromptHoliday() {
                    let checked = appState.runtime.settings.isHolidayAtmosphereChecked()
                    Button {
                        appState.runtime.settings.setHolidayAtmosphereChecked(!checked)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(checked ? (appState.accentTintColor ?? Color.accentColor) : .secondary)
                            Text(holidayWindow.festival.shortPromptTitle(language: lang))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .foregroundStyle(checked ? .primary : .secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .opacity(checked ? 0.96 : 0.78)
                    }
                    .buttonStyle(.plain)
                    .help(holidayWindow.festival.displayTitle(language: lang))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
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
                let resp = try await fetchPage(runtime, activeMode, cursor)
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

/// Shared pure-Swift novel content & mute filter reused across Home and Ranking views.
enum MacHomeNovelFilter {
    private static let spoilerKeywords = [
        "ネタバレ", "spoiler", "剧透", "劇透", "スポイラー", "스포일러", "バレ注意", "ネタバレ注意",
    ]

    static func contentFilterDecision(for novel: PixivNovel, allowAI: Bool = true, runtime: PixAPRuntime) -> ContentFilterDecision {
        let isR18G = novel.xRestrict >= 2 || novel.tags.contains { tag in
            let lower = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower.hasPrefix("r-18g") || lower.hasPrefix("r18g")
        }
        let isR18 = isR18G || novel.isR18 || novel.tags.contains { tag in
            let lower = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower.hasPrefix("r-18") || lower.hasPrefix("r18")
        }
        let isSpoiler = novel.tags.contains { tag in
            let n = tag.name.lowercased()
            let t = tag.translatedName?.lowercased() ?? ""
            return spoilerKeywords.contains { n.contains($0) || t.contains($0) }
        }
        return runtime.settings.evaluateContentFilter(
            isR18: isR18,
            isR18G: isR18G,
            isSpoiler: isSpoiler,
            isAI: novel.isAI,
            allowAI: allowAI
        )
    }

    @MainActor
    static func filterNovels(
        _ novels: [PixivNovel],
        allowAI: Bool,
        runtime: PixAPRuntime,
        includeSmartJunk: Bool = true
    ) -> [PixivNovel] {
        let mute = runtime.muteStore.snapshot()
        let filterJunk = includeSmartJunk && runtime.settings.filterJunkContentEnabled
        let transSnap = TranslationSettingsStore.shared.snapshot
        let aiActive = filterJunk && runtime.settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap)
        return novels.filter { novel in
            guard !novel.isMuted, !mute.isUserMuted(userId: novel.user.id) else { return false }
            if mute.isNovelMuted(title: novel.title, seriesTitle: novel.series.title, caption: novel.caption) {
                return false
            }
            if novel.tags.contains(where: { mute.isTagMuted(name: $0.name, translatedName: $0.translatedName) }) {
                return false
            }
            if filterJunk {
                let canRemote: Bool
                if aiActive {
                    switch transSnap.routeDecision(isSensitive: novel.isR18) {
                    case .usePrimary, .useSecondary: canRemote = true
                    case .blockedByPolicy, .secondaryNotConfigured: canRemote = false
                    }
                } else {
                    canRemote = false
                }
                let eval = JunkContentScorer.evaluate(
                    novel: novel,
                    aiEngineEnabled: aiActive,
                    canUseRemoteAI: canRemote
                )
                if eval.disposition == .blockLocal {
                    SmartFilterStatsStore.shared.record(reviewed: 1, junkBlocked: 1)
                    SmartFilterStatsStore.shared.recordBlockedWork(
                        kind: .novel,
                        id: novel.id,
                        title: novel.title,
                        caption: novel.caption,
                        category: .junk
                    )
                    return false
                }
                if eval.disposition == .allow {
                    SmartFilterStatsStore.shared.record(reviewed: 1)
                }
            }
            return contentFilterDecision(for: novel, allowAI: allowAI, runtime: runtime) != .hide
        }
    }
}

// MARK: - Home → Illust Tab

private struct MacHomeIllustTabView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var spotlights: [PixivSpotlightArticle] = []
    @State private var spotlightTask: Task<Void, Never>?
    @State private var hoveredSpotlightId: Int?
    @State private var needsSpotlightRefreshOnActive = false

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var isVisiblyActive: Bool {
        appState.isSectionVisiblyActive(.home) && appState.homeTab == .illust
    }

    var body: some View {
        MacHomeArtworkFeedTabView(
            homeTab: .illust,
            newestTitleKey: "home_tab_newest",
            resetModeOnSectionReset: true,
            fetchPage: { runtime, mode, cursor in
                mode == .recommended
                    ? try await runtime.api.getRecommend(nextURL: cursor)
                    : try await runtime.api.getNewIllusts(contentType: "illust", nextURL: cursor)
            }
        ) {
            if !spotlights.isEmpty {
                spotlightStrip
            }
        }
        .onAppear {
            if spotlights.isEmpty { loadSpotlights() }
        }
        .onDisappear {
            spotlightTask?.cancel()
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if isVisiblyActive {
                needsSpotlightRefreshOnActive = false
                loadSpotlights()
            } else {
                needsSpotlightRefreshOnActive = true
            }
        }
        .onChange(of: appState.selectedSection) { _, _ in
            if needsSpotlightRefreshOnActive && isVisiblyActive {
                needsSpotlightRefreshOnActive = false
                loadSpotlights()
            }
        }
        .onChange(of: appState.homeTab) { _, _ in
            if needsSpotlightRefreshOnActive && isVisiblyActive {
                needsSpotlightRefreshOnActive = false
                loadSpotlights()
            }
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            loadSpotlights()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            loadSpotlights()
        }
    }

    // 用户决策：切换推荐/最新时保留顶部 Pixivision 亮点特辑条常驻显示，避免页面跳动丢失入口。
    private var spotlightStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(macL10n("spotlight", language: lang, fallback: "亮点"))
                    .font(.system(size: 20, weight: .bold))
                Spacer()
                Button {
                    appState.openSpotlightList()
                } label: {
                    HStack(spacing: 3) {
                        Text(macL10n("more", language: lang, fallback: "更多"))
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .padding(.horizontal, 16)

            MacHorizontalScrollView(stepWidth: 420, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(spotlights) { article in
                        spotlightCard(article)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func spotlightCard(_ article: PixivSpotlightArticle) -> some View {
        let badge = MacSpotlightBadgeStyle.resolve(for: article)
        let parsed = MacSpotlightBadgeStyle.parseTitles(for: article)
        let isHovered = hoveredSpotlightId == article.id
        let articleURL = article.articleUrl.isEmpty ? "https://www.pixivision.net/a/\(article.id)" : article.articleUrl

        return Button {
            if NSEvent.modifierFlags.contains(.command), let url = URL(string: articleURL) {
                NSWorkspace.shared.open(url)
            } else {
                appState.openSpotlight(articleId: String(article.id), title: article.title)
            }
        } label: {
            ZStack {
                Color.clear
                    .frame(width: 276, height: 168)
                    .overlay {
                        MacAsyncImageView(urlString: article.thumbnail, maxPixelSize: 640, contentMode: .fill)
                    }
                    .clipped()

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.32), .black.opacity(0.80)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 168 * 0.68)
                }
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 0) {
                    MacTranslatedText(badge.label, priority: .normal, debounceMs: 30)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(badge.color.opacity(0.92), in: Capsule())
                        .padding(.top, 10)
                        .padding(.leading, 10)

                    Spacer(minLength: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        MacTranslatedText(parsed.headline, priority: .normal, debounceMs: 30)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let subtitle = parsed.subtitle, !subtitle.isEmpty {
                            MacTranslatedText(subtitle, priority: .normal, debounceMs: 30)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 276, height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.65) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                        lineWidth: isHovered ? 1.2 : 0.75
                    )
            )
            .shadow(color: .black.opacity(isHovered ? (colorScheme == .dark ? 0.42 : 0.16) : 0.0), radius: isHovered ? 10 : 0, y: isHovered ? 4 : 0)
            .offset(y: isHovered ? -2 : 0)
            .animation(.easeOut(duration: 0.16), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredSpotlightId = article.id }
            else if hoveredSpotlightId == article.id { hoveredSpotlightId = nil }
        }
        .contextMenu {
            Button {
                appState.openSpotlight(articleId: String(article.id), title: article.title)
            } label: {
                Label(macL10n("open", language: lang, fallback: "打开"), systemImage: "sparkles.rectangle.stack")
            }
            if let url = URL(string: articleURL) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(macL10n("open_in_browser", language: lang, fallback: "在浏览器中打开"), systemImage: "safari")
                }
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(articleURL, forType: .string)
                appState.showToast(macL10n("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(macL10n("copy_link", language: lang, fallback: "复制链接"), systemImage: "link")
            }
        }
    }

    private func loadSpotlights() {
        spotlightTask?.cancel()
        let runtime = appState.runtime
        spotlightTask = Task { @MainActor in
            if let resp = try? await runtime.api.getSpotlightArticles(), !Task.isCancelled {
                spotlights = resp.spotlightArticles
            }
        }
    }
}

// MARK: - Spotlight Semantic Badge & Title Parser

enum MacSpotlightBadgeStyle {
    struct Resolved {
        let label: String
        let brandPillText: String
        let color: Color
    }

    static func resolve(for article: PixivSpotlightArticle) -> Resolved {
        let mergedTitle = [article.title, article.pureTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return resolve(
            category: article.category,
            subcategoryLabel: article.subcategoryLabel,
            title: mergedTitle
        )
    }

    static func resolve(
        category: String?,
        subcategoryLabel: String?,
        title: String? = nil,
        isCollection: Bool = false,
        hasInterviewQA: Bool = false
    ) -> Resolved {
        let subRaw = (subcategoryLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let catRaw = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let titleRaw = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = "\(subRaw) \(catRaw)".lowercased()
        let fullSearch = "\(combined) \(titleRaw.lowercased())"

        func labelOr(_ fallback: String) -> String {
            if !subRaw.isEmpty, subRaw.lowercased() != "spotlight", subRaw.lowercased() != "all" { return subRaw }
            if !catRaw.isEmpty, !["spotlight", "inspiration", "tutorial", "all"].contains(catRaw.lowercased()) { return catRaw }
            return fallback
        }

        if hasInterviewQA
            || combined.contains("专访") || combined.contains("專訪") || combined.contains("访谈") || combined.contains("訪談")
            || combined.contains("interview") || combined.contains("インタビュー") || combined.contains("인터뷰")
            || titleRaw.localizedCaseInsensitiveContains("artist's spotlight") {
            return Resolved(label: labelOr("专访"), brandPillText: "PIXIVISION · 专访", color: .teal)
        }
        if combined.contains("专栏") || combined.contains("專欄") || combined.contains("column")
            || combined.contains("コラム") || combined.contains("칼럼") {
            return Resolved(label: labelOr("专栏"), brandPillText: "PIXIVISION · 专栏", color: .orange)
        }
        if combined.contains("趣闻") || combined.contains("趣聞") || combined.contains("新闻") || combined.contains("新聞")
            || combined.contains("news") || combined.contains("ニュース") || combined.contains("뉴스")
            || titleRaw.contains("百科全书") {
            return Resolved(label: labelOr("趣闻"), brandPillText: "PIXIVISION · 趣闻", color: .red)
        }
        if isCollection
            || PixivisionClient.isCollectionSpotlightTitle(titleRaw)
            || combined.contains("合集") || combined.contains("合辑") || combined.contains("合輯")
            || combined.contains("汇总") || combined.contains("彙總") || combined.contains("まとめ")
            || combined.contains("모음") || combined.contains("collection") || combined.contains("roundup") {
            return Resolved(label: "合集", brandPillText: "PIXIVISION · 合集", color: Color(red: 0.56, green: 0.36, blue: 0.96))
        }
        if combined.contains("漫画") || combined.contains("漫畫") || combined.contains("manga")
            || combined.contains("マンガ") || combined.contains("만화") || combined.contains("comic") {
            return Resolved(label: labelOr("漫画"), brandPillText: "PIXIVISION · 漫画", color: .pink)
        }
        if combined.contains("创作过程") || combined.contains("創作過程") || combined.contains("绘制过程")
            || combined.contains("繪製過程") || combined.contains("making") || combined.contains("メイキング")
            || combined.contains("step-by-step") || combined.contains("step by step") || combined.contains("과정") {
            return Resolved(label: labelOr("创作过程"), brandPillText: "PIXIVISION · 过程", color: .purple)
        }
        if combined.contains("素材") || combined.contains("texture") || combined.contains("material")
            || combined.contains("笔刷") || combined.contains("筆刷") {
            return Resolved(label: labelOr("素材"), brandPillText: "PIXIVISION · 素材", color: Color(red: 0.80, green: 0.56, blue: 0.24))
        }
        if combined.contains("画法") || combined.contains("畫法") || combined.contains("教程")
            || combined.contains("讲座") || combined.contains("講座") || combined.contains("how to")
            || combined.contains("how-to") || combined.contains("描き方") || combined.contains("그리는")
            || combined.contains("tutorial") {
            return Resolved(label: labelOr("画法教程"), brandPillText: "PIXIVISION · 教程", color: .green)
        }
        if combined.contains("小说") || combined.contains("小說") || combined.contains("novel")
            || combined.contains("小説") || combined.contains("소설") {
            return Resolved(label: labelOr("小说"), brandPillText: "PIXIVISION · 小说", color: .indigo)
        }
        if fullSearch.contains("cosplay") || combined.contains("摄影") || combined.contains("攝影") || combined.contains("写真") {
            return Resolved(label: labelOr("Cosplay"), brandPillText: "PIXIVISION · 视觉", color: .cyan)
        }
        if catRaw.lowercased() == "inspiration" {
            return Resolved(label: labelOr("灵感"), brandPillText: "PIXIVISION · 灵感", color: .orange)
        }
        return Resolved(label: labelOr("插画"), brandPillText: "PIXIVISION · 插画", color: .blue)
    }

    static func parseTitles(for article: PixivSpotlightArticle) -> (headline: String, subtitle: String?) {
        let connectorSet = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "-—–―~〜|｜·•:：")
        )
        func clean(_ raw: String) -> String { raw.trimmingCharacters(in: connectorSet) }

        let rawTitle = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPure = (article.pureTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPure = clean(rawPure)

        if !cleanPure.isEmpty, !rawTitle.isEmpty, rawTitle != rawPure, let range = rawTitle.range(of: cleanPure) {
            let prefix = clean(String(rawTitle[..<range.lowerBound]))
            let suffix = clean(String(rawTitle[range.upperBound...]))
            if !prefix.isEmpty { return (prefix, cleanPure) }
            if !suffix.isEmpty { return (cleanPure, suffix) }
        }

        for sep in [" - ", " — ", " – ", " ― ", "- ", "：", "—"] where rawTitle.contains(sep) {
            let parts = rawTitle.components(separatedBy: sep).map(clean).filter { !$0.isEmpty }
            if parts.count >= 2 { return (parts[0], parts[1]) }
            if let first = parts.first { return (first, nil) }
        }

        let single = clean(rawTitle.isEmpty ? rawPure : rawTitle)
        return (single.isEmpty ? "Pixivision #\(article.id)" : single, nil)
    }
}
