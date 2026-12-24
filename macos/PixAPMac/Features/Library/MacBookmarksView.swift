import AppKit
import PixAPCore
import SwiftUI

private enum MacBookmarkVisibility: String, CaseIterable, Identifiable {
    case publicOnly = "public"
    case privateOnly = "private"
    var id: String { rawValue }

    // 用户决策：全站私密收藏统一称「私密」。
    func title(language: AppLanguage) -> String {
        switch self {
        case .publicOnly: return PixAPL10n.text("public", language: language, fallback: "公开")
        case .privateOnly: return PixAPL10n.text("private_label", language: language, fallback: "私密")
        }
    }
}

private enum MacNovelBookmarkSubTab: String, CaseIterable, Identifiable {
    case favorites, markers
    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .favorites: return PixAPL10n.text("bookmark", language: language, fallback: "收藏")
        case .markers: return PixAPL10n.text("novel_markers_tab", language: language, fallback: "书签")
        }
    }
}

/// Native macOS 26 Personal Bookmarks workspace (Bookmarks Structure 1):
/// - `插画·漫画`: `公开 / 私密` capsule + 3-state local tag filter popover
/// - `小说`: `收藏 / 书签` switcher (`公开 / 私密` + tag filter, plus Pixiv markers & `novelBookmarkStore`)
/// - `追更`: `MacBookmarksWatchlistView` visual 3-up / cover series grid
// 用户决策：收藏结构 1 固定「插画·漫画 / 小说（含书签）/ 追更」，全站称「私密」；默认开启本地标签三态筛选，加载收藏时静默写入本地标签索引。
struct MacBookmarksView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct IllustBookmarkCacheEntry {
        var items: [PixivIllust]
        var nextURL: String?
    }

    private struct NovelBookmarkCacheEntry {
        var items: [PixivNovel]
        var nextURL: String?
    }

    // Illust / Manga Bookmarks
    @State private var illustVisibility: MacBookmarkVisibility = .publicOnly
    @State private var illusts: [PixivIllust] = []; @State private var illustNextURL: String?
    @State private var illustCache: [MacBookmarkVisibility: IllustBookmarkCacheEntry] = [:]
    @State private var isLoadingIllust = false; @State private var isLoadingMoreIllust = false
    @State private var illustError: String?; @State private var illustLoaded = false
    @State private var illustGen: UInt64 = 0; @State private var illustTask: Task<Void, Never>?
    @State private var illustIndexedTags: [IndexedBookmarkTag] = []; @State private var illustWorkTagSets: [Int: Set<String>] = [:]
    @State private var illustIncludedTags: Set<String> = []; @State private var illustExcludedTags: Set<String> = []
    @State private var illustMatchAll = false; @State private var showIllustTagPopover = false

    // Novel Bookmarks & Markers
    @State private var novelSubTab: MacNovelBookmarkSubTab = .favorites
    @State private var novelVisibility: MacBookmarkVisibility = .publicOnly
    @State private var novels: [PixivNovel] = []; @State private var novelNextURL: String?
    @State private var novelCache: [MacBookmarkVisibility: NovelBookmarkCacheEntry] = [:]
    @State private var isLoadingNovel = false; @State private var isLoadingMoreNovel = false
    @State private var novelError: String?; @State private var novelLoaded = false
    @State private var novelGen: UInt64 = 0; @State private var novelTask: Task<Void, Never>?
    @State private var novelIndexedTags: [IndexedBookmarkTag] = []; @State private var novelWorkTagSets: [Int: Set<String>] = [:]
    @State private var novelIncludedTags: Set<String> = []; @State private var novelExcludedTags: Set<String> = []
    @State private var novelMatchAll = false; @State private var showNovelTagPopover = false

    @State private var markedNovels: [PixivMarkedNovel] = []; @State private var localBookmarksByNovelId: [Int: [NovelLocalBookmark]] = [:]
    @State private var markersNextURL: String?; @State private var isLoadingMarkers = false; @State private var isLoadingMoreMarkers = false
    @State private var markersError: String?; @State private var markersLoaded = false
    @State private var markersGen: UInt64 = 0; @State private var markersTask: Task<Void, Never>?
    @State private var bookmarkMutationSeq: UInt64 = 0
    @State private var unbookmarkedIllustVersions: [Int: UInt64] = [:]
    @State private var unbookmarkedNovelVersions: [Int: UInt64] = [:]

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var tagFilterEnabled: Bool { _ = appState.settingsRevision; return appState.runtime.settings.bookmarkTagFilterEnabled }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }

    private var activeUserId: Int? {
        if appState.isDemoMode { return Int(appState.activeAccount?.userId ?? "") ?? 1 }
        guard let raw = appState.activeAccount?.userId, let uid = Int(raw), uid > 0 else { return nil }
        return uid
    }

    private var filteredIllusts: [PixivIllust] {
        guard tagFilterEnabled, (!illustIncludedTags.isEmpty || !illustExcludedTags.isEmpty) else { return illusts }
        return illusts.filter { illust in
            let tags = Set(illust.tags.map(\.name)).union(illustWorkTagSets[illust.id] ?? [])
            return BookmarkTagFilterEngine.matches(
                workTags: tags, included: illustIncludedTags, excluded: illustExcludedTags, matchAll: illustMatchAll
            )
        }
    }

    private var filteredNovels: [PixivNovel] {
        guard tagFilterEnabled, (!novelIncludedTags.isEmpty || !novelExcludedTags.isEmpty) else { return novels }
        return novels.filter { novel in
            let tags = Set(novel.tags.map(\.name)).union(novelWorkTagSets[novel.id] ?? [])
            return BookmarkTagFilterEngine.matches(
                workTags: tags, included: novelIncludedTags, excluded: novelExcludedTags, matchAll: novelMatchAll
            )
        }
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            if activeUserId == nil {
                loginRequiredPlaceholder
            } else {
                switch appState.bookmarksTab {
                case .illustManga: illustBookmarksContent
                case .novel: novelBookmarksContent
                case .watchlist: MacBookmarksWatchlistView()
                }
            }
        }
        .onAppear { loadActiveTabIfNeeded() }
        .onDisappear { cancelTasks() }
        .onChange(of: appState.bookmarksTab) { _, _ in loadActiveTabIfNeeded() }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .bookmarks else { return }
            illustVisibility = .publicOnly
            novelVisibility = .publicOnly
            novelSubTab = .favorites
            illustIncludedTags.removeAll()
            illustExcludedTags.removeAll()
            novelIncludedTags.removeAll()
            novelExcludedTags.removeAll()
            showIllustTagPopover = false
            showNovelTagPopover = false
        }
        .onChange(of: illustVisibility) { _, newVisibility in
            switchIllustVisibility(to: newVisibility)
        }
        .onChange(of: novelSubTab) { _, tab in
            if tab == .favorites { restoreOrFetchNovelVisibility(novelVisibility) }
            if tab == .markers, !markersLoaded, !isLoadingMarkers { fetchNovelMarkers(reset: true) }
        }
        .onChange(of: novelVisibility) { _, newVisibility in
            if novelSubTab == .favorites {
                switchNovelVisibility(to: newVisibility)
            } else if let cached = novelCache[newVisibility] {
                novels = cached.items; novelNextURL = cached.nextURL; novelLoaded = true; novelError = nil
            } else {
                novels = []; novelNextURL = nil; novelLoaded = false; novelError = nil
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in reloadActiveTab() }
        .onChange(of: appState.activeAccount?.userId) { _, _ in resetAllAndReload() }
        .onChange(of: appState.isDemoMode) { _, _ in resetAllAndReload() }
    }

    // MARK: - Illust & Manga Bookmarks

    private var illustBookmarksContent: some View {
        VStack(spacing: 0) {
            illustHeaderBar
            illustBookmarksBody
        }
    }

    @ViewBuilder
    private var illustBookmarksBody: some View {
        let displayed = filteredIllusts
        if isLoadingIllust && illusts.isEmpty {
            loadingView
        } else if let error = illustError, illusts.isEmpty {
            errorView(error) { fetchIllustBookmarks(reset: true) }
        } else if illustLoaded && displayed.isEmpty {
            emptyView
        } else {
            MacWaterfallCollectionView(
                illusts: displayed,
                rankOffset: nil,
                isLoadingMore: isLoadingMoreIllust,
                allowAI: true,
                headerView: nil,
                onReachEnd: { fetchIllustBookmarks(reset: false) },
                onAction: { action in
                    appState.handleArtworkAction(
                        action,
                        onBookmarkChanged: { id, state in
                            if !state {
                                bookmarkMutationSeq &+= 1
                                unbookmarkedIllustVersions[id] = bookmarkMutationSeq
                            } else {
                                unbookmarkedIllustVersions.removeValue(forKey: id)
                            }
                            if let idx = illusts.firstIndex(where: { $0.id == id }) {
                                illusts[idx].isBookmarked = state
                                illustCache[illustVisibility] = IllustBookmarkCacheEntry(items: illusts, nextURL: illustNextURL)
                            }
                            refreshTagIndexSnapshot(mediaType: .illustManga)
                        },
                        onMuted: { _ in
                            let currentVisibility = illustVisibility
                            Task {
                                let filtered = await appState.runtime.filterMuted(illusts, allowAI: true)
                                await MainActor.run {
                                    guard illustVisibility == currentVisibility else { return }
                                    illusts = filtered
                                    illustCache[currentVisibility] = IllustBookmarkCacheEntry(items: filtered, nextURL: illustNextURL)
                                }
                            }
                        }
                    )
                }
            )
        }
    }

    private var illustHeaderBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                glassSegmentedCapsule(
                    options: MacBookmarkVisibility.allCases,
                    selection: $illustVisibility,
                    title: { $0.title(language: lang) }
                )

                if tagFilterEnabled {
                    tagFilterButton(
                        activeCount: illustIncludedTags.count + illustExcludedTags.count,
                        isPresented: $showIllustTagPopover
                    ) {
                        MacBookmarkTagFilterPopover(
                            allTags: illustIndexedTags, workTagSets: illustWorkTagSets,
                            includedTags: $illustIncludedTags, excludedTags: $illustExcludedTags,
                            matchAll: $illustMatchAll, language: lang
                        )
                    }
                }

                Spacer(minLength: 0)
            }
            if tagFilterEnabled && (!illustIncludedTags.isEmpty || !illustExcludedTags.isEmpty) {
                activeTagSummaryStrip(
                    included: $illustIncludedTags,
                    excluded: $illustExcludedTags,
                    allTags: illustIndexedTags
                )
            }
        }
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
    }

    // MARK: - Novel Bookmarks & Markers

    private var novelBookmarksContent: some View {
        VStack(spacing: 0) {
            novelHeaderBar
            if novelSubTab == .favorites { novelFavoritesBody } else { novelMarkersBody }
        }
    }

    private var novelHeaderBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                glassSegmentedCapsule(
                    options: MacNovelBookmarkSubTab.allCases,
                    selection: $novelSubTab,
                    title: { $0.title(language: lang) }
                )

                if novelSubTab == .favorites {
                    glassSegmentedCapsule(
                        options: MacBookmarkVisibility.allCases,
                        selection: $novelVisibility,
                        title: { $0.title(language: lang) }
                    )

                    if tagFilterEnabled {
                        tagFilterButton(
                            activeCount: novelIncludedTags.count + novelExcludedTags.count,
                            isPresented: $showNovelTagPopover
                        ) {
                            MacBookmarkTagFilterPopover(
                                allTags: novelIndexedTags, workTagSets: novelWorkTagSets,
                                includedTags: $novelIncludedTags, excludedTags: $novelExcludedTags,
                                matchAll: $novelMatchAll, language: lang
                            )
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            if novelSubTab == .favorites && tagFilterEnabled && (!novelIncludedTags.isEmpty || !novelExcludedTags.isEmpty) {
                activeTagSummaryStrip(
                    included: $novelIncludedTags,
                    excluded: $novelExcludedTags,
                    allTags: novelIndexedTags
                )
            }
        }
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
    }

    @ViewBuilder
    private var novelFavoritesBody: some View {
        let displayed = filteredNovels
        if isLoadingNovel && novels.isEmpty {
            loadingView
        } else if let error = novelError, novels.isEmpty {
            errorView(error) { fetchNovelBookmarks(reset: true) }
        } else if novelLoaded && displayed.isEmpty {
            emptyView
        } else {
            ScrollView {
                MacNovelCardGridView(
                    novels: displayed,
                    isLoadingMore: isLoadingMoreNovel,
                    onReachEnd: { fetchNovelBookmarks(reset: false) },
                    onAction: { action in
                        appState.handleNovelAction(action) { id, state in
                            if !state {
                                bookmarkMutationSeq &+= 1
                                unbookmarkedNovelVersions[id] = bookmarkMutationSeq
                            } else {
                                unbookmarkedNovelVersions.removeValue(forKey: id)
                            }
                            if let idx = novels.firstIndex(where: { $0.id == id }) {
                                novels[idx].isBookmarked = state
                                novelCache[novelVisibility] = NovelBookmarkCacheEntry(items: novels, nextURL: novelNextURL)
                            }
                            refreshTagIndexSnapshot(mediaType: .novel)
                        }
                    }
                )
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.top, MacLayoutTokens.gridTopInset)
                .padding(.bottom, 24)
            }
        }
    }

    @ViewBuilder
    private var novelMarkersBody: some View {
        if isLoadingMarkers && markedNovels.isEmpty {
            loadingView
        } else if let error = markersError, markedNovels.isEmpty {
            errorView(error) { fetchNovelMarkers(reset: true) }
        } else if markersLoaded && markedNovels.isEmpty {
            emptyView
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340, maximum: 480), spacing: MacLayoutTokens.gridSpacing)], spacing: MacLayoutTokens.gridSpacing) {
                    ForEach(markedNovels) { entry in
                        markedNovelCard(entry)
                            .onAppear {
                                if entry.id == markedNovels.last?.id, markersNextURL != nil { fetchNovelMarkers(reset: false) }
                            }
                    }
                }
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.top, MacLayoutTokens.gridTopInset)
                .padding(.bottom, 24)
                if isLoadingMoreMarkers { ProgressView().controlSize(.small).padding(.vertical, MacLayoutTokens.loadMoreSpinnerVerticalPadding) }
            }
        }
    }

    private func markedNovelCard(_ entry: PixivMarkedNovel) -> some View {
        let novel = entry.novel
        let localMarks = localBookmarksByNovelId[novel.id] ?? []
        return HStack(alignment: .top, spacing: 12) {
            MacAsyncImageView(urlString: novel.imageUrls.medium, maxPixelSize: 320, contentMode: .fill)
                .frame(width: 82, height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Label("P.\(max(1, entry.novelMarker.page))", systemImage: "bookmark.fill")
                        .font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    if !localMarks.isEmpty {
                        Label("\(localMarks.count)", systemImage: "pin.fill").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if novel.title.isEmpty {
                    Text("#\(novel.id)").font(.subheadline.weight(.semibold)).lineLimit(2)
                } else {
                    MacTranslatedText(novel.title, priority: .normal, debounceMs: 30)
                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                }
                Button { appState.openArtist(userId: novel.user.id, name: novel.user.name) } label: {
                    Text(novel.user.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.buttonStyle(.plain)
                if let excerpt = localMarks.first?.excerpt, !excerpt.isEmpty {
                    MacTranslatedText(excerpt, priority: .normal, debounceMs: 40)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                } else { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12).frame(height: 142)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { appState.openNovel(novel, forceNewWindow: NSEvent.modifierFlags.contains(.command)) }
    }

    // MARK: - Shared Controls & Placeholders

    private func glassSegmentedCapsule<Option: Identifiable & Hashable>(
        options: [Option],
        selection: Binding<Option>,
        title: @escaping (Option) -> String
    ) -> some View {
        HStack(spacing: MacLayoutTokens.segmentItemSpacing) {
            ForEach(options) { option in
                let selected = selection.wrappedValue == option
                Button {
                    guard selection.wrappedValue != option else { return }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selection.wrappedValue = option
                    }
                } label: {
                    Text(title(option))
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
    }

    private func tagFilterButton<PopoverContent: View>(
        activeCount: Int,
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) -> some View {
        let isActive = activeCount > 0
        return Button { isPresented.wrappedValue.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.subheadline)
                Text(l10n("bookmark_tag_filter_sheet_title", fallback: "标签筛选"))
                    .font(.subheadline.weight(.medium))
                if isActive {
                    Text("\(activeCount)")
                        .font(.caption2.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 5.5).padding(.vertical, 1)
                        .background(Color.white.opacity(0.24), in: Capsule())
                }
            }
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .padding(.horizontal, 13).padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .glassEffect(isActive ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(), in: .capsule)
        .popover(isPresented: isPresented, arrowEdge: .bottom) { content() }
    }

    private func activeTagSummaryStrip(
        included: Binding<Set<String>>,
        excluded: Binding<Set<String>>,
        allTags: [IndexedBookmarkTag]
    ) -> some View {
        let translatedByJP: [String: String] = Dictionary(uniqueKeysWithValues: allTags.compactMap { tag in
            guard let tr = tag.translated?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty else { return nil }
            return (tag.jp, tr)
        })
        return MacHorizontalScrollView(stepWidth: 260, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(included.wrappedValue.sorted(), id: \.self) { jp in
                    Button { included.wrappedValue.remove(jp) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark").font(.caption2.weight(.bold))
                            if let translated = translatedByJP[jp] {
                                Text(translated).font(.caption.weight(.medium))
                            } else {
                                MacTranslatedText(jp, priority: .high, debounceMs: 20).font(.caption.weight(.medium))
                            }
                            Image(systemName: "xmark.circle.fill").font(.caption2).opacity(0.75)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("#\(jp)")
                }
                ForEach(excluded.wrappedValue.sorted(), id: \.self) { jp in
                    Button { excluded.wrappedValue.remove(jp) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "minus.circle").font(.caption2.weight(.bold))
                            if let translated = translatedByJP[jp] {
                                Text(translated).font(.caption.weight(.medium))
                            } else {
                                MacTranslatedText(jp, priority: .high, debounceMs: 20).font(.caption.weight(.medium))
                            }
                            Image(systemName: "xmark.circle.fill").font(.caption2).opacity(0.75)
                        }
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(Color.red.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("#\(jp)")
                }
                Button(l10n("clear", fallback: "清空")) {
                    included.wrappedValue.removeAll(); excluded.wrappedValue.removeAll()
                }
                .font(.caption.weight(.medium)).foregroundStyle(.red).buttonStyle(.plain).padding(.leading, 4)
            }
        }
    }

    private var loginRequiredPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "heart.circle").font(.system(size: 38)).foregroundStyle(.secondary)
            Text(l10n("login_required_bookmarks", fallback: "登录 Pixiv 账号以查看收藏")).font(.subheadline).foregroundStyle(.secondary)
            Button { appState.startOAuthLogin() } label: {
                Label(l10n("quick_view_login_button", fallback: "登录 Pixiv"), systemImage: "person.crop.circle.badge.plus")
            }.buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadingView: some View {
        VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "tray").font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light)).foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack(spacing: MacLayoutTokens.statusErrorSpacing) {
            Spacer()
            Image(systemName: "exclamationmark.triangle").font(.system(size: MacLayoutTokens.statusErrorIconSize)).foregroundStyle(.secondary)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: MacLayoutTokens.statusErrorMessageMaxWidth)
            Button(l10n("retry", fallback: "重试"), action: retry).buttonStyle(.glass)
            Spacer()
        }.padding(MacLayoutTokens.statusErrorPadding).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Data Fetching & Silent Local Tag Indexing

    private func loadActiveTabIfNeeded() {
        guard activeUserId != nil else { return }
        switch appState.bookmarksTab {
        case .illustManga:
            refreshTagIndexSnapshot(mediaType: .illustManga)
            restoreOrFetchIllustVisibility(illustVisibility)
        case .novel:
            refreshTagIndexSnapshot(mediaType: .novel)
            if novelSubTab == .favorites { restoreOrFetchNovelVisibility(novelVisibility) }
            if novelSubTab == .markers && !markersLoaded && !isLoadingMarkers { fetchNovelMarkers(reset: true) }
        case .watchlist:
            break
        }
    }

    private func reloadActiveTab() {
        guard activeUserId != nil else { return }
        switch appState.bookmarksTab {
        case .illustManga:
            illustCache.removeValue(forKey: illustVisibility)
            fetchIllustBookmarks(reset: true)
        case .novel:
            if novelSubTab == .favorites {
                novelCache.removeValue(forKey: novelVisibility)
                fetchNovelBookmarks(reset: true)
            } else {
                fetchNovelMarkers(reset: true)
            }
        case .watchlist:
            break
        }
    }

    private func switchIllustVisibility(to visibility: MacBookmarkVisibility) {
        illustTask?.cancel(); illustTask = nil; illustGen &+= 1
        isLoadingIllust = false; isLoadingMoreIllust = false; illustError = nil
        if let cached = illustCache[visibility] {
            illusts = cached.items; illustNextURL = cached.nextURL; illustLoaded = true
        } else {
            illusts = []; illustNextURL = nil; illustLoaded = false
            fetchIllustBookmarks(reset: true)
        }
    }

    private func restoreOrFetchIllustVisibility(_ visibility: MacBookmarkVisibility) {
        if let cached = illustCache[visibility] {
            illusts = cached.items; illustNextURL = cached.nextURL; illustLoaded = true; illustError = nil
        } else if !illustLoaded && !isLoadingIllust {
            fetchIllustBookmarks(reset: true)
        }
    }

    private func switchNovelVisibility(to visibility: MacBookmarkVisibility) {
        novelTask?.cancel(); novelTask = nil; novelGen &+= 1
        isLoadingNovel = false; isLoadingMoreNovel = false; novelError = nil
        if let cached = novelCache[visibility] {
            novels = cached.items; novelNextURL = cached.nextURL; novelLoaded = true
        } else {
            novels = []; novelNextURL = nil; novelLoaded = false
            fetchNovelBookmarks(reset: true)
        }
    }

    private func restoreOrFetchNovelVisibility(_ visibility: MacBookmarkVisibility) {
        if let cached = novelCache[visibility] {
            novels = cached.items; novelNextURL = cached.nextURL; novelLoaded = true; novelError = nil
        } else if !novelLoaded && !isLoadingNovel {
            fetchNovelBookmarks(reset: true)
        }
    }

    private func cancelTasks() {
        illustTask?.cancel(); novelTask?.cancel(); markersTask?.cancel()
    }

    private func resetAllAndReload() {
        cancelTasks()
        illustCache.removeAll(); novelCache.removeAll()
        illusts = []; illustNextURL = nil; illustLoaded = false; illustIncludedTags = []; illustExcludedTags = []
        novels = []; novelNextURL = nil; novelLoaded = false; novelIncludedTags = []; novelExcludedTags = []
        markedNovels = []; localBookmarksByNovelId = [:]; markersNextURL = nil; markersLoaded = false
        loadActiveTabIfNeeded()
    }

    private func fetchIllustBookmarks(reset: Bool) {
        guard let uid = activeUserId else { return }
        if reset {
            illustTask?.cancel(); illustGen &+= 1; isLoadingIllust = true; isLoadingMoreIllust = false; illustError = nil
        } else {
            guard !isLoadingIllust, !isLoadingMoreIllust, let next = illustNextURL, !next.isEmpty else { return }
            isLoadingMoreIllust = true
        }
        let gen = illustGen; let cursor = reset ? nil : illustNextURL
        let targetVisibility = illustVisibility; let restrict = targetVisibility.rawValue
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot
        let startMutationSeq = bookmarkMutationSeq

        illustTask = Task {
            do {
                let resp = try await rt.api.getUserBookmarks(userId: uid, restrict: restrict, nextURL: cursor, expectedScope: expected)
                guard !Task.isCancelled else { return }
                let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
                await MainActor.run {
                    guard illustGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    let surviving = filtered.filter { ill in
                        if let delVer = unbookmarkedIllustVersions[ill.id], delVer > startMutationSeq {
                            return false
                        }
                        return true
                    }
                    indexWorkTagsSilently(
                        surviving.map { ($0.id, $0.tags) }, mediaType: .illustManga, runtime: rt, expectedScope: expected
                    )
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustLoaded = true
                    let resolvedNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    illustNextURL = resolvedNextURL
                    if reset { illusts = surviving }
                    else { let seen = Set(illusts.map(\.id)); illusts.append(contentsOf: surviving.filter { !seen.contains($0.id) }) }
                    illustCache[targetVisibility] = IllustBookmarkCacheEntry(items: illusts, nextURL: resolvedNextURL)
                    refreshTagIndexSnapshot(mediaType: .illustManga)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard illustGen == gen else { return }
                    isLoadingIllust = false; isLoadingMoreIllust = false; illustLoaded = true; illustError = error.localizedDescription
                }
            }
        }
    }

    private func fetchNovelBookmarks(reset: Bool) {
        guard let uid = activeUserId else { return }
        if reset {
            novelTask?.cancel(); novelGen &+= 1; isLoadingNovel = true; isLoadingMoreNovel = false; novelError = nil
        } else {
            guard !isLoadingNovel, !isLoadingMoreNovel, let next = novelNextURL, !next.isEmpty else { return }
            isLoadingMoreNovel = true
        }
        let gen = novelGen; let cursor = reset ? nil : novelNextURL
        let targetVisibility = novelVisibility; let restrict = targetVisibility.rawValue
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot
        let startMutationSeq = bookmarkMutationSeq

        novelTask = Task {
            do {
                let resp = try await rt.api.getUserBookmarkNovels(userId: uid, restrict: restrict, nextURL: cursor, expectedScope: expected)
                guard !Task.isCancelled else { return }
                let filtered = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: true, runtime: rt)
                await MainActor.run {
                    guard novelGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    let surviving = filtered.filter { novel in
                        if let delVer = unbookmarkedNovelVersions[novel.id], delVer > startMutationSeq {
                            return false
                        }
                        return true
                    }
                    indexWorkTagsSilently(
                        surviving.map { ($0.id, $0.tags) }, mediaType: .novel, runtime: rt, expectedScope: expected
                    )
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelLoaded = true
                    let resolvedNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    novelNextURL = resolvedNextURL
                    if reset { novels = surviving }
                    else { let seen = Set(novels.map(\.id)); novels.append(contentsOf: surviving.filter { !seen.contains($0.id) }) }
                    novelCache[targetVisibility] = NovelBookmarkCacheEntry(items: novels, nextURL: resolvedNextURL)
                    refreshTagIndexSnapshot(mediaType: .novel)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard novelGen == gen else { return }
                    isLoadingNovel = false; isLoadingMoreNovel = false; novelLoaded = true; novelError = error.localizedDescription
                }
            }
        }
    }

    private func fetchNovelMarkers(reset: Bool) {
        if reset {
            markersTask?.cancel(); markersGen &+= 1; isLoadingMarkers = true; isLoadingMoreMarkers = false; markersError = nil
        } else {
            guard !isLoadingMarkers, !isLoadingMoreMarkers, let next = markersNextURL, !next.isEmpty else { return }
            isLoadingMoreMarkers = true
        }
        let gen = markersGen; let cursor = reset ? nil : markersNextURL
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot

        markersTask = Task {
            do {
                let resp = try await rt.api.getNovelMarkers(nextURL: cursor, expectedScope: expected)
                guard !Task.isCancelled else { return }
                var localMap: [Int: [NovelLocalBookmark]] = [:]
                for item in resp.markedNovels {
                    if let marks = try? rt.novelBookmarkStore.bookmarks(forNovelId: item.novel.id), !marks.isEmpty {
                        localMap[item.novel.id] = marks
                    }
                }
                await MainActor.run {
                    guard markersGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoadingMarkers = false; isLoadingMoreMarkers = false; markersLoaded = true
                    markersNextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        markedNovels = resp.markedNovels; localBookmarksByNovelId = localMap
                    } else {
                        let seen = Set(markedNovels.map(\.novel.id))
                        markedNovels.append(contentsOf: resp.markedNovels.filter { !seen.contains($0.novel.id) })
                        for (k, v) in localMap { localBookmarksByNovelId[k] = v }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard markersGen == gen else { return }
                    isLoadingMarkers = false; isLoadingMoreMarkers = false; markersLoaded = true; markersError = error.localizedDescription
                }
            }
        }
    }

    private func indexWorkTagsSilently(
        _ entries: [(Int, [PixivTag])],
        mediaType: BookmarkIndexMediaType,
        runtime: PixAPRuntime,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        guard let accountKey = expectedScope.persistenceAccountKey, !entries.isEmpty else { return }
        let store = runtime.bookmarkTagIndexStore
        for (workId, tags) in entries {
            let inputs = tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
            try? store.indexWorkTags(accountKey: accountKey, mediaType: mediaType, workId: workId, tags: inputs)
        }
    }

    private func refreshTagIndexSnapshot(mediaType: BookmarkIndexMediaType) {
        let rt = appState.runtime
        guard let accountKey = rt.auth.activeScopeSnapshot.persistenceAccountKey else { return }
        let tags = (try? rt.bookmarkTagIndexStore.indexedTags(accountKey: accountKey, mediaType: mediaType)) ?? []
        let workSets = (try? rt.bookmarkTagIndexStore.indexedWorkTagSets(accountKey: accountKey, mediaType: mediaType)) ?? [:]
        switch mediaType {
        case .illustManga:
            illustIndexedTags = tags; illustWorkTagSets = workSets
            let snap = BookmarkTagFilterEngine.reconcile(
                allTags: tags, workTagSets: workSets, included: illustIncludedTags, excluded: illustExcludedTags, matchAll: illustMatchAll
            )
            illustIncludedTags = snap.includedTags; illustExcludedTags = snap.excludedTags
        case .novel:
            novelIndexedTags = tags; novelWorkTagSets = workSets
            let snap = BookmarkTagFilterEngine.reconcile(
                allTags: tags, workTagSets: workSets, included: novelIncludedTags, excluded: novelExcludedTags, matchAll: novelMatchAll
            )
            novelIncludedTags = snap.includedTags; novelExcludedTags = snap.excludedTags
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
