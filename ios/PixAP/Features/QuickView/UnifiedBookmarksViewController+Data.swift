import PixAPCore
import SwiftUI
import UIKit

// MARK: - UnifiedBookmarksViewController Data, Per-Bucket State Machine & Local Tag Filter

extension UnifiedBookmarksViewController {
    // MARK: - Cold-Start Disk Snapshot Hydration (P1-06)

    private struct BookmarkIllustDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var artworks: [ArtworkCardItem]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    private func illustBookmarkSnapshotSlot(for restrictIndex: Int) -> String {
        restrictIndex == 1 ? "v3_bookmarks_illust_private" : "v3_bookmarks_illust_public"
    }

    func restoreIllustDiskSnapshotIfAvailable(for restrictIndex: Int) {
        var bucket = illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
        guard bucket.items.isEmpty else { return }
        if let snap = NativeFeedDiskCache.load(
            BookmarkIllustDiskSnapshot.self,
            slot: illustBookmarkSnapshotSlot(for: restrictIndex),
            reapplyContentFilter: true,
            allowAI: true
        ), !snap.artworks.isEmpty {
            bucket.items = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: snap.artworks)
            illustBuckets[restrictIndex] = bucket
        }
    }

    func cancelAllBucketTasks() {
        for key in illustBuckets.keys {
            illustBuckets[key]?.task?.cancel()
            illustBuckets[key]?.task = nil
            illustBuckets[key]?.generation &+= 1
            illustBuckets[key]?.isLoading = false
        }
        for key in novelBuckets.keys {
            novelBuckets[key]?.task?.cancel()
            novelBuckets[key]?.task = nil
            novelBuckets[key]?.generation &+= 1
            novelBuckets[key]?.isLoading = false
        }
        novelMarkersBucket.task?.cancel()
        novelMarkersBucket.task = nil
        novelMarkersBucket.generation &+= 1
        novelMarkersBucket.isLoading = false

        watchlistMangaBucket.task?.cancel()
        watchlistMangaBucket.task = nil
        watchlistMangaBucket.generation &+= 1
        watchlistMangaBucket.isLoading = false

        watchlistNovelBucket.task?.cancel()
        watchlistNovelBucket.task = nil
        watchlistNovelBucket.generation &+= 1
        watchlistNovelBucket.isLoading = false
    }

    func activeIllustBucket() -> IllustBookmarkBucket {
        illustBuckets[illustRestrict] ?? IllustBookmarkBucket()
    }

    func isScopeStillCurrent(
        runtime rt: PixAPRuntime,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> Bool {
        guard rt === PixAPRuntime.shared else { return false }
        let live = rt.auth.activeScopeSnapshot
        return live.matchesActiveSession(expectedScope) && rt.isDemoMode == expectedScope.isDemoMode
    }

    // MARK: - Local Bookmark Tag Filter Button & Multi-Select Sheet (Illust·Manga & Novel)

    private var activeTagFilterMediaType: BookmarkIndexMediaType? {
        switch selectedTab {
        case .illustManga: return .illustManga
        case .novel: return novelSubTab == 2 ? nil : .novel
        case .watchlist: return nil
        }
    }

    private var currentSelectedTagsJP: Set<String> {
        get {
            switch selectedTab {
            case .illustManga: return selectedIllustTagsJP
            case .novel: return selectedNovelTagsJP
            case .watchlist: return []
            }
        }
        set {
            switch selectedTab {
            case .illustManga: selectedIllustTagsJP = newValue
            case .novel: selectedNovelTagsJP = newValue
            case .watchlist: break
            }
        }
    }

    private var currentExcludedTagsJP: Set<String> {
        get {
            switch selectedTab {
            case .illustManga: return excludedIllustTagsJP
            case .novel: return excludedNovelTagsJP
            case .watchlist: return []
            }
        }
        set {
            switch selectedTab {
            case .illustManga: excludedIllustTagsJP = newValue
            case .novel: excludedNovelTagsJP = newValue
            case .watchlist: break
            }
        }
    }

    private var currentTagMatchAll: Bool {
        get { selectedTab == .novel ? novelTagMatchAll : illustTagMatchAll }
        set {
            if selectedTab == .novel {
                novelTagMatchAll = newValue
            } else if selectedTab == .illustManga {
                illustTagMatchAll = newValue
            }
        }
    }

    func reloadLocalTagStrip() {
        let enabled = PixAPRuntime.shared.settings.bookmarkTagFilterEnabled
        guard enabled, let mediaType = activeTagFilterMediaType else {
            tagFilterButton.isHidden = true
            if !enabled {
                selectedIllustTagsJP.removeAll()
                excludedIllustTagsJP.removeAll()
                selectedNovelTagsJP.removeAll()
                excludedNovelTagsJP.removeAll()
                illustTagFilterAutoFillPagesRemaining = 0
                novelTagFilterAutoFillPagesRemaining = 0
            }
            if selectedTab == .illustManga { applyLocalTagFilter() } else if selectedTab == .novel { syncActiveNovelBucketToModel() }
            applyInsets()
            return
        }
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: scope)
        let store = PixAPRuntime.shared.bookmarkTagIndexStore
        let tags = (try? store.indexedTags(accountKey: acctKey, mediaType: mediaType)) ?? []
        allIndexedTags = tags
        allIndexedWorkTagSets = (try? store.indexedWorkTagSets(accountKey: acctKey, mediaType: mediaType)) ?? [:]
        let availableJPs = Set(tags.map(\.jp))
        currentSelectedTagsJP = currentSelectedTagsJP.intersection(availableJPs)
        currentExcludedTagsJP = currentExcludedTagsJP.intersection(availableJPs).subtracting(currentSelectedTagsJP)
        tagFilterButton.isHidden = false
        updateTagFilterButtonAppearance()
        applyInsets()
    }

    private func updateTagFilterButtonAppearance() {
        let count = currentSelectedTagsJP.count + currentExcludedTagsJP.count
        let lang = PixAPRuntime.shared.settings.language
        let accent = view.tintColor ?? AppleThemeTokens.pixivBlue
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        let symCfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        cfg.image = UIImage(systemName: "line.3.horizontal.decrease", withConfiguration: symCfg)
        if count > 0 {
            cfg.title = "\(count)"
            cfg.imagePadding = 4
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            cfg.baseForegroundColor = accent
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
                return out
            }
        } else {
            cfg.title = nil
            cfg.contentInsets = .zero
            cfg.baseForegroundColor = .label
        }
        tagFilterButton.configuration = cfg
        tagFilterButton.accessibilityLabel = PixAPL10n.text(
            "bookmark_tag_filter_sheet_title", language: lang, fallback: "标签筛选"
        )
    }

    @objc func presentTagFilterSheet() {
        guard activeTagFilterMediaType != nil else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        reloadLocalTagStrip()
        let sheet = UIHostingController(rootView: BookmarkTagFilterSheetView(
            tags: allIndexedTags,
            workTagSets: allIndexedWorkTagSets,
            initialIncluded: currentSelectedTagsJP,
            initialExcluded: currentExcludedTagsJP,
            initialMatchAll: currentTagMatchAll,
            onApply: { [weak self] included, excluded, matchAll in
                self?.applySelectedLocalTags(included: included, excluded: excluded, matchAll: matchAll)
            },
            onDismiss: { [weak self] in self?.dismiss(animated: true) }
        ))
        sheet.modalPresentationStyle = .pageSheet
        if let detents = sheet.sheetPresentationController {
            detents.detents = [.medium(), .large()]
            detents.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    private func applySelectedLocalTags(included: Set<String>, excluded: Set<String>, matchAll: Bool) {
        currentSelectedTagsJP = included
        currentExcludedTagsJP = excluded
        currentTagMatchAll = matchAll
        let hasFilter = !included.isEmpty || !excluded.isEmpty
        updateTagFilterButtonAppearance()
        switch selectedTab {
        case .illustManga:
            illustTagFilterAutoFillPagesRemaining = hasFilter ? Self.maxTagFilterAutoFillPages : 0
            applyLocalTagFilter()
        case .novel:
            novelTagFilterAutoFillPagesRemaining = hasFilter ? Self.maxTagFilterAutoFillPages : 0
            syncActiveNovelBucketToModel()
        case .watchlist:
            break
        }
    }

    private func matchedIndexedWorkIDs(
        mediaType: BookmarkIndexMediaType,
        tagsJP: Set<String>
    ) -> [String: Set<Int>] {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: scope)
        var result: [String: Set<Int>] = [:]
        for tagJP in tagsJP {
            result[tagJP] = (try? PixAPRuntime.shared.bookmarkTagIndexStore.workIds(
                accountKey: acctKey, mediaType: mediaType, tagJP: tagJP
            )) ?? []
        }
        return result
    }

    func applyLocalTagFilter() {
        let bucket = activeIllustBucket()
        let hasFilter = !selectedIllustTagsJP.isEmpty || !excludedIllustTagsJP.isEmpty
        if hasFilter {
            let unionTags = selectedIllustTagsJP.union(excludedIllustTagsJP)
            let tagMap = matchedIndexedWorkIDs(mediaType: .illustManga, tagsJP: unionTags)
            displayedArtworks = bucket.items.filter { item in
                var workTags = Set(item.tags)
                for tagJP in unionTags where tagMap[tagJP]?.contains(item.id) == true {
                    workTags.insert(tagJP)
                }
                return BookmarkTagFilterEngine.matches(
                    workTags: workTags,
                    included: selectedIllustTagsJP,
                    excluded: excludedIllustTagsJP,
                    matchAll: illustTagMatchAll
                )
            }
        } else {
            displayedArtworks = bucket.items
        }
        waterfall.invalidateLayout()
        illustCollectionView.reloadData()
        activePager?.updateItems(displayedArtworks)
        syncIllustStatusViews()

        if hasFilter,
           displayedArtworks.count < 6,
           illustTagFilterAutoFillPagesRemaining > 0,
           !bucket.isLoading,
           let next = bucket.nextURL, !next.isEmpty {
            illustTagFilterAutoFillPagesRemaining -= 1
            fetchIllustBookmarks(for: illustRestrict, reset: false)
        }
    }

    @objc func handleContinueIllustTagSearch() {
        illustTagFilterAutoFillPagesRemaining = Self.maxTagFilterAutoFillPages
        fetchIllustBookmarks(for: illustRestrict, reset: false)
    }

    func continueNovelTagSearch() {
        novelTagFilterAutoFillPagesRemaining = Self.maxTagFilterAutoFillPages
        fetchNovelBookmarks(for: novelSubTab, reset: false)
    }

    func syncIllustStatusViews() {
        guard selectedTab == .illustManga else { return }
        let bucket = activeIllustBucket()
        if bucket.isLoading && displayedArtworks.isEmpty {
            loadingIndicator.startAnimating()
        } else {
            loadingIndicator.stopAnimating()
        }
        if !bucket.isLoading {
            refreshControl.endRefreshing()
        }
        if let err = bucket.errorMessage, bucket.items.isEmpty, !bucket.isLoading {
            emptyLabel.isHidden = true
            continueTagSearchButton.isHidden = true
            let restrict = illustRestrict
            errorStateView.show(message: err) { [weak self] in
                self?.fetchIllustBookmarks(for: restrict, reset: true)
            }
            return
        }
        errorStateView.hide()
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !displayedArtworks.isEmpty || bucket.isLoading
        let canContinueTagSearch = (!selectedIllustTagsJP.isEmpty || !excludedIllustTagsJP.isEmpty)
            && displayedArtworks.isEmpty
            && !bucket.isLoading
            && (bucket.nextURL?.isEmpty == false)
        if canContinueTagSearch {
            var cfg = continueTagSearchButton.configuration ?? UIButton.Configuration.tinted()
            cfg.title = PixAPL10n.text("bookmark_tag_continue_search", language: lang, fallback: "继续查找更多匹配")
            continueTagSearchButton.configuration = cfg
        }
        continueTagSearchButton.isHidden = !canContinueTagSearch
    }

    // MARK: - Tab & Sub-Control Switching (Isolated Per-Bucket Snapshots)

    func switchTab(to tab: PrimaryTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        refreshChrome()
        updateVisibleCanvas()
        reloadLocalTagStrip()
        applyInsets()
        switch tab {
        case .illustManga:
            applyLocalTagFilter()
            let bucket = activeIllustBucket()
            if !bucket.hasLoadedOnce && !bucket.isLoading {
                fetchIllustBookmarks(for: illustRestrict, reset: true)
            }
        case .novel:
            syncActiveNovelBucketToModel()
            let needsLoad: Bool = novelSubTab == 2
                ? (!novelMarkersBucket.hasLoadedOnce && !novelMarkersBucket.isLoading)
                : (!(novelBuckets[novelSubTab]?.hasLoadedOnce ?? false) && !(novelBuckets[novelSubTab]?.isLoading ?? false))
            if needsLoad {
                fetchNovelBookmarks(for: novelSubTab, reset: true)
            }
        case .watchlist:
            syncWatchlistBucketsToModel()
            if !watchlistMangaBucket.hasLoadedOnce && !watchlistMangaBucket.isLoading {
                fetchWatchlistManga(reset: true)
            }
            if !watchlistNovelBucket.hasLoadedOnce && !watchlistNovelBucket.isLoading {
                fetchWatchlistNovel(reset: true)
            }
        }
    }

    @objc func handleRefresh() {
        switch selectedTab {
        case .illustManga:
            fetchIllustBookmarks(for: illustRestrict, reset: true)
        case .novel:
            fetchNovelBookmarks(for: novelSubTab, reset: true)
        case .watchlist:
            fetchWatchlistManga(reset: true)
            fetchWatchlistNovel(reset: true)
        }
    }

    @objc func handleSubControlChanged() {
        let idx = subControl.selectedSegmentIndex
        switch selectedTab {
        case .illustManga:
            guard idx != illustRestrict else { return }
            illustRestrict = idx
            setFloatingSubBarHidden(false, animated: true)
            restoreIllustDiskSnapshotIfAvailable(for: idx)
            applyLocalTagFilter()
            let bucket = activeIllustBucket()
            if !bucket.hasLoadedOnce && !bucket.isLoading {
                fetchIllustBookmarks(for: idx, reset: true)
            }
        case .novel:
            guard idx != novelSubTab else { return }
            novelSubTab = idx
            reloadLocalTagStrip()
            syncActiveNovelBucketToModel()
            let needsLoad: Bool = idx == 2
                ? (!novelMarkersBucket.hasLoadedOnce && !novelMarkersBucket.isLoading)
                : (!(novelBuckets[idx]?.hasLoadedOnce ?? false) && !(novelBuckets[idx]?.isLoading ?? false))
            if needsLoad {
                fetchNovelBookmarks(for: idx, reset: true)
            }
        case .watchlist:
            swiftUIModel.watchlistFilter = idx
        }
    }

    // MARK: - Notifications

    @objc func handleSettingsChanged(_ note: Notification) {
        let cat = AppSettingsStore.changeCategory(from: note)
        if cat.contains(.language) {
            refreshChrome()
            swiftUIModel.revision &+= 1
        }
        if cat.requiresLayoutRefresh {
            let live = liveDisplayConfig()
            config = live
            waterfall.defaultColumns = max(1, live.columns)
            waterfall.invalidateLayout()
            illustCollectionView.reloadData()
        }
        reloadLocalTagStrip()
    }

    @objc func handleMuteChanged(_ note: Notification) {
        for key in illustBuckets.keys {
            if let existing = illustBuckets[key]?.items, !existing.isEmpty {
                illustBuckets[key]?.items = NativeFeedDiskCache.reapplyLiveContentFilter(to: existing, allowAI: true)
            }
        }
        if selectedTab == .illustManga {
            applyLocalTagFilter()
        }
    }

    @objc func handleAccountChanged(_ note: Notification) {
        cancelAllBucketTasks()
        illustBuckets = [0: IllustBookmarkBucket(), 1: IllustBookmarkBucket()]
        novelBuckets = [0: NovelListBucket(), 1: NovelListBucket()]
        novelMarkersBucket = NovelMarkersBucket()
        watchlistMangaBucket = WatchlistMangaBucket()
        watchlistNovelBucket = WatchlistNovelBucket()
        unbookmarkedWorkVersions.removeAll()
        unbookmarkedNovelVersions.removeAll()
        bookmarkMutationVersion &+= 1
        selectedIllustTagsJP.removeAll()
        excludedIllustTagsJP.removeAll()
        selectedNovelTagsJP.removeAll()
        excludedNovelTagsJP.removeAll()
        illustTagFilterAutoFillPagesRemaining = 0
        novelTagFilterAutoFillPagesRemaining = 0
        displayedArtworks = []
        reloadLocalTagStrip()
        applyLocalTagFilter()
        syncActiveNovelBucketToModel()
        syncWatchlistBucketsToModel()
        switch selectedTab {
        case .illustManga:
            fetchIllustBookmarks(for: illustRestrict, reset: true)
        case .novel:
            fetchNovelBookmarks(for: novelSubTab, reset: true)
        case .watchlist:
            fetchWatchlistManga(reset: true)
            fetchWatchlistNovel(reset: true)
        }
    }

    @objc func handleBookmarkChanged(_ note: Notification) {
        guard let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        bookmarkMutationVersion &+= 1
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        if !event.isBookmarked {
            unbookmarkedWorkVersions[event.illustId] = bookmarkMutationVersion
            NativeCoreService.shared.silentlyRemoveBookmarkIndex(
                workId: event.illustId, expectedScope: scope, runtime: rt
            )
            for key in illustBuckets.keys {
                illustBuckets[key]?.items.removeAll { $0.id == event.illustId }
            }
            applyLocalTagFilter()
            reloadLocalTagStrip()
        } else {
            unbookmarkedWorkVersions.removeValue(forKey: event.illustId)
        }
    }

    @objc func handleNovelBookmarkChanged(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        bookmarkMutationVersion &+= 1
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        if !bookmarked {
            unbookmarkedNovelVersions[nid] = bookmarkMutationVersion
            NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(novelId: nid, expectedScope: scope, runtime: rt)
            for key in novelBuckets.keys {
                novelBuckets[key]?.items.removeAll { $0.id == nid }
            }
            if selectedTab == .novel {
                reloadLocalTagStrip()
                syncActiveNovelBucketToModel()
            }
        } else {
            unbookmarkedNovelVersions.removeValue(forKey: nid)
        }
    }

    // MARK: - Illust Bookmarks Fetching (Scope + Generation + Mutation-Version Guarded)

    func fetchIllustBookmarks(for restrictIndex: Int, reset: Bool) {
        var bucket = illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
        if reset {
            bucket.task?.cancel()
            bucket.generation &+= 1
            bucket.isLoading = true
            bucket.errorMessage = nil
        } else {
            guard !bucket.isLoading, let next = bucket.nextURL, !next.isEmpty else { return }
            bucket.isLoading = true
        }
        let gen = bucket.generation
        let cursor = reset ? nil : bucket.nextURL
        let restrict = restrictIndex == 1 ? "private" : "public"

        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: expectedScope)
        let startMutationVersion = bookmarkMutationVersion
        let startSyncSeq = IllustBookmarkSyncCoordinator.shared.currentSeq

        illustBuckets[restrictIndex] = bucket
        if selectedTab == .illustManga && illustRestrict == restrictIndex {
            syncIllustStatusViews()
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let uid = expectedScope.userId.flatMap(Int.init), uid > 0 else {
                if self.illustBuckets[restrictIndex]?.generation == gen {
                    self.illustBuckets[restrictIndex]?.isLoading = false
                    self.illustBuckets[restrictIndex]?.hasLoadedOnce = true
                    if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                        self.syncIllustStatusViews()
                    }
                }
                return
            }
            do {
                let resp = try await rt.api.getUserBookmarks(
                    userId: uid,
                    restrict: restrict,
                    tag: nil,
                    nextURL: cursor,
                    expectedScope: expectedScope
                )
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.illustBuckets[restrictIndex]?.generation == gen else {
                    return
                }

                // P1-05: Filter out works unbookmarked while this response was in-flight
                // BEFORE updating UI or writing SQLite tag index!
                let survivingIllusts = resp.illusts.filter { ill in
                    if let delVer = self.unbookmarkedWorkVersions[ill.id], delVer > startMutationVersion {
                        return false
                    }
                    if let confirmed = IllustBookmarkSyncCoordinator.shared.confirmedEntry(for: ill.id),
                       confirmed.seq > startSyncSeq,
                       !confirmed.isBookmarked {
                        return false
                    }
                    return true
                }

                // Silently index tags ONLY after scope + generation + mutation reconciliation succeed.
                for ill in survivingIllusts {
                    let tagInputs = ill.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
                    if !tagInputs.isEmpty {
                        try? rt.bookmarkTagIndexStore.indexWorkTags(
                            accountKey: acctKey, mediaType: .illustManga, workId: ill.id, tags: tagInputs
                        )
                    }
                }

                let core = NativeCoreService.shared
                let mapped = survivingIllusts.map { core.cardItem(from: $0, allowAI: true) }
                var updated = self.illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
                guard updated.generation == gen else { return }
                updated.isLoading = false
                updated.hasLoadedOnce = true
                updated.errorMessage = nil
                updated.nextURL = resp.nextUrl
                if reset {
                    updated.items = mapped
                } else {
                    let existing = Set(updated.items.map(\.id))
                    updated.items.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                }
                self.illustBuckets[restrictIndex] = updated
                if reset && !updated.items.isEmpty {
                    NativeFeedDiskCache.save(
                        BookmarkIllustDiskSnapshot(artworks: Array(updated.items.prefix(40))),
                        slot: self.illustBookmarkSnapshotSlot(for: restrictIndex)
                    )
                }
                if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                    self.reloadLocalTagStrip()
                    self.applyLocalTagFilter()
                }
            } catch is CancellationError {
                if self.illustBuckets[restrictIndex]?.generation == gen {
                    self.illustBuckets[restrictIndex]?.isLoading = false
                    if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                        self.syncIllustStatusViews()
                    }
                }
            } catch {
                guard self.illustBuckets[restrictIndex]?.generation == gen else { return }
                self.illustBuckets[restrictIndex]?.isLoading = false
                self.illustBuckets[restrictIndex]?.errorMessage = error.localizedDescription
                if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                    self.syncIllustStatusViews()
                }
            }
        }
        illustBuckets[restrictIndex]?.task = task
    }

    // MARK: - Novel Bookmarks & Markers Fetching (Per-SubTab Isolated)

    func syncActiveNovelBucketToModel() {
        swiftUIModel.isNovelMarkersMode = (novelSubTab == 2)
        if novelSubTab == 2 {
            swiftUIModel.markedNovels = novelMarkersBucket.items
            swiftUIModel.isLoadingNovels = novelMarkersBucket.isLoading
            swiftUIModel.hasMoreNovels = novelMarkersBucket.nextURL?.isEmpty == false
            swiftUIModel.novelErrorMessage = novelMarkersBucket.errorMessage
        } else {
            let b = novelBuckets[novelSubTab] ?? NovelListBucket()
            let hasFilter = !selectedNovelTagsJP.isEmpty || !excludedNovelTagsJP.isEmpty
            let filteredNovels: [PixivNovel]
            if hasFilter {
                let unionTags = selectedNovelTagsJP.union(excludedNovelTagsJP)
                let tagMap = matchedIndexedWorkIDs(mediaType: .novel, tagsJP: unionTags)
                filteredNovels = b.items.filter { novel in
                    var workTags = Set(novel.tags.map(\.name))
                    for tagJP in unionTags where tagMap[tagJP]?.contains(novel.id) == true {
                        workTags.insert(tagJP)
                    }
                    return BookmarkTagFilterEngine.matches(
                        workTags: workTags,
                        included: selectedNovelTagsJP,
                        excluded: excludedNovelTagsJP,
                        matchAll: novelTagMatchAll
                    )
                }
            } else {
                filteredNovels = b.items
            }
            swiftUIModel.novels = filteredNovels
            swiftUIModel.isLoadingNovels = b.isLoading
            swiftUIModel.hasMoreNovels = b.nextURL?.isEmpty == false
            swiftUIModel.hasActiveNovelTagFilter = hasFilter
            swiftUIModel.novelErrorMessage = b.errorMessage

            if selectedTab == .novel,
               hasFilter,
               filteredNovels.count < 6,
               novelTagFilterAutoFillPagesRemaining > 0,
               !b.isLoading,
               let next = b.nextURL, !next.isEmpty {
                novelTagFilterAutoFillPagesRemaining -= 1
                fetchNovelBookmarks(for: novelSubTab, reset: false)
            }
        }
    }

    func fetchNovelBookmarks(for subTab: Int, reset: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        let startMutationVersion = bookmarkMutationVersion

        if subTab == 2 {
            if reset {
                novelMarkersBucket.task?.cancel()
                novelMarkersBucket.generation &+= 1
                novelMarkersBucket.isLoading = true
                novelMarkersBucket.errorMessage = nil
            } else {
                guard !novelMarkersBucket.isLoading, let next = novelMarkersBucket.nextURL, !next.isEmpty else { return }
                novelMarkersBucket.isLoading = true
            }
            let gen = novelMarkersBucket.generation
            let cursor = reset ? nil : novelMarkersBucket.nextURL
            if selectedTab == .novel && novelSubTab == 2 { syncActiveNovelBucketToModel() }

            novelMarkersBucket.task = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let resp = try await rt.api.getNovelMarkers(nextURL: cursor, expectedScope: expectedScope)
                    guard !Task.isCancelled,
                          self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                          self.novelMarkersBucket.generation == gen else { return }
                    self.novelMarkersBucket.isLoading = false
                    self.novelMarkersBucket.hasLoadedOnce = true
                    self.novelMarkersBucket.errorMessage = nil
                    self.novelMarkersBucket.nextURL = resp.nextUrl
                    if reset {
                        self.novelMarkersBucket.items = resp.markedNovels
                    } else {
                        let existing = Set(self.novelMarkersBucket.items.map(\.novel.id))
                        self.novelMarkersBucket.items.append(contentsOf: resp.markedNovels.filter { !existing.contains($0.novel.id) })
                    }
                    if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                } catch is CancellationError {
                    if self.novelMarkersBucket.generation == gen {
                        self.novelMarkersBucket.isLoading = false
                        if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                    }
                } catch {
                    guard self.novelMarkersBucket.generation == gen else { return }
                    self.novelMarkersBucket.isLoading = false
                    self.novelMarkersBucket.errorMessage = error.localizedDescription
                    if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                }
            }
            return
        }

        var bucket = novelBuckets[subTab] ?? NovelListBucket()
        if reset {
            bucket.task?.cancel()
            bucket.generation &+= 1
            bucket.isLoading = true
            bucket.errorMessage = nil
        } else {
            guard !bucket.isLoading, let next = bucket.nextURL, !next.isEmpty else { return }
            bucket.isLoading = true
        }
        let gen = bucket.generation
        let cursor = reset ? nil : bucket.nextURL
        novelBuckets[subTab] = bucket
        if selectedTab == .novel && novelSubTab == subTab { syncActiveNovelBucketToModel() }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let uid = expectedScope.userId.flatMap(Int.init), uid > 0 else {
                if self.novelBuckets[subTab]?.generation == gen {
                    self.novelBuckets[subTab]?.isLoading = false
                    self.novelBuckets[subTab]?.hasLoadedOnce = true
                    if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
                }
                return
            }
            do {
                let resp = try await rt.api.getUserBookmarkNovels(
                    userId: uid,
                    restrict: subTab == 1 ? "private" : "public",
                    nextURL: cursor,
                    expectedScope: expectedScope
                )
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.novelBuckets[subTab]?.generation == gen else { return }
                let surviving = resp.novels.filter { novel in
                    if let delVer = self.unbookmarkedNovelVersions[novel.id], delVer > startMutationVersion {
                        return false
                    }
                    return true
                }
                let acctKey = NativeCoreService.bookmarkAccountKey(for: expectedScope)
                for novel in surviving {
                    let tagInputs = novel.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
                    if !tagInputs.isEmpty {
                        try? rt.bookmarkTagIndexStore.indexWorkTags(
                            accountKey: acctKey, mediaType: .novel, workId: novel.id, tags: tagInputs
                        )
                    }
                }
                var updated = self.novelBuckets[subTab] ?? NovelListBucket()
                guard updated.generation == gen else { return }
                updated.isLoading = false
                updated.hasLoadedOnce = true
                updated.errorMessage = nil
                updated.nextURL = resp.nextUrl
                if reset {
                    updated.items = surviving
                } else {
                    let existing = Set(updated.items.map(\.id))
                    updated.items.append(contentsOf: surviving.filter { !existing.contains($0.id) })
                }
                self.novelBuckets[subTab] = updated
                if self.selectedTab == .novel && self.novelSubTab == subTab {
                    self.reloadLocalTagStrip()
                    self.syncActiveNovelBucketToModel()
                }
            } catch is CancellationError {
                if self.novelBuckets[subTab]?.generation == gen {
                    self.novelBuckets[subTab]?.isLoading = false
                    if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
                }
            } catch {
                guard self.novelBuckets[subTab]?.generation == gen else { return }
                self.novelBuckets[subTab]?.isLoading = false
                self.novelBuckets[subTab]?.errorMessage = error.localizedDescription
                if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
            }
        }
        novelBuckets[subTab]?.task = task
    }

    // MARK: - Watchlist Fetching (Independent Manga & Novel Cursors + Error Retention)

    func syncWatchlistBucketsToModel() {
        swiftUIModel.mangaSeries = watchlistMangaBucket.items
        swiftUIModel.novelSeries = watchlistNovelBucket.items
        swiftUIModel.isLoadingMangaWatchlist = watchlistMangaBucket.isLoading
        swiftUIModel.isLoadingNovelWatchlist = watchlistNovelBucket.isLoading
        swiftUIModel.hasMoreMangaWatchlist = watchlistMangaBucket.nextURL?.isEmpty == false
        swiftUIModel.hasMoreNovelWatchlist = watchlistNovelBucket.nextURL?.isEmpty == false
        swiftUIModel.mangaWatchlistError = watchlistMangaBucket.errorMessage
        swiftUIModel.novelWatchlistError = watchlistNovelBucket.errorMessage
    }

    func fetchWatchlistManga(reset: Bool) {
        if reset {
            watchlistMangaBucket.task?.cancel()
            watchlistMangaBucket.generation &+= 1
            watchlistMangaBucket.isLoading = true
            watchlistMangaBucket.errorMessage = nil
        } else {
            guard !watchlistMangaBucket.isLoading, let next = watchlistMangaBucket.nextURL, !next.isEmpty else { return }
            watchlistMangaBucket.isLoading = true
        }
        let gen = watchlistMangaBucket.generation
        let cursor = reset ? nil : watchlistMangaBucket.nextURL
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        syncWatchlistBucketsToModel()

        watchlistMangaBucket.task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await rt.api.getWatchlistManga(nextURL: cursor, expectedScope: expectedScope)
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.watchlistMangaBucket.generation == gen else { return }
                self.watchlistMangaBucket.isLoading = false
                self.watchlistMangaBucket.hasLoadedOnce = true
                self.watchlistMangaBucket.errorMessage = nil
                self.watchlistMangaBucket.nextURL = resp.nextUrl
                if reset {
                    self.watchlistMangaBucket.items = resp.series
                } else {
                    let existing = Set(self.watchlistMangaBucket.items.map(\.id))
                    self.watchlistMangaBucket.items.append(contentsOf: resp.series.filter { !existing.contains($0.id) })
                }
                self.syncWatchlistBucketsToModel()
            } catch is CancellationError {
                if self.watchlistMangaBucket.generation == gen {
                    self.watchlistMangaBucket.isLoading = false
                    self.syncWatchlistBucketsToModel()
                }
            } catch {
                guard self.watchlistMangaBucket.generation == gen else { return }
                self.watchlistMangaBucket.isLoading = false
                self.watchlistMangaBucket.errorMessage = error.localizedDescription
                self.syncWatchlistBucketsToModel()
            }
        }
    }

    func fetchWatchlistNovel(reset: Bool) {
        if reset {
            watchlistNovelBucket.task?.cancel()
            watchlistNovelBucket.generation &+= 1
            watchlistNovelBucket.isLoading = true
            watchlistNovelBucket.errorMessage = nil
        } else {
            guard !watchlistNovelBucket.isLoading, let next = watchlistNovelBucket.nextURL, !next.isEmpty else { return }
            watchlistNovelBucket.isLoading = true
        }
        let gen = watchlistNovelBucket.generation
        let cursor = reset ? nil : watchlistNovelBucket.nextURL
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        syncWatchlistBucketsToModel()

        watchlistNovelBucket.task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await rt.api.getWatchlistNovel(nextURL: cursor, expectedScope: expectedScope)
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.watchlistNovelBucket.generation == gen else { return }
                self.watchlistNovelBucket.isLoading = false
                self.watchlistNovelBucket.hasLoadedOnce = true
                self.watchlistNovelBucket.errorMessage = nil
                self.watchlistNovelBucket.nextURL = resp.nextUrl
                if reset {
                    self.watchlistNovelBucket.items = resp.series
                } else {
                    let existing = Set(self.watchlistNovelBucket.items.map(\.id))
                    self.watchlistNovelBucket.items.append(contentsOf: resp.series.filter { !existing.contains($0.id) })
                }
                self.syncWatchlistBucketsToModel()
            } catch is CancellationError {
                if self.watchlistNovelBucket.generation == gen {
                    self.watchlistNovelBucket.isLoading = false
                    self.syncWatchlistBucketsToModel()
                }
            } catch {
                guard self.watchlistNovelBucket.generation == gen else { return }
                self.watchlistNovelBucket.isLoading = false
                self.watchlistNovelBucket.errorMessage = error.localizedDescription
                self.syncWatchlistBucketsToModel()
            }
        }
    }

    // MARK: - Navigation Helpers

    func openNovel(novelId: Int, preloaded: PixivNovel?) {
        PixAPNovelZoomPresenter.present(novelId: novelId, preloadedNovel: preloaded, from: self)
    }

    func openAuthor(user: PixivUser) {
        guard user.id > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
        let vc = UserProfileViewController(
            userId: user.id, initialName: user.name, initialAvatarPath: p,
            initialAvatarUrl: u, initialFollowed: user.isFollowed
        )
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    func openNovelSeries(_ seriesId: Int) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    func openMangaSeries(seriesId: Int, title: String) {
        let vc = NativeSeriesDetailViewController(seriesId: seriesId, initialTitle: title, initialWatchlisted: true)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id,
                    bookmarked: target,
                    restrict: isPrivate ? "private" : "public",
                    expectedScope: expectedScope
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
                        userInfo: ["novelId": novel.id, "bookmarked": target]
                    )
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }
}
