import PixAPCore
import SwiftUI
import UIKit

private func novelHubL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelHubL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelHubL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Novel Hub ViewModel

@MainActor
final class NovelHubViewModel: ObservableObject {
    // 用户决策：轻小说排行榜按内容过滤策略（r18FilterRule / r18gFilterRule / aiFilterRule）隐藏对应限制级或 AI 榜单。
    static var rankingModes: [(key: String, title: String)] {
        let settings = PixAPRuntime.shared.settings
        let lang = settings.language
        let hideR18 = settings.r18FilterRule == .hide
        let hideR18G = settings.r18gFilterRule == .hide
        let hideAI = settings.aiFilterRule == .hide

        var modes: [(key: String, title: String)] = [
            ("day", PixAPL10n.rankingModeTitle(key: "day", language: lang)),
            ("day_male", PixAPL10n.rankingModeTitle(key: "day_male", language: lang)),
            ("day_female", PixAPL10n.rankingModeTitle(key: "day_female", language: lang)),
            ("week", PixAPL10n.rankingModeTitle(key: "week", language: lang)),
        ]
        if !hideAI {
            modes.append(("week_ai", "AI"))
        }
        if !hideAI && !hideR18 {
            modes.append(("week_ai_r18", "AI R-18"))
        }
        if !hideR18 {
            modes.append(("day_r18", PixAPL10n.text("manga_rank_day_r18", language: lang, fallback: "R-18 日榜")))
            modes.append(("week_r18", PixAPL10n.text("manga_rank_week_r18", language: lang, fallback: "R-18 周榜")))
        }
        if !hideR18G {
            modes.append(("week_r18g", "R-18G"))
        }
        return modes
    }

    var currentRankingModeKey: String {
        let modes = Self.rankingModes
        guard !modes.isEmpty else { return "day" }
        return modes[min(max(0, selectedRankModeIndex), modes.count - 1)].key
    }

    @Published var selectedTab: Int = 0 // 0=推荐, 1=排行, 2=动态, 3=搜索
    @Published private(set) var filterRevision: Int = 0

    // Recommended
    @Published var recommended: [PixivNovel] = []
    @Published var recommendedNextURL: String?
    @Published var loadingRecommended = false
    @Published var recommendedError: String?

    // Ranking
    @Published var selectedRankModeIndex: Int = 0
    @Published var rankDate: Date?
    @Published var ranking: [PixivNovel] = []
    @Published var rankingNextURL: String?
    @Published var loadingRanking = false
    @Published var rankingError: String?
    private var rankingGeneration = 0
    private var lastLoadedRankingModeKey: String?

