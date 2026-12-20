import SwiftUI
import UIKit
import PixAPCore

private func novelSearchL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

// MARK: - Unified Novel Search Result Surface

struct NovelSearchResultRootView: View {
    let initialKeyword: String
    let onBack: () -> Void
    let onOpenNovel: (PixivNovel, Bool) -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSeries: (Int, Bool) -> Void

    @State private var keyword: String
    @State private var filterState: NativeSearchFilterState
    @State private var rawNovels: [PixivNovel] = []
    @State private var novels: [PixivNovel] = []
    @State private var bookmarkInFlightTokens: [Int: UUID] = [:]
    @State private var lastAccountScope = NovelSeriesLastReadStore.currentScopeSnapshot()
    @State private var filterRevision: UInt64 = 0
    @State private var hasLoadedInitial = false
    @State private var nextURL: String?
    @State private var loading = false
    @State private var loadError: String?
    @State private var searchGeneration = 0
    @State private var datasetResetGeneration = 0
    @FocusState private var isSearchFieldFocused: Bool
    @State private var lastAutoHandledLink: String = ""
    @State private var filterBarHidden = false
    @State private var scrollToTopVisible = false
    @State private var lastScrollOffsetY: CGFloat = 0
    @State private var scrollAnchorY: CGFloat = 0

    init(
        initialKeyword: String,
        onBack: @escaping () -> Void,
        onOpenNovel: @escaping (PixivNovel, Bool) -> Void,
        onOpenAuthor: @escaping (Int) -> Void,
        onOpenSeries: @escaping (Int, Bool) -> Void
    ) {
        self.initialKeyword = initialKeyword
        self.onBack = onBack
        self.onOpenNovel = onOpenNovel
        self.onOpenAuthor = onOpenAuthor
        self.onOpenSeries = onOpenSeries
        _keyword = State(initialValue: initialKeyword)
        var initial = NativeSearchFilterState()
        let saved = PixAPRuntime.shared.settings.searchFilterPreferences
        if saved.rememberSelection {
            initial.rememberSelection = true
            initial.sort = saved.sort == "popular_desc" ? "popular_desc" : (saved.sort == "date_asc" ? "date_asc" : "date_desc")
            let allowedTargets = ["partial_match_for_tags", "exact_match_for_tags", "text", "keyword"]
            initial.searchTarget = allowedTargets.contains(saved.searchTarget) ? saved.searchTarget : "partial_match_for_tags"
            initial.searchAIType = saved.searchAIType
        }
        _filterState = State(initialValue: initial)
    }

    private var allowAIForDisplay: Bool {
        filterState.searchAIType != 1
    }

    private var cols: [GridItem] {
        UIDevice.current.isPadOrMac
            ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            : [GridItem(.flexible())]
    }

