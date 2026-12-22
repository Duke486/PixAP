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

    @State private var showSuggestions = false
    @State private var historyItems: [TagHistoryRecord] = []
    @State private var autocompleteTags: [PixivTag] = []
    @State private var autocompleteTask: Task<Void, Never>?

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
        ZStack(alignment: .top) {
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
                    .padding(.top, 64).padding(.horizontal, 18)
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
            syncExternalQueryIfNeeded(triggerSearch: !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onDisappear { searchTask?.cancel(); autocompleteTask?.cancel() }
        .onChange(of: isSearchFocused) { _, focused in
            withAnimation(.easeOut(duration: 0.16)) { showSuggestions = focused }
            if focused { loadHistory(); scheduleAutocomplete(for: inputText) }
        }
        .onChange(of: appState.searchTriggerRevision) { _, _ in syncExternalQueryIfNeeded(triggerSearch: true) }
        .onChange(of: appState.searchFocusRevision) { _, _ in isSearchFocused = true }
        .onChange(of: appState.refreshRevision) { _, _ in
            if hasActiveSearch { executeSearch(query: submittedQuery, reset: true) } else { loadTrendingTags(force: true) }
        }
        .onChange(of: scope) { _, _ in
            loadHistory()
            if hasActiveSearch { executeSearch(query: submittedQuery, reset: true) } else { loadTrendingTagsIfNeeded() }
        }
    }

    // MARK: - Search Header Row

    private var searchHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                TextField(PixAPL10n.text("search_placeholder_v3", language: lang, fallback: "搜索作品、标签、画师或粘贴链接"), text: $inputText)
                    .textFieldStyle(.plain).font(.body).focused($isSearchFocused)
                    .onSubmit { submitCurrentInput() }
                    .onChange(of: inputText) { _, val in
                        appState.searchQuery = val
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
                    HStack(spacing: 4) {
                        Text(scope.title(language: lang)).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Color.accentColor).padding(.horizontal, 6).padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton).fixedSize()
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

            Button { openReverseImageSearchPanel() } label: {
                Image(systemName: "photo.badge.magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary)
                    .frame(width: 38, height: 38)
                    .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: Circle())
                    .overlay(Circle().strokeBorder(isDropTargeted ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: isDropTargeted ? 1.8 : 0.85))
            }
            .buttonStyle(.plain)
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
    }

    // MARK: - Liquid Glass History & Autocomplete Popover

    private var suggestionsPopover: some View {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingHistory = trimmed.isEmpty ? historyItems : historyItems.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.translatedName.localizedCaseInsensitiveContains(trimmed)
        }
        return VStack(alignment: .leading, spacing: 10) {
            if !trimmed.isEmpty && !autocompleteTags.isEmpty {
                Text(PixAPL10n.text("search_suggestions", language: lang, fallback: "搜索联想"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(autocompleteTags.prefix(12), id: \.name) { tag in
                            Button { runTagSearch(tag.name, translated: tag.translatedName ?? "") } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                                    Text(tag.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                    if let tr = tag.translatedName, !tr.isEmpty, tr != tag.name {
                                        Text(tr).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 210)
            }
            if !matchingHistory.isEmpty {
                if !trimmed.isEmpty && !autocompleteTags.isEmpty { Divider().opacity(0.4) }
                HStack {
                    Text(PixAPL10n.text("search_history", language: lang, fallback: "搜索历史"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button(PixAPL10n.text("clear_history", language: lang, fallback: "清空历史")) { clearHistory() }
                        .font(.caption).buttonStyle(.borderless).foregroundStyle(.secondary)
                }.padding(.horizontal, 4)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(matchingHistory.prefix(10), id: \.name) { item in
                            HStack(spacing: 8) {
                                Button { runTagSearch(item.name, translated: item.translatedName) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "clock").font(.caption).foregroundStyle(.secondary)
                                        Text(item.name).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                        if !item.translatedName.isEmpty && item.translatedName != item.name {
                                            Text(item.translatedName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button { deleteHistoryItem(item) } label: {
                                    Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(4)
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                        }
                    }
                }.frame(maxHeight: 190)
            } else if trimmed.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock").foregroundStyle(.tertiary)
                    Text(PixAPL10n.text("search_history_empty", language: lang, fallback: "暂无搜索历史"))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 8).padding(.horizontal, 6)
            }
        }
        .padding(14).frame(maxWidth: 680, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 22, y: 10)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContentArea: some View {
        if !hasActiveSearch {
            trendingTagsView
        } else if isSearching && currentResultsEmpty {
            VStack { Spacer(); ProgressView(); Spacer() }
        } else if let error = searchError, currentResultsEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.secondary)
                Text(error).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) { executeSearch(query: submittedQuery, reset: true) }.buttonStyle(.glass)
                Spacer()
            }
        } else if currentResultsEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "magnifyingglass").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                Text(PixAPL10n.text("empty_state_meow", language: lang, fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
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
                MacNovelCardGridView(
                    novels: novelResults, rankOffset: nil, isLoadingMore: isLoadingMore,
                    onReachEnd: { executeSearch(query: submittedQuery, reset: false) },
                    onAction: { action in
                        appState.handleNovelAction(action) { id, state in
                            if let idx = novelResults.firstIndex(where: { $0.id == id }) { novelResults[idx].isBookmarked = state }
                        }
                    }
                )
            case .artist:
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 14)], spacing: 14) {
                        ForEach(artistResults, id: \.user.id) { preview in
                            MacSearchArtistPreviewCard(
                                preview: preview,
                                language: lang,
                                isBusy: followingBusyIds.contains(preview.user.id),
                                onOpenArtist: { appState.openArtist(userId: preview.user.id, name: preview.user.name) },
                                onOpenIllust: { appState.openIllust($0) },
                                onToggleFollow: { toggleFollowArtist(user: preview.user) }
                            )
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 164, maximum: 220), spacing: 12)], spacing: 12) {
                        if isNovel {
                            ForEach(novelTrendTags, id: \.tag) { item in
                                MacSearchTrendTagCard(tag: item.tag, translated: item.translatedName, coverURL: item.coverURL ?? "") {
                                    runTagSearch(item.tag, translated: item.translatedName ?? "")
                                }
                            }
                        } else {
                            ForEach(illustTrendTags, id: \.tag) { item in
                                MacSearchTrendTagCard(
                                    tag: item.tag,
                                    translated: item.translatedName,
                                    coverURL: item.illust?.imageUrls.squareMedium ?? item.illust?.imageUrls.medium ?? ""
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
                    var filtered = resp.novels.filter { n in
                        if muteSnap.isUserMuted(userId: n.user.id) { return false }
                        if activeFilter.searchAIType == 1 && n.isAI { return false }
                        if activeFilter.searchAIType == 2 && !n.isAI { return false }
                        return true
                    }
                    if activeFilter.sort == .hot && !isPremium { filtered.sort { $0.totalBookmarks > $1.totalBookmarks } }
                    await MainActor.run {
                        guard searchGen == gen else { return }
                        isSearching = false; isLoadingMore = false
                        nextURL = (!filtered.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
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

    private func toggleFollowArtist(user: PixivUser) {
        guard !followingBusyIds.contains(user.id) else { return }
        let wasFollowed = user.isFollowed ?? false
        followingBusyIds.insert(user.id)
        let rt = appState.runtime
        Task {
            defer { Task { @MainActor in followingBusyIds.remove(user.id) } }
            do {
                if wasFollowed { try await rt.api.postUnfollowUser(userId: user.id) }
                else { try await rt.api.postFollowUser(userId: user.id, restrict: "public") }
                await MainActor.run {
                    if let idx = artistResults.firstIndex(where: { $0.user.id == user.id }) {
                        artistResults[idx].user.isFollowed = !wasFollowed
                    }
                }
            } catch {
                await MainActor.run { appState.showToast(error.localizedDescription, isError: true) }
            }
        }
    }
}
