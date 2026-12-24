import PixAPCore
import SwiftUI
import UIKit

extension UnifiedFeedViewController: UICollectionViewDataSource, UICollectionViewDelegate, WaterfallLayoutDelegate, ArtworkZoomSourceProviding {
    // MARK: - Cold-Start Disk Snapshot Hydration (P1-06)

    private struct FeedDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var artworks: [ArtworkCardItem]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    private func illustSnapshotSlot(for filter: RestrictFilter) -> String {
        "v3_quick_feed_illust_\(filter.apiRestrict)"
    }

    func restoreIllustDiskSnapshotIfAvailable() {
        guard selectedIllustArtist == nil else { return }
        if let snap = NativeFeedDiskCache.load(
            FeedDiskSnapshot.self,
            slot: illustSnapshotSlot(for: illustFilter),
            reapplyContentFilter: true,
            allowAI: false
        ), !snap.artworks.isEmpty {
            artworks = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: snap.artworks)
        }
    }

    // MARK: - Data Fetching

    func fetchIllustFeed(reset: Bool) {
        if reset {
            illustFetchTask?.cancel()
            illustFetchGen += 1
            isFetchingIllust = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if artworks.isEmpty && selectedTab == .illustManga { loadingIndicator.startAnimating() }
        } else {
            guard !isFetchingIllust, let next = artworkNextURL, !next.isEmpty else { return }
            isFetchingIllust = true
        }
        let gen = illustFetchGen
        let filter = illustFilter
        let artistFilter = selectedIllustArtist
        let cursor = reset ? nil : artworkNextURL
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let scopeKey = activeScopeKey()
        let limit = avatarLimit()

        illustFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let core = NativeCoreService.shared
                let mapped: [ArtworkCardItem]
                let nextURL: String?
                var liveArtists: [CachedFeedArtist] = []

                if let artist = artistFilter {
                    let page = await core.fetchUserWorksPage(userId: artist.userId, workType: "illust", nextUrl: cursor)
                    mapped = page.items.filter { !$0.isMuted }
                    nextURL = page.nextUrl
                } else {
                    let resp: PixivIllustsResponse = filter == .friends
                        ? try await api.getMyPixivIllusts(nextURL: cursor)
                        : try await api.getFollowIllusts(restrict: filter.apiRestrict, nextURL: cursor)
                    liveArtists = resp.illusts.map {
                        CachedFeedArtist(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    let filtered = await core.filterMuted(resp.illusts, allowAI: false)
                    mapped = filtered.map { core.cardItem(from: $0) }
                    nextURL = resp.nextUrl
                }
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    guard self.illustFetchGen == gen,
                          PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                    self.isFetchingIllust = false
                    if self.selectedTab == .illustManga { self.loadingIndicator.stopAnimating() }
                    self.illustRefreshControl.endRefreshing()
                    self.artworkNextURL = nextURL
                    if reset {
                        self.artworks = mapped
                    } else {
                        let existing = Set(self.artworks.map(\.id))
                        self.artworks.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                    }
                    var shouldCrossfadeAvatars = false
                    if artistFilter == nil {
                        self.illustArtists = PixAPRuntime.shared.feedArtistCacheStore.resolvedAvatars(
                            liveFeedArtists: liveArtists, scopeKey: scopeKey, media: .illustManga, limit: limit
                        )
                        self.illustArtistsByFilter[filter] = self.illustArtists
                        shouldCrossfadeAvatars = true
                        if reset && !self.artworks.isEmpty {
                            NativeFeedDiskCache.save(
                                FeedDiskSnapshot(artworks: Array(self.artworks.prefix(40))),
                                slot: self.illustSnapshotSlot(for: filter)
                            )
                        }
                    }
                    self.waterfallLayout.invalidateLayout()
                    self.illustCollectionView.reloadData()
                    self.illustCollectionView.layoutIfNeeded()
                    if shouldCrossfadeAvatars {
                        self.illustAvatarStrip.configure(
                            artists: self.illustArtists,
                            selectedArtistId: self.selectedIllustArtist?.userId,
                            language: PixAPRuntime.shared.settings.language,
                            animated: true
                        )
                    }
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.illustFetchGen == gen else { return }
                    self.isFetchingIllust = false
                    if self.selectedTab == .illustManga { self.loadingIndicator.stopAnimating() }
                    self.illustRefreshControl.endRefreshing()
                    if self.artworks.isEmpty && self.selectedTab == .illustManga {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchIllustFeed(reset: true)
                        }
                    }
                }
            }
        }
    }

    func fetchNovelFeed(reset: Bool) {
        if reset {
            novelFetchTask?.cancel()
            novelFetchGen += 1
            isFetchingNovel = true
            novelModel.isLoading = true
            novelModel.errorMessage = nil
            novelModel.hasMore = false
        } else {
            guard !isFetchingNovel, let next = novelNextURL, !next.isEmpty else { return }
            isFetchingNovel = true
            novelModel.isLoading = true
        }
        let gen = novelFetchGen
        let filter = novelFilter
        let artistFilter = selectedNovelArtist
        let cursor = reset ? nil : novelNextURL
        let scopeKey = activeScopeKey()
        let limit = avatarLimit()

        novelFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivNovelListResponse
                if let artist = artistFilter {
                    resp = try await api.getUserNovels(userId: artist.userId, nextURL: cursor)
                } else if filter == .friends {
                    resp = try await api.getMyPixivNovels(nextURL: cursor)
                } else {
                    resp = try await api.getNovelFollow(restrict: filter.apiRestrict, nextURL: cursor)
                }
                guard !Task.isCancelled else { return }
                let liveArtists = resp.novels.map {
                    CachedFeedArtist(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                }
                let visible = NovelContentFilter.filterNovels(resp.novels, allowAI: false)
                await MainActor.run {
                    guard self.novelFetchGen == gen else { return }
                    self.isFetchingNovel = false
                    self.novelModel.isLoading = false
                    self.novelNextURL = resp.nextUrl
                    self.novelModel.hasMore = !visible.isEmpty && (resp.nextUrl?.isEmpty == false)
                    if reset {
                        self.novelModel.novels = visible
                    } else {
                        let existing = Set(self.novelModel.novels.map(\.id))
                        self.novelModel.novels.append(contentsOf: visible.filter { !existing.contains($0.id) })
                    }
                    if artistFilter == nil {
                        self.novelArtists = PixAPRuntime.shared.feedArtistCacheStore.resolvedAvatars(
                            liveFeedArtists: liveArtists, scopeKey: scopeKey, media: .novel, limit: limit
                        )
                        self.novelArtistsByFilter[filter] = self.novelArtists
                    }
                    self.novelAvatarStrip.configure(
                        artists: self.novelArtists,
                        selectedArtistId: self.selectedNovelArtist?.userId,
                        language: PixAPRuntime.shared.settings.language,
                        animated: true
                    )
                    self.updateEmptyState()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.novelFetchGen == gen else { return }
                    self.isFetchingNovel = false
                    self.novelModel.isLoading = false
                    self.novelModel.hasMore = false
                    if self.novelModel.novels.isEmpty {
                        self.novelModel.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    func fetchWatchlist(reset: Bool = true) {
        if reset {
            watchlistFetchTask?.cancel()
            watchlistFetchGen += 1
            isFetchingWatchlist = true
            isLoadingMoreWatchlist = false
            watchlistEpisodeStates.removeAll()
            errorStateView.hide()
            emptyLabel.isHidden = true
            if watchlistRows.isEmpty && selectedTab == .watchlist { loadingIndicator.startAnimating() }
        } else {
            guard !isFetchingWatchlist, !isLoadingMoreWatchlist,
                  (watchlistMangaNextURL?.isEmpty == false || watchlistNovelNextURL?.isEmpty == false) else { return }
            isLoadingMoreWatchlist = true
        }
        let gen = watchlistFetchGen
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let mangaCursor = reset ? nil : watchlistMangaNextURL
        let novelCursor = reset ? nil : watchlistNovelNextURL
        let fetchManga = reset || (mangaCursor?.isEmpty == false)
        let fetchNovel = reset || (novelCursor?.isEmpty == false)

        watchlistFetchTask = Task { [weak self] in
            guard let self else { return }
            let api = PixAPRuntime.shared.api

            let mangaResult: Result<PixivWatchlistMangaResponse, Error>? = fetchManga
                ? await { do { return .success(try await api.getWatchlistManga(nextURL: mangaCursor)) } catch { return .failure(error) } }()
                : nil
            let novelResult: Result<PixivNovelWatchlistResponse, Error>? = fetchNovel
                ? await { do { return .success(try await api.getWatchlistNovel(nextURL: novelCursor)) } catch { return .failure(error) } }()
                : nil
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard self.watchlistFetchGen == gen,
                      PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                self.isFetchingWatchlist = false
                self.isLoadingMoreWatchlist = false
                if self.selectedTab == .watchlist { self.loadingIndicator.stopAnimating() }
                self.watchlistRefreshControl.endRefreshing()

                var anySuccess = false
                var firstError: Error?

                if let mangaResult {
                    switch mangaResult {
                    case .success(let resp):
                        anySuccess = true
                        self.watchlistMangaNextURL = resp.nextUrl
                        if reset {
                            self.watchlistMangaSeries = resp.series
                        } else {
                            let seen = Set(self.watchlistMangaSeries.map(\.id))
                            self.watchlistMangaSeries.append(contentsOf: resp.series.filter { !seen.contains($0.id) })
                        }
                    case .failure(let err):
                        firstError = firstError ?? err
                    }
                }
                if let novelResult {
                    switch novelResult {
                    case .success(let resp):
                        anySuccess = true
                        self.watchlistNovelNextURL = resp.nextUrl
                        if reset {
                            self.watchlistNovelSeries = resp.series
                        } else {
                            let seen = Set(self.watchlistNovelSeries.map(\.id))
                            self.watchlistNovelSeries.append(contentsOf: resp.series.filter { !seen.contains($0.id) })
                        }
                    case .failure(let err):
                        firstError = firstError ?? err
                    }
                }

                if anySuccess {
                    // Preserve already-loaded episode caches on pagination append; reset clears them cleanly.
                    var existingByKey: [String: WatchlistRow] = [:]
                    if !reset {
                        for row in self.watchlistRows { existingByKey[row.key] = row }
                    }
                    let mangaRows: [WatchlistRow] = self.watchlistMangaSeries.map { s in
                        let k = "m_\(s.id)"
                        return existingByKey[k] ?? .manga(s, episodes: [], loading: false)
                    }
                    let novelRows: [WatchlistRow] = self.watchlistNovelSeries.map { s in
                        let k = "n_\(s.id)"
                        return existingByKey[k] ?? .novel(s, episodes: [], loading: false)
                    }
                    self.watchlistRows = mangaRows + novelRows
                    self.watchlistCollectionView.reloadData()
                    self.updateEmptyState()
                    self.preloadDisplayedWatchlistHead()
                } else if let err = firstError {
                    if self.watchlistRows.isEmpty && self.selectedTab == .watchlist {
                        self.errorStateView.show(message: err.localizedDescription) { [weak self] in
                            self?.fetchWatchlist(reset: true)
                        }
                    } else if reset {
                        NativeHUD.showError(err.localizedDescription)
                    }
                }
            }
        }
    }

    func preloadDisplayedWatchlistHead() {
        for row in displayedWatchlistRows.prefix(3) {
            loadWatchlistEpisodesIfNeeded(for: row.key)
        }
    }

    private func reloadDisplayedWatchlistRow(forKey key: String) {
        if let dispIdx = displayedWatchlistRows.firstIndex(where: { $0.key == key }) {
            watchlistCollectionView.reloadItems(at: [IndexPath(item: dispIdx, section: 0)])
        }
    }

    private func loadWatchlistEpisodesIfNeeded(for key: String) {
        let state = watchlistEpisodeStates[key] ?? .idle
        guard state == .idle,
              let idx = watchlistRows.firstIndex(where: { $0.key == key }) else { return }
        let gen = watchlistFetchGen
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        watchlistEpisodeStates[key] = .loading

        switch watchlistRows[idx] {
        case .manga(let series, _, _):
            watchlistRows[idx] = .manga(series, episodes: [], loading: true)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let resp = try await PixAPRuntime.shared.api.getIllustSeries(seriesId: series.id)
                    let core = NativeCoreService.shared
                    // P0-03: Apply full mute & 4-dimension content filter BEFORE capping to 10 episodes.
                    let filtered = await core.filterMuted(resp.illusts, allowAI: true)
                    let cards = Array(filtered.prefix(10)).map { core.cardItem(from: $0, allowAI: true) }
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen,
                              PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                        self.watchlistEpisodeStates[key] = .loaded
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .manga(series, episodes: cards, loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                } catch {
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen else { return }
                        self.watchlistEpisodeStates[key] = .failed
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .manga(series, episodes: [], loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                }
            }
        case .novel(let series, _, _):
            watchlistRows[idx] = .novel(series, episodes: [], loading: true)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: series.id)
                    let core = NativeCoreService.shared
                    // P0-03: Apply full NovelContentFilter & per-work coverMaskMode BEFORE capping to 10 episodes.
                    let filtered = NovelContentFilter.filterNovels(resp.novels, allowAI: true)
                    let cards: [InfuseNovelShelfCard] = Array(filtered.prefix(10)).map { nov in
                        let (p, u) = core.resolveLocalOrRemote(nov.imageUrls.medium)
                        let maskMode = NovelContentFilter.coverMaskMode(for: nov, allowAI: true)
                        return InfuseNovelShelfCard(
                            id: nov.id, title: nov.title, authorName: nov.user.name,
                            coverURL: u, coverPath: p, progress: nil,
                            badgeText: "\(nov.textLength)字", isNsfw: nov.xRestrict > 0,
                            coverMaskMode: maskMode
                        )
                    }
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen,
                              PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                        self.watchlistEpisodeStates[key] = .loaded
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .novel(series, episodes: cards, loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                } catch {
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen else { return }
                        self.watchlistEpisodeStates[key] = .failed
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .novel(series, episodes: [], loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                }
            }
        }
    }

    func bindAvatarStripCallbacks(_ strip: FeedArtistAvatarStripView, media: FeedAvatarMediaKind) {
        strip.onSelectAllFeed = { [weak self] in
            guard let self else { return }
            let lang = PixAPRuntime.shared.settings.language
            if media == .illustManga {
                self.selectedIllustArtist = nil
                self.illustAvatarStrip.configure(artists: self.illustArtists, selectedArtistId: nil, language: lang, animated: false)
                self.fetchIllustFeed(reset: true)
            } else {
                self.selectedNovelArtist = nil
                self.novelAvatarStrip.configure(artists: self.novelArtists, selectedArtistId: nil, language: lang, animated: false)
                self.fetchNovelFeed(reset: true)
            }
        }
        strip.onSelectArtist = { [weak self] artist in
            guard let self else { return }
            let lang = PixAPRuntime.shared.settings.language
            if media == .illustManga {
                self.selectedIllustArtist = artist
                self.illustAvatarStrip.configure(artists: self.illustArtists, selectedArtistId: artist.userId, language: lang, animated: false)
                self.fetchIllustFeed(reset: true)
            } else {
                self.selectedNovelArtist = artist
                self.novelAvatarStrip.configure(artists: self.novelArtists, selectedArtistId: artist.userId, language: lang, animated: false)
                self.fetchNovelFeed(reset: true)
            }
        }
        strip.onOpenArtistProfile = { [weak self, weak strip] artist in
            self?.openAuthorProfile(userId: artist.userId, name: artist.name, avatarRef: artist.avatarURL) {
                strip?.sourceAvatarView(forUserId: artist.userId)
            }
        }
        strip.onTapAllFollowing = { [weak self] in
            self?.openAllFollowing()
        }
    }

    private func openAllFollowing() {
        Task { @MainActor [weak self] in
            guard let self,
                  let uid = PixAPRuntime.shared.auth.activeScopeSnapshot.userId.flatMap(Int.init), uid > 0 else {
                self?.onRequestLogin?()
                return
            }
            let name = (await PixAPRuntime.shared.auth.activeAccount()?.name) ?? ""
            let vc = UserFollowingListViewController(userId: uid, userName: name, isMe: true, mode: .following)
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            self.present(nav, animated: true)
        }
    }

    func openAuthor(user: PixivUser, sourceProvider: (() -> UIView?)? = nil) {
        openAuthorProfile(userId: user.id, name: user.name, avatarRef: user.profileImageUrls.medium, sourceProvider: sourceProvider)
    }

    private func openAuthorProfile(userId: Int, name: String, avatarRef: String?, sourceProvider: (() -> UIView?)? = nil) {
        guard userId > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(avatarRef)
        let vc = UserProfileViewController(userId: userId, initialName: name, initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: true)
        PixAPProfileZoomPresenter.present(vc, userId: userId, from: self, explicitSourceProvider: sourceProvider)
    }

    func openNovel(_ novel: PixivNovel) {
        PixAPNovelZoomPresenter.present(novelId: novel.id, preloadedNovel: novel, from: self, sourceGroup: "feed_novel")
    }

    func openNovelSeries(_ seriesId: Int, sourceProvider: (() -> UIView?)? = nil) {
        guard seriesId > 0 else { return }
        PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: seriesId, from: self, sourceViewProvider: sourceProvider)
    }

    private func openMangaSeries(seriesId: Int, title: String, sourceProvider: (() -> UIView?)? = nil) {
        PixAPSeriesZoomPresenter.presentMangaSeries(
            seriesId: seriesId, title: title, initialWatchlisted: true, from: self, sourceViewProvider: sourceProvider
        )
    }

    func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        let empty: Bool
        let fetching: Bool
        switch selectedTab {
        case .illustManga:
            empty = artworks.isEmpty
            fetching = isFetchingIllust
        case .novel:
            emptyLabel.isHidden = true
            return
        case .watchlist:
            empty = displayedWatchlistRows.isEmpty
            fetching = isFetchingWatchlist
        }
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !isLoggedIn || !empty || fetching || !errorStateView.isHidden
    }

    func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    @objc func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) {
                refreshLocalizedChrome()
                novelModel.revision &+= 1
            }
            if cat.requiresLayoutRefresh && !cat.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                illustCollectionView.reloadData()
                return
            }
            guard cat.requiresFeedRefetch else { return }
        }
        if view.window != nil {
            refreshActiveTab(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc func handleBookmarkDidChange(_ note: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        if FeedBookmarkSyncTracker.patch(
            items: &artworks, id: event.illustId, isBookmarked: event.isBookmarked,
            collectionView: illustCollectionView, section: IllustSection.artworks.rawValue
        ) {
            activePager?.updateItems(artworks)
        }
    }

    @objc func handleNovelBookmarkDidChange(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        for idx in novelModel.novels.indices where novelModel.novels[idx].id == nid {
            novelModel.novels[idx].isBookmarked = bookmarked
        }
    }

    private func toggleArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self, let idx = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.artworks[idx]
            let next = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            self.artworks[idx] = old.withBookmarked(next)
            let ip = IndexPath(item: idx, section: IllustSection.artworks.rawValue)
            (self.illustCollectionView.cellForItem(at: ip) as? ArtworkGridCell)?.updateBookmarked(next, animated: true)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
            } else {
                FeedBookmarkSyncTracker.patch(
                    items: &self.artworks, id: id, isBookmarked: decision.targetState,
                    collectionView: self.illustCollectionView, section: IllustSection.artworks.rawValue
                )
            }
        }
    }

    func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id, bookmarked: target, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope
                )
                if target {
                    NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                        novelId: novel.id, tags: novel.tags, isBookmarked: true, expectedScope: expectedScope, runtime: rt
                    )
                } else {
                    NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(
                        novelId: novel.id, expectedScope: expectedScope, runtime: rt
                    )
                }
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .pixapNovelBookmarkDidChange, object: nil,
                        userInfo: ["novelId": novel.id, "bookmarked": target, "restrict": isPrivate ? "private" : "public"]
                    )
                    if isPrivate && target { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }

    // MARK: - UICollectionViewDataSource / Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        collectionView === illustCollectionView ? IllustSection.allCases.count : 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === watchlistCollectionView { return displayedWatchlistRows.count }
        switch IllustSection(rawValue: section) {
        case .avatarStrip: return 1
        case .artworks: return artworks.count
        case .none: return 0
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === watchlistCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID, for: indexPath
            ) as! InfuseHorizontalShelfCollectionCell
            let row = displayedWatchlistRows[indexPath.item]
            let settings = PixAPRuntime.shared.settings
            let isWide = view.bounds.width >= 600
            let additional = additionalSafeAreaInsets.left
            let effectiveLeft = max(max(0, view.safeAreaInsets.left - additional), additional)
            let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
            let systemRight = max(0, view.safeAreaInsets.right - additionalSafeAreaInsets.right)
            cell.shelfView.updateHorizontalInset(effectiveLeft + side, trailing: systemRight + side)
            switch row {
            case .manga(let series, let episodes, let loading):
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(series.user.profileImageUrls.medium)
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: series.title,
                        subtitle: series.user.name,
                        avatarURL: u, avatarPath: p, showsChevron: true,
                        translatableTitle: true
                    ),
                    items: episodes.map { .artwork($0) },
                    tileSize: isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone,
                    adaptiveAspectWidth: true,
                    nsfwMode: settings.nsfwDisplayMode.rawValue,
                    showAIBadge: settings.feedAIBadge,
                    pureImageMode: config.pureImageMode,
                    hideCardAuthorName: true,
                    hasMore: episodes.isEmpty, isLoadingMore: loading
                )
                cell.shelfView.onTapHeader = { [weak self, weak cell] in
                    self?.openMangaSeries(seriesId: series.id, title: series.title) { cell?.shelfView.headerTransitionView }
                }
                cell.shelfView.onTapAvatar = { [weak self, weak cell] in
                    self?.openAuthor(user: series.user) { cell?.shelfView.avatarTransitionView }
                }
                cell.shelfView.onToggleArtworkBookmark = { [weak self] art in
                    self?.toggleWatchlistArtworkBookmark(id: art.id)
                }
                cell.shelfView.onPrivateArtworkBookmark = { [weak self] art in
                    self?.toggleWatchlistArtworkBookmark(id: art.id, forcePrivate: true, showPrivateTip: true)
                }
                cell.shelfView.onSelectArtwork = { [weak self] _, idx in
                    guard let self, episodes.indices.contains(idx) else { return }
                    let pager = ArtworkPagerViewController(
                        items: episodes, initialIndex: idx,
                        nsfwMode: self.config.effectiveNsfwMode, zoomSource: self
                    )
                    pager.modalPresentationStyle = .fullScreen
                    let zoomOptions = pager.makeZoomOptions()
                    pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
                        guard let self, let pager else { return nil }
                        return self.sourceImageView(forArtworkID: pager.currentArtworkID)
                    }
                    self.activePager = pager
                    self.present(pager, animated: true)
                }
            case .novel(let series, let episodes, let loading):
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(series.user?.profileImageUrls.medium)
                let authorBase = series.user?.name ?? ""
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: series.title,
                        subtitle: authorBase.isEmpty ? nil : authorBase,
                        avatarURL: u, avatarPath: p, showsChevron: true,
                        translatableTitle: true
                    ),
                    items: episodes.map { .novel($0) },
                    tileSize: isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone,
                    nsfwMode: settings.nsfwDisplayMode.rawValue,
                    hideCardAuthorName: true,
                    hasMore: episodes.isEmpty, isLoadingMore: loading
                )
                cell.shelfView.onTapHeader = { [weak self, weak cell] in
                    self?.openNovelSeries(series.id) { cell?.shelfView.headerTransitionView }
                }
                if let user = series.user {
                    cell.shelfView.onTapAvatar = { [weak self, weak cell] in
                        self?.openAuthor(user: user) { cell?.shelfView.avatarTransitionView }
                    }
                }
                cell.shelfView.onSelectNovel = { [weak self] card, _ in
                    guard let self else { return }
                    PixAPNovelZoomPresenter.present(
                        novelId: card.id,
                        preloadedNovel: nil,
                        allowAI: true,
                        from: self,
                        explicitSourceProvider: { [weak self] in self?.sourceNovelView(forNovelID: card.id) }
                    )
                }
            }
            return cell
        }

        switch IllustSection(rawValue: indexPath.section) {
        case .avatarStrip:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: FeedArtistAvatarStripCollectionCell.reuseID, for: indexPath
            ) as! FeedArtistAvatarStripCollectionCell
            cell.host(illustAvatarStrip)
            illustAvatarStrip.updateHorizontalInset(waterfallLayout.sectionInsets.left, trailing: waterfallLayout.sectionInsets.right)
            return cell

        case .artworks:
            let item = artworks[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath
            ) as! ArtworkGridCell
            cell.configure(
                with: item, config: config,
                onToggleBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id) },
                onPrivateBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id, forcePrivate: true, showPrivateTip: true) }
            )
            return cell

        case .none:
            return UICollectionViewCell()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard collectionView === illustCollectionView,
              IllustSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: artworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let zoomOptions = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if collectionView === watchlistCollectionView {
            let visible = displayedWatchlistRows
            if visible.indices.contains(indexPath.item) {
                loadWatchlistEpisodesIfNeeded(for: visible[indexPath.item].key)
            }
            if indexPath.item >= max(0, visible.count - 3) {
                fetchWatchlist(reset: false)
            }
            return
        }
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if IllustSection(rawValue: indexPath.section) == .artworks,
           indexPath.item >= max(0, artworks.count - 6) {
            fetchIllustFeed(reset: false)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    private func toggleWatchlistArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            var foundRowIdx: Int?
            var foundEpIdx: Int?
            var targetSeriesId: Int?
            for (rIdx, row) in self.watchlistRows.enumerated() {
                if case .manga(let series, let eps, _) = row, let eIdx = eps.firstIndex(where: { $0.id == id }) {
                    foundRowIdx = rIdx; foundEpIdx = eIdx; targetSeriesId = series.id; break
                }
            }
            guard let rIdx = foundRowIdx, let eIdx = foundEpIdx, let seriesId = targetSeriesId,
                  case .manga(let series, var eps, let loading) = self.watchlistRows[rIdx] else { return }
            let old = eps[eIdx]
            let next = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            eps[eIdx] = old.withBookmarked(next)
            self.watchlistRows[rIdx] = .manga(series, episodes: eps, loading: loading)
            self.reloadDisplayedWatchlistRow(forKey: "m_\(series.id)")
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            if confirmed == true, showPrivateTip, forcePrivate == true {
                PrivateBookmarkFeedback.showPrivateBookmarkedTip()
            } else if decision.shouldApply {
                // P0-01: Re-locate row by stable seriesId & artwork id — never index by stale pre-await rIdx!
                if let liveRowIdx = self.watchlistRows.firstIndex(where: {
                    if case .manga(let s, _, _) = $0 { return s.id == seriesId }
                    return false
                }), case .manga(let liveSeries, var liveEps, let liveLoading) = self.watchlistRows[liveRowIdx],
                   let liveEpIdx = liveEps.firstIndex(where: { $0.id == id }) {
                    liveEps[liveEpIdx] = liveEps[liveEpIdx].withBookmarked(decision.targetState)
                    self.watchlistRows[liveRowIdx] = .manga(liveSeries, episodes: liveEps, loading: liveLoading)
                    self.reloadDisplayedWatchlistRow(forKey: "m_\(liveSeries.id)")
                }
                if decision.showError {
                    let lang = PixAPRuntime.shared.settings.language
                    NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
                }
            }
        }
    }

    // MARK: - WaterfallLayoutDelegate & Watchlist Flow Sizing

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        switch IllustSection(rawValue: indexPath.section) {
        case .avatarStrip:
            // Avatar strip (84pt full-bleed) + 10pt top gap + 44pt filter bar + 2pt (plus 8pt inter-section = 10pt bottom gap)
            return FeedArtistAvatarStripView.preferredHeight + 56
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
            return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        case .none:
            return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        switch IllustSection(rawValue: section) {
        case .avatarStrip: return 1
        case .artworks: return max(1, config.columns)
        case .none: return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        IllustSection(rawValue: section) == .avatarStrip
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        if selectedTab == .watchlist {
            for cell in watchlistCollectionView.visibleCells {
                if let shelf = cell as? InfuseHorizontalShelfCollectionCell,
                   let v = PixAPZoomTransitionValidator.validSourceView(
                       shelf.shelfView.sourceImageView(forArtworkID: id),
                       in: win
                   ) {
                    return v
                }
            }
            return nil
        }
        guard let idx = artworks.firstIndex(where: { $0.id == id }),
              let cell = illustCollectionView.cellForItem(
                  at: IndexPath(item: idx, section: IllustSection.artworks.rawValue)
              ) as? ArtworkGridCell else { return nil }
        return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
    }

    func sourceNovelView(forNovelID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        for cell in watchlistCollectionView.visibleCells {
            if let shelf = cell as? InfuseHorizontalShelfCollectionCell,
               let v = PixAPZoomTransitionValidator.validSourceView(
                   shelf.shelfView.sourceNovelView(forNovelID: id), in: win
               ) {
                return v
            }
        }
        return nil
    }

    func requestMoreArtworksForPager() {
        if selectedTab == .illustManga { fetchIllustFeed(reset: false) }
    }
}

