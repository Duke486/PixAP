import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Dynamic Feed view switching between「插画·漫画」「小说」「追更」.
struct MacFeedView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct FeedCacheKey: Hashable {
        let scope: MacFeedScopeFilter
        let artistId: Int?
    }

    private struct IllustPageCache {
        var items: [PixivIllust]
        var nextURL: String?
    }

    private struct NovelPageCache {
        var items: [PixivNovel]
        var nextURL: String?
    }

    @State private var mountedTabs: Set<MacFeedTab> = []
    @State private var needsRefreshOnBecomeActive = false

    // Illust / Manga feed state
    @State private var illustScope: MacFeedScopeFilter = {
        if case .feed(.friends) = PixAPRuntime.shared.settings.welcomeLaunchDestination {
            return .friends
        }
        return .all
    }()
    @State private var selectedIllustArtist: CachedFeedArtist?
    @State private var illusts: [PixivIllust] = []
    @State private var illustNextURL: String?
    @State private var illustCache: [FeedCacheKey: IllustPageCache] = [:]
    @State private var illustArtists: [CachedFeedArtist] = []
    @State private var isLoadingIllust = false
    @State private var isLoadingMoreIllust = false
    @State private var illustError: String?
    @State private var illustHasLoaded = false
    @State private var illustGen: UInt64 = 0
    @State private var illustTask: Task<Void, Never>?

    // Novel feed state
    @State private var novelScope: MacFeedScopeFilter = .all
    @State private var selectedNovelArtist: CachedFeedArtist?
    @State private var novels: [PixivNovel] = []
    @State private var novelNextURL: String?
    @State private var novelCache: [FeedCacheKey: NovelPageCache] = [:]
    @State private var novelArtists: [CachedFeedArtist] = []
    @State private var isLoadingNovel = false
    @State private var isLoadingMoreNovel = false
    @State private var novelError: String?
    @State private var novelHasLoaded = false
    @State private var novelGen: UInt64 = 0
    @State private var novelTask: Task<Void, Never>?

    // Watchlist state
    @State private var watchlistFilter: MacWatchlistFilter = .all
    @State private var mangaWatchlist: [PixivWatchlistMangaSeries] = []
    @State private var novelWatchlist: [PixivNovelWatchlistItem] = []
    @State private var mangaWatchlistNextURL: String?
    @State private var novelWatchlistNextURL: String?
    @State private var mangaEpisodes: [Int: [PixivIllust]] = [:]
    @State private var novelEpisodes: [Int: [PixivNovel]] = [:]
    @State private var loadingSeriesKeys: Set<String> = []
    @State private var isLoadingWatchlist = false
    @State private var isLoadingMoreWatchlist = false
    @State private var watchlistError: String?
    @State private var watchlistHasLoaded = false
    @State private var watchlistGen: UInt64 = 0
    @State private var watchlistTask: Task<Void, Never>?
    @State private var followingPrimedScopeKey: String?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor) }
    private var visibleMangaWatchlist: [PixivWatchlistMangaSeries] { watchlistFilter == .novel ? [] : mangaWatchlist }
    private var visibleNovelWatchlist: [PixivNovelWatchlistItem] { watchlistFilter == .manga ? [] : novelWatchlist }

    private var currentIllustCacheKey: FeedCacheKey {
        FeedCacheKey(scope: illustScope, artistId: selectedIllustArtist?.userId)
    }

    private var currentNovelCacheKey: FeedCacheKey {
        FeedCacheKey(scope: novelScope, artistId: selectedNovelArtist?.userId)
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            if mountedTabs.contains(.illustManga) {
                illustFeedContent
                    .opacity(appState.feedTab == .illustManga ? 1 : 0)
                    .allowsHitTesting(appState.feedTab == .illustManga)
                    .zIndex(appState.feedTab == .illustManga ? 1 : 0)
            }
            if mountedTabs.contains(.novel) {
                novelFeedContent
                    .opacity(appState.feedTab == .novel ? 1 : 0)
                    .allowsHitTesting(appState.feedTab == .novel)
                    .zIndex(appState.feedTab == .novel ? 1 : 0)
            }
            if mountedTabs.contains(.watchlist) {
                watchlistContent
                    .opacity(appState.feedTab == .watchlist ? 1 : 0)
                    .allowsHitTesting(appState.feedTab == .watchlist)
                    .zIndex(appState.feedTab == .watchlist ? 1 : 0)
            }
            if mountedTabs.contains(.subscriptions) && appState.runtime.settings.subscriptionListsEnabled {
                let subActive = appState.feedTab == .subscriptions
                    && appState.selectedSection == .feed
                    && appState.selectedPinnedSubscriptionId == nil
                MacSubscriptionDynamicTabView(isActive: subActive)
                    .opacity(appState.feedTab == .subscriptions ? 1 : 0)
                    .allowsHitTesting(appState.feedTab == .subscriptions)
                    .zIndex(appState.feedTab == .subscriptions ? 1 : 0)
            }
        }
        .onAppear {
            mountedTabs.insert(appState.feedTab)
            hydrateCachedAvatarStrips()
            loadActiveTabIfNeeded()
        }
        .onDisappear {
            illustTask?.cancel()
            novelTask?.cancel()
            watchlistTask?.cancel()
        }
        .onChange(of: appState.feedTab) { _, next in
            mountedTabs.insert(next)
            loadActiveTabIfNeeded()
        }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .feed else { return }
            let illustChanged = selectedIllustArtist != nil || illustScope != .all
            let novelChanged = selectedNovelArtist != nil || novelScope != .all
            selectedIllustArtist = nil
            selectedNovelArtist = nil
            if illustScope != .all { illustScope = .all }
            if novelScope != .all { novelScope = .all }
            mountedTabs.insert(appState.feedTab)
            if illustChanged {
                switchIllustFeedContext()
            }
            if novelChanged {
                if let cached = novelCache[FeedCacheKey(scope: .all, artistId: nil)] {
                    novels = cached.items
                    novelNextURL = cached.nextURL
                    novelHasLoaded = true
                    novelError = nil
                } else {
                    novels = []
                    novelNextURL = nil
                    novelHasLoaded = false
                }
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if appState.isSectionVisiblyActive(.feed) {
                needsRefreshOnBecomeActive = false
                reloadActiveTab()
            } else {
                needsRefreshOnBecomeActive = true
            }
        }
        .onChange(of: appState.selectedSection) { _, _ in
            if needsRefreshOnBecomeActive && appState.isSectionVisiblyActive(.feed) {
                needsRefreshOnBecomeActive = false
                reloadActiveTab()
            }
        }
        .onChange(of: appState.selectedPinnedSubscriptionId) { _, _ in
            if needsRefreshOnBecomeActive && appState.isSectionVisiblyActive(.feed) {
                needsRefreshOnBecomeActive = false
                reloadActiveTab()
            }
        }
        .onChange(of: appState.activeAccount?.userId) { _, _ in resetAllTabsAndReload() }
        .onChange(of: appState.isDemoMode) { _, _ in resetAllTabsAndReload() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            refilterVisibleFeedsForPolicyChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterVisibleFeedsForPolicyChange()
        }
    }

    private func refilterVisibleFeedsForPolicyChange() {
        illustCache.removeAll()
        novelCache.removeAll()
        let rt = appState.runtime
        if !novels.isEmpty {
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: false, runtime: rt)
            novelCache[currentNovelCacheKey] = NovelPageCache(items: novels, nextURL: novelNextURL)
        }
        if !novelEpisodes.isEmpty {
            for (seriesId, eps) in novelEpisodes {
                novelEpisodes[seriesId] = MacHomeNovelFilter.filterNovels(eps, allowAI: true, runtime: rt)
            }
        }
        if !mangaEpisodes.isEmpty {
            let currentEpisodes = mangaEpisodes
            let expectedGen = watchlistGen
            Task {
                var updated: [Int: [PixivIllust]] = [:]
                for (seriesId, eps) in currentEpisodes {
                    updated[seriesId] = await rt.filterMuted(eps, allowAI: true)
                }
                await MainActor.run {
                    guard watchlistGen == expectedGen else { return }
                    mangaEpisodes = updated
                }
            }
        }
        if !illusts.isEmpty {
            let currentIllusts = illusts
            let expectedGen = illustGen
            let cacheKey = currentIllustCacheKey
            Task {
                let filtered = await rt.filterMuted(currentIllusts, allowAI: false)
                await MainActor.run {
                    guard illustGen == expectedGen else { return }
                    if filtered != illusts {
                        illusts = filtered
                    }
                    illustCache[cacheKey] = IllustPageCache(items: illusts, nextURL: illustNextURL)
                }
            }
        }
    }

    // MARK: - Illust / Manga Feed

    private var illustFeedContent: some View {
        Group {
            if isLoadingIllust && illusts.isEmpty {
                VStack(spacing: 0) { illustHeaderView; loadingPlaceholder }
            } else if let error = illustError, illusts.isEmpty {
                VStack(spacing: 0) { illustHeaderView; errorPlaceholder(error) { fetchIllustFeed(reset: true) } }
            } else if illustHasLoaded && illusts.isEmpty {
                VStack(spacing: 0) { illustHeaderView; emptyPlaceholder }
            } else {
                MacWaterfallCollectionView(
                    illusts: illusts,
                    rankOffset: nil,
                    isLoadingMore: isLoadingMoreIllust,
                    allowAI: false,
                    headerView: AnyView(illustHeaderView),
                    onReachEnd: { fetchIllustFeed(reset: false) },
                    onAction: { action in
                        appState.handleArtworkAction(
                            action,
                            onBookmarkChanged: { id, state in
                                if let idx = illusts.firstIndex(where: { $0.id == id }) { illusts[idx].isBookmarked = state }
                                updateCachedIllustBookmark(id: id, isBookmarked: state)
                            },
                            onMuted: { _ in
                                Task {
                                    let filtered = await appState.runtime.filterMuted(illusts, allowAI: false)
                                    await MainActor.run {
                                        illusts = filtered
                                        illustCache[currentIllustCacheKey] = IllustPageCache(items: filtered, nextURL: illustNextURL)
                                    }
                                }
                            }
                        )
                    }
                )
            }
        }
    }

    private var illustHeaderView: some View {
        feedHeaderBlock(
            artists: illustArtists,
            selectedArtist: $selectedIllustArtist,
            transitionKey: "illust-\(illustScope.rawValue)-\(artistKey(illustArtists))",
            selection: $illustScope,
            sourceMode: .illust
        ) { switchIllustFeedContext() }
    }

    // MARK: - Novel Feed

    private var novelFeedContent: some View {
        VStack(spacing: 0) {
            feedHeaderBlock(
                artists: novelArtists,
                selectedArtist: $selectedNovelArtist,
                transitionKey: "novel-\(novelScope.rawValue)-\(artistKey(novelArtists))",
                selection: $novelScope,
                sourceMode: .novel
            ) { switchNovelFeedContext() }

            if isLoadingNovel && novels.isEmpty {
                loadingPlaceholder
            } else if let error = novelError, novels.isEmpty {
                errorPlaceholder(error) { fetchNovelFeed(reset: true) }
            } else if novelHasLoaded && novels.isEmpty {
                emptyPlaceholder
            } else {
                ScrollView(.vertical) {
                    MacNovelCardGridView(
                        novels: novels,
                        rankOffset: nil,
                        isLoadingMore: isLoadingMoreNovel,
                        onReachEnd: { fetchNovelFeed(reset: false) },
                        onAction: { action in
                            appState.handleNovelAction(action) { id, state in
                                if let idx = novels.firstIndex(where: { $0.id == id }) { novels[idx].isBookmarked = state }
                                updateCachedNovelBookmark(id: id, isBookmarked: state)
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func feedHeaderBlock(
        artists: [CachedFeedArtist],
        selectedArtist: Binding<CachedFeedArtist?>,
        transitionKey: String,
        selection: Binding<MacFeedScopeFilter>,
        sourceMode: SubscriptionListMode,
        onChange: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MacFeedArtistStripView(
                artists: artists,
                selectedArtistId: selectedArtist.wrappedValue?.userId,
                transitionKey: transitionKey,
                onSelectAllFeed: {
                    guard selectedArtist.wrappedValue != nil else { return }
                    selectedArtist.wrappedValue = nil
                    onChange()
                },
                onSelectArtist: { artist in
                    selectedArtist.wrappedValue = artist
                    onChange()
                },
                onOpenArtistProfile: { artist in
                    appState.openArtist(userId: artist.userId, name: artist.name, sourceMode: sourceMode)
                },
                onTapAllFollowing: {
                    appState.openFollowing()
                }
            )
            HStack(spacing: 8) {
                ForEach(MacFeedScopeFilter.allCases) { scope in
                    let active = selectedArtist.wrappedValue == nil && selection.wrappedValue == scope
                    MacFeedPillButton(title: scope.title(language: lang), isSelected: active) {
                        guard selectedArtist.wrappedValue != nil || selection.wrappedValue != scope else { return }
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selectedArtist.wrappedValue = nil
                            selection.wrappedValue = scope
                        }
                        onChange()
                    }
                }
                Spacer(minLength: 8)
                if let artist = selectedArtist.wrappedValue {
                    MacFeedSelectedArtistBanner(
                        artist: artist,
                        language: lang,
                        onOpenProfile: { appState.openArtist(userId: artist.userId, name: artist.name, sourceMode: sourceMode) },
                        onClear: {
                            selectedArtist.wrappedValue = nil
                            onChange()
                        }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Watchlist (追更)

    private var watchlistContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(MacWatchlistFilter.allCases) { filter in
                    MacFeedPillButton(title: filter.title(language: lang), isSelected: watchlistFilter == filter) {
                        guard watchlistFilter != filter else { return }
                        withAnimation(.easeInOut(duration: 0.2)) { watchlistFilter = filter }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, MacLayoutTokens.pageSideInset)
            .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)

            if isLoadingWatchlist && mangaWatchlist.isEmpty && novelWatchlist.isEmpty {
                loadingPlaceholder
            } else if let error = watchlistError, mangaWatchlist.isEmpty && novelWatchlist.isEmpty {
                errorPlaceholder(error) { fetchWatchlist(reset: true) }
            } else if watchlistHasLoaded && visibleMangaWatchlist.isEmpty && visibleNovelWatchlist.isEmpty {
                emptyPlaceholder
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(visibleMangaWatchlist) { series in
                            mangaWatchlistRow(series).onAppear {
                                loadMangaEpisodesIfNeeded(seriesId: series.id)
                                if series.id == visibleMangaWatchlist.last?.id, mangaWatchlistNextURL != nil {
                                    fetchWatchlist(reset: false)
                                }
                            }
                        }
                        ForEach(visibleNovelWatchlist) { series in
                            novelWatchlistRow(series).onAppear {
                                loadNovelEpisodesIfNeeded(seriesId: series.id)
                                if series.id == visibleNovelWatchlist.last?.id, novelWatchlistNextURL != nil {
                                    fetchWatchlist(reset: false)
                                }
                            }
                        }
                        if isLoadingMoreWatchlist {
                            HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, MacLayoutTokens.pageSideInset)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func mangaWatchlistRow(_ series: PixivWatchlistMangaSeries) -> some View {
        let episodes = mangaEpisodes[series.id] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            MacFeedWatchlistHeaderView(
                user: series.user,
                title: series.title,
                updated: String(series.lastPublishedContentTimestamp.prefix(10)),
                badge: PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画"),
                onOpenArtist: { appState.openArtist(userId: $0, name: $1, sourceMode: .illust) },
                onOpenSeries: { appState.openMangaSeries(id: series.id, title: series.title) }
            )

            if !episodes.isEmpty {
                MacInfuseArtworkShelf(illusts: episodes, showAuthor: false, horizontalInset: 0) { action in
                    appState.handleArtworkAction(action) { id, state in
                        if var list = mangaEpisodes[series.id], let idx = list.firstIndex(where: { $0.id == id }) {
                            list[idx].isBookmarked = state
                            mangaEpisodes[series.id] = list
                        }
                    }
                }
            } else if loadingSeriesKeys.contains("m_\(series.id)") {
                MacFeedWatchlistSkeletonShelf(height: MacLayoutTokens.artworkShelfRowHeight, verticalInset: 4)
            } else {
                MacFeedWatchlistFallbackRow(url: series.url ?? "", language: lang) {
                    appState.openMangaSeries(id: series.id, title: series.title)
                }
            }
        }
        .padding(14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
    }

    private func novelWatchlistRow(_ series: PixivNovelWatchlistItem) -> some View {
        let episodes = novelEpisodes[series.id] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            MacFeedWatchlistHeaderView(
                user: series.user,
                title: series.title,
                updated: String(series.lastPublishedContentDatetime.prefix(10)),
                badge: PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                onOpenArtist: { appState.openArtist(userId: $0, name: $1, sourceMode: .novel) },
                onOpenSeries: { appState.openNovelSeries(id: series.id, title: series.title) }
            )

            if !episodes.isEmpty {
                MacHorizontalScrollView(stepWidth: 360, showsIndicators: false) {
                    LazyHStack(spacing: MacLayoutTokens.shelfTileSpacing) {
                        ForEach(episodes) { novel in
                            MacFeedWatchlistNovelCard(
                                novel: novel,
                                language: lang,
                                onAction: { action in
                                    appState.handleNovelAction(action) { id, state in
                                        if var list = novelEpisodes[series.id], let idx = list.firstIndex(where: { $0.id == id }) {
                                            list[idx].isBookmarked = state
                                            novelEpisodes[series.id] = list
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            } else if loadingSeriesKeys.contains("n_\(series.id)") {
                MacFeedWatchlistSkeletonShelf(height: MacLayoutTokens.watchlistNovelCardHeight, cardWidth: 320)
            } else {
                MacFeedWatchlistFallbackRow(url: series.url ?? "", language: lang) {
                    appState.openNovelSeries(id: series.id, title: series.title)
                }
            }
        }
        .padding(14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
    }

    // MARK: - Placeholders

    private var loadingPlaceholder: some View {
        MacStatusPlaceholderView(state: .loading(), language: lang)
    }

    private var emptyPlaceholder: some View {
        MacStatusPlaceholderView(state: .empty(), language: lang)
    }

    private func errorPlaceholder(_ message: String, retry: @escaping () -> Void) -> some View {
        MacStatusPlaceholderView(state: .error(message: message, onRetry: retry), language: lang)
    }

    private func artistKey(_ list: [CachedFeedArtist]) -> String {
        list.prefix(6).map { String($0.userId) }.joined(separator: ",")
    }

    // MARK: - Data Fetching

    private func loadActiveTabIfNeeded() {
        switch appState.feedTab {
        case .illustManga: if !illustHasLoaded && !isLoadingIllust { fetchIllustFeed(reset: true) }
        case .novel: if !novelHasLoaded && !isLoadingNovel { fetchNovelFeed(reset: true) }
        case .watchlist: if !watchlistHasLoaded && !isLoadingWatchlist { fetchWatchlist(reset: true) }
        case .subscriptions: break
        }
    }

    private func reloadActiveTab() {
        switch appState.feedTab {
        case .illustManga: fetchIllustFeed(reset: true)
        case .novel: fetchNovelFeed(reset: true)
        case .watchlist: fetchWatchlist(reset: true)
        case .subscriptions: break
        }
    }

    private func hydrateCachedAvatarStrips() {
        let rt = appState.runtime
        let scopeKey = rt.auth.activeScopeSnapshot.scopeKey
        if illustArtists.isEmpty {
            illustArtists = rt.feedArtistCacheStore.resolvedAvatars(
                liveFeedArtists: [], scopeKey: scopeKey, media: .illustManga, limit: FeedArtistCacheStore.macAvatarLimit
            )
        }
        if novelArtists.isEmpty {
            novelArtists = rt.feedArtistCacheStore.resolvedAvatars(
                liveFeedArtists: [], scopeKey: scopeKey, media: .novel, limit: FeedArtistCacheStore.macAvatarLimit
            )
        }
    }

    private func resetAllTabsAndReload() {
        illustTask?.cancel(); novelTask?.cancel(); watchlistTask?.cancel()
        selectedIllustArtist = nil; selectedNovelArtist = nil
        illusts = []; illustNextURL = nil; illustCache.removeAll(); illustArtists = []; illustHasLoaded = false
        novels = []; novelNextURL = nil; novelCache.removeAll(); novelArtists = []; novelHasLoaded = false
        mangaWatchlist = []; novelWatchlist = []; mangaEpisodes = [:]; novelEpisodes = [:]
        loadingSeriesKeys = []; watchlistHasLoaded = false; followingPrimedScopeKey = nil
        hydrateCachedAvatarStrips()
        reloadActiveTab()
    }

    private func switchIllustFeedContext() {
        let key = currentIllustCacheKey
        if let cached = illustCache[key] {
            illustTask?.cancel()
            illusts = cached.items
            illustNextURL = cached.nextURL
            illustError = nil
            illustHasLoaded = true
            isLoadingIllust = false
            isLoadingMoreIllust = false
            fetchIllustFeed(reset: true, silent: true)
        } else {
            illusts = []
            illustNextURL = nil
            illustHasLoaded = false
            fetchIllustFeed(reset: true, silent: false)
        }
    }

    private func switchNovelFeedContext() {
        let key = currentNovelCacheKey
        if let cached = novelCache[key] {
            novelTask?.cancel()
            novels = cached.items
            novelNextURL = cached.nextURL
            novelError = nil
            novelHasLoaded = true
            isLoadingNovel = false
            isLoadingMoreNovel = false
            fetchNovelFeed(reset: true, silent: true)
        } else {
            novels = []
            novelNextURL = nil
            novelHasLoaded = false
            fetchNovelFeed(reset: true, silent: false)
        }
    }

    private func updateCachedIllustBookmark(id: Int, isBookmarked: Bool) {
        for key in Array(illustCache.keys) {
            if var entry = illustCache[key], let idx = entry.items.firstIndex(where: { $0.id == id }) {
                entry.items[idx].isBookmarked = isBookmarked
                illustCache[key] = entry
            }
        }
    }

    private func updateCachedNovelBookmark(id: Int, isBookmarked: Bool) {
        for key in Array(novelCache.keys) {
            if var entry = novelCache[key], let idx = entry.items.firstIndex(where: { $0.id == id }) {
                entry.items[idx].isBookmarked = isBookmarked
                novelCache[key] = entry
            }
        }
    }

    private func primeFollowingCacheIfNeeded(scopeKey: String, expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        guard followingPrimedScopeKey != scopeKey,
              let uidStr = appState.activeAccount?.userId, let uid = Int(uidStr), uid > 0 else { return }
        followingPrimedScopeKey = scopeKey
        let rt = appState.runtime
        Task {
            guard let resp = try? await rt.api.getUserFollowing(userId: uid, restrict: "public"),
                  rt.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
            let mapped = resp.userPreviews.map {
                CachedFeedArtist(userId: $0.user.id, name: $0.user.name, account: $0.user.account, avatarURL: $0.user.profileImageUrls.medium)
            }
            rt.feedArtistCacheStore.recordFollowingArtists(mapped, scopeKey: scopeKey)
        }
    }

    private func fetchIllustFeed(reset: Bool, silent: Bool = false) {
        if reset {
            illustTask?.cancel(); illustGen &+= 1
            if !silent || illusts.isEmpty { isLoadingIllust = true }
            isLoadingMoreIllust = false; illustError = nil
        } else {
            guard !isLoadingIllust, !isLoadingMoreIllust, let next = illustNextURL, !next.isEmpty else { return }
            isLoadingMoreIllust = true
        }
        let gen = illustGen; let scope = illustScope; let artistFilter = selectedIllustArtist
        let cacheKey = FeedCacheKey(scope: scope, artistId: artistFilter?.userId)
        let cursor = reset ? nil : illustNextURL
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot; let scopeKey = expected.scopeKey
        if reset { primeFollowingCacheIfNeeded(scopeKey: scopeKey, expectedScope: expected) }

        illustTask = Task {
            do {
                let resp: PixivIllustsResponse
                if let artist = artistFilter {
                    resp = try await rt.api.getUserIllusts(userId: artist.userId, type: "illust", nextURL: cursor)
                } else if scope == .friends {
                    resp = try await rt.api.getMyPixivIllusts(nextURL: cursor)
                } else {
                    resp = try await rt.api.getFollowIllusts(restrict: scope.apiRestrict, nextURL: cursor)
                }
                guard !Task.isCancelled else { return }
                let resolved: [CachedFeedArtist]?
                if artistFilter == nil {
                    let live = resp.illusts.map {
                        CachedFeedArtist(userId: $0.user.id, name: $0.user.name, account: $0.user.account, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    if reset && scope != .friends { rt.feedArtistCacheStore.recordFeedArtists(live, scopeKey: scopeKey, media: .illustManga) }
                    resolved = rt.feedArtistCacheStore.resolvedAvatars(liveFeedArtists: live, scopeKey: scopeKey, media: .illustManga, limit: FeedArtistCacheStore.macAvatarLimit)
                } else {
                    resolved = nil
                }
                let filtered = await rt.filterMuted(resp.illusts, allowAI: false)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard illustGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustHasLoaded = true
                    illustNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        illusts = filtered
                        if let resolved {
                            withAnimation(.easeInOut(duration: 0.28)) { illustArtists = resolved }
                        }
                    } else {
                        let seen = Set(illusts.map(\.id))
                        illusts.append(contentsOf: filtered.filter { !seen.contains($0.id) })
                    }
                    illustCache[cacheKey] = IllustPageCache(items: illusts, nextURL: illustNextURL)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard illustGen == gen else { return }
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustHasLoaded = true
                    if illusts.isEmpty { illustError = error.localizedDescription }
                }
            }
        }
    }

    private func fetchNovelFeed(reset: Bool, silent: Bool = false) {
        if reset {
            novelTask?.cancel(); novelGen &+= 1
            if !silent || novels.isEmpty { isLoadingNovel = true }
            isLoadingMoreNovel = false; novelError = nil
        } else {
            guard !isLoadingNovel, !isLoadingMoreNovel, let next = novelNextURL, !next.isEmpty else { return }
            isLoadingMoreNovel = true
        }
        let gen = novelGen; let scope = novelScope; let artistFilter = selectedNovelArtist
        let cacheKey = FeedCacheKey(scope: scope, artistId: artistFilter?.userId)
        let cursor = reset ? nil : novelNextURL
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot; let scopeKey = expected.scopeKey
        if reset { primeFollowingCacheIfNeeded(scopeKey: scopeKey, expectedScope: expected) }

        novelTask = Task {
            do {
                let resp: PixivNovelListResponse
                if let artist = artistFilter {
                    resp = try await rt.api.getUserNovels(userId: artist.userId, nextURL: cursor)
                } else if scope == .friends {
                    resp = try await rt.api.getMyPixivNovels(nextURL: cursor)
                } else {
                    resp = try await rt.api.getNovelFollow(restrict: scope.apiRestrict, nextURL: cursor)
                }
                guard !Task.isCancelled else { return }
                let resolved: [CachedFeedArtist]?
                if artistFilter == nil {
                    let live = resp.novels.map {
                        CachedFeedArtist(userId: $0.user.id, name: $0.user.name, account: $0.user.account, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    if reset && scope != .friends { rt.feedArtistCacheStore.recordFeedArtists(live, scopeKey: scopeKey, media: .novel) }
                    resolved = rt.feedArtistCacheStore.resolvedAvatars(liveFeedArtists: live, scopeKey: scopeKey, media: .novel, limit: FeedArtistCacheStore.macAvatarLimit)
                } else {
                    resolved = nil
                }
                let visible = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: false, runtime: rt)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard novelGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelHasLoaded = true
                    novelNextURL = (!resp.novels.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        novels = visible
                        if let resolved {
                            withAnimation(.easeInOut(duration: 0.28)) { novelArtists = resolved }
                        }
                    } else {
                        let seen = Set(novels.map(\.id))
                        novels.append(contentsOf: visible.filter { !seen.contains($0.id) })
                    }
                    novelCache[cacheKey] = NovelPageCache(items: novels, nextURL: novelNextURL)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard novelGen == gen else { return }
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelHasLoaded = true
                    if novels.isEmpty { novelNextURL = nil; novelError = error.localizedDescription }
                }
            }
        }
    }

    private func fetchWatchlist(reset: Bool) {
        if reset {
            watchlistTask?.cancel(); watchlistGen &+= 1; isLoadingWatchlist = true; isLoadingMoreWatchlist = false; watchlistError = nil
        } else {
            guard !isLoadingWatchlist, !isLoadingMoreWatchlist, (mangaWatchlistNextURL != nil || novelWatchlistNextURL != nil) else { return }
            isLoadingMoreWatchlist = true
        }
        let gen = watchlistGen
        let mCursor = reset ? nil : mangaWatchlistNextURL; let nCursor = reset ? nil : novelWatchlistNextURL
        let fetchM = reset || mCursor != nil; let fetchN = reset || nCursor != nil
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot

        watchlistTask = Task {
            async let mangaRes: Result<PixivWatchlistMangaResponse, Error>? = fetchM
                ? await Result(catchingAsync: { try await rt.api.getWatchlistManga(nextURL: mCursor, expectedScope: expected) }) : nil
            async let novelRes: Result<PixivNovelWatchlistResponse, Error>? = fetchN
                ? await Result(catchingAsync: { try await rt.api.getWatchlistNovel(nextURL: nCursor, expectedScope: expected) }) : nil
            let (mResult, nResult) = await (mangaRes, novelRes)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard watchlistGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                isLoadingWatchlist = false; isLoadingMoreWatchlist = false; watchlistHasLoaded = true
                var anySuccess = false; var firstError: Error?

                if case .success(let resp) = mResult {
                    anySuccess = true
                    mangaWatchlistNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset { mangaWatchlist = resp.series }
                    else { let s = Set(mangaWatchlist.map(\.id)); mangaWatchlist.append(contentsOf: resp.series.filter { !s.contains($0.id) }) }
                } else if case .failure(let err) = mResult { firstError = firstError ?? err }

                if case .success(let resp) = nResult {
                    anySuccess = true
                    novelWatchlistNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset { novelWatchlist = resp.series }
                    else { let s = Set(novelWatchlist.map(\.id)); novelWatchlist.append(contentsOf: resp.series.filter { !s.contains($0.id) }) }
                } else if case .failure(let err) = nResult { firstError = firstError ?? err }

                if !anySuccess, let firstError { watchlistError = firstError.localizedDescription }
            }
        }
    }

    private func loadMangaEpisodesIfNeeded(seriesId: Int) {
        let key = "m_\(seriesId)"
        guard mangaEpisodes[seriesId] == nil, !loadingSeriesKeys.contains(key) else { return }
        loadingSeriesKeys.insert(key)
        let gen = watchlistGen; let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot
        Task {
            defer { Task { @MainActor in loadingSeriesKeys.remove(key) } }
            guard let resp = try? await rt.api.getIllustSeries(seriesId: seriesId) else { return }
            let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
            await MainActor.run {
                guard watchlistGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                mangaEpisodes[seriesId] = Array(filtered.prefix(10))
            }
        }
    }

    private func loadNovelEpisodesIfNeeded(seriesId: Int) {
        let key = "n_\(seriesId)"
        guard novelEpisodes[seriesId] == nil, !loadingSeriesKeys.contains(key) else { return }
        loadingSeriesKeys.insert(key)
        let gen = watchlistGen; let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot
        Task {
            defer { Task { @MainActor in loadingSeriesKeys.remove(key) } }
            guard let resp = try? await rt.api.getNovelSeries(seriesId: seriesId) else { return }
            let filtered = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: true, runtime: rt)
            await MainActor.run {
                guard watchlistGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                novelEpisodes[seriesId] = Array(filtered.prefix(10))
            }
        }
    }
}

private extension Result where Failure == Error {
    init(catchingAsync body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
