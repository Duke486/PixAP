import AppKit
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS 26 Unified Search view:
/// - Theme-colored inline scope dropdown (`插画 / 漫画 / 小说 / 画师`) inside the search capsule.
/// - Reverse-image-search button outside the capsule + Finder image drag-and-drop.
/// - Pixiv / Pixivision link paste direct jump.
/// - Liquid Glass search history & autocomplete popover dismissing cleanly on blur/Escape/click-outside.
/// - Pre-search Trending Tags grid (NO filter bar before search is executed).
/// - Post-search `MacSearchFilterBar` + Waterfall / Novel Grid / Rich Artist cards.
// 用户决策：统一搜索在框内放主题色类型下拉、框外放以图搜图按钮，搜索前仅呈现热门 Tag 网格（不展示筛选栏），聚焦时浮现液态玻璃历史/联想浮层，粘贴 Pixiv/Pixivision 链接直达。
@MainActor
private enum MacSearchTriggerTracker {
    static var lastConsumedRevision: Int = 0
    static var lastConsumedFocusRevision: Int = 0
}

struct MacSearchView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool

    @State private var scope: MacSearchScope = .illust
    @State private var inputText = ""
    @State private var submittedQuery = ""
    @State private var filter = MacSearchFilterState()
    @State private var isDropTargeted = false
    @State private var lastHandledLinkInput = ""
    @State private var searchCapsuleWidth: CGFloat = 0

    @State private var showSuggestions = false
    @State private var historyItems: [TagHistoryRecord] = []
    @State private var autocompleteTags: [PixivTag] = []
    @State private var autocompleteTask: Task<Void, Never>?
    @State private var highlightedSuggestionIndex: Int?
    @State private var suggestionKeyMonitor: Any?

    @State private var illustTrendTags: [PixivTrendTag] = []
    @State private var novelTrendTags: [PixivNovelTrendTag] = []
    @State private var isLoadingTrends = false
    @State private var trendError: String?

    @State private var illustResults: [PixivIllust] = []
    @State private var novelResults: [PixivNovel] = []
    @State private var artistResults: [PixivUserPreview] = []
    @State private var nextURL: String?
    @State private var isSearching = false
    @State private var isLoadingMore = false
    @State private var searchError: String?
    @State private var searchGen: UInt64 = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var followingBusyIds: Set<Int> = []

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var hasActiveSearch: Bool { !submittedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var currentResultsEmpty: Bool {
        switch scope {
        case .illust, .manga: return illustResults.isEmpty
        case .novel: return novelResults.isEmpty
        case .artist: return artistResults.isEmpty
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            canvasBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                searchHeaderBar
                if hasActiveSearch && scope != .artist {
                    MacSearchFilterBar(scope: scope, language: lang, filter: $filter) {
                        filter.persist(to: appState.runtime.settings)
                        executeSearch(query: submittedQuery, reset: true)
                    }
                    .padding(.bottom, 4)
                }
                mainContentArea.frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showSuggestions {
                Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { dismissSuggestions() }.zIndex(10)
                suggestionsPopover
                    .frame(width: searchCapsuleWidth > 180 ? searchCapsuleWidth : nil, alignment: .leading)
                    .padding(.top, 60)
                    .padding(.leading, hasActiveSearch ? 62 : 18)
                    .padding(.trailing, 18)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    .zIndex(11)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { handleImageDrop(providers: $0) }
        .onExitCommand { if showSuggestions { dismissSuggestions() } }
        .onAppear {
            filter = MacSearchFilterState.load(from: appState.runtime.settings)
            loadHistory()
            loadTrendingTagsIfNeeded()
            if appState.searchTriggerRevision != MacSearchTriggerTracker.lastConsumedRevision {
                MacSearchTriggerTracker.lastConsumedRevision = appState.searchTriggerRevision
                syncExternalQueryIfNeeded(triggerSearch: true)
            }
            if appState.searchFocusRevision != MacSearchTriggerTracker.lastConsumedFocusRevision {
                MacSearchTriggerTracker.lastConsumedFocusRevision = appState.searchFocusRevision
                isSearchFocused = true
            }
        }
        .onDisappear {
            removeSuggestionKeyMonitor()
            searchTask?.cancel()
            autocompleteTask?.cancel()
        }
        .onChange(of: isSearchFocused) { _, focused in
            withAnimation(.easeOut(duration: 0.16)) { showSuggestions = focused }
            if focused {
                highlightedSuggestionIndex = nil
                loadHistory()
                scheduleAutocomplete(for: inputText)
                installSuggestionKeyMonitorIfNeeded()
            } else {
                highlightedSuggestionIndex = nil
                removeSuggestionKeyMonitor()
            }
        }
        .onChange(of: showSuggestions) { _, visible in
            if visible {
                installSuggestionKeyMonitorIfNeeded()
            } else {
                highlightedSuggestionIndex = nil
                removeSuggestionKeyMonitor()
            }
        }
        .onChange(of: appState.searchTriggerRevision) { _, newRevision in
            guard newRevision != MacSearchTriggerTracker.lastConsumedRevision else { return }
            MacSearchTriggerTracker.lastConsumedRevision = newRevision
            syncExternalQueryIfNeeded(triggerSearch: true)
        }
        .onChange(of: appState.searchFocusRevision) { _, newRevision in
            guard newRevision != MacSearchTriggerTracker.lastConsumedFocusRevision else { return }
            MacSearchTriggerTracker.lastConsumedFocusRevision = newRevision
            isSearchFocused = true
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if hasActiveSearch { executeSearch(query: submittedQuery, reset: true) } else { loadTrendingTags(force: true) }
        }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .search else { return }
            returnToSearchHome()
            if scope != .illust {
                scope = .illust
            }
        }
        .onChange(of: scope) { _, _ in
            loadHistory()
            if hasActiveSearch { executeSearch(query: submittedQuery, reset: true) } else { loadTrendingTagsIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            if !novelResults.isEmpty {
                novelResults = MacHomeNovelFilter.filterNovels(novelResults, allowAI: true, runtime: appState.runtime)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            if !novelResults.isEmpty {
                novelResults = MacHomeNovelFilter.filterNovels(novelResults, allowAI: true, runtime: appState.runtime)
            }
        }
    }

    // MARK: - Search Header Row

    private var searchHeaderBar: some View {
        HStack(spacing: 10) {
            if hasActiveSearch {
                Button {
                    returnToSearchHome()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .help(PixAPL10n.text("back", language: lang, fallback: "返回"))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                TextField(PixAPL10n.text("search_placeholder_v3", language: lang, fallback: "搜索作品、标签、画师或粘贴链接"), text: $inputText)
                    .textFieldStyle(.plain).font(.body).focused($isSearchFocused)
                    .onSubmit { submitCurrentInput() }
                    .onChange(of: inputText) { _, val in
                        appState.searchQuery = val
                        highlightedSuggestionIndex = nil
                        if handlePastedLinkIfPresent(val) { return }
                        if showSuggestions { scheduleAutocomplete(for: val) }
                    }

                if !inputText.isEmpty {
                    Button {
                        inputText = ""; appState.searchQuery = ""; submittedQuery = ""
                        illustResults = []; novelResults = []; artistResults = []
                        nextURL = nil; searchError = nil; autocompleteTags = []
                        loadTrendingTagsIfNeeded()
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }

                Divider().frame(height: 18)

                Menu {
                    ForEach(MacSearchScope.allCases) { item in
                        Button { scope = item } label: {
                            Label(item.title(language: lang), systemImage: scope == item ? "checkmark" : item.symbolName)
                        }
                    }
                } label: {
                    Text("\(scope.title(language: lang)) \(Image(systemName: "chevron.down"))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isDropTargeted ? Color.accentColor
                        : (isSearchFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)),
                    lineWidth: isDropTargeted ? 2.0 : 1.0
                )
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 0 { searchCapsuleWidth = width }
            }

            if hasActiveSearch {
                MacSubscriptionSearchQueryButton(
                    query: submittedQuery,
                    scope: scope,
                    filter: filter
                )
            }

            Button { openReverseImageSearchPanel() } label: {
                Image(systemName: "photo.badge.magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary)
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(
                isDropTargeted ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
                in: .circle
            )
            .help(PixAPL10n.text("reverse_image_search", language: lang, fallback: "以图搜图（支持拖入图片）"))
            .contextMenu {
                Button { openReverseImageSearchPanel() } label: {
                    Label(PixAPL10n.text("choose_image", language: lang, fallback: "选择本地图片..."), systemImage: "photo")
                }
                Button { appState.selectedSection = .reverseSearch } label: {
                    Label(PixAPL10n.text("reverse_image_search", language: lang, fallback: "打开以图搜图"), systemImage: "photo.badge.magnifyingglass")
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
        .animation(.easeOut(duration: 0.18), value: hasActiveSearch)
    }

    // MARK: - Liquid Glass History & Autocomplete Popover

    private var visibleSuggestionEntries: [(query: String, translated: String)] {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries: [(String, String)] = []
        if !trimmed.isEmpty {
            for tag in autocompleteTags.prefix(10) {
                entries.append((tag.name, tag.translatedName ?? ""))
            }
        }
        let matchingHistory = trimmed.isEmpty ? historyItems : historyItems.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.translatedName.localizedCaseInsensitiveContains(trimmed)
        }
        for item in matchingHistory.prefix(10) {
            entries.append((item.name, item.translatedName))
        }
        return entries
    }

    private func installSuggestionKeyMonitorIfNeeded() {
        guard suggestionKeyMonitor == nil else { return }
        suggestionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard showSuggestions, !appState.appLockManager.isAppLocked else { return event }
            guard let keyWindow = NSApp.keyWindow,
                  keyWindow.attachedSheet == nil,
                  event.window === keyWindow else { return event }

            // Esc: dismiss suggestion popover.
            if event.keyCode == 53 {
                dismissSuggestions()
                return nil
            }

            let entries = visibleSuggestionEntries
            guard !entries.isEmpty else { return event }

            // Down arrow (125)
            if event.keyCode == 125 {
                if let current = highlightedSuggestionIndex {
                    highlightedSuggestionIndex = (current + 1) % entries.count
                } else {
                    highlightedSuggestionIndex = 0
                }
                return nil
            }

            // Up arrow (126)
            if event.keyCode == 126 {
                if let current = highlightedSuggestionIndex {
                    highlightedSuggestionIndex = (current - 1 + entries.count) % entries.count
                } else {
                    highlightedSuggestionIndex = entries.count - 1
                }
                return nil
            }

            // Return / Enter (36 / 76): submit highlighted suggestion directly.
            if (event.keyCode == 36 || event.keyCode == 76),
               let idx = highlightedSuggestionIndex,
               entries.indices.contains(idx) {
                let entry = entries[idx]
                highlightedSuggestionIndex = nil
                runTagSearch(entry.query, translated: entry.translated)
                return nil
            }

            return event
        }
    }

    private func removeSuggestionKeyMonitor() {
        if let monitor = suggestionKeyMonitor {
            NSEvent.removeMonitor(monitor)
            suggestionKeyMonitor = nil
        }
    }

    private var suggestionsPopover: some View {
        MacSearchSuggestionsPopover(
            inputText: inputText,
            language: lang,
            autocompleteTags: autocompleteTags,
            historyItems: historyItems,
            highlightedIndex: highlightedSuggestionIndex,
            onSelectQuery: { runTagSearch($0, translated: $1) },
            onDeleteHistory: deleteHistoryItem,
            onClearHistory: clearHistory
        )
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContentArea: some View {
        if !hasActiveSearch {
            trendingTagsView
        } else if isSearching && currentResultsEmpty {
            MacStatusPlaceholderView(state: .loading(), language: lang)
        } else if let error = searchError, currentResultsEmpty {
            MacStatusPlaceholderView(state: .error(message: error, onRetry: { executeSearch(query: submittedQuery, reset: true) }), language: lang)
        } else if currentResultsEmpty {
            MacStatusPlaceholderView(state: .empty(symbol: "magnifyingglass"), language: lang)
        } else {
            switch scope {
            case .illust, .manga:
                MacWaterfallCollectionView(
                    illusts: illustResults, rankOffset: nil, isLoadingMore: isLoadingMore, allowAI: true, headerView: nil,
                    onReachEnd: { executeSearch(query: submittedQuery, reset: false) },
                    onAction: { action in
                        appState.handleArtworkAction(
                            action,
                            onBookmarkChanged: { id, state in
                                if let idx = illustResults.firstIndex(where: { $0.id == id }) { illustResults[idx].isBookmarked = state }
                            },
                            onMuted: { _ in
                                Task {
                                    let filtered = await appState.runtime.filterMuted(illustResults, allowAI: true)
                                    await MainActor.run { illustResults = filtered }
                                }
                            }
                        )
                    }
                )
            case .novel:
                ScrollView(.vertical) {
                    MacNovelCardGridView(
                        novels: novelResults, rankOffset: nil, isLoadingMore: isLoadingMore,
                        onReachEnd: { executeSearch(query: submittedQuery, reset: false) },
                        onAction: { action in
                            appState.handleNovelAction(action) { id, state in
                                if let idx = novelResults.firstIndex(where: { $0.id == id }) { novelResults[idx].isBookmarked = state }
                            }
                        }
                    )
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            case .artist:
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 14)], spacing: 14) {
                        ForEach(artistResults, id: \.user.id) { preview in
                            let isFollowed = preview.user.isFollowed ?? false
                            MacArtistPreviewCard(
                                user: preview.user,
                                illusts: preview.illusts,
                                language: lang,
                                cornerRadius: 16,
                                avatarSize: 36,
                                thumbnailMaxPixelSize: 360,
                                onOpenArtist: { appState.openArtist(userId: preview.user.id, name: preview.user.name) },
                                onOpenIllust: { illust, forceNew in appState.openIllust(illust, forceNewWindow: forceNew) }
                            ) {
                                Button { toggleFollowArtist(user: preview.user, forcePrivate: false) } label: {
                                    Text(
                                        isFollowed
                                            ? macL10n("following", language: lang, fallback: "已关注")
                                            : macL10n("follow", language: lang, fallback: "关注")
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isFollowed ? Color.secondary : Color.white)
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(
                                        isFollowed
                                            ? AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                                            : AnyShapeStyle(Color.accentColor),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(followingBusyIds.contains(preview.user.id))
                                .contextMenu {
                                    Button { toggleFollowArtist(user: preview.user, forcePrivate: true) } label: {
                                        Label(macL10n("profile_private_follow", language: lang, fallback: "悄悄关注"), systemImage: "lock")
                                    }
                                    if isFollowed {
                                        Button(role: .destructive) { toggleFollowArtist(user: preview.user, forcePrivate: false) } label: {
                                            Label(macL10n("unfollow", language: lang, fallback: "取消关注"), systemImage: "person.badge.minus")
                                        }
                                    }
                                }
                            }
                            .onAppear {
                                if preview.user.id == artistResults.last?.user.id { executeSearch(query: submittedQuery, reset: false) }
                            }
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    if isLoadingMore { ProgressView().controlSize(.small).padding(.bottom, 18) }
                }
            }
        }
    }

    // MARK: - Pre-Search Trending Tags Grid

    private var trendingTagsView: some View {
        let isNovel = scope == .novel
        let title = isNovel
            ? PixAPL10n.text("trending_novel_tags", language: lang, fallback: "热门小说 Tag")
            : PixAPL10n.text("trending_illust_tags", language: lang, fallback: "热门插画 Tag")
        let isEmpty = isNovel ? novelTrendTags.isEmpty : illustTrendTags.isEmpty

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill").foregroundStyle(.orange)
                    Text(title).font(.title3.weight(.bold))
                    Spacer()
                }.padding(.top, 4)

                if isLoadingTrends && isEmpty {
                    HStack { Spacer(); ProgressView().padding(.vertical, 48); Spacer() }
                } else if let trendError, isEmpty {
                    VStack(spacing: 10) {
                        Text(trendError).font(.subheadline).foregroundStyle(.secondary)
                        Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) { loadTrendingTags(force: true) }.buttonStyle(.glass)
                    }.frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 14)], spacing: 14) {
                        if isNovel {
                            ForEach(novelTrendTags, id: \.tag) { item in
                                MacSearchTrendTagCard(
                                    tag: item.tag,
                                    translated: item.translatedName,
                                    coverURL: item.coverURL ?? "",
                                    illustId: nil,
                                    isR18Artwork: false
                                ) {
                                    runTagSearch(item.tag, translated: item.translatedName ?? "")
                                }
                            }
                        } else {
                            ForEach(illustTrendTags, id: \.tag) { item in
                                let rawDecision = item.illust.map {
                                    appState.runtime.evaluateContentFilter(for: $0, allowAI: true)
                                } ?? .show
                                let coverDecision: ContentFilterDecision = rawDecision == .hide ? .replace : rawDecision
                                MacSearchTrendTagCard(
                                    tag: item.tag,
                                    translated: item.translatedName,
                                    coverURL: item.illust?.imageUrls.squareMedium ?? item.illust?.imageUrls.medium ?? "",
                                    illustId: item.illust?.id,
                                    isR18Artwork: item.illust?.isNsfw ?? false,
                                    filterDecision: coverDecision,
                                    filterSeed: item.illust?.id ?? item.tag.hashValue
                                ) {
                                    runTagSearch(item.tag, translated: item.translatedName ?? "")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Actions, Link Paste & Drop

    private func syncExternalQueryIfNeeded(triggerSearch: Bool) {
        let external = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !external.isEmpty else { return }
        inputText = external
        if handlePastedLinkIfPresent(external) { return }
        if triggerSearch { runTagSearch(external, translated: "") }
    }

    private func submitCurrentInput() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !handlePastedLinkIfPresent(trimmed) else { return }
        runTagSearch(trimmed, translated: "")
    }

    private func runTagSearch(_ query: String, translated: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dismissSuggestions()
        inputText = trimmed; appState.searchQuery = trimmed; submittedQuery = trimmed
        _ = try? appState.runtime.tagHistoryStore.insert(name: trimmed, translatedName: translated, type: scope == .novel ? 1 : 0)
        loadHistory()
        executeSearch(query: trimmed, reset: true)
    }

    private func dismissSuggestions() {
        isSearchFocused = false
        withAnimation(.easeOut(duration: 0.14)) { showSuggestions = false }
    }

    private func returnToSearchHome() {
        searchTask?.cancel()
        autocompleteTask?.cancel()
        searchGen &+= 1
        dismissSuggestions()
        inputText = ""
        appState.searchQuery = ""
        submittedQuery = ""
        illustResults = []
        novelResults = []
        artistResults = []
        nextURL = nil
        isSearching = false
        isLoadingMore = false
        searchError = nil
        autocompleteTags = []
        loadTrendingTagsIfNeeded()
    }

    @discardableResult
    private func handlePastedLinkIfPresent(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastHandledLinkInput, let target = PixivLinkParser.parse(trimmed) else { return false }
        lastHandledLinkInput = trimmed
        dismissSuggestions()
        switch target {
        case let .artwork(id): appState.openIllust(id: id); clearInputOnly()
        case let .novel(id, _): appState.openNovel(id: id); clearInputOnly()
        case let .user(id): appState.openArtist(userId: id); clearInputOnly()
        case let .illustSeries(_, seriesId): appState.openMangaSeries(id: seriesId); clearInputOnly()
        case let .novelSeries(id, _): appState.openNovelSeries(id: id); clearInputOnly()
        case let .spotlight(articleId, _): appState.openSpotlight(articleId: String(articleId)); clearInputOnly()
        case let .tag(name): runTagSearch(name, translated: "")
        }
        return true
    }

    private func clearInputOnly() { inputText = ""; appState.searchQuery = "" }

    private func openReverseImageSearchPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        panel.prompt = PixAPL10n.text("reverse_image_search", language: lang, fallback: "以图搜图")
        if panel.runModal() == .OK, let url = panel.url {
            appState.pendingReverseSearchImageURL = url
            appState.selectedSection = .reverseSearch
        }
    }

    private func handleImageDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolved = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL)
                    guard let fileURL = resolved else { return }
                    Task { @MainActor in appState.pendingReverseSearchImageURL = fileURL; appState.selectedSection = .reverseSearch }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, !data.isEmpty else { return }
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("pixap_drop_\(UUID().uuidString).png")
                    if (try? data.write(to: tempURL, options: [.atomic])) != nil {
                        Task { @MainActor in appState.pendingReverseSearchImageURL = tempURL; appState.selectedSection = .reverseSearch }
                    }
                }
                return true
            }
        }
        return false
    }

    // MARK: - History, Autocomplete, Trends & Search Execution

    private func loadHistory() {
        historyItems = (try? appState.runtime.tagHistoryStore.all(type: scope == .novel ? 1 : 0)) ?? []
    }

    private func deleteHistoryItem(_ item: TagHistoryRecord) {
        try? appState.runtime.tagHistoryStore.delete(name: item.name, type: scope == .novel ? 1 : 0)
        loadHistory()
    }

    private func clearHistory() {
        try? appState.runtime.tagHistoryStore.deleteAll(type: scope == .novel ? 1 : 0)
        loadHistory()
    }

    private func scheduleAutocomplete(for raw: String) {
        autocompleteTask?.cancel()
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { autocompleteTags = []; return }
        let rt = appState.runtime
        autocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await rt.api.getSearchAutocomplete(word: word)) ?? []
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if inputText.trimmingCharacters(in: .whitespacesAndNewlines) == word { autocompleteTags = tags }
            }
        }
    }

    private func loadTrendingTagsIfNeeded() {
        if (scope == .novel ? novelTrendTags.isEmpty : illustTrendTags.isEmpty) && !isLoadingTrends {
            loadTrendingTags(force: false)
        }
    }

    private func loadTrendingTags(force: Bool) {
        if !force && isLoadingTrends { return }
        isLoadingTrends = true; trendError = nil
        let targetNovel = scope == .novel; let rt = appState.runtime
        Task {
            do {
                if targetNovel {
                    let tags = try await rt.api.getNovelTrendTags()
                    await MainActor.run { novelTrendTags = tags; isLoadingTrends = false }
                } else {
                    let tags = try await rt.api.getIllustTrendTags()
                    await MainActor.run { illustTrendTags = tags; isLoadingTrends = false }
                }
            } catch {
                await MainActor.run { isLoadingTrends = false; trendError = error.localizedDescription }
            }
        }
    }

    private func executeSearch(query: String, reset: Bool) {
        let word = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        if reset {
            searchTask?.cancel(); searchGen &+= 1; isSearching = true; isLoadingMore = false; searchError = nil; nextURL = nil
        } else {
            guard !isSearching, !isLoadingMore, let cursor = nextURL, !cursor.isEmpty else { return }
            isLoadingMore = true
        }
        let gen = searchGen; let activeScope = scope; let activeFilter = filter
        let cursor = reset ? nil : nextURL; let rt = appState.runtime

        searchTask = Task {
            do {
                let isPremium = await rt.auth.activeAccount()?.isPremiumBool ?? false
                let muteSnap = await rt.makeMuteFilterSnapshot()
                switch activeScope {
                case .illust, .manga:
                    let resolvedSort = activeFilter.sort == .hot ? (isPremium ? "popular_desc" : "estimated") : activeFilter.sort.rawValue
                    let needsClient = activeScope == .manga || (activeScope == .illust && activeFilter.ugoiraFilter != 0) || activeFilter.searchAIType != 0
                    let maxPages = activeFilter.searchAIType == 2 ? 5 : (needsClient ? 3 : 1)
                    var pageCursor = cursor; var collected: [PixivIllust] = []; var attempts = 0
                    while attempts < maxPages {
                        try Task.checkCancellation()
                        let req = SearchIllustQuery(
                            word: word, sort: resolvedSort, searchTarget: activeFilter.searchTarget,
                            ugoiraFilter: activeScope == .illust ? activeFilter.ugoiraFilter : 0,
                            starValue: activeFilter.starValue, searchAIType: activeFilter.searchAIType,
                            nextUrl: pageCursor,
                            sessionKey: "\(activeScope.rawValue)|\(word)|\(activeFilter.starValue)|\(activeFilter.searchAIType)",
                            force: reset && attempts == 0
                        )
                        let resp = try await rt.api.searchIllusts(req)
                        attempts += 1
                        collected.append(contentsOf: resp.illusts.filter { item in
                            if muteSnap.isMuted(item, allowAI: true) { return false }
                            if activeScope == .manga && !item.isManga { return false }
                            if activeScope == .illust {
                                if activeFilter.ugoiraFilter == 1 && !item.isUgoira { return false }
                                if activeFilter.ugoiraFilter == 2 && item.isUgoira { return false }
                            }
                            if activeFilter.searchAIType == 1 && item.isAI { return false }
                            if activeFilter.searchAIType == 2 && !item.isAI { return false }
                            return true
                        })
                        pageCursor = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                        if !needsClient || collected.count >= 20 || pageCursor == nil { break }
                    }
                    await MainActor.run {
                        guard searchGen == gen else { return }
                        isSearching = false; isLoadingMore = false; nextURL = pageCursor
                        if reset { illustResults = collected }
                        else { let s = Set(illustResults.map(\.id)); illustResults.append(contentsOf: collected.filter { !s.contains($0.id) }) }
                    }

                case .novel:
                    let effectiveWord = activeFilter.starValue > 0 ? "\(word) \(activeFilter.starValue)users入り" : word
                    let novelSort = activeFilter.sort == .hot ? (isPremium ? "popular_desc" : "date_desc") : activeFilter.sort.rawValue
                    let resp = try await rt.api.searchNovels(
                        word: effectiveWord, sort: novelSort, searchTarget: activeFilter.searchTarget,
                        searchAIType: activeFilter.searchAIType, nextURL: cursor
                    )
                    guard !Task.isCancelled else { return }
                    var filtered = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: true, runtime: rt).filter { n in
                        if activeFilter.searchAIType == 1 && n.isAI { return false }
                        if activeFilter.searchAIType == 2 && !n.isAI { return false }
                        return true
                    }
                    if activeFilter.sort == .hot && !isPremium { filtered.sort { $0.totalBookmarks > $1.totalBookmarks } }
                    await MainActor.run {
                        guard searchGen == gen else { return }
                        isSearching = false; isLoadingMore = false
                        nextURL = (!resp.novels.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                        if reset { novelResults = filtered }
                        else { let s = Set(novelResults.map(\.id)); novelResults.append(contentsOf: filtered.filter { !s.contains($0.id) }) }
                    }

                case .artist:
                    let resp = try await rt.api.searchUsers(word: word, nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    let visible = resp.userPreviews.filter { !muteSnap.isUserMuted(userId: $0.user.id) }
                    await MainActor.run {
                        guard searchGen == gen else { return }
                        isSearching = false; isLoadingMore = false
                        nextURL = (!visible.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                        if reset { artistResults = visible }
                        else { let s = Set(artistResults.map(\.user.id)); artistResults.append(contentsOf: visible.filter { !s.contains($0.user.id) }) }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard searchGen == gen else { return }
                    isSearching = false; isLoadingMore = false; searchError = error.localizedDescription
                }
            }
        }
    }

    private func toggleFollowArtist(user: PixivUser, forcePrivate: Bool) {
        guard !followingBusyIds.contains(user.id) else { return }
        let wasFollowed = user.isFollowed ?? false
        let targetFollow = forcePrivate ? true : !wasFollowed
        let restrict = forcePrivate ? "private" : "public"
        followingBusyIds.insert(user.id)
        Task { @MainActor in
            defer { followingBusyIds.remove(user.id) }
            if await appState.setUserFollow(userId: user.id, followed: targetFollow, restrict: restrict) {
                if let idx = artistResults.firstIndex(where: { $0.user.id == user.id }) {
                    artistResults[idx].user.isFollowed = targetFollow
                }
            }
        }
    }
}