    var body: some View {
        let isPad = UIDevice.current.isPadOrMac
        // 用户决策：小说搜索结果页行为与主搜索结果页统一：搜索框永久置顶配渐进模糊，筛选栏上滑隐藏、下滑立即浮现，下滚超半页右下角浮现 48pt 磨砂液态玻璃回顶按钮。
        ScrollViewReader { scrollProxy in
            ZStack(alignment: .top) {
                Color.pixapGroupedBackground.ignoresSafeArea()

                ScrollView {
                    Color.clear.frame(height: 0).id("novel-search-top")
                    let hasMoreResults = (nextURL?.isEmpty == false)
                    if loading && novels.isEmpty {
                        ProgressView().padding(.top, 64)
                    } else if novels.isEmpty, let err = loadError {
                        NovelNativeErrorStateView(message: err) {
                            Task { await runSearch() }
                        }
                        .frame(maxWidth: .infinity, minHeight: 320)
                        .padding(.top, 24)
                    } else if novels.isEmpty, hasMoreResults {
                        NovelFilteredPageContinueView {
                            Task { await loadMore() }
                        }
                        .padding(.top, 36)
                    } else if novels.isEmpty {
                        ContentUnavailableView(
                            novelSearchL10n("novel_search_empty_result", fallback: "未找到相关小说"),
                            systemImage: "magnifyingglass"
                        )
                        .padding(.top, 64)
                    } else {
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(novels) { novel in
                                NovelCardRowView(
                                    novel: novel,
                                    allowAI: allowAIForDisplay,
                                    onTap: { onOpenNovel(novel, allowAIForDisplay) },
                                    onTapAuthor: { onOpenAuthor(novel.user.id) },
                                    onTapSeries: { onOpenSeries($0, allowAIForDisplay) },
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
                        .frame(maxWidth: isPad ? 880 : .infinity)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, isPad ? 24 : 16)
                        .padding(.bottom, 12)

                        NovelPaginationFooterView(hasMore: hasMoreResults, isLoading: loading) {
                            Task { await loadMore() }
                        }
                        .padding(.bottom, 24)
                    }
                }
                .safeAreaPadding(.top, 96)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .onScrollGeometryChange(for: NovelSearchScrollSnapshot.self) { geo in
                    NovelSearchScrollSnapshot(
                        y: geo.contentOffset.y + geo.contentInsets.top,
                        contentHeight: geo.contentSize.height,
                        visibleHeight: geo.visibleRect.height
                    )
                } action: { _, snap in
                    handleSearchResultScroll(snap)
                }

                topHeaderBar
                scrollToTopButton(scrollProxy: scrollProxy)
            }
        }
        .task {
            let _ = filterRevision
            if !hasLoadedInitial && !loading {
                await runSearch()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapNovelBookmarkDidChange)) { note in
            guard let nid = note.userInfo?["novelId"] as? Int,
                  let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            patchBookmarkInArrays(novelId: nid, bookmarked: bookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            let live = NovelSeriesLastReadStore.currentScopeSnapshot()
            guard !live.matchesActiveSession(lastAccountScope) else { return }
            lastAccountScope = live
            searchGeneration += 1
            datasetResetGeneration += 1
            nextURL = nil
            loadError = nil
            loading = false
            bookmarkInFlightTokens.removeAll()
            rawNovels = []
            novels = []
            Task { await runSearch() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            guard AppSettingsStore.changeCategory(from: note).contains(.contentFilter) else { return }
            novels = filterNovelBatch(rawNovels)
            filterRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            novels = filterNovelBatch(rawNovels)
            filterRevision &+= 1
        }
    }

    private var topHeaderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                // 用户决策：搜索输入框不套 `.interactive()` 液态玻璃（避免 iPad 拦截焦点），支持清空与粘贴 Pixiv 链接直达。
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(novelSearchL10n("novel_search_field_placeholder", fallback: "搜索小说"), text: $keyword)
                        .textFieldStyle(.plain)
                        .macCleanTextField()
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
                .onTapGesture { isSearchFieldFocused = true }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            filterBarRow
                .opacity(filterBarHidden ? 0 : 1)
                .offset(y: filterBarHidden ? -16 : 0)
                .allowsHitTesting(!filterBarHidden)
                .animation(.easeInOut(duration: 0.22), value: filterBarHidden)
        }
    }

    private var filterBarRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button(novelSearchL10n("search_ai_all", fallback: "全部（含AI）")) { applyFilterMutation { $0.searchAIType = 0 } }
                    Button(novelSearchL10n("search_ai_human_only", fallback: "只看手绘")) { applyFilterMutation { $0.searchAIType = 1 } }
                    Button(novelSearchL10n("search_ai_only", fallback: "只看AI")) { applyFilterMutation { $0.searchAIType = 2 } }
                } label: {
                    Label(aiFilterLabel, systemImage: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(filterState.searchAIType == 0 ? Color.primary : Color.accentColor)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button(novelSearchL10n("novel_search_sort_newest", fallback: "最新")) { applyFilterMutation { $0.sort = "date_desc" } }
                    Button(novelSearchL10n("novel_search_sort_oldest", fallback: "从旧到新")) { applyFilterMutation { $0.sort = "date_asc" } }
                    Button(novelSearchL10n("novel_search_sort_popular", fallback: "按热度")) { applyFilterMutation { $0.sort = "popular_desc" } }
                } label: {
                    Label(sortLabel, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(filterState.sort == "date_desc" ? Color.primary : Color.accentColor)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button(novelSearchL10n("novel_search_target_partial_tag", fallback: "标签部分一致")) { applyFilterMutation { $0.searchTarget = "partial_match_for_tags" } }
                    Button(novelSearchL10n("novel_search_target_exact_tag", fallback: "标签完全一致")) { applyFilterMutation { $0.searchTarget = "exact_match_for_tags" } }
                    Button(novelSearchL10n("novel_search_target_text", fallback: "正文匹配")) { applyFilterMutation { $0.searchTarget = "text" } }
                    Button(novelSearchL10n("novel_search_target_keyword", fallback: "关键词")) { applyFilterMutation { $0.searchTarget = "keyword" } }
                } label: {
                    Label(targetLabel, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(filterState.searchTarget == "partial_match_for_tags" ? Color.primary : Color.accentColor)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    ForEach(NativeSearchFilterState.starNumbers, id: \.self) { num in
                        Button(num == 0 ? novelSearchL10n("filter_unlimited", fallback: "默认不限") : "\(num) users入り") {
                            applyFilterMutation { $0.starValue = num }
                        }
                    }
                } label: {
                    Label(starFilterLabel, systemImage: "bookmark")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(filterState.starValue == 0 ? Color.primary : Color.accentColor)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button(novelSearchL10n("search_date_any", fallback: "时间不限")) { applyFilterMutation { $0.datePreset = "none" } }
                    Button(novelSearchL10n("search_date_24h", fallback: "24小时")) { applyFilterMutation { $0.datePreset = "day1" } }
                    Button(novelSearchL10n("search_date_week", fallback: "1周内")) { applyFilterMutation { $0.datePreset = "week1" } }
                    Button(novelSearchL10n("search_date_month", fallback: "1个月内")) { applyFilterMutation { $0.datePreset = "month1" } }
                    Button(novelSearchL10n("search_date_6m", fallback: "半年内")) { applyFilterMutation { $0.datePreset = "month6" } }
                    Button(novelSearchL10n("search_date_year", fallback: "1年内")) { applyFilterMutation { $0.datePreset = "year1" } }
                } label: {
                    Label(dateFilterLabel, systemImage: "calendar")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(filterState.datePreset == "none" ? Color.primary : Color.accentColor)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button {
                        toggleRememberSelection()
                    } label: {
                        Label(
                            novelSearchL10n("remember_current_selection", fallback: "记住当前选择"),
                            systemImage: filterState.rememberSelection ? "checkmark.square.fill" : "square"
                        )
                    }
                    Button(role: .destructive) {
                        applyFilterMutation { $0.reset() }
                    } label: {
                        Label(novelSearchL10n("reset_filter", fallback: "重置筛选"), systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 34, height: 34)
                }
                .foregroundStyle(filterState.activeFilterCount(includesUgoira: false) > 0 ? Color.accentColor : Color.primary)
                .macCleanMenuButton()
                .glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private func scrollToTopButton(scrollProxy: ScrollViewProxy) -> some View {
        if scrollToTopVisible {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        PixAPHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            scrollProxy.scrollTo("novel-search-top", anchor: .top)
                            filterBarHidden = false
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(.trailing, 16)
                    .padding(.bottom, 18)
                }
            }
            .transition(.scale(scale: 0.86).combined(with: .opacity))
        }
    }

    private struct NovelSearchScrollSnapshot: Equatable {
        let y: CGFloat
        let contentHeight: CGFloat
        let visibleHeight: CGFloat
    }

    private func handleSearchResultScroll(_ snap: NovelSearchScrollSnapshot) {
        let y = max(0, snap.y)
        let threshold = max(240, snap.visibleHeight * 0.5)
        let shouldShowTop = y > threshold
        if shouldShowTop != scrollToTopVisible {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                scrollToTopVisible = shouldShowTop
            }
        }
        if y <= 24 {
            lastScrollOffsetY = y
            scrollAnchorY = y
            if filterBarHidden {
                withAnimation(.easeOut(duration: 0.20)) { filterBarHidden = false }
            }
            return
        }
        let maxScrollY = max(0, snap.contentHeight - snap.visibleHeight)
        if maxScrollY > 40 && y >= maxScrollY - 12 {
            lastScrollOffsetY = y
            scrollAnchorY = y
            return
        }
        let step = y - lastScrollOffsetY
        lastScrollOffsetY = y
        if step > 0.2 {
            if y - scrollAnchorY > 18 && y > 48 && !filterBarHidden {
                scrollAnchorY = y
                withAnimation(.easeInOut(duration: 0.22)) { filterBarHidden = true }
            } else if filterBarHidden {
                scrollAnchorY = y
            }
        } else if step < -0.2 {
            if scrollAnchorY - y > 6 && filterBarHidden {
                scrollAnchorY = y
                withAnimation(.easeOut(duration: 0.20)) { filterBarHidden = false }
            } else if !filterBarHidden {
                scrollAnchorY = y
            }
        }
    }

    private func toggleRememberSelection() {
        filterState.rememberSelection.toggle()
        var prefs = PixAPRuntime.shared.settings.searchFilterPreferences
        prefs.rememberSelection = filterState.rememberSelection
        if filterState.rememberSelection {
            prefs.sort = filterState.sort
            prefs.searchTarget = filterState.searchTarget
            prefs.searchAIType = filterState.searchAIType
        }
        PixAPRuntime.shared.settings.searchFilterPreferences = prefs
    }

    private func applyFilterMutation(_ mutate: (inout NativeSearchFilterState) -> Void) {
        mutate(&filterState)
        if filterState.rememberSelection {
            var prefs = PixAPRuntime.shared.settings.searchFilterPreferences
            prefs.sort = filterState.sort
            prefs.searchTarget = filterState.searchTarget
            prefs.searchAIType = filterState.searchAIType
            PixAPRuntime.shared.settings.searchFilterPreferences = prefs
        }
        Task { await runSearch() }
    }

    private func filterNovelBatch(_ items: [PixivNovel], aiFilterOverride: Int? = nil) -> [PixivNovel] {
        let aiFilter = aiFilterOverride ?? filterState.searchAIType
        var filtered = NovelContentFilter.filterNovels(items, allowAI: true)
        if aiFilter == 1 {
            filtered = filtered.filter { !$0.isAI }
        } else if aiFilter == 2 {
            filtered = filtered.filter(\.isAI)
        }
        return filtered
    }

    private var aiFilterLabel: String {
        switch filterState.searchAIType {
        case 1: return novelSearchL10n("search_ai_human_only", fallback: "只看手绘")
        case 2: return novelSearchL10n("search_ai_only", fallback: "只看AI")
        default: return novelSearchL10n("search_ai_capsule_all", fallback: "含AI")
        }
    }

    private var sortLabel: String {
        switch filterState.sort {
        case "date_asc": return novelSearchL10n("novel_search_sort_oldest", fallback: "从旧到新")
        case "popular_desc": return novelSearchL10n("novel_search_sort_popular", fallback: "按热度")
        default: return novelSearchL10n("novel_search_sort_newest", fallback: "最新")
        }
    }

    private var targetLabel: String {
        switch filterState.searchTarget {
        case "exact_match_for_tags": return novelSearchL10n("novel_search_target_exact_tag", fallback: "标签完全一致")
        case "text": return novelSearchL10n("novel_search_target_text", fallback: "正文匹配")
        case "keyword": return novelSearchL10n("novel_search_target_keyword", fallback: "关键词")
        default: return novelSearchL10n("novel_search_target_partial_tag", fallback: "标签部分一致")
        }
    }

    private var starFilterLabel: String {
        filterState.starValue > 0 ? "\(filterState.starValue) users入り" : novelSearchL10n("users_iri_tag_filter", fallback: "人气标签")
    }

    private var dateFilterLabel: String {
        switch filterState.datePreset {
        case "day1": return novelSearchL10n("search_date_24h", fallback: "24小时")
        case "week1": return novelSearchL10n("search_date_week", fallback: "1周内")
        case "month1": return novelSearchL10n("search_date_month", fallback: "1个月内")
        case "month6": return novelSearchL10n("search_date_6m", fallback: "半年内")
        case "year1": return novelSearchL10n("search_date_year", fallback: "1年内")
        default: return novelSearchL10n("search_post_date_menu_title", fallback: "投稿时间")
        }
    }

    private func handlePastedPixivLinkIfNeeded(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            lastAutoHandledLink = ""
            return
        }
        guard trimmed != lastAutoHandledLink,
              let target = PixivLinkParser.parse(trimmed) else { return }
        lastAutoHandledLink = trimmed
        isSearchFieldFocused = false
        PixAPHaptics.impact(.light)
        NativeHUD.showInfo(DeepLinkRouter.openingHUDMessage(for: target))
        DispatchQueue.main.async { keyword = "" }
        DeepLinkRouter.route(target)
    }

