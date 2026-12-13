import LocalAuthentication
import PixAPCore
import SwiftUI
import UIKit

enum NovelHistoryLockState: Equatable {
    case checking
    case locked
    case authenticating
    case unlocked
}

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

    // QuickView / Dynamic (0=收藏, 1=关注动态, 2=书签, 3=追更, 4=历史)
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
    @Published var historyRecords: [NovelHistoryRecord] = []
    // 用户决策：轻小说中心「动态 → 历史」与插画历史、统计页一致，有数据时必须经屏锁/Face ID 保护；切换分栏、离开页面或退后台立即清空内存历史并重锁。
    @Published private(set) var historyLockState: NovelHistoryLockState = .checking
    @Published private(set) var historyLockStatusMessage: String?
    @Published var loadingQuick = false
    @Published var loadingMoreQuick = false
    private var quickGeneration = 0
    private var lastBookmarkPrivateLoaded: Bool?
    private var hasStoredNovelHistory = false
    private var hasAutoPromptedHistoryAuth = false
    private var isHubVisible = false
    private var isAppInBackground = false
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let bgObs = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDidEnterBackground()
            }
        }
        let fgObs = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillEnterForeground()
            }
        }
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
        lifecycleObservers = [bgObs, fgObs, settingsObs, muteObs]
    }

    private func handleContentPolicyOrMuteChanged() {
        let modes = Self.rankingModes
        let clampedIdx = min(max(0, selectedRankModeIndex), max(0, modes.count - 1))
        let previousMode = lastLoadedRankingModeKey
        if selectedRankModeIndex != clampedIdx {
            selectedRankModeIndex = clampedIdx
        }
        let nextMode = currentRankingModeKey
        recommended = NovelContentFilter.filterNovels(recommended)
        ranking = NovelContentFilter.filterNovels(ranking, allowAI: nextMode.contains("_ai"))
        bookmarkedNovels = NovelContentFilter.filterNovels(bookmarkedNovels)
        followNovels = NovelContentFilter.filterNovels(followNovels)
        markedNovels = markedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
        let muteStore = PixAPRuntime.shared.muteStore
        watchlistSeries = watchlistSeries.filter {
            !muteStore.isNovelMuted(title: $0.title, seriesTitle: $0.title, caption: "")
        }
        filterRevision &+= 1
        if let previousMode, previousMode != nextMode, selectedTab == 1 {
            ranking = []
            rankingNextURL = nil
            Task { await refreshRanking() }
        }
    }

    func prepareForBookmarkRestrictSwitch() {
        bookmarkedNovels = []
        bookmarkedNextURL = nil
        quickBookmarksError = nil
        loadingQuick = true
        loadingMoreQuick = false
    }

    func prepareForRankingModeChange() {
        ranking = []
        rankingNextURL = nil
        rankingError = nil
        loadingRanking = true
    }

    deinit {
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var isViewingHistoryTab: Bool {
        isHubVisible && selectedTab == 2 && selectedQuickSubTab == 4
    }

    func handleHubAppear() {
        isHubVisible = true
        if selectedTab == 2 && selectedQuickSubTab == 4 {
            evaluateHistoryGateIfNeeded()
        }
    }

    func handleHubDisappear() {
        isHubVisible = false
        relockHistoryImmediately(keepLockedIfHasData: false)
    }

    private func handleDidEnterBackground() {
        isAppInBackground = true
        relockHistoryImmediately(keepLockedIfHasData: true)
    }

    private func handleWillEnterForeground() {
        isAppInBackground = false
        guard isViewingHistoryTab, historyLockState == .checking else { return }
        evaluateHistoryGateIfNeeded()
    }

    func relockHistoryImmediately(keepLockedIfHasData: Bool) {
        historyRecords = []
        hasAutoPromptedHistoryAuth = false
        historyLockStatusMessage = nil
        if keepLockedIfHasData && hasStoredNovelHistory {
            historyLockState = .locked
        } else {
            historyLockState = .checking
        }
    }

    func evaluateHistoryGateIfNeeded() {
        guard isViewingHistoryTab, !isAppInBackground else { return }
        if historyLockState == .unlocked {
            let records = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
            historyRecords = records
            hasStoredNovelHistory = !records.isEmpty
            return
        }
        guard historyLockState != .authenticating else { return }

        let hasData = (try? PixAPRuntime.shared.novelHistoryStore.hasAnyData()) ?? false
        hasStoredNovelHistory = hasData

        // 无小说浏览历史数据时无需验证直接进入。
        if !hasData {
            historyRecords = []
            historyLockStatusMessage = nil
            historyLockState = .unlocked
            return
        }

        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            historyRecords = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
            historyLockStatusMessage = nil
            historyLockState = .unlocked
            return
        }

        historyRecords = []
        historyLockState = .locked
        if !hasAutoPromptedHistoryAuth {
            hasAutoPromptedHistoryAuth = true
            authenticateHistoryToUnlock()
        }
    }

    func authenticateHistoryToUnlock() {
        guard historyLockState != .authenticating else { return }
        guard isViewingHistoryTab, !isAppInBackground else { return }

        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            let records = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
            historyRecords = records
            hasStoredNovelHistory = !records.isEmpty
            historyLockStatusMessage = nil
            historyLockState = .unlocked
            return
        }

        historyLockState = .authenticating
        historyLockStatusMessage = nil
        let lang = PixAPRuntime.shared.settings.language
        let reason = PixAPL10n.text("lock_minimal_hint", language: lang, fallback: "使用屏锁即可查看")

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            Task { @MainActor [weak self] in
                guard let self, self.historyLockState == .authenticating else { return }
                if success && self.isViewingHistoryTab && !self.isAppInBackground {
                    PixAPHaptics.notification(.success)
                    let records = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
                    self.historyRecords = records
                    self.hasStoredNovelHistory = !records.isEmpty
                    self.historyLockStatusMessage = nil
                    withAnimation(.spring(duration: 0.34, bounce: 0.08)) {
                        self.historyLockState = .unlocked
                    }
                } else if !self.isViewingHistoryTab || self.isAppInBackground {
                    self.relockHistoryImmediately(keepLockedIfHasData: self.isAppInBackground)
                } else {
                    self.historyRecords = []
                    self.historyLockState = .locked
                    self.historyLockStatusMessage = PixAPL10n.text(
                        "lock_minimal_failed",
                        language: PixAPRuntime.shared.settings.language,
                        fallback: "验证未通过，请重试"
                    )
                }
            }
        }
    }

    // Search
    @Published var searchText: String = ""
    @Published var trendTags: [PixivNovelTrendTag] = []
    @Published var loadingTrends = false
    @Published var autocompleteTags: [(tag: String, translatedName: String?)] = []
    @Published var loadingAutocomplete = false
    @Published var recentTags: [String] = []
    private var autocompleteTask: Task<Void, Never>?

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
        recommendedError = nil
        loadingRecommended = true
        defer { loadingRecommended = false }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRecommended()
            recommended = NovelContentFilter.filterNovels(resp.novels)
            recommendedNextURL = resp.nextUrl
            recommendedError = nil
        } catch is CancellationError {
            return
        } catch {
            if recommended.isEmpty {
                recommendedError = error.localizedDescription
            } else {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func loadMoreRecommended() async {
        guard let next = recommendedNextURL, !next.isEmpty, !loadingRecommended else { return }
        loadingRecommended = true
        defer { loadingRecommended = false }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRecommended(nextURL: next)
            let existing = Set(recommended.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels)
            recommended.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            recommendedNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func refreshRanking() async {
        rankingGeneration += 1
        let gen = rankingGeneration
        let mode = currentRankingModeKey
        if lastLoadedRankingModeKey != nil && lastLoadedRankingModeKey != mode {
            ranking = []
        }
        lastLoadedRankingModeKey = mode
        rankingError = nil
        rankingNextURL = nil
        loadingRanking = true
        defer {
            if rankingGeneration == gen {
                loadingRanking = false
            }
        }
        let dateStr: String? = rankDate.map { date in
            let cal = Calendar(identifier: .gregorian)
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: mode, date: dateStr)
            guard rankingGeneration == gen else { return }
            ranking = NovelContentFilter.filterNovels(resp.novels, allowAI: mode.contains("_ai"))
            rankingNextURL = resp.nextUrl
            rankingError = nil
        } catch is CancellationError {
            return
        } catch {
            guard rankingGeneration == gen else { return }
            if ranking.isEmpty {
                rankingError = error.localizedDescription
            } else {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func loadMoreRanking() async {
        guard let next = rankingNextURL, !next.isEmpty, !loadingRanking else { return }
        let gen = rankingGeneration
        let mode = currentRankingModeKey
        loadingRanking = true
        defer {
            if rankingGeneration == gen {
                loadingRanking = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: mode, nextURL: next)
            guard rankingGeneration == gen else { return }
            let existing = Set(ranking.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels, allowAI: mode.contains("_ai"))
            ranking.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            rankingNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard rankingGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func refreshQuickView() async {
        quickGeneration += 1
        let gen = quickGeneration
        let subTab = selectedQuickSubTab
        let isPrivate = bookmarkPrivate
        if subTab == 0 && lastBookmarkPrivateLoaded != nil && lastBookmarkPrivateLoaded != isPrivate {
            bookmarkedNovels = []
            bookmarkedNextURL = nil
        }
        loadingQuick = true
        loadingMoreQuick = false
        defer {
            if quickGeneration == gen {
                loadingQuick = false
            }
        }
        switch subTab {
        case 0:
            quickBookmarksError = nil
            bookmarkedNextURL = nil
            lastBookmarkPrivateLoaded = isPrivate
            let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
            guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate else { return }
            let userId = Int(uid) ?? 1
            do {
                let resp = try await PixAPRuntime.shared.api.getUserBookmarkNovels(
                    userId: userId,
                    restrict: isPrivate ? "private" : "public"
                )
                guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate else { return }
                bookmarkedNovels = NovelContentFilter.filterNovels(resp.novels)
                bookmarkedNextURL = resp.nextUrl
                quickBookmarksError = nil
            } catch is CancellationError {
                return
            } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab, bookmarkPrivate == isPrivate else { return }
                if bookmarkedNovels.isEmpty {
                    quickBookmarksError = error.localizedDescription
                } else {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        case 1:
            quickFollowError = nil
            followNextURL = nil
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelFollow(restrict: "all")
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                followNovels = NovelContentFilter.filterNovels(resp.novels)
                followNextURL = resp.nextUrl
                quickFollowError = nil
            } catch is CancellationError {
                return
            } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                if followNovels.isEmpty {
                    quickFollowError = error.localizedDescription
                } else {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        case 2:
            quickMarkersError = nil
            markersNextURL = nil
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelMarkers()
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                markedNovels = resp.markedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
                markersNextURL = resp.nextUrl
                quickMarkersError = nil
            } catch is CancellationError {
                return
            } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                if markedNovels.isEmpty {
                    quickMarkersError = error.localizedDescription
                } else {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        case 3:
            quickWatchlistError = nil
            watchlistNextURL = nil
            do {
                let resp = try await PixAPRuntime.shared.api.getWatchlistNovel()
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                let muteStore = PixAPRuntime.shared.muteStore
                watchlistSeries = resp.series.filter {
                    !muteStore.isNovelMuted(title: $0.title, seriesTitle: $0.title, caption: "")
                }
                watchlistNextURL = resp.nextUrl
                quickWatchlistError = nil
            } catch is CancellationError {
                return
            } catch {
                guard quickGeneration == gen, selectedQuickSubTab == subTab else { return }
                if watchlistSeries.isEmpty {
                    quickWatchlistError = error.localizedDescription
                } else {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        case 4:
            evaluateHistoryGateIfNeeded()
        default:
            break
        }
    }

    func loadMoreBookmarks() async {
        guard selectedQuickSubTab == 0,
              let next = bookmarkedNextURL, !next.isEmpty,
              !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration
        let isPrivate = bookmarkPrivate
        loadingMoreQuick = true
        defer {
            if quickGeneration == gen {
                loadingMoreQuick = false
            }
        }
        let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
        guard quickGeneration == gen, selectedQuickSubTab == 0, bookmarkPrivate == isPrivate else { return }
        let userId = Int(uid) ?? 1
        do {
            let resp = try await PixAPRuntime.shared.api.getUserBookmarkNovels(
                userId: userId,
                restrict: isPrivate ? "private" : "public",
                nextURL: next
            )
            guard quickGeneration == gen, selectedQuickSubTab == 0, bookmarkPrivate == isPrivate else { return }
            let existing = Set(bookmarkedNovels.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels)
            bookmarkedNovels.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            bookmarkedNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard quickGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreFollowNovels() async {
        guard selectedQuickSubTab == 1,
              let next = followNextURL, !next.isEmpty,
              !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration
        loadingMoreQuick = true
        defer {
            if quickGeneration == gen {
                loadingMoreQuick = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelFollow(restrict: "all", nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 1 else { return }
            let existing = Set(followNovels.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels)
            followNovels.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            followNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard quickGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreMarkers() async {
        guard selectedQuickSubTab == 2,
              let next = markersNextURL, !next.isEmpty,
              !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration
        loadingMoreQuick = true
        defer {
            if quickGeneration == gen {
                loadingMoreQuick = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelMarkers(nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 2 else { return }
            let existing = Set(markedNovels.map(\.id))
            let filtered = resp.markedNovels.filter { NovelContentFilter.shouldDisplay($0.novel) }
            markedNovels.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            markersNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard quickGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadMoreWatchlist() async {
        guard selectedQuickSubTab == 3,
              let next = watchlistNextURL, !next.isEmpty,
              !loadingQuick, !loadingMoreQuick else { return }
        let gen = quickGeneration
        loadingMoreQuick = true
        defer {
            if quickGeneration == gen {
                loadingMoreQuick = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.getWatchlistNovel(nextURL: next)
            guard quickGeneration == gen, selectedQuickSubTab == 3 else { return }
            let existing = Set(watchlistSeries.map(\.id))
            let muteStore = PixAPRuntime.shared.muteStore
            let filtered = resp.series.filter {
                !muteStore.isNovelMuted(title: $0.title, seriesTitle: $0.title, caption: "")
            }
            watchlistSeries.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            watchlistNextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard quickGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func removeMarker(novelId: Int) async {
        let backup = markedNovels
        markedNovels.removeAll { $0.novel.id == novelId }
        do {
            try await PixAPRuntime.shared.api.deleteNovelMarker(novelId: novelId)
            PixAPHaptics.impact(.light)
            let lang = PixAPRuntime.shared.settings.language
            NativeHUD.showInfo(PixAPL10n.text("novel_cloud_marker_removed", language: lang, fallback: "已移除云端书签"))
        } catch {
            markedNovels = backup
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func deleteHistory(novelId: Int) {
        try? PixAPRuntime.shared.novelHistoryStore.delete(novelId: novelId)
        historyRecords.removeAll { $0.novelId == novelId }
        hasStoredNovelHistory = !historyRecords.isEmpty
    }

    func clearHistory() {
        try? PixAPRuntime.shared.novelHistoryStore.deleteAll()
        historyRecords.removeAll()
        hasStoredNovelHistory = false
    }

    func loadTrendTags() async {
        loadingTrends = true
        defer { loadingTrends = false }
        if let tags = try? await PixAPRuntime.shared.api.getNovelTrendTags() {
            trendTags = tags
        }
    }

    func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        applyLocalBookmark(novelId: novel.id, bookmarked: next)
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: next,
                restrict: isPrivate ? "private" : "public"
            )
            NativeHUD.showSuccess(
                next
                    ? (isPrivate
                        ? novelHubL10n("novel_bookmarked_private", fallback: "已悄悄收藏")
                        : novelHubL10n("novel_bookmarked_public", fallback: "已收藏小说"))
                    : novelHubL10n("bookmark_removed", fallback: "已取消收藏")
            )
        } catch {
            applyLocalBookmark(novelId: novel.id, bookmarked: !next)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func applyLocalBookmark(novelId: Int, bookmarked: Bool) {
        func patch(_ list: inout [PixivNovel]) {
            for idx in list.indices where list[idx].id == novelId {
                list[idx].isBookmarked = bookmarked
                list[idx].totalBookmarks = max(0, list[idx].totalBookmarks + (bookmarked ? 1 : -1))
            }
        }
        patch(&recommended)
        patch(&ranking)
        patch(&bookmarkedNovels)
        patch(&followNovels)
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
                let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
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
                let vc = NovelSeriesViewController(seriesId: seriesId)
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

    @objc private func handleEscape() { dismiss(animated: true) }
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

/// SwiftUI bridge around the shared Liquid Glass `NativeErrorStateView` for novel feeds.
private struct NovelNativeErrorStateView: UIViewRepresentable {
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

    private var gridColumns: [GridItem] {
        if UIDevice.current.isPadOrMac {
            return [
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top),
            ]
        }
        return [GridItem(.flexible(), spacing: 12, alignment: .top)]
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.pixapGroupedBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                Group {
                    switch viewModel.selectedTab {
                    case 0: recommendedTab
                    case 1: rankingTab
                    case 2: quickViewTab
                    default: searchTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            viewModel.handleHubAppear()
            viewModel.loadInitialIfNeeded(for: viewModel.selectedTab)
        }
        .onChange(of: viewModel.selectedTab) { old, next in
            if old == 2 && next != 2 {
                viewModel.relockHistoryImmediately(keepLockedIfHasData: false)
            }
            viewModel.loadInitialIfNeeded(for: next)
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
                height: 40
            )
            .frame(maxWidth: UIDevice.current.isPadOrMac ? 400 : 268)
            .frame(height: 40)

            Spacer(minLength: 4)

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
        }
    }

    // MARK: - Tab 0: Recommended

    private var recommendedTab: some View {
        let _ = viewModel.filterRevision
        return novelGridScroll(
            novels: viewModel.recommended,
            isLoading: viewModel.loadingRecommended,
            errorMessage: viewModel.recommendedError,
            emptyText: novelHubL10n("novel_empty_recommended", fallback: "暂无推荐小说"),
            onRefresh: { await viewModel.refreshRecommended() },
            onLoadMore: { await viewModel.loadMoreRecommended() }
        )
    }

    // MARK: - Tab 1: Ranking

    private var rankingTab: some View {
        let _ = viewModel.filterRevision
        let modes = NovelHubViewModel.rankingModes
        let isAIMode = viewModel.currentRankingModeKey.contains("_ai")
        return VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassSegmentedBar(
                    titles: modes.map(\.title),
                    selectedIndex: $viewModel.selectedRankModeIndex,
                    height: 36
                )
                .frame(height: 36)
                .padding(.horizontal, 16)
            }
            .frame(height: 40)
            .onChange(of: viewModel.selectedRankModeIndex) { _, _ in
                viewModel.prepareForRankingModeChange()
                Task { await viewModel.refreshRanking() }
            }

            novelGridScroll(
                novels: viewModel.ranking,
                isLoading: viewModel.loadingRanking,
                errorMessage: viewModel.rankingError,
                emptyText: novelHubL10n("novel_empty_ranking", fallback: "暂无排行小说"),
                allowAI: isAIMode,
                onRefresh: { await viewModel.refreshRanking() },
                onLoadMore: { await viewModel.loadMoreRanking() }
            )
        }
    }

    // MARK: - Tab 2: QuickView (收藏 / 关注 / 书签 / 追更 / 历史)

    private var quickViewTab: some View {
        let lang = PixAPRuntime.shared.settings.language
        let subTitles = [
            PixAPL10n.text("bookmark", language: lang, fallback: "收藏"),
            PixAPL10n.text("quick_view_following", language: lang, fallback: "关注"),
            PixAPL10n.text("novel_cloud_markers", language: lang, fallback: "书签"),
            PixAPL10n.text("quick_view_watchlist", language: lang, fallback: "追更"),
            PixAPL10n.text("history", language: lang, fallback: "历史"),
        ]
        return VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    LiquidGlassSegmentedBar(
                        titles: subTitles,
                        selectedIndex: $viewModel.selectedQuickSubTab,
                        height: 36
                    )
                    .frame(height: 36)

                    if viewModel.selectedQuickSubTab == 0 {
                        // 用户决策：小说收藏「公开 / 非公开」切换固定为单层液态玻璃胶囊（与速览术语统一）。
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
                    } else if viewModel.selectedQuickSubTab == 4
                                && viewModel.historyLockState == .unlocked
                                && !viewModel.historyRecords.isEmpty {
                        Button(PixAPL10n.text("clear", language: lang, fallback: "清空")) {
                            viewModel.clearHistory()
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 40)
            .onChange(of: viewModel.selectedQuickSubTab) { old, next in
                if old == 4 && next != 4 {
                    viewModel.relockHistoryImmediately(keepLockedIfHasData: false)
                }
                Task { await viewModel.refreshQuickView() }
            }
            .onChange(of: viewModel.bookmarkPrivate) { _, _ in
                // Clear stale rows immediately so old public/private bookmarks never linger during fetch.
                viewModel.prepareForBookmarkRestrictSwitch()
                Task { await viewModel.refreshQuickView() }
            }

            switch viewModel.selectedQuickSubTab {
            case 0:
                let _ = viewModel.filterRevision
                novelGridScroll(
                    novels: viewModel.bookmarkedNovels,
                    isLoading: viewModel.loadingQuick,
                    errorMessage: viewModel.quickBookmarksError,
                    emptyText: novelHubL10n("novel_empty_bookmarks", fallback: "暂无收藏的小说"),
                    onRefresh: { await viewModel.refreshQuickView() },
                    onLoadMore: { await viewModel.loadMoreBookmarks() }
                )
            case 1:
                let _ = viewModel.filterRevision
                novelGridScroll(
                    novels: viewModel.followNovels,
                    isLoading: viewModel.loadingQuick,
                    errorMessage: viewModel.quickFollowError,
                    emptyText: novelHubL10n("novel_empty_following", fallback: "关注作者暂无新小说"),
                    onRefresh: { await viewModel.refreshQuickView() },
                    onLoadMore: { await viewModel.loadMoreFollowNovels() }
                )
            case 2:
                markersListView
            case 3:
                watchlistListView
            default:
                historyListView
            }
        }
    }

    private var markersListView: some View {
        let _ = viewModel.filterRevision
        let lang = PixAPRuntime.shared.settings.language
        return ScrollView {
            if viewModel.loadingQuick && viewModel.markedNovels.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.markedNovels.isEmpty, let err = viewModel.quickMarkersError {
                NovelNativeErrorStateView(message: err) {
                    Task { await viewModel.refreshQuickView() }
                }
                .frame(maxWidth: .infinity, minHeight: 320)
                .padding(.top, 28)
            } else if viewModel.markedNovels.isEmpty {
                ContentUnavailableView(
                    PixAPL10n.text("novel_cloud_markers_empty", language: lang, fallback: "暂无云端小说书签"),
                    systemImage: "bookmark"
                )
                .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.markedNovels) { item in
                        let coverMaskMode = NovelContentFilter.coverMaskMode(for: item.novel)
                        Button {
                            onOpenMarkedNovel(item.novel, item.novelMarker.page)
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                ZStack {
                                    NovelAsyncImageView(
                                        source: coverMaskMode == "replace" ? nil : item.novel.imageUrls.medium,
                                        contentMode: .fill
                                    )
                                    if coverMaskMode != "show" {
                                        NovelNsfwStarMaskOverlay(mode: coverMaskMode, seed: item.novel.id)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .frame(width: 72, height: 100)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                )

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.novel.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)

                                    HStack(spacing: 6) {
                                        NovelAsyncImageView(source: item.novel.user.profileImageUrls.medium, contentMode: .fill)
                                            .frame(width: 18, height: 18)
                                            .clipShape(Circle())
                                        Text(item.novel.user.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    HStack(spacing: 8) {
                                        Label(
                                            String(
                                                format: PixAPL10n.text("novel_marker_page_badge", language: lang, fallback: "书签 · 第 %d 页"),
                                                item.novelMarker.page
                                            ),
                                            systemImage: "bookmark.fill"
                                        )
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())

                                        Text(novelHubL10nFormat("novel_word_count_format", fallback: "%d 字", item.novel.textLength))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 4)
                            }
                            .padding(12)
                            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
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
                .padding(.horizontal, 16)
                .padding(.bottom, 28)

                if viewModel.loadingMoreQuick {
                    ProgressView()
                        .padding(.bottom, 24)
                }
            }
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    private var watchlistListView: some View {
        ScrollView {
            if viewModel.loadingQuick && viewModel.watchlistSeries.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.watchlistSeries.isEmpty, let err = viewModel.quickWatchlistError {
                NovelNativeErrorStateView(message: err) {
                    Task { await viewModel.refreshQuickView() }
                }
                .frame(maxWidth: .infinity, minHeight: 320)
                .padding(.top, 28)
            } else if viewModel.watchlistSeries.isEmpty {
                ContentUnavailableView(novelHubL10n("novel_empty_watchlist", fallback: "暂无追更小说系列"), systemImage: "books.vertical")
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.watchlistSeries) { series in
                        Button {
                            onOpenSeries(series.id)
                        } label: {
                            HStack(spacing: 14) {
                                NovelAsyncImageView(source: series.url, contentMode: .fill)
                                    .frame(width: 68, height: 92)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(series.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    if let author = series.user?.name {
                                        Text(author)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                    HStack(spacing: 8) {
                                        Label(
                                            novelHubL10nFormat("novel_series_published_count_format", fallback: "已更 %d 话", series.publishedContentCount),
                                            systemImage: "doc.plaintext"
                                        )
                                        Text(String(series.lastPublishedContentDatetime.prefix(10)))
                                    }
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(12)
                            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if series.id == viewModel.watchlistSeries.last?.id {
                                Task { await viewModel.loadMoreWatchlist() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)

                if viewModel.loadingMoreQuick {
                    ProgressView()
                        .padding(.bottom, 24)
                }
            }
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    // 用户决策：小说浏览历史与插画历史、统计页一致，有数据时必须通过屏锁 / Face ID 验证，锁定态采用无背景卡片极简样式。
    private var historyLockedOverlayView: some View {
        let lang = PixAPRuntime.shared.settings.language
        return VStack(spacing: 14) {
            Spacer()

            Image(systemName: "lock.fill")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            Text(
                viewModel.historyLockStatusMessage
                    ?? PixAPL10n.text("lock_minimal_hint", language: lang, fallback: "使用屏锁即可查看")
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

            Button {
                PixAPHaptics.impact(.light)
                viewModel.authenticateHistoryToUnlock()
            } label: {
                HStack(spacing: 6) {
                    if viewModel.historyLockState == .authenticating {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(PixAPL10n.text("lock_minimal_unlock", language: lang, fallback: "解锁"))
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(viewModel.historyLockState == .authenticating)
            .padding(.top, 4)

            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var historyListView: some View {
        Group {
            switch viewModel.historyLockState {
            case .checking:
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .locked, .authenticating:
                historyLockedOverlayView
            case .unlocked:
                if viewModel.historyRecords.isEmpty {
                    ContentUnavailableView(novelHubL10n("novel_empty_history", fallback: "暂无小说阅读记录"), systemImage: "clock")
                } else {
                    List {
                        ForEach(viewModel.historyRecords) { rec in
                            Button {
                                onOpenNovelId(rec.novelId)
                            } label: {
                                HStack(spacing: 12) {
                                    NovelAsyncImageView(source: rec.pictureUrl, contentMode: .fill)
                                        .frame(width: 52, height: 70)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(rec.title)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text(rec.userName)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                            .swipeActions {
                                Button(novelHubL10n("delete", fallback: "删除"), role: .destructive) {
                                    viewModel.deleteHistory(novelId: rec.novelId)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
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

                // 用户决策：iPad 小说搜索标签网格收窄居中并加大单个标签卡片纵横比，避免过宽过矮。
                let tagCols = Array(repeating: GridItem(.flexible(), spacing: isPad ? 14 : 12), count: isPad ? 4 : 2)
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
                                        colors: [.clear, .black.opacity(0.72)],
                                        startPoint: .center,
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
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: isPad ? 860 : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, isPad ? 24 : 16)
            .padding(.bottom, 32)
        }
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
        errorMessage: String?,
        emptyText: String,
        allowAI: Bool = false,
        onRefresh: @escaping () async -> Void,
        onLoadMore: @escaping () async -> Void
    ) -> some View {
        ScrollView {
            if isLoading && novels.isEmpty {
                ProgressView()
                    .padding(.top, 72)
            } else if novels.isEmpty, let errorMessage {
                NovelNativeErrorStateView(message: errorMessage) {
                    Task { await onRefresh() }
                }
                .frame(maxWidth: .infinity, minHeight: 320)
                .padding(.top, 28)
            } else if novels.isEmpty {
                ContentUnavailableView(emptyText, systemImage: "book.closed")
                    .padding(.top, 72)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(novels) { novel in
                        NovelCardRowView(
                            novel: novel,
                            allowAI: allowAI,
                            onTap: { onOpenNovel(novel) },
                            onTapAuthor: { onOpenAuthor(novel.user.id) },
                            onTapSeries: { onOpenSeries($0) },
                            onToggleBookmark: { isPriv in
                                Task { await viewModel.toggleBookmark(novel: novel, isPrivate: isPriv) }
                            }
                        )
                        .onAppear {
                            if novel.id == novels.last?.id {
                                Task { await onLoadMore() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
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
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                self.navigationController?.pushViewController(
                    NovelReaderViewController(novelId: novel.id, preloadedNovel: novel),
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
            onOpenSeries: { [weak self] sid in
                self?.navigationController?.pushViewController(NovelSeriesViewController(seriesId: sid), animated: true)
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

private struct NovelSearchResultRootView: View {
    let initialKeyword: String
    let onBack: () -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSeries: (Int) -> Void

    @State private var keyword: String
    @State private var sortKey = "date_desc"
    @State private var targetKey = "partial_match_for_tags"
    @State private var novels: [PixivNovel] = []
    @State private var nextURL: String?
    @State private var loading = false
    @State private var loadError: String?
    @State private var searchGeneration = 0
    @FocusState private var isSearchFieldFocused: Bool
    @State private var lastAutoHandledLink: String = ""

    init(
        initialKeyword: String,
        onBack: @escaping () -> Void,
        onOpenNovel: @escaping (PixivNovel) -> Void,
        onOpenAuthor: @escaping (Int) -> Void,
        onOpenSeries: @escaping (Int) -> Void
    ) {
        self.initialKeyword = initialKeyword
        self.onBack = onBack
        self.onOpenNovel = onOpenNovel
        self.onOpenAuthor = onOpenAuthor
        self.onOpenSeries = onOpenSeries
        _keyword = State(initialValue: initialKeyword)
    }

    private var cols: [GridItem] {
        UIDevice.current.isPadOrMac
            ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            : [GridItem(.flexible())]
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                // 用户决策：搜索输入框不能套 `.interactive()` 液态玻璃（否则 iPad 上拦截点击导致无法聚焦），并支持清空按钮与粘贴 Pixiv 链接直达。
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(novelHubL10n("novel_search_field_placeholder", fallback: "搜索小说"), text: $keyword)
                        .textFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isSearchFieldFocused)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .onSubmit {
                            isSearchFieldFocused = false
                            Task { await runSearch() }
                        }
                        .onChange(of: keyword) { _, newValue in
                            handlePastedPixivLinkIfNeeded(newValue)
                        }
                    if !keyword.isEmpty {
                        Button {
                            keyword = ""
                            lastAutoHandledLink = ""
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
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular, in: .capsule)
                .contentShape(Capsule())
                .onTapGesture {
                    isSearchFieldFocused = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            HStack(spacing: 10) {
                Menu {
                    Button(novelHubL10n("novel_search_sort_newest", fallback: "最新")) { sortKey = "date_desc"; Task { await runSearch() } }
                    Button(novelHubL10n("novel_search_sort_oldest", fallback: "从旧到新")) { sortKey = "date_asc"; Task { await runSearch() } }
                    Button(novelHubL10n("novel_search_sort_popular", fallback: "按热度")) { sortKey = "popular_desc"; Task { await runSearch() } }
                } label: {
                    Label(sortLabel, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button(novelHubL10n("novel_search_target_partial_tag", fallback: "标签部分一致")) { targetKey = "partial_match_for_tags"; Task { await runSearch() } }
                    Button(novelHubL10n("novel_search_target_exact_tag", fallback: "标签完全一致")) { targetKey = "exact_match_for_tags"; Task { await runSearch() } }
                    Button(novelHubL10n("novel_search_target_text", fallback: "正文匹配")) { targetKey = "text"; Task { await runSearch() } }
                    Button(novelHubL10n("novel_search_target_keyword", fallback: "关键词")) { targetKey = "keyword"; Task { await runSearch() } }
                } label: {
                    Label(targetLabel, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView {
                if loading && novels.isEmpty {
                    ProgressView().padding(.top, 64)
                } else if novels.isEmpty, let err = loadError {
                    NovelNativeErrorStateView(message: err) {
                        Task { await runSearch() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                    .padding(.top, 24)
                } else if novels.isEmpty {
                    ContentUnavailableView(novelHubL10n("novel_search_empty_result", fallback: "未找到相关小说"), systemImage: "magnifyingglass")
                        .padding(.top, 64)
                } else {
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(novels) { novel in
                            NovelCardRowView(
                                novel: novel,
                                onTap: { onOpenNovel(novel) },
                                onTapAuthor: { onOpenAuthor(novel.user.id) },
                                onTapSeries: { onOpenSeries($0) },
                                onToggleBookmark: { isPriv in
                                    Task { await toggleBookmark(novel: novel, isPrivate: isPriv) }
                                }
                            )
                            .onAppear {
                                if novel.id == novels.last?.id {
                                    Task { await loadMore() }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .task { await runSearch() }
    }

    private var sortLabel: String {
        switch sortKey {
        case "date_asc": return novelHubL10n("novel_search_sort_oldest", fallback: "从旧到新")
        case "popular_desc": return novelHubL10n("novel_search_sort_popular", fallback: "按热度")
        default: return novelHubL10n("novel_search_sort_newest", fallback: "最新")
        }
    }

    private var targetLabel: String {
        switch targetKey {
        case "exact_match_for_tags": return novelHubL10n("novel_search_target_exact_tag", fallback: "标签完全一致")
        case "text": return novelHubL10n("novel_search_target_text", fallback: "正文匹配")
        case "keyword": return novelHubL10n("novel_search_target_keyword", fallback: "关键词")
        default: return novelHubL10n("novel_search_target_partial_tag", fallback: "标签部分一致")
        }
    }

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
            keyword = ""
        }
        DeepLinkRouter.route(target)
    }

    private func runSearch() async {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchGeneration += 1
        let gen = searchGeneration
        let currentSort = sortKey
        let currentTarget = targetKey
        nextURL = nil
        loadError = nil
        novels = []
        loading = true
        defer {
            if searchGeneration == gen {
                loading = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.searchNovels(
                word: q,
                sort: currentSort,
                searchTarget: currentTarget
            )
            guard searchGeneration == gen else { return }
            novels = NovelContentFilter.filterNovels(resp.novels)
            nextURL = resp.nextUrl
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == gen else { return }
            loadError = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let next = nextURL, !next.isEmpty, !loading else { return }
        let gen = searchGeneration
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        loading = true
        defer {
            if searchGeneration == gen {
                loading = false
            }
        }
        do {
            let resp = try await PixAPRuntime.shared.api.searchNovels(word: q, nextURL: next)
            guard searchGeneration == gen else { return }
            let ids = Set(novels.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels)
            novels.append(contentsOf: filtered.filter { !ids.contains($0.id) })
            nextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == gen else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
            novels[idx].isBookmarked = next
            novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (next ? 1 : -1))
        }
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: next,
                restrict: isPrivate ? "private" : "public"
            )
            NativeHUD.showSuccess(
                next
                    ? (isPrivate
                        ? novelHubL10n("novel_bookmarked_private", fallback: "已悄悄收藏")
                        : novelHubL10n("novel_bookmarked_public", fallback: "已收藏小说"))
                    : novelHubL10n("bookmark_removed", fallback: "已取消收藏")
            )
        } catch {
            if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
                novels[idx].isBookmarked = !next
                novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (next ? -1 : 1))
            }
            NativeHUD.showError(error.localizedDescription)
        }
    }
}

// MARK: - Novel Series Detail Controller

final class NovelSeriesViewController: UIViewController {
    private let seriesId: Int

    init(seriesId: Int) {
        self.seriesId = seriesId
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

        let root = NovelSeriesRootView(
            seriesId: seriesId,
            onBack: { [weak self] in
                guard let self else { return }
                if let nav = self.navigationController, nav.viewControllers.count > 1 {
                    nav.popViewController(animated: true)
                } else {
                    self.dismiss(animated: true)
                }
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
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onShare: { [weak self] title in
                guard let self else { return }
                let link = "https://www.pixiv.net/novel/series/\(self.seriesId)"
                let av = UIActivityViewController(activityItems: ["\(title)\n\(link)"], applicationActivities: nil)
                if let pop = av.popoverPresentationController {
                    pop.sourceView = self.view
                    pop.sourceRect = CGRect(x: self.view.bounds.midX, y: 72, width: 1, height: 1)
                }
                self.present(av, animated: true)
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

private struct NovelSeriesRootView: View {
    let seriesId: Int
    let onBack: () -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onShare: (String) -> Void

    @State private var detail: PixivNovelSeriesDetail?
    @State private var novels: [PixivNovel] = []
    @State private var nextURL: String?
    @State private var loading = true
    @State private var loadingMore = false
    @State private var loadError: String?

    var body: some View {
        ZStack(alignment: .top) {
            Color.pixapGroupedBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 56)

                    if let detail {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Button { onOpenAuthor(detail.user.id) } label: {
                                    HStack(spacing: 8) {
                                        NovelAsyncImageView(source: detail.user.profileImageUrls.medium, contentMode: .fill)
                                            .frame(width: 30, height: 30)
                                            .clipShape(Circle())
                                        Text(detail.user.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button {
                                    Task { await toggleWatchlist() }
                                } label: {
                                    Label(
                                        detail.watchlistAdded
                                            ? novelHubL10n("watchlist_added", fallback: "已追更")
                                            : novelHubL10n("watchlist_add", fallback: "加入追更"),
                                        systemImage: detail.watchlistAdded ? "checkmark.circle.fill" : "plus.circle"
                                    )
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(detail.watchlistAdded ? Color.primary : Color.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        detail.watchlistAdded
                                            ? AnyShapeStyle(Color(uiColor: .tertiarySystemFill))
                                            : AnyShapeStyle(Color.accentColor),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            Text(detail.title)
                                .font(.system(size: 20, weight: .bold))
                                .textSelection(.enabled)

                            HStack(spacing: 12) {
                                Label(novelHubL10nFormat("novel_series_episode_count_format", fallback: "%d 话", detail.contentCount), systemImage: "doc.plaintext")
                                Label(novelHubL10nFormat("novel_word_count_format", fallback: "%d 字", detail.totalCharacterCount), systemImage: "text.alignleft")
                                if detail.isConcluded {
                                    Text(novelHubL10n("novel_series_concluded", fallback: "已完结"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.14), in: Capsule())
                                }
                            }
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)

                            if !detail.caption.isEmpty {
                                Text(detail.caption)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(16)
                        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                        Text(novelHubL10n("novel_series_episode_list", fallback: "章节列表"))
                            .font(.system(size: 16, weight: .bold))
                            .padding(.horizontal, 4)

                        LazyVStack(spacing: 10) {
                            ForEach(novels) { novel in
                                NovelCardRowView(
                                    novel: novel,
                                    onTap: { onOpenNovel(novel) },
                                    onTapAuthor: { onOpenAuthor(novel.user.id) },
                                    onTapSeries: { _ in },
                                    onToggleBookmark: { isPriv in
                                        Task { await toggleBookmark(novel: novel, isPrivate: isPriv) }
                                    }
                                )
                                .onAppear {
                                    if novel.id == novels.last?.id {
                                        Task { await loadMoreSeries() }
                                    }
                                }
                            }
                            if loadingMore {
                                ProgressView()
                                    .padding(.vertical, 12)
                            }
                        }
                    } else if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                    } else {
                        NovelNativeErrorStateView(
                            message: loadError ?? novelHubL10n("novel_series_load_failed", fallback: "无法加载系列详情")
                        ) {
                            Task { await loadSeries() }
                        }
                        .frame(maxWidth: .infinity, minHeight: 320)
                        .padding(.top, 36)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }

            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                Spacer()

                Button {
                    onShare(detail?.title ?? novelHubL10n("novel_series_default_title", fallback: "Pixiv 小说系列"))
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
        .task { await loadSeries() }
    }

    private func loadSeries() async {
        loadError = nil
        loading = true
        defer { loading = false }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId)
            detail = resp.novelSeriesDetail
            novels = NovelContentFilter.filterNovels(resp.novels)
            nextURL = resp.nextUrl
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadMoreSeries() async {
        guard let next = nextURL, !next.isEmpty, !loading, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId, nextURL: next)
            let existing = Set(novels.map(\.id))
            let filtered = NovelContentFilter.filterNovels(resp.novels)
            novels.append(contentsOf: filtered.filter { !existing.contains($0.id) })
            nextURL = resp.nextUrl
        } catch is CancellationError {
            return
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleWatchlist() async {
        guard var current = detail else { return }
        let next = !current.watchlistAdded
        current.watchlistAdded = next
        detail = current
        do {
            try await PixAPRuntime.shared.api.toggleWatchlistNovel(seriesId: seriesId, add: next)
            NativeHUD.showSuccess(
                next
                    ? novelHubL10n("novel_watchlist_added_toast", fallback: "已加入追更列表")
                    : novelHubL10n("novel_watchlist_removed_toast", fallback: "已移出追更列表")
            )
        } catch {
            current.watchlistAdded = !next
            detail = current
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
            novels[idx].isBookmarked = next
            novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (next ? 1 : -1))
        }
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: next,
                restrict: isPrivate ? "private" : "public"
            )
            NativeHUD.showSuccess(
                next
                    ? (isPrivate
                        ? novelHubL10n("novel_bookmarked_private", fallback: "已悄悄收藏")
                        : novelHubL10n("novel_bookmarked_public", fallback: "已收藏小说"))
                    : novelHubL10n("bookmark_removed", fallback: "已取消收藏")
            )
        } catch {
            if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
                novels[idx].isBookmarked = !next
                novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (next ? -1 : 1))
            }
            NativeHUD.showError(error.localizedDescription)
        }
    }
}