extension UnifiedFeedViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let isWide = collectionView.bounds.width >= 600
        // Manga and novel watchlist rows share one tile height, so shelf
        // rows never change height as they alternate in the list.
        let tileH = (isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone).height
        return CGSize(width: max(200, collectionView.bounds.width), height: InfuseHorizontalShelfCollectionCell.preferredHeight(tileHeight: tileH, hasAvatar: true))
    }
}

private struct FeedAvatarStripHostRepresentable: UIViewRepresentable {
    let stripView: FeedArtistAvatarStripView
    func makeUIView(context: Context) -> FeedArtistAvatarStripView { stripView }
    func updateUIView(_ uiView: FeedArtistAvatarStripView, context: Context) {}
}

struct UnifiedNovelFeedListView: View {
    @ObservedObject var model: UnifiedFeedViewController.NovelFeedModel
    let avatarStrip: FeedArtistAvatarStripView
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRefresh: () async -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: max(0, model.topInset))
                        .id("feed_novel_top_anchor")

                    FeedAvatarStripHostRepresentable(stripView: avatarStrip)
                        .frame(height: FeedArtistAvatarStripView.preferredHeight)

                    // 10pt top gap + 44pt floating filter bar + 10pt bottom gap
                    Color.clear.frame(height: 64)

                    Group {
                        if model.novels.isEmpty && model.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 44)
                        } else if let err = model.errorMessage, model.novels.isEmpty {
                            VStack(spacing: 12) {
                                Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry).buttonStyle(.borderedProminent)
                            }.frame(maxWidth: .infinity).padding(.top, 48).padding(.horizontal, 24)
                        } else if model.novels.isEmpty {
                            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 64)
                        } else {
                            let novelSpacing = model.gridSpacing
                            let cols = model.isWideLayout
                                ? [GridItem(.flexible(), spacing: novelSpacing, alignment: .top), GridItem(.flexible(), spacing: novelSpacing, alignment: .top)]
                                : [GridItem(.flexible())]
                            LazyVGrid(columns: cols, spacing: novelSpacing) {
                                ForEach(model.novels, id: \.id) { novel in
                                    NovelCardRowView(
                                        novel: novel, allowAI: false, isLargeCover: model.isWideLayout, zoomSourceGroup: "feed_novel",
                                        onTap: { onTapNovel(novel) }, onTapAuthor: { onTapAuthor(novel) },
                                        onTapSeries: onTapSeries, onToggleBookmark: { onToggleBookmark(novel, $0) }
                                    )
                                    .onAppear {
                                        if novel.id == model.novels.last?.id && model.hasMore && !model.isLoading { onLoadMore() }
                                    }
                                }
                            }
                            .padding(.leading, model.horizontalLeadingInset)
                            .padding(.trailing, model.horizontalTrailingInset)
                            if model.isLoading && !model.novels.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16) }
                        }
                    }
                    .padding(.bottom, max(20, model.bottomInset + 12))
                }
            }
            .refreshable { await onRefresh() }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                onScrollOffsetChanged(newOffset)
            }
            .onChange(of: model.scrollToTopToken) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("feed_novel_top_anchor", anchor: .top)
                }
            }
        }
    }
}