    private func patchBookmarkInArrays(novelId: Int, bookmarked: Bool, onlyIfEquals expectedCurrent: Bool? = nil) {
        if let idx = rawNovels.firstIndex(where: { $0.id == novelId }),
           (expectedCurrent == nil || rawNovels[idx].isBookmarked == expectedCurrent),
           rawNovels[idx].isBookmarked != bookmarked {
            rawNovels[idx].isBookmarked = bookmarked
            rawNovels[idx].totalBookmarks = max(0, rawNovels[idx].totalBookmarks + (bookmarked ? 1 : -1))
        }
        if let idx = novels.firstIndex(where: { $0.id == novelId }),
           (expectedCurrent == nil || novels[idx].isBookmarked == expectedCurrent),
           novels[idx].isBookmarked != bookmarked {
            novels[idx].isBookmarked = bookmarked
            novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (bookmarked ? 1 : -1))
        }
    }

    private func runSearch() async {
        let baseQ = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration += 1
        datasetResetGeneration += 1
        let gen = searchGeneration
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        let currentFilter = filterState
        nextURL = nil
        loadError = nil
        rawNovels = []
        novels = []
        guard !baseQ.isEmpty else {
            hasLoadedInitial = true
            loading = false
            return
        }
        let q = currentFilter.starValue > 0 ? "\(baseQ) \(currentFilter.starValue)users入り" : baseQ
        let range = currentFilter.resolvedDateRange()
        let scanCap = currentFilter.searchAIType == 2 ? 7 : 5
        loading = true
        defer {
            if searchGeneration == gen {
                loading = false
            }
        }
        do {
            var resp = try await PixAPRuntime.shared.api.searchNovels(
                word: q,
                sort: currentFilter.sort,
                searchTarget: currentFilter.searchTarget,
                searchAIType: currentFilter.searchAIType,
                startDate: range?.start,
                endDate: range?.end
            )
            guard searchGeneration == gen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            var collectedRaw = resp.novels
            var filtered = filterNovelBatch(resp.novels, aiFilterOverride: currentFilter.searchAIType)
            var cursor = resp.nextUrl
            var seenCursors = Set<String>()
            var extraPages = 0
            while filtered.isEmpty,
                  let next = cursor,
                  !next.isEmpty,
                  extraPages < scanCap,
                  seenCursors.insert(next).inserted {
                resp = try await PixAPRuntime.shared.api.searchNovels(word: q, nextURL: next)
                guard searchGeneration == gen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                let existingIds = Set(collectedRaw.map(\.id))
                collectedRaw.append(contentsOf: resp.novels.filter { !existingIds.contains($0.id) })
                filtered = filterNovelBatch(resp.novels, aiFilterOverride: currentFilter.searchAIType)
                cursor = resp.nextUrl
                extraPages += 1
            }
            rawNovels = NovelBookmarkSyncRegistry.shared.overlay(collectedRaw, since: reqBmVer)
            novels = filterNovelBatch(rawNovels, aiFilterOverride: currentFilter.searchAIType)
            nextURL = cursor
            loadError = nil
            hasLoadedInitial = true
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == gen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            loadError = error.localizedDescription
            hasLoadedInitial = true
        }
    }

    private func loadMore() async {
        guard let initialNext = nextURL, !initialNext.isEmpty, !loading else { return }
        let gen = searchGeneration
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion
        let currentFilter = filterState
        let baseQ = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = currentFilter.starValue > 0 ? "\(baseQ) \(currentFilter.starValue)users入り" : baseQ
        loading = true
        defer {
            if searchGeneration == gen {
                loading = false
            }
        }
        do {
            var cursor: String? = initialNext
            var seenCursors = Set<String>()
            var pagesFetched = 0
            var totalAdded = 0
            while totalAdded == 0,
                  let next = cursor,
                  !next.isEmpty,
                  pagesFetched < 5,
                  seenCursors.insert(next).inserted {
                let resp = try await PixAPRuntime.shared.api.searchNovels(word: q, nextURL: next)
                guard searchGeneration == gen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                let existingRawIds = Set(rawNovels.map(\.id))
                let deduped = resp.novels.filter { !existingRawIds.contains($0.id) }
                let newRaw = NovelBookmarkSyncRegistry.shared.overlay(deduped, since: reqBmVer)
                rawNovels.append(contentsOf: newRaw)
                let newItems = filterNovelBatch(newRaw, aiFilterOverride: currentFilter.searchAIType)
                novels.append(contentsOf: newItems)
                totalAdded += newItems.count
                cursor = resp.nextUrl
                nextURL = cursor
                pagesFetched += 1
            }
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == gen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        guard bookmarkInFlightTokens[novel.id] == nil else { return }
        let reqToken = UUID()
        bookmarkInFlightTokens[novel.id] = reqToken
        defer {
            if bookmarkInFlightTokens[novel.id] == reqToken {
                bookmarkInFlightTokens.removeValue(forKey: novel.id)
            }
        }
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let expectedResetGen = datasetResetGeneration
        let next = !novel.isBookmarked
        patchBookmarkInArrays(novelId: novel.id, bookmarked: next)
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: next,
                restrict: isPrivate ? "private" : "public",
                expectedScope: expectedScope
            )
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            NovelBookmarkSyncRegistry.postChange(novelId: novel.id, bookmarked: next, isPrivate: isPrivate)
            let toast = next
                ? (isPrivate
                    ? novelSearchL10n("novel_bookmarked_private", fallback: "已悄悄收藏")
                    : novelSearchL10n("novel_bookmarked_public", fallback: "已收藏小说"))
                : novelSearchL10n("bookmark_removed", fallback: "已取消收藏")
            NativeHUD.showSuccess(toast)
        } catch {
            guard datasetResetGeneration == expectedResetGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            patchBookmarkInArrays(novelId: novel.id, bookmarked: !next, onlyIfEquals: next)
            if !(error is CancellationError) {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }
}
