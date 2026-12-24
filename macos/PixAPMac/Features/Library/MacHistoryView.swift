import AppKit
import PixAPCore
import SwiftUI

private enum MacHistoryTab: String, CaseIterable, Identifiable {
    case illust
    case novel

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust:
            return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        }
    }
}

private enum MacHistoryClearScope: Identifiable {
    case illust
    case novel
    case all

    var id: Int {
        switch self {
        case .illust: return 1
        case .novel: return 2
        case .all: return 3
        }
    }
}

/// Native macOS 26 Browsing History workspace:
/// - Single-layer `插画 / 小说` capsule switcher
/// - Top-right Search toggle + collapsible search field
/// - Top-right `...` menu with 3 clear actions (`清空插画历史 / 清空小说历史 / 清空全部历史`),
///   strictly awaiting SQLite commit before presenting success feedback
/// - Respects `settings.filterHistoryEnabled`
// 用户决策：历史记录采用单层液态玻璃切换「插画 / 小说」，右上角清空提供「清空插画 / 清空小说 / 清空全部历史」三项；隐私删除须等待 SQLite 事务成功后再提示成功，失败显式报错；默认不对历史记录应用过滤，仅开启「过滤历史记录」后生效。
struct MacHistoryView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedTab: MacHistoryTab = .illust
    @State private var isSearchVisible = false
    @State private var searchQuery = ""
    @FocusState private var isSearchFieldFocused: Bool

    @State private var illustRecords: [IllustHistoryRecord] = []
    @State private var bookmarkStates: [Int: Bool] = [:]
    @State private var novelRecords: [NovelHistoryRecord] = []

    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var isClearing = false
    @State private var pendingClearScope: MacHistoryClearScope?
    @State private var loadGen: UInt64 = 0
    @State private var loadTask: Task<Void, Never>?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var filterHistoryEnabled: Bool { _ = appState.settingsRevision; return appState.runtime.settings.filterHistoryEnabled }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                headerBar
                if isSearchVisible {
                    collapsibleSearchBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                contentBody
            }
        }
        .onAppear {
            if !hasLoaded && !isLoading { reloadHistory() }
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
        .onChange(of: selectedTab) { _, _ in
            reloadHistory()
        }
        .onChange(of: searchQuery) { _, _ in
            reloadHistory()
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            reloadHistory()
        }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .history else { return }
            selectedTab = .illust
            isSearchVisible = false
            searchQuery = ""
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            reloadHistory()
        }
        .onChange(of: appState.activeAccount?.userId) { _, _ in
            reloadHistory()
        }
        .onChange(of: appState.isDemoMode) { _, _ in
            reloadHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            if filterHistoryEnabled { reloadHistory() }
        }
        .alert(
            clearAlertTitle(for: pendingClearScope),
            isPresented: Binding(
                get: { pendingClearScope != nil },
                set: { if !$0 { pendingClearScope = nil } }
            )
        ) {
            Button(l10n("cancel", fallback: "取消"), role: .cancel) {
                pendingClearScope = nil
            }
            Button(l10n("clear", fallback: "清空"), role: .destructive) {
                if let scope = pendingClearScope {
                    pendingClearScope = nil
                    performClear(scope: scope)
                }
            }
        } message: {
            Text(clearAlertMessage(for: pendingClearScope))
        }
    }

    // MARK: - Header & Collapsible Search

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: MacLayoutTokens.segmentItemSpacing) {
                ForEach(MacHistoryTab.allCases) { tab in
                    let selected = selectedTab == tab
                    Button {
                        guard selectedTab != tab else { return }
                        withAnimation(.easeInOut(duration: 0.18)) { selectedTab = tab }
                    } label: {
                        Text(tab.title(language: lang))
                            .font(.system(size: MacLayoutTokens.segmentFontSize, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, MacLayoutTokens.segmentItemHorizontalPadding)
                            .padding(.vertical, MacLayoutTokens.segmentItemVerticalPadding)
                            .background(selected ? Color.accentColor : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(MacLayoutTokens.segmentTrackPadding)
            .glassEffect(.regular, in: .capsule)

            let activeCount = selectedTab == .illust ? illustRecords.count : novelRecords.count
            if activeCount > 0 {
                Text("\(activeCount)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isSearchVisible.toggle()
                        if !isSearchVisible {
                            searchQuery = ""
                            isSearchFieldFocused = false
                        } else {
                            isSearchFieldFocused = true
                        }
                    }
                } label: {
                    Image(systemName: isSearchVisible ? "magnifyingglass.circle.fill" : "magnifyingglass")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isSearchVisible ? Color.accentColor : Color.primary)
                        .frame(width: MacLayoutTokens.circleGlassButtonSize, height: MacLayoutTokens.circleGlassButtonSize)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: MacLayoutTokens.circleGlassButtonSize, height: MacLayoutTokens.circleGlassButtonSize)
                .glassEffect(.regular.interactive(), in: .circle)
                .help(l10n("search", fallback: "搜索"))

                Menu {
                    Button(role: .destructive) {
                        pendingClearScope = .illust
                    } label: {
                        Label(l10n("history_clear_illust", fallback: "清空插画历史"), systemImage: "photo")
                    }

                    Button(role: .destructive) {
                        pendingClearScope = .novel
                    } label: {
                        Label(l10n("history_clear_novel", fallback: "清空小说历史"), systemImage: "book")
                    }

                    Divider()

                    Button(role: .destructive) {
                        pendingClearScope = .all
                    } label: {
                        Label(l10n("history_clear_all", fallback: "清空全部历史"), systemImage: "trash")
                    }
                } label: {
                    Group {
                        if isClearing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.primary)
                        }
                    }
                    .frame(width: MacLayoutTokens.circleGlassButtonSize, height: MacLayoutTokens.circleGlassButtonSize)
                    .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: MacLayoutTokens.circleGlassButtonSize, height: MacLayoutTokens.circleGlassButtonSize)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
                .disabled(isClearing)
                .help(l10n("clear_history", fallback: "清空历史"))
            }
        }
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
    }

    private var collapsibleSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            TextField(
                l10n("history_search_placeholder", fallback: "搜索标题、画师或作品 ID…"),
                text: $searchQuery
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .focused($isSearchFieldFocused)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, MacLayoutTokens.searchFieldHorizontalPadding)
        .padding(.vertical, MacLayoutTokens.searchFieldVerticalPadding)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: MacLayoutTokens.searchFieldCornerRadius, style: .continuous)
        )
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.bottom, 10)
    }

    // MARK: - Content Body

    @ViewBuilder
    private var contentBody: some View {
        if isLoading && !hasLoaded {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if selectedTab == .illust {
            illustHistoryBody
        } else {
            novelHistoryBody
        }
    }

    @ViewBuilder
    private var illustHistoryBody: some View {
        let items = displayedIllusts
        if items.isEmpty {
            emptyStateView
        } else {
            MacWaterfallCollectionView(
                illusts: items,
                rankOffset: nil,
                isLoadingMore: false,
                allowAI: !filterHistoryEnabled,
                headerView: nil,
                onReachEnd: nil,
                onAction: { action in
                    appState.handleArtworkAction(
                        action,
                        onBookmarkChanged: { id, state in
                            bookmarkStates[id] = state
                        },
                        onMuted: { _ in
                            if filterHistoryEnabled { reloadHistory() }
                        }
                    )
                }
            )
        }
    }

    @ViewBuilder
    private var novelHistoryBody: some View {
        let items = displayedNovels
        if items.isEmpty {
            emptyStateView
        } else {
            ScrollView {
                MacNovelCardGridView(
                    novels: items,
                    isLoadingMore: false,
                    onReachEnd: nil,
                    onAction: { action in
                        appState.handleNovelAction(action)
                    }
                )
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.top, MacLayoutTokens.gridTopInset)
                .padding(.bottom, 24)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "clock")
                .font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light))
                .foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Model Mapping (Respecting `filterHistoryEnabled`)

    private var displayedIllusts: [PixivIllust] {
        let applyFilter = filterHistoryEnabled
        return illustRecords.map { rec in
            let url = rec.pictureUrl
            return PixivIllust(
                id: rec.illustId,
                title: rec.title ?? "#\(rec.illustId)",
                type: "illust",
                imageUrls: PixivImageUrls(squareMedium: url, medium: url, large: url),
                user: PixivUser(id: rec.userId, name: rec.userName ?? ""),
                width: 800,
                height: 1000,
                sanityLevel: applyFilter ? rec.sanityLevel : 2,
                xRestrict: applyFilter ? rec.xRestrict : 0,
                isBookmarked: bookmarkStates[rec.illustId] ?? false,
                illustAIType: applyFilter ? rec.illustAIType : 1
            )
        }
    }

    private var displayedNovels: [PixivNovel] {
        novelRecords.map { rec in
            let url = rec.pictureUrl
            return PixivNovel(
                id: rec.novelId,
                title: rec.title,
                imageUrls: PixivImageUrls(squareMedium: url, medium: url, large: url),
                user: PixivUser(id: rec.userId, name: rec.userName)
            )
        }
    }

    // MARK: - Data Loading & Strict SQLite Deletion

    private func reloadHistory() {
        loadTask?.cancel()
        loadGen &+= 1
        let gen = loadGen
        let tab = selectedTab
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldFilter = filterHistoryEnabled
        let rt = appState.runtime
        let expectedScope = rt.auth.activeScopeSnapshot

        isLoading = true

        loadTask = Task {
            if rt.isDemoMode {
                await rt.ensureDemoHistorySyncedIfNeeded()
                guard !Task.isCancelled else { return }
            }

            let muteSnap = shouldFilter ? await rt.makeMuteFilterSnapshot() : nil
            guard !Task.isCancelled else { return }

            if tab == .illust {
                let raw: [IllustHistoryRecord]
                do {
                    raw = query.isEmpty
                        ? try rt.historyStore.all(newestFirst: true)
                        : try rt.historyStore.search(query, newestFirst: true)
                } catch {
                    await MainActor.run {
                        guard loadGen == gen else { return }
                        isLoading = false
                        hasLoaded = true
                        appState.showToast(error.localizedDescription, isError: true)
                    }
                    return
                }

                let states: [Int: Bool]
                if let accountKey = expectedScope.persistenceAccountKey {
                    states = (try? rt.historyStore.bookmarkStates(forAccountKey: accountKey)) ?? [:]
                } else {
                    states = [:]
                }

                let finalRecords: [IllustHistoryRecord]
                if shouldFilter {
                    let settings = rt.settings
                    finalRecords = raw.filter { rec in
                        if let muteSnap {
                            if muteSnap.muteSnapshot.isMuted(
                                illustId: rec.illustId,
                                userId: rec.userId,
                                tags: [],
                                isAI: rec.illustAIType == 2,
                                banAIEnabled: muteSnap.banAIEnabled
                            ) {
                                return false
                            }
                        }
                        let isR18G = rec.xRestrict >= 2
                        let isR18 = rec.xRestrict == 1
                        let isAI = rec.illustAIType == 2
                        let decision = settings.evaluateContentFilter(
                            isR18: isR18,
                            isR18G: isR18G,
                            isSpoiler: Self.hasSpoilerKeyword(rec.title ?? ""),
                            isAI: isAI,
                            allowAI: false
                        )
                        return decision != .hide
                    }
                } else {
                    finalRecords = raw
                }

                await MainActor.run {
                    guard loadGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                    illustRecords = finalRecords
                    bookmarkStates = states
                    isLoading = false
                    hasLoaded = true
                }
            } else {
                let raw: [NovelHistoryRecord]
                do {
                    raw = try rt.novelHistoryStore.all()
                } catch {
                    await MainActor.run {
                        guard loadGen == gen else { return }
                        isLoading = false
                        hasLoaded = true
                        appState.showToast(error.localizedDescription, isError: true)
                    }
                    return
                }

                let filteredByPolicy: [NovelHistoryRecord]
                if shouldFilter {
                    let hideSpoiler = rt.settings.spoilerFilterRule == .hide
                    filteredByPolicy = raw.filter { rec in
                        if let muteSnap, muteSnap.isUserMuted(userId: rec.userId) { return false }
                        if hideSpoiler && Self.hasSpoilerKeyword(rec.title) { return false }
                        return true
                    }
                } else {
                    filteredByPolicy = raw
                }

                let finalRecords: [NovelHistoryRecord]
                if query.isEmpty {
                    finalRecords = filteredByPolicy
                } else {
                    finalRecords = filteredByPolicy.filter { rec in
                        rec.title.localizedCaseInsensitiveContains(query)
                            || rec.userName.localizedCaseInsensitiveContains(query)
                            || String(rec.novelId).contains(query)
                    }
                }

                await MainActor.run {
                    guard loadGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                    novelRecords = finalRecords
                    isLoading = false
                    hasLoaded = true
                }
            }
        }
    }

    private func performClear(scope: MacHistoryClearScope) {
        guard !isClearing else { return }
        isClearing = true
        let rt = appState.runtime
        let activeScope = rt.auth.activeScopeSnapshot
        let language = lang

        struct ClearOutcome: Sendable {
            var illustDeleted = false
            var novelDeleted = false
            var firstErrorMessage: String?
        }

        // Strictly await SQLite transaction commit on background worker before clearing associated
        // continue-reading caches and reporting success. If a dual clear partially succeeds,
        // synchronize disk state back to UI so stale rows never remain displayed.
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> ClearOutcome in
                var result = ClearOutcome()
                switch scope {
                case .illust:
                    do {
                        try rt.historyStore.deleteAll()
                        result.illustDeleted = true
                    } catch {
                        result.firstErrorMessage = error.localizedDescription
                    }
                case .novel:
                    do {
                        try rt.novelHistoryStore.deleteAll()
                        result.novelDeleted = true
                    } catch {
                        result.firstErrorMessage = error.localizedDescription
                    }
                case .all:
                    do {
                        try rt.historyStore.deleteAll()
                        result.illustDeleted = true
                    } catch {
                        result.firstErrorMessage = error.localizedDescription
                    }
                    do {
                        try rt.novelHistoryStore.deleteAll()
                        result.novelDeleted = true
                    } catch {
                        if result.firstErrorMessage == nil {
                            result.firstErrorMessage = error.localizedDescription
                        }
                    }
                }
                return result
            }.value

            await MainActor.run {
                isClearing = false
                if outcome.illustDeleted {
                    // Increment clearEpoch after SQLite delete commits so still-open manga windows
                    // cannot write stale progress back into Continue Reading.
                    rt.mangaContinueReadingStore.clearAll(for: activeScope)
                    illustRecords = []
                    bookmarkStates = [:]
                }
                if outcome.novelDeleted {
                    NovelSeriesResumeStore.shared.clearAll(for: activeScope)
                    novelRecords = []
                }
                if outcome.illustDeleted || outcome.novelDeleted {
                    NotificationCenter.default.post(name: .pixapHistoryDidClear, object: nil)
                }

                if let errMsg = outcome.firstErrorMessage {
                    // Reload from disk to guarantee UI reflects the exact persisted state.
                    reloadHistory()
                    appState.showToast(
                        PixAPL10n.text("history_clear_failed", language: language, fallback: "清空历史失败：") + errMsg,
                        isError: true
                    )
                } else {
                    switch scope {
                    case .illust:
                        appState.showToast(PixAPL10n.text("history_cleared_illust", language: language, fallback: "已清空插画历史"))
                    case .novel:
                        appState.showToast(PixAPL10n.text("history_cleared_novel", language: language, fallback: "已清空小说历史"))
                    case .all:
                        appState.showToast(PixAPL10n.text("history_cleared_all", language: language, fallback: "已清空全部历史"))
                    }
                }
            }
        }
    }

    // MARK: - Alert Copy & Helpers

    private func clearAlertTitle(for scope: MacHistoryClearScope?) -> String {
        switch scope {
        case .illust: return l10n("history_clear_illust", fallback: "清空插画历史")
        case .novel: return l10n("history_clear_novel", fallback: "清空小说历史")
        case .all: return l10n("history_clear_all", fallback: "清空全部历史")
        case nil: return ""
        }
    }

    private func clearAlertMessage(for scope: MacHistoryClearScope?) -> String {
        switch scope {
        case .illust:
            return l10n("history_clear_illust_confirm", fallback: "确定要清空本机所有插画浏览历史吗？此操作无法撤销。")
        case .novel:
            return l10n("history_clear_novel_confirm", fallback: "确定要清空本机所有小说阅读历史吗？此操作无法撤销。")
        case .all:
            return l10n("history_clear_all_confirm", fallback: "确定要清空本机全部插画与小说浏览历史吗？此操作无法撤销。")
        case nil:
            return ""
        }
    }

    private static func hasSpoilerKeyword(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("spoiler") || lower.contains("ネタバレ") || text.contains("剧透") || text.contains("劇透")
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
