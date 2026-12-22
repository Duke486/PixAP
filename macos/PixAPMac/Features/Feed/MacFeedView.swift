import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Dynamic Feed view switching between「插画·漫画」「小说」「追更」.
struct MacFeedView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    // Illust / Manga feed state
    @State private var illustScope: MacFeedScopeFilter = .all
    @State private var illusts: [PixivIllust] = []
    @State private var illustNextURL: String?
    @State private var illustArtists: [CachedFeedArtist] = []
    @State private var isLoadingIllust = false
    @State private var isLoadingMoreIllust = false
    @State private var illustError: String?
    @State private var illustHasLoaded = false
    @State private var illustGen: UInt64 = 0
    @State private var illustTask: Task<Void, Never>?

    // Novel feed state
    @State private var novelScope: MacFeedScopeFilter = .all
    @State private var novels: [PixivNovel] = []
    @State private var novelNextURL: String?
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

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            switch appState.feedTab {
            case .illustManga: illustFeedContent
            case .novel: novelFeedContent
            case .watchlist: watchlistContent
            }
        }
        .onAppear { loadActiveTabIfNeeded() }
        .onDisappear {
            illustTask?.cancel()
            novelTask?.cancel()
            watchlistTask?.cancel()
        }
        .onChange(of: appState.feedTab) { _, _ in loadActiveTabIfNeeded() }
        .onChange(of: appState.refreshRevision) { _, _ in reloadActiveTab() }
        .onChange(of: appState.activeAccount?.userId) { _, _ in resetAllTabsAndReload() }
        .onChange(of: appState.isDemoMode) { _, _ in resetAllTabsAndReload() }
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
                            },
                            onMuted: { _ in
                                Task {
                                    let filtered = await appState.runtime.filterMuted(illusts, allowAI: false)
                                    await MainActor.run { illusts = filtered }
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
            transitionKey: "illust-\(illustScope.rawValue)-\(artistKey(illustArtists))",
            selection: $illustScope
        ) { fetchIllustFeed(reset: true) }
    }

    // MARK: - Novel Feed

    private var novelFeedContent: some View {
        VStack(spacing: 0) {
            feedHeaderBlock(
                artists: novelArtists,
                transitionKey: "novel-\(novelScope.rawValue)-\(artistKey(novelArtists))",
                selection: $novelScope
            ) { fetchNovelFeed(reset: true) }

            if isLoadingNovel && novels.isEmpty {
                loadingPlaceholder
            } else if let error = novelError, novels.isEmpty {
                errorPlaceholder(error) { fetchNovelFeed(reset: true) }
            } else if novelHasLoaded && novels.isEmpty {
                emptyPlaceholder
            } else {
                MacNovelCardGridView(
                    novels: novels,
                    rankOffset: nil,
                    isLoadingMore: isLoadingMoreNovel,
                    onReachEnd: { fetchNovelFeed(reset: false) },
                    onAction: { action in
                        appState.handleNovelAction(action) { id, state in
                            if let idx = novels.firstIndex(where: { $0.id == id }) { novels[idx].isBookmarked = state }
                        }
                    }
                )
            }
        }
    }

    private func feedHeaderBlock(
        artists: [CachedFeedArtist],
        transitionKey: String,
        selection: Binding<MacFeedScopeFilter>,
        onChange: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MacFeedArtistStripView(artists: artists, transitionKey: transitionKey) { artist in
                appState.openArtist(userId: artist.userId, name: artist.name)
            }
            HStack(spacing: 8) {
                ForEach(MacFeedScopeFilter.allCases) { scope in
                    MacFeedPillButton(title: scope.title(language: lang), isSelected: selection.wrappedValue == scope) {
                        guard selection.wrappedValue != scope else { return }
                        withAnimation(.easeInOut(duration: 0.22)) { selection.wrappedValue = scope }
                        onChange()
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 18)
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
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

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
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func mangaWatchlistRow(_ series: PixivWatchlistMangaSeries) -> some View {
        let episodes = mangaEpisodes[series.id] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            watchlistHeader(
                user: series.user,
                title: series.title,
                updated: String(series.lastPublishedContentTimestamp.prefix(10)),
                badge: PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画")
            ) { appState.openMangaSeries(id: series.id, title: series.title) }

            if !episodes.isEmpty {
                MacInfuseArtworkShelf(illusts: episodes, rowHeight: 196, showAuthor: false) { action in
                    appState.handleArtworkAction(action) { id, state in
                        if var list = mangaEpisodes[series.id], let idx = list.firstIndex(where: { $0.id == id }) {
                            list[idx].isBookmarked = state
                            mangaEpisodes[series.id] = list
                        }
                    }
                }
            } else if loadingSeriesKeys.contains("m_\(series.id)") {
                skeletonShelf(height: 196)
            } else {
                fallbackCoverRow(url: series.url ?? "") { appState.openMangaSeries(id: series.id, title: series.title) }
            }
        }
        .padding(14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
    }

    private func novelWatchlistRow(_ series: PixivNovelWatchlistItem) -> some View {
        let episodes = novelEpisodes[series.id] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            watchlistHeader(
                user: series.user,
                title: series.title,
                updated: String(series.lastPublishedContentDatetime.prefix(10)),
                badge: PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说")
            ) { appState.openNovelSeries(id: series.id, title: series.title) }

            if !episodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(episodes) { novel in novelEpisodeCard(novel) }
                    }
                }
            } else if loadingSeriesKeys.contains("n_\(series.id)") {
                skeletonShelf(height: 112)
            } else {
                fallbackCoverRow(url: series.url ?? "") { appState.openNovelSeries(id: series.id, title: series.title) }
            }
        }
        .padding(14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
    }

    private func watchlistHeader(
        user: PixivUser?,
        title: String,
        updated: String,
        badge: String,
        onOpenSeries: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            if let user, user.id > 0 {
                Button { appState.openArtist(userId: user.id, name: user.name) } label: {
                    MacAsyncImageView(urlString: user.profileImageUrls.medium, maxPixelSize: 120, contentMode: .fill)
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 2) {
                Button(action: onOpenSeries) {
                    HStack(spacing: 6) {
                        Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                        Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                HStack(spacing: 8) {
                    if let user, !user.name.isEmpty {
                        Button { appState.openArtist(userId: user.id, name: user.name) } label: {
                            Text(user.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                    if !updated.isEmpty { Text(updated).font(.caption2).foregroundStyle(.tertiary) }
                }
            }
            Spacer(minLength: 8)
            Button(action: onOpenSeries) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(6)
            }.buttonStyle(.plain)
        }
    }

    // Clean novel episode card without duplicate author name or work-count suffix.
    private func novelEpisodeCard(_ novel: PixivNovel) -> some View {
        Button { appState.openNovel(novel) } label: {
            HStack(spacing: 10) {
                MacAsyncImageView(urlString: novel.imageUrls.medium, maxPixelSize: 280, contentMode: .fill)
                    .frame(width: 72, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(novel.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                    if !novel.tags.isEmpty {
                        Text(novel.tags.prefix(3).map { "#\($0.translatedName ?? $0.name)" }.joined(separator: " "))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    HStack(spacing: 10) {
                        if novel.textLength > 0 { Label("\(novel.textLength)", systemImage: "doc.text") }
                        if novel.totalBookmarks > 0 {
                            Label("\(novel.totalBookmarks)", systemImage: novel.isBookmarked ? "heart.fill" : "heart")
                                .foregroundStyle(novel.isBookmarked ? Color.pink : Color.secondary)
                        }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 174, alignment: .leading)
            }
            .padding(10)
            .background(colorScheme == .dark ? Color.white.opacity(0.05) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func skeletonShelf(height: CGFloat) -> some View {
        HStack(spacing: 12) {
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05))
                    .frame(width: 150, height: height)
            }
            Spacer(minLength: 0)
        }
    }

    private func fallbackCoverRow(url: String, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if !url.isEmpty {
                    MacAsyncImageView(urlString: url, maxPixelSize: 320, contentMode: .fill)
                        .frame(width: 80, height: 104).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Text(PixAPL10n.text("view_series", language: lang, fallback: "查看系列详情"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                Spacer()
            }
            .padding(6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Placeholders

    private var loadingPlaceholder: some View {
        VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "tray").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
            Text(PixAPL10n.text("empty_state_meow", language: lang, fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorPlaceholder(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.secondary)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: retry).buttonStyle(.glass)
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }

    private func reloadActiveTab() {
        switch appState.feedTab {
        case .illustManga: fetchIllustFeed(reset: true)
        case .novel: fetchNovelFeed(reset: true)
        case .watchlist: fetchWatchlist(reset: true)
        }
    }

    private func resetAllTabsAndReload() {
        illusts = []; illustNextURL = nil; illustArtists = []; illustHasLoaded = false
        novels = []; novelNextURL = nil; novelArtists = []; novelHasLoaded = false
        mangaWatchlist = []; novelWatchlist = []; mangaEpisodes = [:]; novelEpisodes = [:]
        loadingSeriesKeys = []; watchlistHasLoaded = false; followingPrimedScopeKey = nil
        reloadActiveTab()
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

    private func fetchIllustFeed(reset: Bool) {
        if reset {
            illustTask?.cancel(); illustGen &+= 1; isLoadingIllust = true; isLoadingMoreIllust = false; illustError = nil
        } else {
            guard !isLoadingIllust, !isLoadingMoreIllust, let next = illustNextURL, !next.isEmpty else { return }
            isLoadingMoreIllust = true
        }
        let gen = illustGen; let scope = illustScope; let cursor = reset ? nil : illustNextURL
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot; let scopeKey = expected.scopeKey
        if reset { primeFollowingCacheIfNeeded(scopeKey: scopeKey, expectedScope: expected) }

        illustTask = Task {
            do {
                let resp: PixivIllustsResponse = scope == .friends
                    ? try await rt.api.getMyPixivIllusts(nextURL: cursor)
                    : try await rt.api.getFollowIllusts(restrict: scope.apiRestrict, nextURL: cursor)
                guard !Task.isCancelled else { return }
                let live = resp.illusts.map {
                    CachedFeedArtist(userId: $0.user.id, name: $0.user.name, account: $0.user.account, avatarURL: $0.user.profileImageUrls.medium)
                }
                if reset && scope != .friends { rt.feedArtistCacheStore.recordFeedArtists(live, scopeKey: scopeKey, media: .illustManga) }
                let resolved = rt.feedArtistCacheStore.resolvedAvatars(liveFeedArtists: live, scopeKey: scopeKey, media: .illustManga, limit: FeedArtistCacheStore.macAvatarLimit)
                let filtered = await rt.filterMuted(resp.illusts, allowAI: false)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard illustGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustHasLoaded = true
                    illustNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        illusts = filtered
                        withAnimation(.easeInOut(duration: 0.28)) { illustArtists = resolved }
                    } else {
                        let seen = Set(illusts.map(\.id))
                        illusts.append(contentsOf: filtered.filter { !seen.contains($0.id) })
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard illustGen == gen else { return }
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustHasLoaded = true; illustError = error.localizedDescription
                }
            }
        }
    }

    private func fetchNovelFeed(reset: Bool) {
        if reset {
            novelTask?.cancel(); novelGen &+= 1; isLoadingNovel = true; isLoadingMoreNovel = false; novelError = nil
        } else {
            guard !isLoadingNovel, !isLoadingMoreNovel, let next = novelNextURL, !next.isEmpty else { return }
            isLoadingMoreNovel = true
        }
        let gen = novelGen; let scope = novelScope; let cursor = reset ? nil : novelNextURL
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot; let scopeKey = expected.scopeKey
        if reset { primeFollowingCacheIfNeeded(scopeKey: scopeKey, expectedScope: expected) }

        novelTask = Task {
            do {
                let resp: PixivNovelListResponse = scope == .friends
                    ? try await rt.api.getMyPixivNovels(nextURL: cursor)
                    : try await rt.api.getNovelFollow(restrict: scope.apiRestrict, nextURL: cursor)
                guard !Task.isCancelled else { return }
                let live = resp.novels.map {
                    CachedFeedArtist(userId: $0.user.id, name: $0.user.name, account: $0.user.account, avatarURL: $0.user.profileImageUrls.medium)
                }
                if reset && scope != .friends { rt.feedArtistCacheStore.recordFeedArtists(live, scopeKey: scopeKey, media: .novel) }
                let resolved = rt.feedArtistCacheStore.resolvedAvatars(liveFeedArtists: live, scopeKey: scopeKey, media: .novel, limit: FeedArtistCacheStore.macAvatarLimit)
                let muteSnap = await rt.makeMuteFilterSnapshot()
                let visible = resp.novels.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard novelGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelHasLoaded = true
                    novelNextURL = (!visible.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        novels = visible
                        withAnimation(.easeInOut(duration: 0.28)) { novelArtists = resolved }
                    } else {
                        let seen = Set(novels.map(\.id))
                        novels.append(contentsOf: visible.filter { !seen.contains($0.id) })
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard novelGen == gen else { return }
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelHasLoaded = true
                    novelNextURL = nil; novelError = error.localizedDescription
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
            await MainActor.run {
                guard watchlistGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                novelEpisodes[seriesId] = Array(resp.novels.prefix(10))
            }
        }
    }
}

private extension Result where Failure == Error {
    init(catchingAsync body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