    // QuickView / Dynamic (0=收藏, 1=关注动态, 2=书签, 3=追更；用户决策：小说历史已整合至「历史记录」页面)
    @Published var selectedQuickSubTab: Int = 0
    @Published var bookmarkPrivate: Bool = false
    @Published var bookmarkedNovels: [PixivNovel] = []
    @Published var bookmarkedNextURL: String?
    @Published var quickBookmarksError: String?
    @Published var followNovels: [PixivNovel] = []
    @Published var followNextURL: String?
    @Published var quickFollowError: String?
    @Published var markedNovels: [PixivMarkedNovel] = []
    @Published var markersNextURL: String?
    @Published var quickMarkersError: String?
    @Published var watchlistSeries: [PixivNovelWatchlistItem] = []
    @Published var watchlistNextURL: String?
    @Published var quickWatchlistError: String?
    @Published var loadingQuick = false
    @Published var loadingMoreQuick = false
    private var recommendedGeneration = 0
    private var quickGeneration = 0
    private var lastBookmarkPrivateLoaded: Bool?
    private var isHubVisible = false
    private var bookmarksNeedsRefresh = false
    private var watchlistNeedsRefresh = false
    private var watchlistMutationVersion: UInt64 = 0
    private var removedWatchlistVersionById: [Int: UInt64] = [:]
    private var markerMutationVersion: UInt64 = 0
    private var removedMarkerVersionById: [Int: UInt64] = [:]
    private var bookmarkInFlightTokens: [Int: UUID] = [:]
    private var removingMarkerIds: Set<Int> = []
    private var lastAccountScope = NovelSeriesLastReadStore.currentScopeSnapshot()
    // Retain raw server pages so lifting a mute/content filter restores previously hidden entries without refetching.
    private var rawRecommended: [PixivNovel] = []
    private var rawRanking: [PixivNovel] = []
    private var rawBookmarkedNovels: [PixivNovel] = []
    private var rawFollowNovels: [PixivNovel] = []
    private var rawMarkedNovels: [PixivMarkedNovel] = []
    private var rawWatchlistSeries: [PixivNovelWatchlistItem] = []
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let settingsObs = center.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cats = AppSettingsStore.changeCategory(from: note)
            guard cats.contains(.contentFilter) || cats.contains(.language) else { return }
            MainActor.assumeIsolated {
                self?.handleContentPolicyOrMuteChanged()
            }
        }
        let muteObs = center.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleContentPolicyOrMuteChanged()
            }
        }
        let bookmarkObs = center.addObserver(
            forName: .pixapNovelBookmarkDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let nid = note.userInfo?["novelId"] as? Int,
                  let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            let restrict = note.userInfo?["restrict"] as? String
            MainActor.assumeIsolated {
                self?.handleBookmarkNotification(novelId: nid, bookmarked: bookmarked, restrict: restrict)
            }
        }
        let watchlistObs = center.addObserver(
            forName: .pixapNovelWatchlistDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let seriesId = note.userInfo?["seriesId"] as? Int,
                  let added = note.userInfo?["added"] as? Bool else { return }
            MainActor.assumeIsolated {
                self?.handleWatchlistDidChange(seriesId: seriesId, added: added)
            }
        }
        let accountObs = center.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAccountDidChange()
            }
        }
        lifecycleObservers = [settingsObs, muteObs, bookmarkObs, watchlistObs, accountObs]
    }

    private func handleAccountDidChange() {
        let liveScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        guard !liveScope.matchesActiveSession(lastAccountScope) else { return }
        lastAccountScope = liveScope
        recommendedGeneration += 1
        rankingGeneration += 1
        quickGeneration += 1
        recommended = []; rawRecommended = []; recommendedNextURL = nil; recommendedError = nil; loadingRecommended = false
        ranking = []; rawRanking = []; rankingNextURL = nil; rankingError = nil; loadingRanking = false; lastLoadedRankingModeKey = nil
        bookmarkedNovels = []; rawBookmarkedNovels = []; bookmarkedNextURL = nil; quickBookmarksError = nil; lastBookmarkPrivateLoaded = nil
        followNovels = []; rawFollowNovels = []; followNextURL = nil; quickFollowError = nil
        markedNovels = []; rawMarkedNovels = []; markersNextURL = nil; quickMarkersError = nil
        watchlistSeries = []; rawWatchlistSeries = []; watchlistNextURL = nil; quickWatchlistError = nil
        bookmarksNeedsRefresh = false; watchlistNeedsRefresh = false; watchlistMutationVersion &+= 1; removedWatchlistVersionById.removeAll()
        markerMutationVersion &+= 1; removedMarkerVersionById.removeAll()
        bookmarkInFlightTokens.removeAll(); removingMarkerIds.removeAll()
        loadingQuick = false; loadingMoreQuick = false
        if isHubVisible {
            loadInitialIfNeeded(for: selectedTab)
        }
    }

    private func handleContentPolicyOrMuteChanged() {
        let modes = Self.rankingModes
        let clampedIdx = min(max(0, selectedRankModeIndex), max(0, modes.count - 1))
        let previousMode = lastLoadedRankingModeKey
        if selectedRankModeIndex != clampedIdx {
            selectedRankModeIndex = clampedIdx
        }
        let nextMode = currentRankingModeKey
        recommended = NovelContentFilter.filterNovels(rawRecommended)
        ranking = NovelContentFilter.filterNovels(rawRanking, allowAI: nextMode.contains("_ai"))
        bookmarkedNovels = NovelContentFilter.filterNovels(rawBookmarkedNovels)
        followNovels = NovelContentFilter.filterNovels(rawFollowNovels)
        markedNovels = rawMarkedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
        watchlistSeries = rawWatchlistSeries.filter { NovelContentFilter.shouldDisplayWatchlistItem($0) }
        filterRevision &+= 1
        if let previousMode, previousMode != nextMode, selectedTab == 1 {
            ranking = []; rawRanking = []; rankingNextURL = nil
            Task { await refreshRanking() }
        }
    }

    func prepareForBookmarkRestrictSwitch() {
        bookmarkedNovels = []; rawBookmarkedNovels = []
        bookmarkedNextURL = nil; quickBookmarksError = nil; loadingQuick = true; loadingMoreQuick = false
    }

    func prepareForRankingModeChange() {
        ranking = []; rawRanking = []; rankingNextURL = nil; rankingError = nil; loadingRanking = true
    }

    deinit {
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func handleHubAppear() {
        isHubVisible = true
        if bookmarksNeedsRefresh && selectedTab == 2 && selectedQuickSubTab == 0 {
            bookmarksNeedsRefresh = false
            Task { await refreshQuickView() }
        } else if watchlistNeedsRefresh && selectedTab == 2 && selectedQuickSubTab == 3 {
            watchlistNeedsRefresh = false
            Task { await refreshQuickView() }
        }
    }

    private func handleBookmarkNotification(novelId: Int, bookmarked: Bool, restrict: String?) {
        applyLocalBookmark(novelId: novelId, bookmarked: bookmarked)
        guard let loadedPrivate = lastBookmarkPrivateLoaded else { return }
        let activeRestrict = loadedPrivate ? "private" : "public"
        if !bookmarked || (restrict != nil && restrict != activeRestrict) {
            rawBookmarkedNovels.removeAll { $0.id == novelId }
            bookmarkedNovels.removeAll { $0.id == novelId }
        } else if restrict == nil || restrict == activeRestrict {
            if !rawBookmarkedNovels.contains(where: { $0.id == novelId }) {
                if isHubVisible && selectedTab == 2 && selectedQuickSubTab == 0 {
                    bookmarksNeedsRefresh = false
                    Task { await refreshQuickView() }
                } else {
                    bookmarksNeedsRefresh = true
                }
            }
        }
    }

    private func handleWatchlistDidChange(seriesId: Int, added: Bool) {
        watchlistMutationVersion &+= 1
        if !added {
            removedWatchlistVersionById[seriesId] = watchlistMutationVersion
            rawWatchlistSeries.removeAll { $0.id == seriesId }
            watchlistSeries.removeAll { $0.id == seriesId }
        } else {
            removedWatchlistVersionById.removeValue(forKey: seriesId)
            if !watchlistSeries.contains(where: { $0.id == seriesId }) {
                if isHubVisible && selectedTab == 2 && selectedQuickSubTab == 3 {
                    watchlistNeedsRefresh = false
                    Task { await refreshQuickView() }
                } else {
                    watchlistNeedsRefresh = true
                }
            }
        }
    }

    func handleHubDisappear() {
        isHubVisible = false
    }

    // Search
    @Published var searchText: String = ""
    @Published var trendTags: [PixivNovelTrendTag] = []
    @Published var loadingTrends = false
    @Published var autocompleteTags: [(tag: String, translatedName: String?)] = []
    @Published var loadingAutocomplete = false
    @Published var recentTags: [String] = []
    private var autocompleteTask: Task<Void, Never>?

    #if targetEnvironment(macCatalyst)
    var isSearchFieldFocusedForMac: Bool = false
    @Published var macClearSearchFocusTick: UInt64 = 0

    var isActiveTabRefreshingForMac: Bool {
        switch selectedTab {
        case 0: return loadingRecommended
        case 1: return loadingRanking
        case 2: return loadingQuick
        case 3: return loadingTrends
        default: return false
        }
    }

    func refreshActiveTabForMac() {
        switch selectedTab {
        case 0:
            Task { await refreshRecommended() }
        case 1:
            Task { await refreshRanking() }
        case 2:
            Task { await refreshQuickView() }
        case 3:
            refreshRecentTags()
            Task { await loadTrendTags() }
        default:
            break
        }
    }
    #endif

    func refreshRecentTags() {
        let records = (try? PixAPRuntime.shared.tagHistoryStore.all()) ?? []
        recentTags = Array(records.prefix(12).map(\.name))
    }

    func recordSearchKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? PixAPRuntime.shared.tagHistoryStore.insert(name: trimmed, translatedName: "")
        refreshRecentTags()
    }

    func scheduleAutocomplete(for raw: String) {
        autocompleteTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Support multi-tag queries by completing the last space-separated token (matching SearchViewController).
        let token = trimmed.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? trimmed
        guard !token.isEmpty, Int(token) == nil, !trimmed.contains("://"), !trimmed.lowercased().contains("pixiv.net/") else {
            autocompleteTags = []
            loadingAutocomplete = false
            return
        }
        loadingAutocomplete = true
        autocompleteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self else { return }
            let items = await NativeCoreService.shared.fetchAutocomplete(query: token)
            guard !Task.isCancelled else { return }
            self.autocompleteTags = items
            self.loadingAutocomplete = false
        }
    }

    func applyAutocompleteTag(_ tag: String, appendOnly: Bool) -> String {
        let parts = searchText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let combined: String
        if parts.count > 1 {
            combined = (parts.dropLast() + [tag]).joined(separator: " ")
        } else {
            combined = tag
        }
        searchText = appendOnly ? (combined + " ") : combined
        if appendOnly {
            autocompleteTags = []
        }
        return combined
    }

    func loadInitialIfNeeded(for tab: Int) {
        switch tab {
        case 0 where recommended.isEmpty && !loadingRecommended:
            Task { await refreshRecommended() }
        case 1 where ranking.isEmpty && !loadingRanking:
            Task { await refreshRanking() }
        case 2:
            Task { await refreshQuickView() }
        case 3:
            refreshRecentTags()
            if trendTags.isEmpty && !loadingTrends {
                Task { await loadTrendTags() }
            }
        default:
            break
        }
    }

    func refreshRecommended() async {
        recommendedGeneration += 1
        let gen = recommendedGeneration, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        recommendedError = nil; loadingRecommended = true
        defer { if recommendedGeneration == gen { loadingRecommended = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRecommended()
            guard recommendedGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            rawRecommended = NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer)
            recommended = NovelContentFilter.filterNovels(rawRecommended)
            recommendedNextURL = resp.nextUrl
            recommendedError = nil
        } catch is CancellationError {
            return
        } catch {
            guard recommendedGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            if recommended.isEmpty { recommendedError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
        }
    }

    func loadMoreRecommended() async {
        guard let next = recommendedNextURL, !next.isEmpty, !loadingRecommended else { return }
        let gen = recommendedGeneration, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        loadingRecommended = true
        defer { if recommendedGeneration == gen { loadingRecommended = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRecommended(nextURL: next)
            guard recommendedGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawRecommended.map(\.id))
            let addedRaw = NovelBookmarkSyncRegistry.shared.overlay(resp.novels.filter { !existingRaw.contains($0.id) }, since: reqBmVer)
            rawRecommended.append(contentsOf: addedRaw)
            recommended.append(contentsOf: NovelContentFilter.filterNovels(addedRaw))
            recommendedNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard recommendedGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func refreshRanking() async {
        rankingGeneration += 1
        let gen = rankingGeneration, mode = currentRankingModeKey, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        if lastLoadedRankingModeKey != nil && lastLoadedRankingModeKey != mode {
            ranking = []; rawRanking = []; rankingNextURL = nil
        }
        lastLoadedRankingModeKey = mode; rankingError = nil; loadingRanking = true
        defer { if rankingGeneration == gen { loadingRanking = false } }
        let dateStr: String? = rankDate.map { date in
            let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: mode, date: dateStr)
            guard rankingGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            rawRanking = NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer)
            ranking = NovelContentFilter.filterNovels(rawRanking, allowAI: mode.contains("_ai"))
            rankingNextURL = resp.nextUrl; rankingError = nil
        } catch is CancellationError {
            return
        } catch {
            guard rankingGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            if ranking.isEmpty { rankingError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
        }
    }

    func loadMoreRanking() async {
        guard let next = rankingNextURL, !next.isEmpty, !loadingRanking else { return }
        let gen = rankingGeneration, mode = currentRankingModeKey, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        loadingRanking = true
        defer { if rankingGeneration == gen { loadingRanking = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: mode, nextURL: next)
            guard rankingGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawRanking.map(\.id))
            let addedRaw = NovelBookmarkSyncRegistry.shared.overlay(resp.novels.filter { !existingRaw.contains($0.id) }, since: reqBmVer)
            rawRanking.append(contentsOf: addedRaw)
            ranking.append(contentsOf: NovelContentFilter.filterNovels(addedRaw, allowAI: mode.contains("_ai")))
            rankingNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard rankingGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func refreshQuickView() async {
        quickGeneration += 1
        let gen = quickGeneration, subTab = selectedQuickSubTab, isPrivate = bookmarkPrivate
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        if subTab == 0 && lastBookmarkPrivateLoaded != nil && lastBookmarkPrivateLoaded != isPrivate {
            bookmarkedNovels = []; rawBookmarkedNovels = []; bookmarkedNextURL = nil
        }
        loadingQuick = true; loadingMoreQuick = false
        defer { if quickGeneration == gen { loadingQuick = false } }
        switch subTab {
        case 0:
            bookmarksNeedsRefresh = false; quickBookmarksError = nil; lastBookmarkPrivateLoaded = isPrivate
            let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
            guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            do {
                let resp = try await PixAPRuntime.shared.api.getUserBookmarkNovels(userId: Int(uid) ?? 1, restrict: isPrivate ? "private" : "public")
                guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                let overlaid = NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer).filter {
                    !NovelBookmarkSyncRegistry.shared.shouldExcludeFromBookmarkList(novelId: $0.id, isPrivateList: isPrivate, since: reqBmVer)
                }
                rawBookmarkedNovels = overlaid
                bookmarkedNovels = NovelContentFilter.filterNovels(rawBookmarkedNovels)
                bookmarkedNextURL = resp.nextUrl; quickBookmarksError = nil
            } catch is CancellationError { return } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if bookmarkedNovels.isEmpty { quickBookmarksError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
            }
        case 1:
            quickFollowError = nil
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelFollow(restrict: "all")
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                rawFollowNovels = NovelBookmarkSyncRegistry.shared.overlay(resp.novels, since: reqBmVer)
                followNovels = NovelContentFilter.filterNovels(rawFollowNovels)
                followNextURL = resp.nextUrl; quickFollowError = nil
            } catch is CancellationError { return } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if followNovels.isEmpty { quickFollowError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
            }
        case 2:
            quickMarkersError = nil
            let expectedMarkerVer = markerMutationVersion
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelMarkers()
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                rawMarkedNovels = resp.markedNovels.filter {
                    !removingMarkerIds.contains($0.novel.id) && (removedMarkerVersionById[$0.novel.id] ?? 0) <= expectedMarkerVer
                }.map { item in
                    var copy = item
                    if let overlaid = NovelBookmarkSyncRegistry.shared.overlay([item.novel], since: reqBmVer).first { copy.novel = overlaid }
                    return copy
                }
                markedNovels = rawMarkedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
                markersNextURL = resp.nextUrl; quickMarkersError = nil
            } catch is CancellationError { return } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if markedNovels.isEmpty { quickMarkersError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
            }
        case 3:
            watchlistNeedsRefresh = false; quickWatchlistError = nil
            let expectedWatchlistVer = watchlistMutationVersion
            do {
                let resp = try await PixAPRuntime.shared.api.getWatchlistNovel()
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                rawWatchlistSeries = resp.series.filter { (removedWatchlistVersionById[$0.id] ?? 0) <= expectedWatchlistVer }
                watchlistSeries = rawWatchlistSeries.filter { NovelContentFilter.shouldDisplayWatchlistItem($0) }
                watchlistNextURL = resp.nextUrl; quickWatchlistError = nil
            } catch is CancellationError { return } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if watchlistSeries.isEmpty { quickWatchlistError = error.localizedDescription } else { NativeHUD.showError(error.localizedDescription) }
            }
        default:
            break
        }
    }

    func loadMoreBookmarks() async {
        guard selectedQuickSubTab == 0, let next = bookmarkedNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration, isPrivate = bookmarkPrivate, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        loadingMoreQuick = true
        defer { if quickGeneration == gen { loadingMoreQuick = false } }
        let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
        guard quickGeneration == gen, selectedQuickSubTab == 0, bookmarkPrivate == isPrivate,
              NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
        do {
            let resp = try await PixAPRuntime.shared.api.getUserBookmarkNovels(userId: Int(uid) ?? 1, restrict: isPrivate ? "private" : "public", nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 0, bookmarkPrivate == isPrivate,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawBookmarkedNovels.map(\.id))
            let addedRaw = NovelBookmarkSyncRegistry.shared.overlay(resp.novels.filter { !existingRaw.contains($0.id) }, since: reqBmVer).filter {
                !NovelBookmarkSyncRegistry.shared.shouldExcludeFromBookmarkList(novelId: $0.id, isPrivateList: isPrivate, since: reqBmVer)
            }
            rawBookmarkedNovels.append(contentsOf: addedRaw)
            bookmarkedNovels.append(contentsOf: NovelContentFilter.filterNovels(addedRaw))
            bookmarkedNextURL = resp.nextUrl
        } catch is CancellationError { return } catch {
            guard quickGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreFollowNovels() async {
        guard selectedQuickSubTab == 1, let next = followNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        loadingMoreQuick = true
        defer { if quickGeneration == gen { loadingMoreQuick = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelFollow(restrict: "all", nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 1,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawFollowNovels.map(\.id))
            let addedRaw = NovelBookmarkSyncRegistry.shared.overlay(resp.novels.filter { !existingRaw.contains($0.id) }, since: reqBmVer)
            rawFollowNovels.append(contentsOf: addedRaw)
            followNovels.append(contentsOf: NovelContentFilter.filterNovels(addedRaw))
            followNextURL = resp.nextUrl
        } catch is CancellationError { return } catch {
            guard quickGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreMarkers() async {
        guard selectedQuickSubTab == 2, let next = markersNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration, expectedMarkerVer = markerMutationVersion, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        loadingMoreQuick = true
        defer { if quickGeneration == gen { loadingMoreQuick = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelMarkers(nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 2,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawMarkedNovels.map(\.id))
            let addedRaw = resp.markedNovels.filter {
                !removingMarkerIds.contains($0.novel.id) && (removedMarkerVersionById[$0.novel.id] ?? 0) <= expectedMarkerVer && !existingRaw.contains($0.id)
            }.map { item in
                var copy = item
                if let overlaid = NovelBookmarkSyncRegistry.shared.overlay([item.novel], since: reqBmVer).first { copy.novel = overlaid }
                return copy
            }
            rawMarkedNovels.append(contentsOf: addedRaw)
            markedNovels.append(contentsOf: addedRaw.filter { NovelContentFilter.shouldDisplay($0.novel) })
            markersNextURL = resp.nextUrl
        } catch is CancellationError { return } catch {
            guard quickGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreWatchlist() async {
        guard selectedQuickSubTab == 3, let next = watchlistNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration, expectedWatchlistVer = watchlistMutationVersion, expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        loadingMoreQuick = true
        defer { if quickGeneration == gen { loadingMoreQuick = false } }
        do {
            let resp = try await PixAPRuntime.shared.api.getWatchlistNovel(nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 3,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            let existingRaw = Set(rawWatchlistSeries.map(\.id))
            let addedRaw = resp.series.filter { (removedWatchlistVersionById[$0.id] ?? 0) <= expectedWatchlistVer && !existingRaw.contains($0.id) }
            rawWatchlistSeries.append(contentsOf: addedRaw)
            watchlistSeries.append(contentsOf: addedRaw.filter { NovelContentFilter.shouldDisplayWatchlistItem($0) })
            watchlistNextURL = resp.nextUrl
        } catch is CancellationError { return } catch {
            guard quickGeneration == gen, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func removeMarker(novelId: Int) async {
        guard removingMarkerIds.insert(novelId).inserted else { return }
        defer { removingMarkerIds.remove(novelId) }
        guard let rawRemovedIdx = rawMarkedNovels.firstIndex(where: { $0.novel.id == novelId }) else { return }
        let removedItem = rawMarkedNovels.remove(at: rawRemovedIdx)
        markedNovels.removeAll { $0.novel.id == novelId }
        markerMutationVersion &+= 1
        let removalVer = markerMutationVersion
        removedMarkerVersionById[novelId] = removalVer
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        do {
            try await PixAPRuntime.shared.api.deleteNovelMarker(novelId: novelId, expectedScope: expectedScope)
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            // Advance deletion commit version again upon completion so any list refresh started while deletion was in flight
            // still sees `removedMarkerVersionById[novelId] > expectedMarkerVer` after `defer` clears `removingMarkerIds`.
            markerMutationVersion &+= 1
            removedMarkerVersionById[novelId] = markerMutationVersion
            rawMarkedNovels.removeAll { $0.novel.id == novelId }
            markedNovels.removeAll { $0.novel.id == novelId }
            PixAPHaptics.impact(.light)
            let lang = PixAPRuntime.shared.settings.language
            NativeHUD.showInfo(PixAPL10n.text("novel_cloud_marker_removed", language: lang, fallback: "已移除云端书签"))
        } catch {
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            if removedMarkerVersionById[novelId] == removalVer { removedMarkerVersionById.removeValue(forKey: novelId) }
            if !rawMarkedNovels.contains(where: { $0.novel.id == novelId }) {
                rawMarkedNovels.insert(removedItem, at: min(rawRemovedIdx, rawMarkedNovels.count))
            }
            // Re-derive displayed markers through current NovelContentFilter so newly muted/hidden items never resurface.
            markedNovels = rawMarkedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
            if !(error is CancellationError) { NativeHUD.showError(error.localizedDescription) }
        }
    }

    func loadTrendTags() async {
        loadingTrends = true
        defer { loadingTrends = false }
        if let tags = try? await PixAPRuntime.shared.api.getNovelTrendTags() {
            trendTags = tags
        }
    }

    func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        guard bookmarkInFlightTokens[novel.id] == nil else { return }
        let reqToken = UUID()
        bookmarkInFlightTokens[novel.id] = reqToken
        defer {
            if bookmarkInFlightTokens[novel.id] == reqToken {
                bookmarkInFlightTokens.removeValue(forKey: novel.id)
            }
        }
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let next = !novel.isBookmarked
        applyLocalBookmark(novelId: novel.id, bookmarked: next)
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id, bookmarked: next, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope
            )
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NovelBookmarkSyncRegistry.postChange(novelId: novel.id, bookmarked: next, isPrivate: isPrivate)
            NativeHUD.showSuccess(
                next
                    ? (isPrivate ? novelHubL10n("novel_bookmarked_private", fallback: "已悄悄收藏") : novelHubL10n("novel_bookmarked_public", fallback: "已收藏小说"))
                    : novelHubL10n("bookmark_removed", fallback: "已取消收藏")
            )
        } catch {
            if NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) {
                applyLocalBookmark(novelId: novel.id, bookmarked: !next)
                if !(error is CancellationError) { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }

    private func applyLocalBookmark(novelId: Int, bookmarked: Bool) {
        func patch(_ list: inout [PixivNovel]) {
            for idx in list.indices where list[idx].id == novelId && list[idx].isBookmarked != bookmarked {
                list[idx].isBookmarked = bookmarked
                list[idx].totalBookmarks = max(0, list[idx].totalBookmarks + (bookmarked ? 1 : -1))
            }
        }
        patch(&recommended); patch(&rawRecommended)
        patch(&ranking); patch(&rawRanking)
        patch(&bookmarkedNovels); patch(&rawBookmarkedNovels)
        patch(&followNovels); patch(&rawFollowNovels)
        for idx in markedNovels.indices where markedNovels[idx].novel.id == novelId && markedNovels[idx].novel.isBookmarked != bookmarked {
            markedNovels[idx].novel.isBookmarked = bookmarked
            markedNovels[idx].novel.totalBookmarks = max(0, markedNovels[idx].novel.totalBookmarks + (bookmarked ? 1 : -1))
        }
        for idx in rawMarkedNovels.indices where rawMarkedNovels[idx].novel.id == novelId && rawMarkedNovels[idx].novel.isBookmarked != bookmarked {
            rawMarkedNovels[idx].novel.isBookmarked = bookmarked
            rawMarkedNovels[idx].novel.totalBookmarks = max(0, rawMarkedNovels[idx].novel.totalBookmarks + (bookmarked ? 1 : -1))
        }
    }
}

// MARK: - Novel Hub ViewController (Full Pure-Swift Novel Experience for iPhone, iPad & Mac)

final class NovelHubViewController: UIViewController {
    private let viewModel = NovelHubViewModel()

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack()

        let rootView = NovelHubRootView(
            viewModel: viewModel,
            onBackToArtworks: { [weak self] in self?.dismiss(animated: true) },
            onPickRankDate: { [weak self] in self?.presentRankDatePicker() },
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                let allowAI = (self.viewModel.selectedTab == 1 && self.viewModel.currentRankingModeKey.contains("_ai"))
                let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel, allowAI: allowAI)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenMarkedNovel: { [weak self] novel, page in
                guard let self else { return }
                let vc = NovelReaderViewController(
                    novelId: novel.id,
                    preloadedNovel: novel,
                    startInReader: true,
                    initialPage: page
                )
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenNovelId: { [weak self] id in
                guard let self else { return }
                let vc = NovelReaderViewController(novelId: id, preloadedNovel: nil)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenSeries: { [weak self] seriesId in
                guard let self else { return }
                let allowAI = (self.viewModel.selectedTab == 1 && self.viewModel.currentRankingModeKey.contains("_ai"))
                let vc = NovelSeriesViewController(seriesId: seriesId, allowAI: allowAI)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenAuthor: { [weak self] userId in
                guard let self else { return }
                let vc = UserProfileViewController(userId: userId)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onOpenSearch: { [weak self] keyword in
                guard let self else { return }
                let vc = NovelSearchResultViewController(keyword: keyword)
                self.navigationController?.pushViewController(vc, animated: true)
            }
        )
        let host = UIHostingController(rootView: rootView)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
        viewModel.handleHubAppear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewModel.handleHubDisappear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if viewModel.selectedTab != 3 {
            becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: novelHubL10n("novel_shortcut_back_to_artworks", fallback: "返回插画"), action: #selector(handleEscape), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: novelHubL10n("novel_shortcut_recommended", fallback: "小说推荐"), action: #selector(selectTab0), input: "1", modifierFlags: .command),
            UIKeyCommand(title: novelHubL10n("novel_shortcut_ranking", fallback: "小说排行"), action: #selector(selectTab1), input: "2", modifierFlags: .command),
            UIKeyCommand(title: novelHubL10n("novel_shortcut_activities", fallback: "小说动态"), action: #selector(selectTab2), input: "3", modifierFlags: .command),
            UIKeyCommand(title: novelHubL10n("novel_shortcut_search", fallback: "小说搜索"), action: #selector(selectTab3), input: "4", modifierFlags: .command),
        ]
    }

    @objc private func handleEscape() {
        #if targetEnvironment(macCatalyst)
        if viewModel.selectedTab == 3 {
            let hasQuery = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasFocus = viewModel.isSearchFieldFocusedForMac || hasFocusedTextInput(in: view)
            if hasQuery || hasFocus {
                if hasQuery {
                    viewModel.searchText = ""
                    viewModel.autocompleteTags = []
                }
                viewModel.isSearchFieldFocusedForMac = false
                viewModel.macClearSearchFocusTick &+= 1
                view.endEditing(true)
                becomeFirstResponder()
                return
            }
        }
        #endif
        dismiss(animated: true)
    }

    #if targetEnvironment(macCatalyst)
    private func hasFocusedTextInput(in root: UIView) -> Bool {
        if root.isFirstResponder && (root is UITextField || root is UITextView) {
            return true
        }
        return root.subviews.contains { hasFocusedTextInput(in: $0) }
    }
    #endif
    @objc private func selectTab0() { viewModel.selectedTab = 0 }
    @objc private func selectTab1() { viewModel.selectedTab = 1 }
    @objc private func selectTab2() { viewModel.selectedTab = 2 }
    @objc private func selectTab3() { viewModel.selectedTab = 3 }

    private func presentRankDatePicker() {
        let initial = viewModel.rankDate ?? Date()
        guard let picker = RankDatePickerController(
            initial: initial,
            minimum: Calendar(identifier: .gregorian).date(from: DateComponents(year: 2010, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 1_262_304_000),
            maximum: Date(),
            onSelect: { [weak self] picked in
                guard let self, let picked, picked.count >= 3 else { return }
                let comps = DateComponents(year: picked[0], month: picked[1], day: picked[2])
                if let date = Calendar(identifier: .gregorian).date(from: comps) {
                    self.viewModel.rankDate = date
                    self.viewModel.prepareForRankingModeChange()
                    Task { await self.viewModel.refreshRanking() }
                }
            }
        ) else { return }
        present(picker, animated: true)
    }
}

#if targetEnvironment(macCatalyst)
extension NovelHubViewController: MacRefreshable {
    @discardableResult
    func performMacRefresh() -> Bool {
        viewModel.refreshActiveTabForMac()
        return true
    }
}
#endif

/// SwiftUI bridge around the shared Liquid Glass `NativeErrorStateView` for novel feeds.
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

private struct NovelHubRootView: View {
    @ObservedObject var viewModel: NovelHubViewModel
    let onBackToArtworks: () -> Void
    let onPickRankDate: () -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onOpenMarkedNovel: (PixivNovel, Int) -> Void
    let onOpenNovelId: (Int) -> Void
    let onOpenSeries: (Int) -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSearch: (String) -> Void
    @FocusState private var isSearchFieldFocused: Bool
    @State private var lastAutoHandledLink: String = ""
    // 用户决策：参照速览分页，iPhone 上滑自动收起第二行悬浮胶囊、下滑/顶部立即浮现，iPad/Mac 常显。
    @State private var secondaryBarHidden: Bool = false
    @State private var scrollTrackingOffsetY: CGFloat = 0
    @State private var scrollDirectionAnchorY: CGFloat = 0
    @State private var swipeDragOffset: CGFloat = 0
    @State private var swipeTabProgress: CGFloat? = nil
    @State private var tabTransitionDirection: Int = 1

    private var gridColumns: [GridItem] {
        if UIDevice.current.isPadOrMac {
            return [
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top),
            ]
        }
        return [GridItem(.flexible(), spacing: 12, alignment: .top)]
    }

    private var hasSecondaryRow: Bool {
        viewModel.selectedTab == 1 || viewModel.selectedTab == 2
    }

    private var isSecondaryRowVisible: Bool {
        hasSecondaryRow && (UIDevice.current.isPadOrMac || !secondaryBarHidden)
    }

    private var floatingTopInset: CGFloat {
        hasSecondaryRow ? 102 : 58
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.pixapGroupedBackground
                .ignoresSafeArea()

            Group {
                switch viewModel.selectedTab {
                case 0: recommendedTab
                case 1: rankingTab
                case 2: quickViewTab
                default: searchTab
                }
            }
            .id(viewModel.selectedTab)
            .transition(.asymmetric(
                insertion: .move(edge: tabTransitionDirection > 0 ? .trailing : .leading),
                removal: .move(edge: tabTransitionDirection > 0 ? .leading : .trailing)
            ))
            .offset(x: swipeDragOffset)
            .allowsHitTesting(swipeDragOffset == 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            floatingHeaderOverlay
        }
        // 用户决策：小说模块 1 级细分页（推荐 / 排行 / 动态 / 搜索）默认支持左右滑动切换，不切换 2 级榜单与公开/非公开筛选。
        .subTabHorizontalSwipe(
            isEnabled: true,
            canStep: { delta in
                let next = viewModel.selectedTab + delta
                return (0...3).contains(next)
            },
            onStep: { delta in
                let next = viewModel.selectedTab + delta
                guard (0...3).contains(next) else { return }
                tabTransitionDirection = delta
                withAnimation(.spring(duration: 0.34, bounce: 0.0)) {
                    viewModel.selectedTab = next
                }
            },
            onDragChanged: { tx, progress in
                swipeDragOffset = tx
                swipeTabProgress = progress
            },
            onDragEnded: { committedDelta in
                if let d = committedDelta { tabTransitionDirection = d }
                swipeTabProgress = nil
                withAnimation(.spring(duration: 0.34, bounce: 0.0)) { swipeDragOffset = 0 }
            }
        )
        .onAppear {
            viewModel.handleHubAppear()
            viewModel.loadInitialIfNeeded(for: viewModel.selectedTab)
        }
        .onChange(of: viewModel.selectedTab) { _, next in
            resetSecondaryBarVisibility()
            viewModel.loadInitialIfNeeded(for: next)
        }
        .onChange(of: viewModel.selectedRankModeIndex) { _, _ in
            resetSecondaryBarVisibility()
            viewModel.prepareForRankingModeChange()
            Task { await viewModel.refreshRanking() }
        }
        .onChange(of: viewModel.selectedQuickSubTab) { _, _ in
            resetSecondaryBarVisibility()
            Task { await viewModel.refreshQuickView() }
        }
        .onChange(of: viewModel.bookmarkPrivate) { _, _ in
            // Clear stale rows immediately so old public/private bookmarks never linger during fetch.
            viewModel.prepareForBookmarkRestrictSwitch()
            Task { await viewModel.refreshQuickView() }
        }
        #if targetEnvironment(macCatalyst)
        .onChange(of: isSearchFieldFocused) { _, focused in
            viewModel.isSearchFieldFocusedForMac = focused
        }
        .onChange(of: viewModel.macClearSearchFocusTick) { _, _ in
            isSearchFieldFocused = false
        }
        #endif
    }

    private func resetSecondaryBarVisibility() {
        scrollTrackingOffsetY = 0
        scrollDirectionAnchorY = 0
        if secondaryBarHidden {
            withAnimation(.easeOut(duration: 0.20)) {
                secondaryBarHidden = false
            }
        }
    }

    private func handleFeedScrollOffsetChange(oldY: CGFloat, newY: CGFloat) {
        guard !UIDevice.current.isPadOrMac, hasSecondaryRow else { return }
        let clamped = max(0, newY)
        if clamped <= 16 {
            scrollTrackingOffsetY = clamped
            scrollDirectionAnchorY = clamped
            if secondaryBarHidden {
                withAnimation(.easeOut(duration: 0.20)) {
                    secondaryBarHidden = false
                }
            }
            return
        }
        let step = clamped - scrollTrackingOffsetY
        scrollTrackingOffsetY = clamped
        if step > 0 {
            if clamped - scrollDirectionAnchorY > 22 && !secondaryBarHidden {
                withAnimation(.easeInOut(duration: 0.22)) {
                    secondaryBarHidden = true
                }
                scrollDirectionAnchorY = clamped
            } else if secondaryBarHidden {
                scrollDirectionAnchorY = clamped
            }
        } else if step < 0 {
            if scrollDirectionAnchorY - clamped > 14 && secondaryBarHidden {
                withAnimation(.easeOut(duration: 0.20)) {
                    secondaryBarHidden = false
                }
                scrollDirectionAnchorY = clamped
            } else if !secondaryBarHidden {
                scrollDirectionAnchorY = clamped
            }
        }
    }

    private var floatingHeaderOverlay: some View {
        ZStack(alignment: .top) {
            NovelFloatingTopScrim(height: isSecondaryRowVisible ? 114 : 68)
                .animation(.easeInOut(duration: 0.20), value: isSecondaryRowVisible)

            VStack(spacing: 6) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                if hasSecondaryRow {
                    secondaryFloatingBar
                        .opacity(isSecondaryRowVisible ? 1 : 0)
                        .offset(y: isSecondaryRowVisible ? 0 : -12)
                        .allowsHitTesting(isSecondaryRowVisible)
                        .animation(.easeInOut(duration: 0.20), value: isSecondaryRowVisible)
                }
            }
        }
    }

    @ViewBuilder
    private var secondaryFloatingBar: some View {
        if viewModel.selectedTab == 1 {
            let modes = NovelHubViewModel.rankingModes
            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassSegmentedBar(
                    titles: modes.map(\.title),
                    selectedIndex: $viewModel.selectedRankModeIndex,
                    height: 36
                )
                .frame(height: 36)
                .padding(.horizontal, 16)
            }
            .frame(height: 38)
        } else if viewModel.selectedTab == 2 {
            let lang = PixAPRuntime.shared.settings.language
            let subTitles = [
                PixAPL10n.text("bookmark", language: lang, fallback: "收藏"),
                PixAPL10n.text("quick_view_following", language: lang, fallback: "关注"),
                PixAPL10n.text("novel_cloud_markers", language: lang, fallback: "书签"),
                PixAPL10n.text("quick_view_watchlist", language: lang, fallback: "追更"),
            ]
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    LiquidGlassSegmentedBar(
                        titles: subTitles,
                        selectedIndex: $viewModel.selectedQuickSubTab,
                        height: 36
                    )
                    .frame(height: 36)

                    if viewModel.selectedQuickSubTab == 0 {
                        // 用户决策：小说收藏「公开 / 非公开」切换固定为单层液态玻璃胶囊（与动态子栏同行排布，不占第三行）。
                        LiquidGlassSegmentedBar(
                            titles: [
                                PixAPL10n.text("public", language: lang, fallback: "公开"),
                                PixAPL10n.text("private", language: lang, fallback: "非公开"),
                            ],
                            selectedIndex: Binding(
                                get: { viewModel.bookmarkPrivate ? 1 : 0 },
                                set: { viewModel.bookmarkPrivate = ($0 == 1) }
                            ),
                            height: 36
                        )
                        .frame(height: 36)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 38)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button(action: onBackToArtworks) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .semibold))
                    if UIDevice.current.isPadOrMac {
                        Text(novelHubL10n("illust", fallback: "插画"))
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, UIDevice.current.isPadOrMac ? 14 : 0)
                .frame(minWidth: 40, minHeight: 40)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Spacer(minLength: 4)

            // 铁律：单层真液态玻璃分段切换器
            LiquidGlassSegmentedBar(
                titles: [
                    novelHubL10n("recommend", fallback: "推荐"),
                    novelHubL10n("rank", fallback: "排行"),
                    novelHubL10n("news", fallback: "动态"),
                    novelHubL10n("search", fallback: "搜索"),
                ],
                selectedIndex: $viewModel.selectedTab,
                height: 40,
                interactiveSwipeProgress: swipeTabProgress
            )
            .frame(maxWidth: UIDevice.current.isPadOrMac ? 400 : 268)
            .frame(height: 40)

            Spacer(minLength: 4)

            #if targetEnvironment(macCatalyst)
            HStack(spacing: 8) {
                if viewModel.selectedTab == 1 {
                    Button(action: onPickRankDate) {
                        Image(systemName: "calendar")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(viewModel.rankDate != nil ? Color.accentColor : .primary)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                }
                Button {
                    viewModel.refreshActiveTabForMac()
                } label: {
                    Group {
                        if viewModel.isActiveTabRefreshingForMac {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isActiveTabRefreshingForMac)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(novelHubL10n("refresh", fallback: "刷新"))
            }
            #else
            if viewModel.selectedTab == 1 {
                Button(action: onPickRankDate) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(viewModel.rankDate != nil ? Color.accentColor : .primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
            } else {
                Color.clear.frame(width: UIDevice.current.isPadOrMac ? 72 : 40, height: 40)
            }
            #endif
        }
    }

    // MARK: - Tab 0: Recommended

    private var recommendedTab: some View {
        let _ = viewModel.filterRevision
        return novelGridScroll(
            novels: viewModel.recommended,
            isLoading: viewModel.loadingRecommended,
            hasMore: viewModel.recommendedNextURL?.isEmpty == false,
            errorMessage: viewModel.recommendedError,
            emptyText: novelHubL10n("novel_empty_recommended", fallback: "暂无推荐小说"),
            onRefresh: { await viewModel.refreshRecommended() },
            onLoadMore: { await viewModel.loadMoreRecommended() }
        )
    }

    // MARK: - Tab 1: Ranking

    private var rankingTab: some View {
        let _ = viewModel.filterRevision
        let isAIMode = viewModel.currentRankingModeKey.contains("_ai")
        return novelGridScroll(
            novels: viewModel.ranking,
            isLoading: viewModel.loadingRanking,
            hasMore: viewModel.rankingNextURL?.isEmpty == false,
            errorMessage: viewModel.rankingError,
            emptyText: novelHubL10n("novel_empty_ranking", fallback: "暂无排行小说"),
            allowAI: isAIMode,
            onRefresh: { await viewModel.refreshRanking() },
            onLoadMore: { await viewModel.loadMoreRanking() }
        )
    }

    // MARK: - Tab 2: QuickView (收藏 / 关注 / 书签 / 追更)

    @ViewBuilder
    private var quickViewTab: some View {
        switch viewModel.selectedQuickSubTab {
        case 0:
            let _ = viewModel.filterRevision
            novelGridScroll(
                novels: viewModel.bookmarkedNovels,
                isLoading: viewModel.loadingQuick || viewModel.loadingMoreQuick,
                hasMore: viewModel.bookmarkedNextURL?.isEmpty == false,
                errorMessage: viewModel.quickBookmarksError,
                emptyText: novelHubL10n("novel_empty_bookmarks", fallback: "暂无收藏的小说"),
                onRefresh: { await viewModel.refreshQuickView() },
                onLoadMore: { await viewModel.loadMoreBookmarks() }
            )
        case 1:
            let _ = viewModel.filterRevision
            novelGridScroll(
                novels: viewModel.followNovels,
                isLoading: viewModel.loadingQuick || viewModel.loadingMoreQuick,
                hasMore: viewModel.followNextURL?.isEmpty == false,
                errorMessage: viewModel.quickFollowError,
                emptyText: novelHubL10n("novel_empty_following", fallback: "关注作者暂无新小说"),
                onRefresh: { await viewModel.refreshQuickView() },
                onLoadMore: { await viewModel.loadMoreFollowNovels() }
            )
        case 2:
            markersListView
        default:
            watchlistListView
        }
    }

    private var markersListView: some View {
        let _ = viewModel.filterRevision
        let lang = PixAPRuntime.shared.settings.language
        let isPad = UIDevice.current.isPadOrMac
        let hasMoreMarkers = viewModel.markersNextURL?.isEmpty == false
        return ScrollView {
            if (viewModel.loadingQuick || viewModel.loadingMoreQuick) && viewModel.markedNovels.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.markedNovels.isEmpty, let err = viewModel.quickMarkersError {
                NovelNativeErrorStateView(message: err) { Task { await viewModel.refreshQuickView() } }
                    .frame(maxWidth: .infinity, minHeight: 320).padding(.top, 28)
            } else if viewModel.markedNovels.isEmpty, hasMoreMarkers {
                NovelFilteredPageContinueView { Task { await viewModel.loadMoreMarkers() } }.padding(.top, 28)
            } else if viewModel.markedNovels.isEmpty {
                ContentUnavailableView(PixAPL10n.text("novel_cloud_markers_empty", language: lang, fallback: "暂无云端小说书签"), systemImage: "bookmark")
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.markedNovels) { item in
                        let coverMaskMode = NovelContentFilter.coverMaskMode(for: item.novel)
                        Button {
                            onOpenMarkedNovel(item.novel, item.novelMarker.page)
                        } label: {
                            NovelCloudMarkerEditorialCard(item: item, coverMaskMode: coverMaskMode)
                        }
                        .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.985))
                        .contextMenu {
                            Button {
                                onOpenMarkedNovel(item.novel, item.novelMarker.page)
                            } label: {
                                Label(
                                    String(
                                        format: PixAPL10n.text("novel_cloud_marker_jump_page", language: lang, fallback: "跳转到云端书签（第 %d 页）"),
                                        item.novelMarker.page
                                    ),
                                    systemImage: "book.fill"
                                )
                            }
                            Button(role: .destructive) {
                                Task { await viewModel.removeMarker(novelId: item.novel.id) }
                            } label: {
                                Label(
                                    PixAPL10n.text("novel_cloud_marker_remove_action", language: lang, fallback: "移除云端书签"),
                                    systemImage: "bookmark.slash"
                                )
                            }
                        }
                        .onAppear {
                            if item.id == viewModel.markedNovels.last?.id {
                                Task { await viewModel.loadMoreMarkers() }
                            }
                        }
                    }
                }
                .frame(maxWidth: isPad ? 880 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isPad ? 24 : 16)
                .padding(.bottom, 12)

                NovelPaginationFooterView(hasMore: hasMoreMarkers, isLoading: viewModel.loadingMoreQuick) {
                    Task { await viewModel.loadMoreMarkers() }
                }
                .padding(.bottom, 24)
            }
        }
        .safeAreaPadding(.top, floatingTopInset)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { oldY, newY in
            handleFeedScrollOffsetChange(oldY: oldY, newY: newY)
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    private var watchlistListView: some View {
        let isPad = UIDevice.current.isPadOrMac
        let _ = viewModel.filterRevision
        let hasMoreWatchlist = viewModel.watchlistNextURL?.isEmpty == false
        return ScrollView {
            if (viewModel.loadingQuick || viewModel.loadingMoreQuick) && viewModel.watchlistSeries.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.watchlistSeries.isEmpty, let err = viewModel.quickWatchlistError {
                NovelNativeErrorStateView(message: err) { Task { await viewModel.refreshQuickView() } }
                    .frame(maxWidth: .infinity, minHeight: 320).padding(.top, 28)
            } else if viewModel.watchlistSeries.isEmpty, hasMoreWatchlist {
                NovelFilteredPageContinueView { Task { await viewModel.loadMoreWatchlist() } }.padding(.top, 28)
            } else if viewModel.watchlistSeries.isEmpty {
                ContentUnavailableView(novelHubL10n("novel_empty_watchlist", fallback: "暂无追更小说系列"), systemImage: "books.vertical")
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.watchlistSeries) { series in
                        Button {
                            onOpenSeries(series.id)
                        } label: {
                            NovelWatchlistEditorialCard(
                                series: series,
                                coverMaskMode: NovelContentFilter.coverMaskMode(forWatchlistItem: series)
                            )
                        }
                        .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.985))
                        .onAppear {
                            if series.id == viewModel.watchlistSeries.last?.id {
                                Task { await viewModel.loadMoreWatchlist() }
                            }
                        }
                    }
                }
                .frame(maxWidth: isPad ? 880 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isPad ? 24 : 16)
                .padding(.bottom, 12)

                NovelPaginationFooterView(hasMore: hasMoreWatchlist, isLoading: viewModel.loadingMoreQuick) {
                    Task { await viewModel.loadMoreWatchlist() }
                }
                .padding(.bottom, 24)
            }
        }
        .safeAreaPadding(.top, floatingTopInset)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { oldY, newY in
            handleFeedScrollOffsetChange(oldY: oldY, newY: newY)
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    // MARK: - Tab 3: Search & Trending Novel Tags

    private func handlePastedPixivLinkIfNeeded(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            lastAutoHandledLink = ""
            return
        }
        guard trimmed != lastAutoHandledLink else { return }
        guard let target = PixivLinkParser.parse(trimmed) else { return }

        lastAutoHandledLink = trimmed
        isSearchFieldFocused = false
        PixAPHaptics.impact(.light)
        NativeHUD.showInfo(DeepLinkRouter.openingHUDMessage(for: target))
        DispatchQueue.main.async {
            viewModel.searchText = ""
            viewModel.autocompleteTags = []
        }
        DeepLinkRouter.route(target)
    }

    private func submitNovelSearch(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchFieldFocused = false
        viewModel.recordSearchKeyword(q)
        onOpenSearch(q)
    }

    private var searchTab: some View {
        let isPad = UIDevice.current.isPadOrMac
        let trimmedQuery = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 用户决策：搜索输入框不能套 `.interactive()` 液态玻璃（否则 iPad 上拦截点击导致无法聚焦），并支持实时标签补全与粘贴 Pixiv 链接直达。
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(novelHubL10n("novel_search_hub_placeholder", fallback: "搜索小说关键词 / 小说 ID / 粘贴链接"), text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                        .macCleanTextField()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isSearchFieldFocused)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .onSubmit {
                            submitNovelSearch(viewModel.searchText)
                        }
                        .onChange(of: viewModel.searchText) { _, newValue in
                            handlePastedPixivLinkIfNeeded(newValue)
                            viewModel.scheduleAutocomplete(for: newValue)
                        }
                    if viewModel.loadingAutocomplete {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    if !viewModel.searchText.isEmpty {
                        Button {
                            viewModel.searchText = ""
                            viewModel.autocompleteTags = []
                            isSearchFieldFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .glassEffect(.regular, in: .capsule)
                .contentShape(Capsule())
                .onTapGesture {
                    isSearchFieldFocused = true
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)

                if let numericID = Int(trimmedQuery), numericID > 0 {
                    VStack(spacing: 0) {
                        quickJumpRow(
                            title: novelHubL10nFormat("novel_quick_jump_novel_format", fallback: "直达小说 #%d", numericID),
                            subtitle: novelHubL10n("novel_id", fallback: "小说 ID"),
                            symbol: "book"
                        ) {
                            isSearchFieldFocused = false
                            onOpenNovelId(numericID)
                        }
                        Divider().padding(.leading, 48)
                        quickJumpRow(
                            title: novelHubL10nFormat("novel_quick_jump_series_format", fallback: "直达系列 #%d", numericID),
                            subtitle: novelHubL10n("novel_series_id", fallback: "系列 ID"),
                            symbol: "books.vertical"
                        ) {
                            isSearchFieldFocused = false
                            onOpenSeries(numericID)
                        }
                        Divider().padding(.leading, 48)
                        quickJumpRow(
                            title: novelHubL10nFormat("novel_quick_jump_author_format", fallback: "查看作者 #%d", numericID),
                            subtitle: novelHubL10n("painter_id", fallback: "画师 ID"),
                            symbol: "person"
                        ) {
                            isSearchFieldFocused = false
                            onOpenAuthor(numericID)
                        }
                    }
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }

                if !trimmedQuery.isEmpty && !viewModel.autocompleteTags.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.autocompleteTags.prefix(10).enumerated()), id: \.offset) { idx, item in
                            if idx > 0 {
                                Divider().padding(.leading, 46)
                            }
                            HStack(spacing: 10) {
                                Button {
                                    let finalQuery = viewModel.applyAutocompleteTag(item.tag, appendOnly: false)
                                    submitNovelSearch(finalQuery)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.tag)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if let tr = item.translatedName, !tr.isEmpty, tr != item.tag {
                                                Text(tr)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    _ = viewModel.applyAutocompleteTag(item.tag, appendOnly: true)
                                    isSearchFieldFocused = true
                                } label: {
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 34, height: 34)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(novelHubL10n("novel_search_append_tag_a11y", fallback: "追加标签"))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                    )
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }

                if trimmedQuery.isEmpty && !viewModel.recentTags.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(novelHubL10n("novel_recent_searches", fallback: "最近搜索"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(viewModel.recentTags, id: \.self) { keyword in
                                    Button {
                                        viewModel.searchText = keyword
                                        submitNovelSearch(keyword)
                                    } label: {
                                        Text(keyword)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.pixapCardBackground, in: Capsule())
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 2)
                        }
                    }
                }

                Text(novelHubL10n("novel_trending_tags", fallback: "热门小说标签"))
                    .font(.system(size: 16, weight: .bold))
                    .padding(.horizontal, 4)

                // 用户决策：热门小说标签网格完全对齐插画 TrendTagCell 视觉（零模糊、底部纯线性暗幕），iPad 居中收窄至 780pt。
                let tagCols = Array(repeating: GridItem(.flexible(), spacing: isPad ? 14 : 12), count: isPad ? 4 : 2)
                let tagCorner: CGFloat = isPad ? 18 : 14
                LazyVGrid(columns: tagCols, spacing: isPad ? 14 : 12) {
                    ForEach(Array(viewModel.trendTags.enumerated()), id: \.offset) { _, tag in
                        Button {
                            submitNovelSearch(tag.tag)
                        } label: {
                            GeometryReader { cardGeo in
                                ZStack(alignment: .bottomLeading) {
                                    NovelAsyncImageView(source: tag.coverURL, contentMode: .fill)
                                        .frame(width: cardGeo.size.width, height: cardGeo.size.height)
                                        .clipped()
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.40),
                                            .init(color: .black.opacity(0.72), location: 1.0),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("#\(tag.tag)")
                                            .font(.system(size: isPad ? 15 : 14, weight: .bold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if let tr = tag.translatedName, !tr.isEmpty {
                                            Text(tr)
                                                .font(.system(size: isPad ? 12.5 : 11.5))
                                                .foregroundStyle(.white.opacity(0.86))
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(12)
                                }
                            }
                            .aspectRatio(isPad ? 1.05 : 1.12, contentMode: .fit)
                            .frame(minHeight: isPad ? 164 : 132)
                            .clipShape(RoundedRectangle(cornerRadius: tagCorner, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: tagCorner, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: tagCorner, style: .continuous))
                        }
                        .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.975))
                    }
                }
            }
            .frame(maxWidth: isPad ? 780 : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, isPad ? 24 : 16)
            .padding(.bottom, 32)
        }
        .safeAreaPadding(.top, floatingTopInset)
        .scrollDismissesKeyboard(.interactively)
    }

    private func quickJumpRow(title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
    }

    private func novelGridScroll(
        novels: [PixivNovel],
        isLoading: Bool,
        hasMore: Bool = false,
        errorMessage: String?,
        emptyText: String,
        allowAI: Bool = false,
        onRefresh: @escaping () async -> Void,
        onLoadMore: @escaping () async -> Void
    ) -> some View {
        let isPad = UIDevice.current.isPadOrMac
        return ScrollView {
            if isLoading && novels.isEmpty {
                ProgressView().padding(.top, 72)
            } else if novels.isEmpty, let errorMessage {
                NovelNativeErrorStateView(message: errorMessage) { Task { await onRefresh() } }
                    .frame(maxWidth: .infinity, minHeight: 320).padding(.top, 28)
            } else if novels.isEmpty, hasMore {
                NovelFilteredPageContinueView { Task { await onLoadMore() } }.padding(.top, 36)
            } else if novels.isEmpty {
                ContentUnavailableView(emptyText, systemImage: "book.closed").padding(.top, 72)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(novels) { novel in
                        NovelCardRowView(
                            novel: novel,
                            allowAI: allowAI,
                            onTap: { onOpenNovel(novel) },
                            onTapAuthor: { onOpenAuthor(novel.user.id) },
                            onTapSeries: { onOpenSeries($0) },
                            onToggleBookmark: { isPriv in Task { await viewModel.toggleBookmark(novel: novel, isPrivate: isPriv) } }
                        )
                        .onAppear { if novel.id == novels.last?.id { Task { await onLoadMore() } } }
                    }
                }
                .frame(maxWidth: isPad ? 880 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isPad ? 24 : 16)
                .padding(.bottom, 12)

                NovelPaginationFooterView(hasMore: hasMore, isLoading: isLoading) {
                    Task { await onLoadMore() }
                }
                .padding(.bottom, 26)
            }
        }
        .safeAreaPadding(.top, floatingTopInset)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { oldY, newY in
            handleFeedScrollOffsetChange(oldY: oldY, newY: newY)
        }
        .refreshable {
            await onRefresh()
        }
    }
}

// MARK: - Novel Search Results Controller

final class NovelSearchResultViewController: UIViewController {
    private let keyword: String

    init(keyword: String) {
        self.keyword = keyword
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack()

        let root = NovelSearchResultRootView(
            initialKeyword: keyword,
            onBack: { [weak self] in
                guard let self else { return }
                if let nav = self.navigationController, nav.viewControllers.count > 1 {
                    nav.popViewController(animated: true)
                } else {
                    self.dismiss(animated: true)
                }
            },
            onOpenNovel: { [weak self] novel, allowAI in
                guard let self else { return }
                self.navigationController?.pushViewController(
                    NovelReaderViewController(novelId: novel.id, preloadedNovel: novel, allowAI: allowAI),
                    animated: true
                )
            },
            onOpenAuthor: { [weak self] uid in
                guard let self else { return }
                let nav = UINavigationController(rootViewController: UserProfileViewController(userId: uid))
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onOpenSeries: { [weak self] sid, allowAI in
                self?.navigationController?.pushViewController(NovelSeriesViewController(seriesId: sid, allowAI: allowAI), animated: true)
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
    }
}
