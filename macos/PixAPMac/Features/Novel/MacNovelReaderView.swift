import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS 26 Desktop Novel Reader

/// Pure native macOS 26 Desktop Novel Reader featuring smooth desktop scrolling (NO page-curl
/// simulation), centered single-column & wide side-by-side bilingual layouts, collapsible left
/// outline sidebar, collapsible right Info/Comments Inspector (`⌥⌘I`), 3 synchronized themes
/// (Paper / Sepia / Pure OLED Black `#000000`), streaming `NovelTranslationEngine` + Story Bible
/// progress, local bookmarks, and keyboard navigation (`←/→`, `⌘+`/`⌘-`).
// 用户决策：macOS 桌面端小说阅读采用流畅滚屏 + 居中单栏/宽屏左右双语对照 + 可折叠大纲与检查器，不做桌面端仿真翻页。
struct MacNovelReaderView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var systemColorScheme
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let novelId: Int
    let initialTitle: String?
    let isStandaloneWindow: Bool

    @State private var activeNovelId: Int
    @State private var novel: PixivNovel?
    @State private var webData: PixivNovelWebResponse?
    @State private var document = MacNovelParsedDocument(blocks: [], chapters: [], totalPages: 1)
    @State private var seriesEpisodes: [PixivNovel] = []
    @State private var localBookmarks: [NovelLocalBookmark] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var showOutlineSidebar = false
    @State private var showTypographyPopover = false
    @State private var isUpdatingBookmark = false

    // Scroll & Progress State
    @State private var scrollProgressRatio: Double = 0
    @State private var currentBlockId: Int = 1
    @State private var pendingScrollTargetBlockId: Int?
    @State private var lastPersistedProgressTime: Date = .distantPast
    @State private var resumeGuard: (scope: AuthSessionManager.ActiveAccountScopeSnapshot, clearEpoch: UInt64, deletionVersion: UInt64)?

    // Streaming Translation & Story Bible State
    @State private var showTranslation = false
    @State private var isTranslating = false
    @State private var translatedTitle: String?
    @State private var translatedChapters: [Int: String] = [:]
    @State private var translatedBlocks: [Int: String] = [:]
    @State private var storyBible: NovelStoryBible?
    @State private var translationHandle: TranslationHandle?
    @State private var titleHandle: TranslationHandle?
    @State private var chapterHandles: [TranslationHandle] = []

    init(novelId: Int, initialTitle: String? = nil, isStandaloneWindow: Bool = false) {
        self.novelId = novelId
        self.initialTitle = initialTitle
        self.isStandaloneWindow = isStandaloneWindow
        _activeNovelId = State(initialValue: novelId)
    }

    private var settings: AppSettingsStore {
        _ = appState.settingsRevision
        return appState.runtime.settings
    }

    private var theme: MacNovelTheme {
        MacNovelTheme(settingValue: settings.novelReaderTheme, systemColorScheme: systemColorScheme)
    }

    private var isSideBySideBilingual: Bool { settings.novelBilingualMode }

    private var canTranslate: Bool {
        _ = (
            translationSettings.isEnabled,
            translationSettings.hasAPIKey,
            translationSettings.isDemoMode,
            translationSettings.novelAdvancedTranslationEnabled
        )
        return TranslationService.shared.canTranslate
    }

    private var resolvedTitle: String {
        if let t = novel?.title, !t.isEmpty { return t }
        if let t = webData?.title, !t.isEmpty { return t }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "Novel #\(activeNovelId)"
    }

    private var resolvedPrevEpisode: (id: Int, title: String)? {
        if let prev = webData?.seriesNavigation?.prevNovel, prev.id > 0 {
            return (prev.id, prev.title ?? "#\(prev.id)")
        }
        if let idx = seriesEpisodes.firstIndex(where: { $0.id == activeNovelId }), idx > 0 {
            let ep = seriesEpisodes[idx - 1]
            return (ep.id, ep.title)
        }
        return nil
    }

    private var resolvedNextEpisode: (id: Int, title: String)? {
        if let next = webData?.seriesNavigation?.nextNovel, next.id > 0 {
            return (next.id, next.title ?? "#\(next.id)")
        }
        if let idx = seriesEpisodes.firstIndex(where: { $0.id == activeNovelId }), idx + 1 < seriesEpisodes.count {
            let ep = seriesEpisodes[idx + 1]
            return (ep.id, ep.title)
        }
        return nil
    }

    private var currentChapterTitle: String {
        var matched = ""
        for block in document.blocks where block.id <= currentBlockId {
            if case let .chapter(_, title, _, _) = block { matched = title }
        }
        return matched
    }

    var body: some View {
        VStack(spacing: 0) {
            readerControlBar
            Divider().overlay(theme.dividerColor)

            HStack(spacing: 0) {
                if showOutlineSidebar {
                    MacNovelOutlineSidebar(
                        theme: theme,
                        chapters: document.chapters,
                        translatedChapters: translatedChapters,
                        showTranslation: showTranslation,
                        seriesTitle: novel?.series.title ?? webData?.seriesTitle,
                        seriesEpisodes: seriesEpisodes,
                        activeNovelId: activeNovelId,
                        localBookmarks: localBookmarks,
                        storyBible: storyBible,
                        onSelectChapterBlock: { pendingScrollTargetBlockId = $0 },
                        onSelectEpisode: { epId, _ in switchToEpisode(id: epId) },
                        onDeleteBookmark: deleteLocalBookmark
                    )
                    .transition(.move(edge: .leading))
                }

                readingCanvasHost
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.backgroundColor)

                if appState.inspectorVisible, let novel {
                    MacNovelInspectorView(
                        novel: novel,
                        theme: theme,
                        translatedTitle: showTranslation ? translatedTitle : nil,
                        onFollowChanged: { self.novel?.user.isFollowed = $0 }
                    )
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .background(theme.backgroundColor)
        .animation(.spring(duration: 0.26, bounce: 0.05), value: showOutlineSidebar)
        .animation(.spring(duration: 0.26, bounce: 0.05), value: appState.inspectorVisible)
        .navigationTitle(resolvedTitle)
        .background(keyboardShortcutsBridge)
        .onChange(of: novelId) { _, next in if activeNovelId != next { switchToEpisode(id: next) } }
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(activeNovelId)") { await loadActiveNovel() }
        .onDisappear { persistCurrentProgress(force: true); cancelTranslations() }
    }

    // MARK: - Top Reader Control Bar

    private var readerControlBar: some View {
        HStack(spacing: 10) {
            Button { showOutlineSidebar.toggle() } label: {
                Image(systemName: "sidebar.leading").foregroundStyle(showOutlineSidebar ? Color.accentColor : theme.primaryTextColor)
            }
            .buttonStyle(.glass).help(appState.l10n("novel_toc", fallback: "大纲与目录"))

            VStack(alignment: .leading, spacing: 1) {
                Text(showTranslation ? (translatedTitle ?? resolvedTitle) : resolvedTitle)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.primaryTextColor).lineLimit(1)

                HStack(spacing: 8) {
                    Text("\(Int((scrollProgressRatio * 100).rounded()))%")
                        .font(.caption2.monospacedDigit()).foregroundStyle(theme.secondaryTextColor)
                    if isTranslating {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("\(translatedBlocks.count)/\(max(1, document.translatableParagraphs.count))")
                                .font(.caption2.monospacedDigit()).foregroundStyle(Color.accentColor)
                        }
                    } else if showTranslation, let bible = storyBible, !bible.glossary.isEmpty {
                        Label("\(bible.glossary.count)", systemImage: "book.closed")
                            .font(.caption2.monospacedDigit()).foregroundStyle(Color.accentColor)
                            .help(appState.l10n("novel_story_bible_title", fallback: "已锁定术语记忆"))
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                settings.novelBilingualMode.toggle()
                appState.settingsRevision &+= 1
                if settings.novelBilingualMode && !showTranslation && canTranslate { toggleTranslation(forceRefresh: false) }
            } label: {
                Label(
                    isSideBySideBilingual ? appState.l10n("novel_layout_side_by_side_bilingual", fallback: "双语对照") : appState.l10n("novel_layout_centered_single", fallback: "单栏阅读"),
                    systemImage: isSideBySideBilingual ? "rectangle.split.2x1" : "rectangle"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass).help(appState.l10n("novel_desktop_default_layout", fallback: "切换居中单栏 / 宽屏双语对照"))

            if canTranslate {
                Button { toggleTranslation(forceRefresh: false) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "translate")
                        Text(showTranslation ? appState.l10n("translation_on", fallback: "译文中") : appState.l10n("translate", fallback: "翻译")).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(showTranslation ? Color.accentColor : theme.primaryTextColor)
                }
                .buttonStyle(.glass)
                .contextMenu {
                    Button { toggleTranslation(forceRefresh: true) } label: {
                        Label(appState.l10n("retranslate_novel", fallback: "重新翻译本章"), systemImage: "arrow.clockwise")
                    }
                }
            }

            Button { showTypographyPopover.toggle() } label: {
                Image(systemName: "textformat.size").foregroundStyle(theme.primaryTextColor)
            }
            .buttonStyle(.glass).help(appState.l10n("novel_reader_typography_section", fallback: "排版与主题"))
            .popover(isPresented: $showTypographyPopover, arrowEdge: .bottom) { MacNovelTypographyPopover().environmentObject(appState) }

            if let novel {
                Button { toggleNovelBookmark(forcePrivate: nil) } label: {
                    Image(systemName: novel.isBookmarked ? "heart.fill" : "heart").foregroundStyle(novel.isBookmarked ? Color.pink : theme.primaryTextColor)
                }
                .buttonStyle(.glass).disabled(isUpdatingBookmark).help(appState.l10n("bookmark", fallback: "收藏"))
                .contextMenu {
                    Button { toggleNovelBookmark(forcePrivate: true) } label: {
                        Label(appState.l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart")
                    }
                    if novel.isBookmarked {
                        Button(role: .destructive) { toggleNovelBookmark(forcePrivate: nil) } label: {
                            Label(appState.l10n("unbookmark", fallback: "取消收藏"), systemImage: "heart.slash")
                        }
                    }
                }
            }

            Button(action: addLocalReadingMarker) {
                Image(systemName: "bookmark.badge.plus").foregroundStyle(theme.primaryTextColor)
            }
            .buttonStyle(.glass).help(appState.l10n("add_local_bookmark", fallback: "添加阅读书签"))

            if !isStandaloneWindow {
                Button { appState.pendingNovelRequest = MacNovelWindowRequest(novelId: activeNovelId, title: resolvedTitle) } label: {
                    Image(systemName: "macwindow.badge.plus").foregroundStyle(theme.primaryTextColor)
                }
                .buttonStyle(.glass).help(appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"))
            }

            Button { appState.inspectorVisible.toggle() } label: {
                Image(systemName: "sidebar.trailing").foregroundStyle(appState.inspectorVisible ? Color.accentColor : theme.primaryTextColor)
            }
            .buttonStyle(.glass).help(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器") + " (⌥⌘I)")
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(theme.chromeSurfaceColor)
    }

    // MARK: - Reading Canvas Host

    @ViewBuilder
    private var readingCanvasHost: some View {
        if isLoading && document.blocks.isEmpty {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(resolvedTitle).font(.subheadline).foregroundStyle(theme.secondaryTextColor).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, document.blocks.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(theme.secondaryTextColor)
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryTextColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button(appState.l10n("retry", fallback: "重试")) {
                    Task { await loadActiveNovel() }
                }
                .buttonStyle(.glass)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            MacNovelReadingCanvasView(
                theme: theme,
                settings: settings,
                novel: novel,
                webData: webData,
                document: document,
                resolvedTitle: resolvedTitle,
                isSideBySideBilingual: isSideBySideBilingual,
                showTranslation: showTranslation,
                isTranslating: isTranslating,
                translatedTitle: translatedTitle,
                translatedChapters: translatedChapters,
                translatedBlocks: translatedBlocks,
                prevEpisode: resolvedPrevEpisode,
                nextEpisode: resolvedNextEpisode,
                pendingScrollTargetBlockId: $pendingScrollTargetBlockId,
                onVisibleBlockChanged: { currentBlockId = $0 },
                onScrollProgressChanged: { ratio in
                    scrollProgressRatio = ratio
                    persistCurrentProgress(force: false)
                },
                onSelectEpisode: { switchToEpisode(id: $0) }
            )
        }
    }

    // MARK: - Keyboard Shortcuts (`←/→`, `⌘+`/`⌘-`, `⌥⌘I`)

    private var keyboardShortcutsBridge: some View {
        Group {
            Button("") {
                if let prev = resolvedPrevEpisode { switchToEpisode(id: prev.id) }
            }.keyboardShortcut(.leftArrow, modifiers: [])

            Button("") {
                if let next = resolvedNextEpisode { switchToEpisode(id: next.id) }
            }.keyboardShortcut(.rightArrow, modifiers: [])

            Button("") { adjustFontSize(by: 1) }.keyboardShortcut("+", modifiers: .command)
            Button("") { adjustFontSize(by: 1) }.keyboardShortcut("=", modifiers: .command)
            Button("") { adjustFontSize(by: -1) }.keyboardShortcut("-", modifiers: .command)
            Button("") { appState.inspectorVisible.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
        }
        .labelsHidden().frame(width: 0, height: 0).opacity(0.001).allowsHitTesting(false)
    }

    private func adjustFontSize(by delta: Double) {
        let next = min(max(settings.novelFontSize + delta, 12), 32)
        guard abs(next - settings.novelFontSize) > 0.01 else { return }
        settings.novelFontSize = next
        appState.settingsRevision &+= 1
    }

    // MARK: - Loading, Persistence, Bookmarking & Streaming Translation

    private func switchToEpisode(id: Int) {
        guard id > 0, id != activeNovelId else { return }
        persistCurrentProgress(force: true)
        cancelTranslations()
        activeNovelId = id
    }

    private func loadActiveNovel() async {
        cancelTranslations()
        isLoading = true
        errorMessage = nil
        translatedTitle = nil
        translatedChapters = [:]
        translatedBlocks = [:]
        showTranslation = false

        let runtime = appState.runtime
        let targetId = activeNovelId

        do {
            async let detailTask = runtime.api.getNovelDetail(id: targetId)
            async let webTask = runtime.api.getNovelWebData(id: targetId)
            let (fetchedNovel, fetchedWeb) = try await (detailTask, webTask)
            guard !Task.isCancelled, activeNovelId == targetId else { return }

            let segments = NovelMarkupParser.parseSegments(from: fetchedWeb)
            let parsed = MacNovelBlockParser.buildDocument(from: segments)

            let liveScope = runtime.auth.activeScopeSnapshot
            resumeGuard = (
                liveScope,
                NovelSeriesResumeStore.shared.currentClearEpoch(for: liveScope),
                NovelSeriesResumeStore.shared.currentNovelDeletionVersion(novelId: fetchedNovel.id, for: liveScope)
            )

            novel = fetchedNovel
            webData = fetchedWeb
            document = parsed
            localBookmarks = (try? runtime.novelBookmarkStore.bookmarks(forNovelId: targetId)) ?? []
            isLoading = false

            recordNovelOpened(fetchedNovel, scope: liveScope, runtime: runtime)
            restoreSavedPosition(for: targetId, in: parsed, runtime: runtime)

            if let seriesId = fetchedNovel.series.id ?? fetchedWeb.seriesId, seriesId > 0 {
                Task { await loadSeriesEpisodesIfNeeded(seriesId: seriesId) }
            } else {
                seriesEpisodes = []
            }

            await hydrateCachedTranslationAndBible(novel: fetchedNovel, doc: parsed)
        } catch is CancellationError {
            return
        } catch {
            guard activeNovelId == targetId else { return }
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    private func recordNovelOpened(
        _ detail: PixivNovel,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        runtime: PixAPRuntime
    ) {
        let cover = [detail.imageUrls.medium, detail.imageUrls.large, detail.imageUrls.squareMedium]
            .first { !$0.isEmpty } ?? ""
        let record = NovelHistoryRecord(
            novelId: detail.id,
            userId: detail.user.id,
            pictureUrl: cover,
            title: detail.title,
            userName: detail.user.name
        )
        Task.detached(priority: .utility) { _ = try? runtime.novelHistoryStore.insert(record) }
        runtime.recordStatsNovelView(novel: detail)

        if let seriesId = detail.series.id, seriesId > 0, let guardInfo = resumeGuard {
            NovelSeriesResumeStore.shared.record(
                seriesId: seriesId,
                novelId: detail.id,
                liveScope: scope,
                expectedScope: guardInfo.scope,
                expectedClearEpoch: guardInfo.clearEpoch,
                expectedNovelDeletionVersion: guardInfo.deletionVersion
            )
        }

        if detail.isBookmarked, let accountKey = scope.persistenceAccountKey {
            let inputs = detail.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
            try? runtime.bookmarkTagIndexStore.indexWorkTags(
                accountKey: accountKey,
                mediaType: .novel,
                workId: detail.id,
                tags: inputs
            )
        }
    }

    private func restoreSavedPosition(for id: Int, in doc: MacNovelParsedDocument, runtime: PixAPRuntime) {
        if let savedOffset = MacNovelProgressHelper.loadSavedBlockOffset(novelId: id, runtime: runtime) {
            let blockCandidate = Int(savedOffset.rounded())
            if doc.blocks.contains(where: { $0.id == blockCandidate }) {
                currentBlockId = blockCandidate
                pendingScrollTargetBlockId = blockCandidate
            }
        }
        scrollProgressRatio = MacNovelProgressHelper.loadProgressRatio(novelId: id, runtime: runtime) ?? 0
    }

    private func persistCurrentProgress(force: Bool) {
        guard novel != nil, !document.blocks.isEmpty else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastPersistedProgressTime) < 1.2 { return }
        lastPersistedProgressTime = now
        let effectiveRatio = max(scrollProgressRatio, Double(currentBlockId) / Double(max(1, document.blocks.count)))
        MacNovelProgressHelper.saveProgress(
            novelId: activeNovelId,
            ratio: effectiveRatio,
            blockId: currentBlockId,
            runtime: appState.runtime
        )
    }

    private func loadSeriesEpisodesIfNeeded(seriesId: Int) async {
        if let resp = try? await appState.runtime.api.getNovelSeries(seriesId: seriesId), !Task.isCancelled {
            seriesEpisodes = resp.novels
        }
    }

    private func hydrateCachedTranslationAndBible(novel: PixivNovel, doc: MacNovelParsedDocument) async {
        guard canTranslate else { return }
        let meta = makeTranslationMetadata(for: novel)
        TranslationService.shared.touchNovelMemory(novelId: novel.id, seriesId: novel.series.id)

        let config = TranslationService.shared.settings.snapshot
        let scopeKey = NovelMemoryStore.scopeKey(novelId: novel.id, seriesId: novel.series.id, targetLanguage: config.targetLanguage)
        storyBible = await NovelMemoryStore.shared.load(scopeKey: scopeKey, retentionDays: config.novelMemoryRetentionDays)

        if let cached = await TranslationService.shared.lookupCachedNovelTranslations(
            title: novel.title,
            seriesTitle: novel.series.title,
            chapters: doc.chapterTitlePairs,
            proseBlocks: doc.translatableParagraphs,
            metadata: meta
        ) {
            guard !Task.isCancelled, activeNovelId == novel.id else { return }
            translatedTitle = cached.translatedTitle
            translatedChapters = cached.translatedChapters
            translatedBlocks = cached.translatedBlocks
            if isSideBySideBilingual && !cached.translatedBlocks.isEmpty {
                showTranslation = true
            }
        }
    }

    private func makeTranslationMetadata(for novel: PixivNovel) -> NovelTranslationMetadata {
        NovelTranslationMetadata(
            novelId: novel.id,
            seriesId: novel.series.id,
            seriesTitle: novel.series.title,
            title: novel.title,
            caption: NovelTextMetadataHelper.cleanSynopsis(from: novel.caption),
            tags: novel.tags.map(\.name),
            isR18: novel.isR18
        )
    }

    private func toggleTranslation(forceRefresh: Bool) {
        guard let novel else { return }
        if !forceRefresh && showTranslation {
            showTranslation = false
            cancelTranslations()
            return
        }
        showTranslation = true
        if !forceRefresh && translatedBlocks.count >= document.translatableParagraphs.count && !translatedBlocks.isEmpty {
            return
        }
        startStreamingTranslation(for: novel, forceRefresh: forceRefresh)
    }

    private func startStreamingTranslation(for novel: PixivNovel, forceRefresh: Bool) {
        cancelTranslations()
        isTranslating = true
        let targetId = novel.id
        let meta = makeTranslationMetadata(for: novel)
        let ctx = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)

        if !novel.title.isEmpty {
            titleHandle = TranslationService.shared.translate(text: novel.title, priority: .critical, context: ctx) { result in
                guard activeNovelId == targetId else { return }
                if case let .translated(text, _) = result { translatedTitle = text }
            }
        }

        for (chapId, chapTitle) in document.chapterTitlePairs {
            let h = TranslationService.shared.translate(text: chapTitle, priority: .high, context: ctx) { result in
                guard activeNovelId == targetId else { return }
                if case let .translated(text, _) = result { translatedChapters[chapId] = text }
            }
            chapterHandles.append(h)
        }

        translationHandle = TranslationService.shared.translateNovelBlocks(
            document.translatableParagraphs,
            metadata: meta,
            forceRefresh: forceRefresh,
            onBlockUpdate: { blockID, text, _ in
                guard activeNovelId == targetId else { return }
                translatedBlocks[blockID] = text
            },
            onAllFinished: {
                guard activeNovelId == targetId else { return }
                isTranslating = false
                Task {
                    let config = TranslationService.shared.settings.snapshot
                    let scopeKey = NovelMemoryStore.scopeKey(novelId: targetId, seriesId: novel.series.id, targetLanguage: config.targetLanguage)
                    storyBible = await NovelMemoryStore.shared.load(scopeKey: scopeKey, retentionDays: config.novelMemoryRetentionDays)
                }
            }
        )
    }

    private func cancelTranslations() {
        translationHandle?.cancel(); translationHandle = nil
        titleHandle?.cancel(); titleHandle = nil
        chapterHandles.forEach { $0.cancel() }; chapterHandles.removeAll()
        isTranslating = false
    }

    private func toggleNovelBookmark(forcePrivate: Bool?) {
        guard let current = novel, !isUpdatingBookmark else { return }
        isUpdatingBookmark = true
        Task { @MainActor in
            defer { isUpdatingBookmark = false }
            novel?.isBookmarked = await appState.toggleNovelBookmark(current, forcePrivate: forcePrivate)
        }
    }

    private func addLocalReadingMarker() {
        guard let block = document.blocks.first(where: { $0.id == currentBlockId }) ?? document.blocks.first else { return }
        do {
            let added = try appState.runtime.novelBookmarkStore.addBookmark(
                novelId: activeNovelId,
                blockId: block.id,
                relativeOffset: scrollProgressRatio,
                pageHint: block.pageHint,
                chapterTitle: currentChapterTitle,
                excerpt: block.excerptText
            )
            localBookmarks.insert(added, at: 0)
            appState.showToast(appState.l10n("local_bookmark_added", fallback: "已添加阅读书签"))
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteLocalBookmark(id: Int) {
        do {
            try appState.runtime.novelBookmarkStore.deleteBookmark(id: id)
            localBookmarks.removeAll { $0.id == id }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
