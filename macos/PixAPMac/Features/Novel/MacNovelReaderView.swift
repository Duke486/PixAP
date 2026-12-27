import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS 26 Desktop Novel Reader

/// Pure native macOS 26 Desktop Novel Reader featuring smooth desktop scrolling (NO page-curl
/// simulation), Single / Two-Column / Side-by-Side Bilingual layouts, collapsible left TOC
/// outline sidebar, default-collapsed right Info/Comments Inspector (`⌥⌘I`), 3 synchronized
/// themes (Paper / Sepia / Pure OLED Black `#000000`), non-streaming viewport-windowed
/// `NovelTranslationEngine` + Story Bible continuity, local bookmarks, and keyboard shortcuts.
// 用户决策：macOS 桌面端小说阅读支持单栏/双栏/双语对照三档布局，进入阅读默认收起右侧栏，
// 采用非流式视口窗口按需分段上下文翻译（绝不一路翻到底、不触发流式重绘卡顿）。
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
    @State private var showInspector = false
    @State private var showTypographyPopover = false
    @State private var isUpdatingBookmark = false

    // Scroll & Viewport Tracking State
    @State private var scrollProgressRatio: Double = 0
    @State private var currentBlockId: Int = 1
    @State private var visibleBlockIDs: Set<Int> = []
    @State private var pendingScrollTargetBlockId: Int?
    @State private var pageTurnCommand: (id: UUID, delta: Int)?
    @State private var translatedContentRevision: Int = 0
    @State private var lastPersistedProgressTime: Date = .distantPast
    @State private var hasRestoredInitialPosition = false
    @State private var initialHistoryClearEpoch: UInt64 = 0
    @State private var resumeGuard: (scope: AuthSessionManager.ActiveAccountScopeSnapshot, clearEpoch: UInt64, deletionVersion: UInt64)?
    @State private var continueGuard: (scope: AuthSessionManager.ActiveAccountScopeSnapshot, clearEpoch: UInt64, deletionVersion: UInt64)?

    // Non-Streaming Viewport-Windowed Batch Translation & Story Bible State
    @State private var showTranslation = false
    @State private var userManuallyDisabledTranslation = false
    @State private var isTranslating = false
    @State private var translatedTitle: String?
    @State private var translatedChapters: [Int: String] = [:]
    @State private var translatedBlocks: [Int: String] = [:]
    @State private var completedBlockIDs: Set<Int> = []
    @State private var failedBlockIDs: Set<Int> = []
    @State private var activeBatchBlockIDs: Set<Int> = []
    @State private var retranslatingBlockIDs: Set<Int> = []
    @State private var requestedChapterIDs: Set<Int> = []
    @State private var storyBible: NovelStoryBible?
    @State private var translationGeneration: Int = 0
    @State private var translationHandle: TranslationHandle?
    @State private var titleHandle: TranslationHandle?
    @State private var chapterHandles: [TranslationHandle] = []
    @State private var blockRetranslateHandles: [Int: TranslationHandle] = [:]
    @State private var scrollTranslateDebounceTask: Task<Void, Never>?
    @State private var scrollDebounceGeneration: UInt64 = 0

    // Fine-grained paragraph blocks are packed into numbered LLM batches (~680 chars / up to 10 paras per call)
    // inside `NovelTranslationEngine`, so a generous viewport window finishes in 1–2 batch requests.
    private static let lookBehindBlocks = 3
    private static let lookAheadBlocks = 8
    private static let maxBatchBlocks = 16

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

    private var layoutMode: MacNovelDesktopLayout {
        _ = appState.settingsRevision
        return MacNovelDesktopLayout.load(settings: settings)
    }

    private var typographyAnchorSignature: String {
        _ = appState.settingsRevision
        return "\(settings.novelReaderFontFamily)|\(Int(settings.novelFontSize * 10))|\(Int(settings.novelLineSpacing * 100))|\(Int(settings.novelParagraphSpacing))|\(settings.novelBoldText ? 1 : 0)|\(settings.novelFirstLineIndent ? 1 : 0)"
    }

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

    private var hasBookmarkAtCurrentBlock: Bool {
        localBookmarks.contains(where: { $0.blockId == currentBlockId })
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

                if showInspector, let novel {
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
        .animation(.spring(duration: 0.24, bounce: 0.04), value: showOutlineSidebar)
        .animation(.spring(duration: 0.24, bounce: 0.04), value: showInspector)
        .navigationTitle(resolvedTitle)
        .focusedSceneValue(\.macToggleInspector) { showInspector.toggle() }
        .background(keyboardShortcutsBridge)
        .onChange(of: novelId) { _, next in if activeNovelId != next { switchToEpisode(id: next) } }
        .onChange(of: layoutMode) { _, next in
            pendingScrollTargetBlockId = currentBlockId
            if next == .bilingual && !showTranslation && canTranslate {
                toggleTranslation(forceRefreshViewport: false)
            }
        }
        .onChange(of: typographyAnchorSignature) { _, _ in
            if layoutMode != .twoColumn && hasRestoredInitialPosition {
                pendingScrollTargetBlockId = currentBlockId
            }
        }
        .onReceive(translationSettings.objectWillChange) { _ in
            DispatchQueue.main.async {
                guard !failedBlockIDs.isEmpty else { return }
                failedBlockIDs.removeAll()
                if showTranslation && canTranslate {
                    translateVisibleWindowIfNeeded(forceRefresh: false)
                }
            }
        }
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(activeNovelId)") { await loadActiveNovel() }
        .onDisappear { persistCurrentProgress(force: true); cancelTranslations() }
    }

    // MARK: - Top Reader Control Bar

    private var readerControlBar: some View {
        let lang = settings.language
        let currentLayout = layoutMode

        return HStack(spacing: 10) {
            Button { showOutlineSidebar.toggle() } label: {
                Image(systemName: "list.bullet")
                    .foregroundStyle(showOutlineSidebar ? Color.accentColor : theme.primaryTextColor)
            }
            .buttonStyle(.glass)
            .help(appState.l10n("novel_toc", fallback: "目录与大纲"))

            VStack(alignment: .leading, spacing: 1) {
                Text(showTranslation ? (translatedTitle ?? resolvedTitle) : resolvedTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text("\(Int((scrollProgressRatio * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(theme.secondaryTextColor)
                    if isTranslating {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(appState.l10n("translating", fallback: "翻译中"))
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if showTranslation, let bible = storyBible, !bible.glossary.isEmpty {
                        Label("\(bible.glossary.count)", systemImage: "book.closed")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .help(appState.l10n("novel_story_bible_title", fallback: "已锁定术语记忆"))
                    }
                }
            }

            Spacer(minLength: 8)

            Menu {
                ForEach(MacNovelDesktopLayout.allCases) { option in
                    Button {
                        applyLayoutMode(option)
                    } label: {
                        HStack {
                            Label(option.title(language: lang), systemImage: option.symbolName)
                            if option == currentLayout {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(currentLayout.title(language: lang), systemImage: currentLayout.symbolName)
                    .font(.caption.weight(.medium))
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(.glass)
            .fixedSize()
            .help(appState.l10n("novel_desktop_default_layout", fallback: "切换单栏 / 双栏 / 双语对照"))

            if canTranslate {
                Button { toggleTranslation(forceRefreshViewport: false) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "translate")
                        Text(showTranslation ? appState.l10n("translation_on", fallback: "译文中") : appState.l10n("translate", fallback: "翻译"))
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(showTranslation ? Color.accentColor : theme.primaryTextColor)
                }
                .buttonStyle(.glass)
                .contextMenu {
                    Button { toggleTranslation(forceRefreshViewport: true) } label: {
                        Label(appState.l10n("retranslate_viewport", fallback: "重新翻译当前区域"), systemImage: "arrow.clockwise")
                    }
                }
            }

            Button { showTypographyPopover.toggle() } label: {
                Image(systemName: "textformat.size").foregroundStyle(theme.primaryTextColor)
            }
            .buttonStyle(.glass)
            .help(appState.l10n("novel_reader_typography_section", fallback: "排版与主题"))
            .popover(isPresented: $showTypographyPopover, arrowEdge: .bottom) {
                MacNovelTypographyPopover().environmentObject(appState)
            }

            if let novel {
                Button { toggleNovelBookmark(forcePrivate: nil) } label: {
                    Image(systemName: novel.isBookmarked ? "heart.fill" : "heart")
                        .foregroundStyle(novel.isBookmarked ? Color.pink : theme.primaryTextColor)
                }
                .buttonStyle(.glass)
                .disabled(isUpdatingBookmark)
                .help(appState.l10n("bookmark", fallback: "收藏"))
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

            Button(action: toggleLocalReadingMarker) {
                Image(systemName: hasBookmarkAtCurrentBlock ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(hasBookmarkAtCurrentBlock ? Color.accentColor : theme.primaryTextColor)
            }
            .buttonStyle(.glass)
            .help(hasBookmarkAtCurrentBlock
                ? appState.l10n("remove_local_bookmark", fallback: "移除阅读书签")
                : appState.l10n("add_local_bookmark", fallback: "添加阅读书签"))

            if !isStandaloneWindow {
                Button { appState.pendingNovelRequest = MacNovelWindowRequest(novelId: activeNovelId, title: resolvedTitle) } label: {
                    Image(systemName: "macwindow.badge.plus").foregroundStyle(theme.primaryTextColor)
                }
                .buttonStyle(.glass)
                .help(appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"))
            }

            Button { showInspector.toggle() } label: {
                Image(systemName: "sidebar.trailing")
                    .foregroundStyle(showInspector ? Color.accentColor : theme.primaryTextColor)
            }
            .buttonStyle(.glass)
            .help(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器") + " (⌥⌘I)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.chromeSurfaceColor)
    }

    private func applyLayoutMode(_ next: MacNovelDesktopLayout) {
        let anchor = currentBlockId
        MacNovelDesktopLayout.save(next, settings: settings)
        appState.settingsRevision &+= 1
        pendingScrollTargetBlockId = anchor
        if next == .bilingual && !showTranslation && canTranslate {
            toggleTranslation(forceRefreshViewport: false)
        }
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
        } else if layoutMode == .twoColumn {
            MacNovelPaginatedSpreadView(
                novelId: activeNovelId,
                theme: theme,
                settings: settings,
                novel: novel,
                webData: webData,
                document: document,
                resolvedTitle: resolvedTitle,
                showTranslation: showTranslation,
                canTranslate: canTranslate,
                translatedTitle: translatedTitle,
                translatedChapters: translatedChapters,
                translatedBlocks: translatedBlocks,
                translationRevision: translatedContentRevision,
                prevEpisode: resolvedPrevEpisode,
                nextEpisode: resolvedNextEpisode,
                pendingJumpBlockId: $pendingScrollTargetBlockId,
                pageTurnCommand: $pageTurnCommand,
                onVisibleWindowChanged: { visibleIDs, anchorId, ratio in
                    visibleBlockIDs = visibleIDs
                    currentBlockId = anchorId
                    scrollProgressRatio = ratio
                    persistCurrentProgress(force: false)
                    scheduleViewportTranslationAfterScrollSettle()
                },
                onSelectEpisode: { switchToEpisode(id: $0) },
                onRetranslateBlock: { blockId, text in
                    retranslateSingleBlock(id: blockId, plainText: text)
                }
            )
            .id(activeNovelId)
        } else {
            MacNovelReadingCanvasView(
                theme: theme,
                settings: settings,
                layoutMode: layoutMode,
                novel: novel,
                webData: webData,
                document: document,
                resolvedTitle: resolvedTitle,
                showTranslation: showTranslation,
                canTranslate: canTranslate,
                translatedTitle: translatedTitle,
                translatedChapters: translatedChapters,
                translatedBlocks: translatedBlocks,
                activeTranslatingBlockIDs: activeBatchBlockIDs.union(retranslatingBlockIDs),
                prevEpisode: resolvedPrevEpisode,
                nextEpisode: resolvedNextEpisode,
                pendingScrollTargetBlockId: $pendingScrollTargetBlockId,
                onBlockAppear: { blockId in
                    visibleBlockIDs.insert(blockId)
                    currentBlockId = visibleBlockIDs.min() ?? blockId
                    scheduleViewportTranslationAfterScrollSettle()
                },
                onBlockDisappear: { blockId in
                    visibleBlockIDs.remove(blockId)
                    if let firstVisible = visibleBlockIDs.min() {
                        currentBlockId = firstVisible
                    }
                },
                onScrollProgressChanged: { ratio in
                    scrollProgressRatio = ratio
                    persistCurrentProgress(force: false)
                    scheduleViewportTranslationAfterScrollSettle()
                },
                onSelectEpisode: { switchToEpisode(id: $0) },
                onRetranslateBlock: { blockId, text in
                    retranslateSingleBlock(id: blockId, plainText: text)
                }
            )
        }
    }

    // MARK: - Keyboard Shortcuts (`←/→/Space` paging in Two-Column, `⌥←/⌥→` episodes, `⌘+`/`⌘-`)

    private var keyboardShortcutsBridge: some View {
        Group {
            if layoutMode == .twoColumn {
                Button("") { pageTurnCommand = (UUID(), -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { pageTurnCommand = (UUID(), 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { pageTurnCommand = (UUID(), 1) }.keyboardShortcut(.space, modifiers: [])
                Button("") { pageTurnCommand = (UUID(), -1) }.keyboardShortcut(.pageUp, modifiers: [])
                Button("") { pageTurnCommand = (UUID(), 1) }.keyboardShortcut(.pageDown, modifiers: [])
            }

            Button("") {
                if let prev = resolvedPrevEpisode { switchToEpisode(id: prev.id) }
            }.keyboardShortcut(.leftArrow, modifiers: .option)

            Button("") {
                if let next = resolvedNextEpisode { switchToEpisode(id: next.id) }
            }.keyboardShortcut(.rightArrow, modifiers: .option)

            Button("") { adjustFontSize(by: 1) }.keyboardShortcut("+", modifiers: .command)
            Button("") { adjustFontSize(by: 1) }.keyboardShortcut("=", modifiers: .command)
            Button("") { adjustFontSize(by: -1) }.keyboardShortcut("-", modifiers: .command)
        }
        .labelsHidden().frame(width: 0, height: 0).opacity(0.001).allowsHitTesting(false)
    }

    private func adjustFontSize(by delta: Double) {
        let next = min(max(settings.novelFontSize + delta, 12), 32)
        guard abs(next - settings.novelFontSize) > 0.01 else { return }
        settings.novelFontSize = next
        appState.settingsRevision &+= 1
    }

    // MARK: - Loading, Persistence & Bookmarking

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
        document = MacNovelParsedDocument(blocks: [], chapters: [], totalPages: 1)
        hasRestoredInitialPosition = false
        currentBlockId = 1
        scrollProgressRatio = 0
        pendingScrollTargetBlockId = nil
        translatedTitle = nil
        translatedChapters = [:]
        translatedBlocks = [:]
        completedBlockIDs = []
        failedBlockIDs = []
        requestedChapterIDs = []
        visibleBlockIDs = []
        showTranslation = false
        translatedContentRevision &+= 1

        let runtime = appState.runtime
        let targetId = activeNovelId

        // Capture account scope, history clear epoch, and per-novel deletion versions BEFORE the first
        // network await so clearing/deleting history from the main window while this standalone reader
        // is still loading can never resurrect deleted history or continue-reading records.
        let capturedScope = runtime.auth.activeScopeSnapshot
        let capturedHistoryClearEpoch = runtime.novelHistoryStore.currentClearEpoch
        let capturedResumeGuard = (
            scope: capturedScope,
            clearEpoch: NovelSeriesResumeStore.shared.currentClearEpoch(for: capturedScope),
            deletionVersion: NovelSeriesResumeStore.shared.currentNovelDeletionVersion(novelId: targetId, for: capturedScope)
        )
        let capturedContinueGuard = (
            scope: capturedScope,
            clearEpoch: NovelContinueReadingStore.shared.currentClearEpoch(for: capturedScope),
            deletionVersion: NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: targetId, for: capturedScope)
        )

        do {
            async let detailTask = runtime.api.getNovelDetail(id: targetId)
            async let webTask = runtime.api.getNovelWebData(id: targetId)
            let (fetchedNovel, fetchedWeb) = try await (detailTask, webTask)
            guard !Task.isCancelled, activeNovelId == targetId else { return }

            let segments = NovelMarkupParser.parseSegments(from: fetchedWeb)
            let parsed = MacNovelBlockParser.buildDocument(from: segments)

            let liveScope = runtime.auth.activeScopeSnapshot
            resumeGuard = capturedResumeGuard
            continueGuard = capturedContinueGuard
            initialHistoryClearEpoch = capturedHistoryClearEpoch

            novel = fetchedNovel
            webData = fetchedWeb
            document = parsed
            localBookmarks = (try? runtime.novelBookmarkStore.bookmarks(forNovelId: targetId)) ?? []
            isLoading = false

            if liveScope.matchesActiveSession(capturedScope) {
                recordNovelOpened(
                    fetchedNovel,
                    scope: liveScope,
                    expectedHistoryClearEpoch: capturedHistoryClearEpoch,
                    runtime: runtime
                )
            }
            restoreSavedPosition(for: targetId, in: parsed, runtime: runtime)
            hasRestoredInitialPosition = true

            if let seriesId = fetchedNovel.series.id ?? fetchedWeb.seriesId, seriesId > 0 {
                Task { await loadSeriesEpisodesIfNeeded(seriesId: seriesId) }
            } else {
                seriesEpisodes = []
            }

            await hydrateCachedTranslationAndBible(novel: fetchedNovel, doc: parsed)
            guard !Task.isCancelled, activeNovelId == targetId else { return }
            if canTranslate && !userManuallyDisabledTranslation {
                showTranslation = true
                translateVisibleWindowIfNeeded(forceRefresh: false)
            }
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
        expectedHistoryClearEpoch: UInt64,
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
        let isSingleDeleteStillValid: Bool = {
            guard let guardInfo = continueGuard else { return true }
            return NovelContinueReadingStore.shared.currentClearEpoch(for: scope) == guardInfo.clearEpoch
                && NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: detail.id, for: scope) == guardInfo.deletionVersion
        }()
        if isSingleDeleteStillValid && runtime.novelHistoryStore.currentClearEpoch == expectedHistoryClearEpoch {
            Task.detached(priority: .utility) {
                _ = try? runtime.novelHistoryStore.insert(record, expectedClearEpoch: expectedHistoryClearEpoch)
            }
        }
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

        if let guardInfo = continueGuard {
            NovelContinueReadingStore.shared.upsert(
                novel: detail,
                liveScope: scope,
                expectedScope: guardInfo.scope,
                expectedClearEpoch: guardInfo.clearEpoch,
                expectedNovelDeletionVersion: guardInfo.deletionVersion,
                legacyHistoryProvider: { try runtime.novelHistoryStore.all() }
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
        let runtime = appState.runtime
        guard novel != nil,
              !document.blocks.isEmpty,
              hasRestoredInitialPosition,
              runtime.novelHistoryStore.currentClearEpoch == initialHistoryClearEpoch else { return }
        if let cg = continueGuard {
            let liveScope = runtime.auth.activeScopeSnapshot
            guard liveScope.matchesActiveSession(cg.scope),
                  NovelContinueReadingStore.shared.currentClearEpoch(for: liveScope) == cg.clearEpoch,
                  NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: activeNovelId, for: liveScope) == cg.deletionVersion else {
                return
            }
        }
        let now = Date()
        if !force && now.timeIntervalSince(lastPersistedProgressTime) < 1.2 { return }
        lastPersistedProgressTime = now
        let effectiveRatio = max(scrollProgressRatio, Double(currentBlockId) / Double(max(1, document.blocks.count)))
        MacNovelProgressHelper.saveProgress(
            novelId: activeNovelId,
            ratio: effectiveRatio,
            blockId: currentBlockId,
            runtime: runtime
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
            completedBlockIDs = Set(cached.translatedBlocks.keys)
            translatedContentRevision &+= 1
            if layoutMode == .bilingual && !cached.translatedBlocks.isEmpty {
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

    // MARK: - Non-Streaming Viewport-Windowed Translation

    private func toggleTranslation(forceRefreshViewport: Bool) {
        guard novel != nil else { return }
        if layoutMode != .twoColumn && hasRestoredInitialPosition {
            pendingScrollTargetBlockId = currentBlockId
        }
        if !forceRefreshViewport && showTranslation {
            showTranslation = false
            userManuallyDisabledTranslation = true
            cancelTranslations()
            return
        }
        userManuallyDisabledTranslation = false
        showTranslation = true
        if forceRefreshViewport {
            let windowIDs = Set(targetViewportProseWindow().map(\.id))
            completedBlockIDs.subtract(windowIDs)
            failedBlockIDs.subtract(windowIDs)
            for id in windowIDs {
                translatedBlocks.removeValue(forKey: id)
            }
        }
        translateVisibleWindowIfNeeded(forceRefresh: forceRefreshViewport)
    }

    private func scheduleViewportTranslationAfterScrollSettle() {
        guard showTranslation, canTranslate else { return }
        scrollTranslateDebounceTask?.cancel()
        scrollDebounceGeneration &+= 1
        let debounceGen = scrollDebounceGeneration
        scrollTranslateDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            if scrollDebounceGeneration == debounceGen {
                scrollTranslateDebounceTask = nil
            }
            guard showTranslation else { return }
            translateVisibleWindowIfNeeded(forceRefresh: false)
        }
    }

    /// Computes the full ordered viewport translation candidate list by expanding visible paragraph
    /// blocks (plus bounded look-ahead / look-behind) into their constituent paragraph segments.
    private func targetViewportProseWindow() -> [(id: Int, text: String)] {
        let paragraphBlocks: [(blockId: Int, segments: [MacNovelParagraphSegment])] = document.blocks.compactMap { block in
            if case let .paragraph(id, _, _, segments, _) = block, !segments.isEmpty {
                return (blockId: id, segments: segments)
            }
            return nil
        }
        guard !paragraphBlocks.isEmpty else { return [] }

        let visibleIndices: [Int] = paragraphBlocks.enumerated().compactMap { idx, entry in
            visibleBlockIDs.contains(entry.blockId) ? idx : nil
        }

        let minVisIdx: Int
        let maxVisIdx: Int
        if let first = visibleIndices.min(), let last = visibleIndices.max() {
            minVisIdx = first
            maxVisIdx = last
        } else if let anchor = paragraphBlocks.firstIndex(where: { $0.blockId >= currentBlockId }) {
            minVisIdx = anchor
            maxVisIdx = anchor
        } else if let lastPara = paragraphBlocks.last, currentBlockId > lastPara.blockId {
            let lastIdx = paragraphBlocks.count - 1
            minVisIdx = lastIdx
            maxVisIdx = lastIdx
        } else {
            minVisIdx = 0
            maxVisIdx = 0
        }

        var ordered: [(id: Int, text: String)] = []
        var seen = Set<Int>()
        func appendSegments(at idx: Int) {
            for seg in paragraphBlocks[idx].segments {
                let trimmed = seg.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && seen.insert(seg.id).inserted {
                    ordered.append((id: seg.id, text: trimmed))
                }
            }
        }
        // 1) All visible prose blocks first
        for idx in minVisIdx...min(paragraphBlocks.count - 1, maxVisIdx) {
            appendSegments(at: idx)
        }
        // 2) Bounded look-ahead
        let aheadEnd = min(paragraphBlocks.count - 1, maxVisIdx + Self.lookAheadBlocks)
        if maxVisIdx + 1 <= aheadEnd {
            for idx in (maxVisIdx + 1)...aheadEnd {
                appendSegments(at: idx)
            }
        }
        // 3) Bounded look-behind
        let behindStart = max(0, minVisIdx - Self.lookBehindBlocks)
        if behindStart < minVisIdx {
            for idx in behindStart..<minVisIdx {
                appendSegments(at: idx)
            }
        }
        return ordered
    }

    private func translateVisibleWindowIfNeeded(forceRefresh: Bool) {
        guard showTranslation, canTranslate, let novel else {
            isTranslating = false
            return
        }

        let targetId = novel.id
        let ctx = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)

        // 1) Title (once)
        if translatedTitle == nil && titleHandle == nil && !novel.title.isEmpty {
            titleHandle = TranslationService.shared.translate(text: novel.title, priority: .critical, context: ctx) { result in
                guard activeNovelId == targetId else { return }
                if case let .translated(text, _) = result {
                    translatedTitle = text
                    translatedContentRevision &+= 1
                }
            }
        }

        // 2) Only chapter headings near current viewport (never 50 off-screen chapters at once)
        for (idx, chapter) in document.chapters.enumerated() where !requestedChapterIDs.contains(chapter.blockId) {
            let nearViewport = visibleBlockIDs.isEmpty
                ? (idx < 3)
                : (visibleBlockIDs.contains(chapter.blockId) || abs(chapter.blockId - currentBlockId) <= 4)
            guard nearViewport else { continue }
            requestedChapterIDs.insert(chapter.blockId)
            let chapBlockId = chapter.blockId
            let h = TranslationService.shared.translate(text: chapter.title, priority: .high, context: ctx) { result in
                guard activeNovelId == targetId else { return }
                if case let .translated(text, _) = result {
                    translatedChapters[chapBlockId] = text
                    translatedContentRevision &+= 1
                }
            }
            chapterHandles.append(h)
        }

        // 3) Strictly bounded prose window (non-streaming: ONLY commits completed blocks when `isFinal == true`)
        let windowProse = targetViewportProseWindow()
        let allRemaining = windowProse.filter { entry in
            (forceRefresh || (!completedBlockIDs.contains(entry.id) && !failedBlockIDs.contains(entry.id)))
                && !retranslatingBlockIDs.contains(entry.id)
        }
        let remainingProse = Array(allRemaining.prefix(Self.maxBatchBlocks))

        guard !remainingProse.isEmpty else {
            if translationHandle == nil || activeBatchBlockIDs.isSubset(of: completedBlockIDs) {
                translationHandle = nil
                activeBatchBlockIDs.removeAll()
                isTranslating = false
            }
            return
        }

        let targetIDs = Set(remainingProse.map(\.id))
        // If an in-flight batch already covers part of the current viewport, let it finish instead of thrashing.
        if !forceRefresh && translationHandle != nil && isTranslating && !activeBatchBlockIDs.isDisjoint(with: targetIDs) {
            return
        }

        translationGeneration &+= 1
        let gen = translationGeneration
        translationHandle?.cancel()
        translationHandle = nil
        activeBatchBlockIDs = targetIDs
        isTranslating = true

        let meta = makeTranslationMetadata(for: novel)
        let originalByID = Dictionary(uniqueKeysWithValues: remainingProse.map { ($0.id, $0.text) })
        var completedInBatch = Set<Int>()
        var finishedSync = false

        let handle = TranslationService.shared.translateNovelBlocks(
            remainingProse,
            metadata: meta,
            forceRefresh: forceRefresh,
            onBlockUpdate: { blockID, text, isFinal in
                // 用户决策：彻底关闭小说流式渲染更新，仅在整段/整块完成 (`isFinal == true`) 时一次性提交，杜绝 UI 掉帧卡死。
                guard isFinal, activeNovelId == targetId, translationGeneration == gen else { return }
                let orig = originalByID[blockID] ?? ""
                let cleaned = OpenAICompatibleClient.sanitizeTranslatedOutput(text, original: orig)
                guard !cleaned.isEmpty else { return }
                translatedBlocks[blockID] = cleaned
                completedBlockIDs.insert(blockID)
                failedBlockIDs.remove(blockID)
                completedInBatch.insert(blockID)
            },
            onAllFinished: {
                finishedSync = true
                guard activeNovelId == targetId, translationGeneration == gen else { return }
                let unfinished = targetIDs.subtracting(completedInBatch)
                if !unfinished.isEmpty {
                    failedBlockIDs.formUnion(unfinished)
                }
                translationHandle = nil
                activeBatchBlockIDs.removeAll()
                isTranslating = false
                if !completedInBatch.isEmpty {
                    translatedContentRevision &+= 1
                }

                Task {
                    let config = TranslationService.shared.settings.snapshot
                    let scopeKey = NovelMemoryStore.scopeKey(novelId: targetId, seriesId: novel.series.id, targetLanguage: config.targetLanguage)
                    let loaded = await NovelMemoryStore.shared.load(scopeKey: scopeKey, retentionDays: config.novelMemoryRetentionDays)
                    guard activeNovelId == targetId else { return }
                    storyBible = loaded
                }

                // If the viewport shifted while this batch was in flight (and overlapped the active
                // batch so we deferred cancelling it), run one bounded follow-up pass for any
                // remaining untranslated blocks currently in the viewport window.
                guard !completedInBatch.isEmpty, showTranslation, scrollTranslateDebounceTask == nil else { return }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    guard !Task.isCancelled,
                          activeNovelId == targetId,
                          translationGeneration == gen,
                          showTranslation,
                          scrollTranslateDebounceTask == nil else { return }
                    translateVisibleWindowIfNeeded(forceRefresh: false)
                }
            }
        )
        if !finishedSync && translationGeneration == gen {
            translationHandle = handle
        }
    }

    private func retranslateSingleBlock(id blockId: Int, plainText: String) {
        guard canTranslate, let novel else { return }
        guard let block = document.blocks.first(where: { $0.id == blockId }),
              case let .paragraph(_, _, _, segments, _) = block,
              !segments.isEmpty else {
            return
        }
        let items: [(id: Int, text: String)] = segments.compactMap { seg in
            let t = seg.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : (id: seg.id, text: t)
        }
        guard !items.isEmpty else { return }

        showTranslation = true
        let segIDs = Set(items.map(\.id))
        let originalByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.text) })
        blockRetranslateHandles[blockId]?.cancel()
        blockRetranslateHandles.removeValue(forKey: blockId)
        retranslatingBlockIDs.formUnion(segIDs)
        completedBlockIDs.subtract(segIDs)
        failedBlockIDs.subtract(segIDs)

        let targetId = novel.id
        let meta = makeTranslationMetadata(for: novel)
        var finishedSync = false
        let handle = TranslationService.shared.translateNovelBlocks(
            items,
            metadata: meta,
            forceRefresh: true,
            onBlockUpdate: { updatedId, text, isFinal in
                guard isFinal, activeNovelId == targetId, segIDs.contains(updatedId) else { return }
                let orig = originalByID[updatedId] ?? ""
                let cleaned = OpenAICompatibleClient.sanitizeTranslatedOutput(text, original: orig)
                guard !cleaned.isEmpty else { return }
                translatedBlocks[updatedId] = cleaned
                completedBlockIDs.insert(updatedId)
                failedBlockIDs.remove(updatedId)
                translatedContentRevision &+= 1
            },
            onAllFinished: {
                finishedSync = true
                blockRetranslateHandles.removeValue(forKey: blockId)
                retranslatingBlockIDs.subtract(segIDs)
            }
        )
        if !finishedSync {
            blockRetranslateHandles[blockId] = handle
        }
    }

    private func cancelTranslations() {
        scrollDebounceGeneration &+= 1
        scrollTranslateDebounceTask?.cancel()
        scrollTranslateDebounceTask = nil
        translationGeneration &+= 1
        translationHandle?.cancel(); translationHandle = nil
        titleHandle?.cancel(); titleHandle = nil
        chapterHandles.forEach { $0.cancel() }; chapterHandles.removeAll()
        blockRetranslateHandles.values.forEach { $0.cancel() }; blockRetranslateHandles.removeAll()
        activeBatchBlockIDs.removeAll()
        retranslatingBlockIDs.removeAll()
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

    private func toggleLocalReadingMarker() {
        if let existing = localBookmarks.first(where: { $0.blockId == currentBlockId }) {
            deleteLocalBookmark(id: existing.id)
            appState.showToast(appState.l10n("local_bookmark_removed", fallback: "已移除阅读书签"))
            return
        }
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
