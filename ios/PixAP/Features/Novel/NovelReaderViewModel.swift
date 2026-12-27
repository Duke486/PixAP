import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Novel Reader ViewModel

@MainActor
final class NovelReaderViewModel: ObservableObject {
    @Published private(set) var novelId: Int
    @Published var novel: PixivNovel?
    @Published var webData: PixivNovelWebResponse?
    @Published var allBlocks: [NovelRenderBlock] = [] {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
    @Published var renderedPages: [NovelRenderedPage] = []
    @Published var chapters: [NovelChapterAnchor] = []
    @Published var viewportSize: CGSize = CGSize(width: 390, height: 844)
    @Published var safeAreaInsets: EdgeInsets = UIDevice.current.isPadOrMac
        ? EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)
        : EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    private(set) var lastPagedUsableHeight: CGFloat = 620
    var blocksByID: [Int: NovelRenderBlock] = [:]
    private var combinedScrollBlocksCache: [NovelRenderBlock]?
    private var pendingViewportSize: CGSize?
    private var pendingViewportInsets: EdgeInsets?
    private var viewportCoalesceTask: Task<Void, Never>?
    private var pageTurnSideEffectsTask: Task<Void, Never>?
    private var pendingImmediatePageTurnTranslation = false
    private var translationRepaginateTask: Task<Void, Never>?
    private var backgroundPaginationTask: Task<Void, Never>?
    private var paginationGeneration: UInt64 = 0
    private var inFlightPaginationSignature: PaginationSignature?
    private var inFlightPaginationPrefixCount: Int = 0
    private var pendingPixivPageJump: Int?
    private var pendingLegacyPageIndex: Int?
    private var translationContentRevision: Int = 0 {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
    /// Tracked separately from `translationContentRevision` so a deferred title translation
    /// arriving while reading Page > 0 never invalidates an in-flight prose pagination task.
    private var titleTranslationRevision: Int = 0
    private var lastPaginationSignature: PaginationSignature?
    private var failedProseTranslationIDs: Set<Int> = []

    // 用户决策：上下滚动模式下系列连载自动无缝追加下一话并插入醒目分话提示卡片，支持无缝上下滚。
    @Published var scrollAppendedEpisodes: [NovelScrollAppendedEpisode] = [] {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
    @Published var isAppendingNextScrollEpisode = false
    /// Non-nil ONLY when scrolled into an appended episode (`blockID >= 1_000_000`),
    /// so primary episode keeps displaying `translatedTitle` when translation is active.
    @Published var activeScrollNovelTitle: String?
    @Published var activeScrollEpisodeID: Int

    // 用户决策：系列连载末页无缝续读下一话并短暂提示，支持上翻回上一话末页。
    @Published var seamlessTipMessage: String?
    @Published var seamlessTipIcon: String = "book.pages"
    @Published var isSwitchingEpisode = false
    private var seamlessTipTask: Task<Void, Never>?
    private var episodeSwitchTask: Task<Void, Never>?
    private var appendScrollEpisodeTask: Task<Void, Never>?
    private var scrollAppendRetryTask: Task<Void, Never>?
    private var lastNotifiedScrollEpisodeOrdinal: Int = 0
    var failedScrollAppendIDs: Set<Int> = []
    private var scrollAppendRetryNotBefore: TimeInterval = 0
    @Published private(set) var lastFailedScrollAppendNovelId: Int?
    private var recordedScrollHistoryIDs: Set<Int> = []
    private var recordedScrollStatsIDs: Set<Int> = []
    private var lastRecordedSeriesEpisodeId: Int = 0
    /// Captures the account scope & history-clear epoch active when this reading session began so delayed
    /// callbacks from an older reader can never write into a switched account or resurrect cleared history.
    private(set) var sessionAccountScope: AuthSessionManager.ActiveAccountScopeSnapshot
    private var sessionHistoryClearEpoch: UInt64
    private var sessionNovelDeletionVersions: [Int: UInt64]
    private var sessionContinueClearEpoch: UInt64
    private var sessionContinueDeletionVersions: [Int: UInt64]
    private var loadGeneration: UInt64 = 0
    var isReaderVisible: Bool = true
    var inFlightConfirmedBookmarks: [Int: (isBookmarked: Bool, totalBookmarks: Int)] = [:]

    // 用户决策：进度拖动、目录或文内搜索跳转后提供「返回原位置」悬浮胶囊。
    @Published var jumpReturnOrigin: NovelJumpOrigin?
    private var jumpReturnDismissTask: Task<Void, Never>?
    private var jumpOriginManualTurnsCount: Int = 0

    // 用户决策：小说阅读器支持本地多书签持久化与快捷增删跳转。
    @Published var localBookmarks: [NovelLocalBookmark] = []
    var ephemeralBookmarksByNovel: [Int: [NovelLocalBookmark]] = [:]
    var nextEphemeralBookmarkID: Int = -1

    @Published var isLoading = true
    @Published var errorMessage: String?
    private var hasLoadedOnce = false
    private var didRunPostLoadSideEffects = false
    private var isLoadInFlight = false
    private var pixivExplicitPageCount = 1
    // 用户决策：小说系列连载读至后段自动后台轻量预载下一话，切换章节零等待。
    private var nextEpisodePreloadTask: Task<Void, Never>?
    private var preloadedNextNovelID: Int?

    // Reader Typography & Mode
    @Published var fontSize: Double
    @Published var lineSpacing: Double
    // 用户决策：小说阅读器支持两端对齐排版与段间距调节。
    @Published var paragraphSpacing: Double
    @Published var fontFamily: String
    @Published var readingMode: String { // "scroll" | "paged" | "paged_two_col"
        didSet {
            invalidateCombinedScrollBlocksCache()
            if isPagedMode {
                cancelScrollAppendTasks()
            }
        }
    }
    // 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），并精细调校动效质感与速率。
    @Published var pageTurnStyle: NovelPageTurnStyle
    @Published var readerTheme: NovelReaderTheme
    @Published var marginPreset: NovelMarginPreset
    @Published var isBoldText: Bool
    @Published var isJustifiedText: Bool
    @Published var firstLineIndent: Bool
    @Published var keepScreenAwake: Bool
    // 用户决策：沉浸阅读状态栏信息（时间、电量、章节名）支持自由开关。
    @Published var showImmersiveStatusBar: Bool
    // 用户决策：小说阅读器支持双语对照阅读模式（译文+原文逐段对照），统一使用阅读器字体族并适配单/双栏分页。
    @Published var isBilingualMode: Bool {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
    /// 移动端阅读器选项：双语对照时是否自动按句拆解超长自然段（非双语模式或关闭时严格保持作者原段）。
    @Published var bilingualAutoSplitLongParagraphs: Bool
    private var lastBuiltSplitLongParagraphs: Bool = false

    private var shouldSplitLongParagraphs: Bool {
        isBilingualMode && bilingualAutoSplitLongParagraphs
    }
    @Published var currentPageIndex: Int = 0
    @Published var paginationRevision: Int = 0
    /// Lightweight observable total-page box observed only by paged footer leaf views so
    /// single-column 3D page-curl hosts are never torn down/flashed when background translation changes total page count.
    // 用户决策：单栏仿真模式页脚总页数与百分比通过轻量 ObservableObject 原地刷新，禁止将易变的 totalPagesSnapshot 混入正文宿主哈希导致后台预译时整页闪烁。
    let totalPagesBox = NovelTotalPagesBox(totalPages: 1)
    @Published var keyboardTurnRequest = NovelCurlTurnRequest()
    /// `false` = Novel Detail surface (cover, tags, caption, TOC, Start Reading);
    /// `true` = Pure immersive reading surface (prose only, distraction-free theme & chrome).
    @Published var isReadingModeActive: Bool

    private var settingsObserver: NSObjectProtocol?
    private var isSyncingSettings = false

    // Automatic Local Reading Progress (`NovelViewerPersist.db`) + Pixiv Cloud Markers
    @Published var hasLocalProgress = false
    @Published var cloudMarkedPagesByNovelId: [Int: Int] = [:]
    var cloudMarkerMutationGeneration: UInt64 = 0
    var cloudMarkedPage: Int? {
        get { cloudMarkedPagesByNovelId[effectiveActiveNovelId] }
        set { cloudMarkedPagesByNovelId[effectiveActiveNovelId] = newValue }
    }
    @Published var isUpdatingCloudMarker = false
    @Published var targetScrollBlockID: Int?
    var lastVisibleBlockID: Int = 0
    private var visibleBlockIDs: Set<Int> = []
    private var scrollDebounceTask: Task<Void, Never>?
    private var progressSaveDebounceTask: Task<Void, Never>?
    var cloudMarkerTask: Task<Void, Never>?
    var didEnterReadingSession = false
    var initialPageOverride: Int?
    private var ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)?
    let allowAI: Bool

    var isEphemeralPreview: Bool { ephemeralSample != nil }
    var isCloudMarked: Bool { cloudMarkedPage != nil }

    // Lazy Series TOC (fetched only when the user opens the Directory sheet)
    @Published var seriesEpisodes: [PixivNovel] = []
    @Published var seriesEpisodeOrderById: [Int: Int] = [:]
    @Published var seriesNextURL: String?
    @Published var isLoadingSeriesTOC = false
    @Published var seriesTOCError: String?
    var rawSeriesEpisodes: [PixivNovel] = []
    var seriesRawCount = 0
    var didLoadSeriesTOC = false
    var seriesTOCGeneration: UInt64 = 0
    var consumedTOCCursors: Set<String> = []

    var resolvedSeriesId: Int? {
        if let sid = novel?.series.id, sid > 0 || DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) != nil {
            return sid
        }
        if let sid = webData?.seriesId, sid > 0 || DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) != nil {
            return sid
        }
        return nil
    }

    var resolvedSeriesTitle: String? {
        let raw = novel?.series.title ?? webData?.seriesTitle
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    func displayChapterTitle(for anchor: NovelChapterAnchor) -> String {
        if showTranslation,
           let matched = allBlocks.first(where: {
               if case let .chapter(_, title, pIdx) = $0 {
                   return title == anchor.title && pIdx == anchor.pageIndex
               }
               return false
           }),
           let translated = translatedChapters[matched.id], !translated.isEmpty {
            return translated
        }
        return anchor.title
    }

    func pageSnippet(for page: NovelRenderedPage) -> String {
        for slice in page.slices {
            switch slice {
            case let .chapter(_, sourceBlockID, title, translatedTitle, _):
                let text = (showTranslation ? (translatedChapters[sourceBlockID] ?? translatedTitle) : nil) ?? title
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            case let .proseSlice(_, _, text, _, _, _, _, _, _, _, _):
                let collapsed = text
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !collapsed.isEmpty {
                    return String(collapsed.prefix(48))
                }
            case let .bilingualProseSlice(_, _, pairs, _, _, _):
                let raw = pairs.first?.translated ?? pairs.first?.original ?? ""
                let collapsed = raw
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !collapsed.isEmpty {
                    return String(collapsed.prefix(48))
                }
            case let .pixivImage(_, _, illustId, _, _):
                return novelReaderL10nFormat("novel_snippet_illust_format", fallback: "[插画 #%d]", illustId)
            case .uploadedImage:
                return novelReaderL10n("novel_snippet_image", fallback: "[插图]")
            }
        }
        return ""
    }

    // 用户决策：翻页模式按话缓存已译快照 + 单批次合并重排 + 前缀页锁死拼接，杜绝译文返回与话数来回切换时排版反复跳动。
    private struct EpisodeTranslationSnapshot {
        let advancedMode: Bool
        let targetLanguage: Int
        let splitLongParagraphs: Bool
        let blockCount: Int
        let translatedTitle: String?
        let translatedSeriesTitle: String?
        let translatedCaption: String?
        let translatedTags: [String: String]
        let translatedChapters: [Int: String]
        let translatedBlocks: [Int: String]
        let completedProseBlockIDs: Set<Int>
    }

    private static var episodeTranslationCache: [Int: EpisodeTranslationSnapshot] = [:]
    private static var episodeTranslationCacheOrder: [Int] = []
    private static let maxCachedEpisodeTranslations = 24

    // AI Translation (supports Standard streaming & Advanced Story-Bible "小本子" mode)
    @Published var showTranslation = false {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
    @Published var isTranslating = false
    // 用户决策：小说正文段落支持长按快捷菜单（重新翻译此段、复制原文/译文/双语对照）。
    @Published var retranslatingBlockIDs: Set<Int> = []
    @Published var translatedTitle: String?
    @Published var translatedSeriesTitle: String?
    @Published var translatedCaption: String?
    @Published var translatedTags: [String: String] = [:]
    @Published var translatedChapters: [Int: String] = [:]
    @Published var translatedBlocks: [Int: String] = [:]
    // 用户决策：翻页模式的书名与章标题渲染严格锁定为分页快照值，杜绝译文先于重排到达时标题在原页面上突然撑高两行引起排版跳变。
    @Published private(set) var paginatedTranslatedTitle: String?
    private(set) var paginatedTranslatedChapters: [Int: String] = [:]
    private var warmedDiskTranslationCacheNovelID: Int?
    private var userManuallyDisabledTranslation = false
    private var requestedHeaderTranslation = false
    private var requestedChapterIDs: Set<Int> = []
    private var completedProseBlockIDs: Set<Int> = []
    private var activeProseBlockIDs: Set<Int> = []
    private var activeProseHandle: TranslationHandle?
    private var blockRetranslateHandles: [Int: TranslationHandle] = [:]
    private var proseTranslationGeneration: UInt64 = 0
    private var translationHandles: [TranslationHandle] = []
    private var lastTranslationAdvancedMode: Bool = false
    private var lastProseEmitTimeByBlock: [Int: CFAbsoluteTime] = [:]
    private var pendingDirtyBlockIDs: Set<Int> = []
    private var hasPendingHeaderDirty = false
    /// Dirty blocks/header dispatched to an in-flight async pagination task but not yet committed;
    /// inherited by any superseding repagination so finalized translations are never dropped.
    private var uncommittedDirtyBlockIDs: Set<Int> = []
    private var uncommittedHeaderDirty = false
    private var dirtyPrefixBlockIDs: Set<Int> = []
    private var hasDirtyPrefixPages = false
    private var needsTitleHeaderRepagination = false
    private var isPinnedToEpisodeEnd = false
    private var translationCacheObserver: NSObjectProtocol?
    private var novelBookmarkObserver: NSObjectProtocol?
    private var accountChangeObserver: NSObjectProtocol?

    private static let scrollSettleDebounceNs: UInt64 = 320_000_000
    private static let progressSaveDebounceNs: UInt64 = 550_000_000
    private static let proseStreamEmitIntervalSec: CFAbsoluteTime = 0.18
    // Fine-grained paragraph blocks are packed into numbered LLM batches (~680 chars / up to 10 paras)
    // inside `NovelTranslationEngine`, so a full iPhone/iPad viewport settles in 1–2 batch calls.
    private static let lookBehindProseBlocks = 3
    private static let lookAheadProseBlocks = 8
    private static let maxWindowProseBlocks = 18
    private static let pagedLookAheadWindowMaxBlocks = 20

    init(
        novelId: Int,
        preloadedNovel: PixivNovel?,
        startInReader: Bool = false,
        initialPage: Int? = nil,
        allowAI: Bool = false,
        ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)? = nil
    ) {
        self.novelId = novelId
        self.activeScrollEpisodeID = novelId
        self.allowAI = allowAI
        let initialScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        self.sessionAccountScope = initialScope
        self.sessionHistoryClearEpoch = NovelSeriesLastReadStore.currentClearEpoch(for: initialScope)
        self.sessionNovelDeletionVersions = [
            novelId: NovelSeriesLastReadStore.currentNovelDeletionVersion(novelId: novelId, for: initialScope)
        ]
        self.sessionContinueClearEpoch = NovelContinueReadingStore.shared.currentClearEpoch(for: initialScope)
        self.sessionContinueDeletionVersions = [
            novelId: NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: novelId, for: initialScope)
        ]
        self.novel = ephemeralSample?.novel ?? preloadedNovel
        self.isReadingModeActive = startInReader
        self.didEnterReadingSession = startInReader
        self.initialPageOverride = initialPage
        self.ephemeralSample = ephemeralSample
        let settings = PixAPRuntime.shared.settings
        self.fontSize = settings.novelFontSize
        self.lineSpacing = settings.novelLineSpacing
        self.paragraphSpacing = settings.novelParagraphSpacing
        let savedFamily = settings.novelReaderFontFamily
        if let choice = NovelFontChoice(rawValue: savedFamily) {
            self.fontFamily = choice.rawValue
            if choice != .system {
                let fontMgr = NovelFontManager.shared
                fontMgr.reactivatePersistedFontsIfNeeded()
                fontMgr.reactivateIfNeeded(choice)
            }
        } else {
            self.fontFamily = NovelFontChoice.system.rawValue
        }
        self.readingMode = settings.novelReadingMode
        self.pageTurnStyle = NovelPageTurnStyle(persistedRawValue: settings.novelPageTurnStyle)
        self.readerTheme = NovelReaderTheme(persistedRawValue: settings.novelReaderTheme)
        self.marginPreset = NovelMarginPreset(rawValue: settings.novelMarginPreset) ?? .standard
        self.isBoldText = settings.novelBoldText
        self.isJustifiedText = settings.novelJustifiedText
        self.firstLineIndent = settings.novelFirstLineIndent
        self.keepScreenAwake = settings.novelKeepScreenAwake
        self.showImmersiveStatusBar = settings.novelImmersiveStatusBar
        self.isBilingualMode = settings.novelBilingualMode
        self.bilingualAutoSplitLongParagraphs = settings.novelBilingualAutoSplitLongParagraphs
        self.lastBuiltSplitLongParagraphs = settings.novelBilingualMode && settings.novelBilingualAutoSplitLongParagraphs

        // 用户决策：偏好设置「小说阅读设置」与阅读器内样式设置完全双向同步。
        self.settingsObserver = NotificationCenter.default.addObserver(forName: .pixapSettingsDidChange, object: nil, queue: .main) { [weak self] note in
            let cats = AppSettingsStore.changeCategory(from: note)
            MainActor.assumeIsolated {
                if cats.contains(.novelReader) { self?.syncAppearanceFromSettings() }
                if cats.contains(.contentFilter) { self?.reapplySeriesTOCFilter() }
            }
        }

        self.translationCacheObserver = NotificationCenter.default.addObserver(forName: .pixapTranslationCacheDidClear, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NovelReaderViewModel.clearEpisodeTranslationCache() }
        }

        self.novelBookmarkObserver = NotificationCenter.default.addObserver(forName: .pixapNovelBookmarkDidChange, object: nil, queue: .main) { [weak self] note in
            guard let nid = note.userInfo?["novelId"] as? Int, let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            MainActor.assumeIsolated {
                guard let self, NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(self.sessionAccountScope) else { return }
                self.patchEpisodeBookmark(novelId: nid, bookmarked: bookmarked)
                if self.inFlightConfirmedBookmarks[nid] != nil {
                    let count = (self.novel?.id == nid
                        ? self.novel?.totalBookmarks
                        : self.scrollAppendedEpisodes.first(where: { $0.id == nid })?.novel.totalBookmarks) ?? 0
                    self.inFlightConfirmedBookmarks[nid] = (bookmarked, count)
                }
            }
        }

        self.accountChangeObserver = NotificationCenter.default.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      !NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(self.sessionAccountScope) else {
                    return
                }
                self.loadGeneration &+= 1
                self.isLoadInFlight = false
                self.cancelEpisodeTasks()
                self.cancelTranslations()
            }
        }

        if let sample = ephemeralSample {
            hydrateLoadedContent(detailNovel: sample.novel, web: sample.webData)
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        if let translationCacheObserver {
            NotificationCenter.default.removeObserver(translationCacheObserver)
        }
        if let novelBookmarkObserver {
            NotificationCenter.default.removeObserver(novelBookmarkObserver)
        }
        if let accountChangeObserver {
            NotificationCenter.default.removeObserver(accountChangeObserver)
        }
        seamlessTipTask?.cancel()
        episodeSwitchTask?.cancel()
        appendScrollEpisodeTask?.cancel()
        scrollAppendRetryTask?.cancel()
        jumpReturnDismissTask?.cancel()
        scrollDebounceTask?.cancel()
        progressSaveDebounceTask?.cancel()
        viewportCoalesceTask?.cancel()
        pageTurnSideEffectsTask?.cancel()
        cloudMarkerTask?.cancel()
        nextEpisodePreloadTask?.cancel()
        translationRepaginateTask?.cancel()
        backgroundPaginationTask?.cancel()
        activeProseHandle?.cancel()
        for h in blockRetranslateHandles.values {
            h.cancel()
        }
        for h in translationHandles {
            h.cancel()
        }
    }

    var canShowAITranslate: Bool {
        TranslationService.shared.isFeatureAvailable
    }

    var isPagedMode: Bool {
        readingMode == "paged" || readingMode == "paged_two_col"
    }

    func isTwoColumnSpreadActive(for size: CGSize) -> Bool {
        readingMode == "paged_two_col" && size.width >= 720 && size.width > size.height
    }

    var isTwoColumnSpreadActive: Bool {
        isTwoColumnSpreadActive(for: viewportSize)
    }

    var spreadPageStep: Int {
        isTwoColumnSpreadActive ? 2 : 1
    }

    var canGoToPreviousPage: Bool {
        isPagedMode && currentPageIndex > 0
    }

    var canGoToNextPage: Bool {
        isPagedMode && (currentPageIndex + spreadPageStep) < totalPages
    }

    var nextViewableEpisode: PixivNovelNavLink? {
        guard let next = webData?.seriesNavigation?.nextNovel, next.viewable, next.id != novelId else {
            return nil
        }
        return next
    }

    var prevViewableEpisode: PixivNovelNavLink? {
        guard let prev = webData?.seriesNavigation?.prevNovel, prev.viewable, prev.id != novelId else {
            return nil
        }
        return prev
    }

    var lastScrollSeriesNavigation: PixivNovelSeriesNavigation? {
        scrollAppendedEpisodes.last?.webData.seriesNavigation ?? webData?.seriesNavigation
    }

    private func invalidateCombinedScrollBlocksCache() {
        combinedScrollBlocksCache = nil
    }

    var allCombinedScrollBlocks: [NovelRenderBlock] {
        if let cached = combinedScrollBlocksCache {
            return cached
        }
        let built: [NovelRenderBlock]
        if scrollAppendedEpisodes.isEmpty {
            built = allBlocks
        } else {
            var combined = allBlocks
            let extraCount = scrollAppendedEpisodes.reduce(0) { $0 + $1.blocks.count }
            combined.reserveCapacity(allBlocks.count + extraCount)
            for ep in scrollAppendedEpisodes {
                combined.append(contentsOf: ep.blocks)
            }
            built = combined
        }
        combinedScrollBlocksCache = built
        return built
    }

    static func resolveChapterTitle(
        forPageIndex pageIndex: Int,
        pages: [NovelRenderedPage],
        allBlocks: [NovelRenderBlock],
        showTranslation: Bool,
        paginatedTranslatedTitle: String?,
        paginatedTranslatedChapters: [Int: String],
        fallbackNovelTitle: String?
    ) -> String? {
        let fallbackTitle = (showTranslation ? paginatedTranslatedTitle : nil) ?? fallbackNovelTitle
        guard pages.indices.contains(pageIndex),
              let lastBlockID = pages[pageIndex].sourceBlockIDs.last else {
            return fallbackTitle
        }
        var latestChapter: String?
        for block in allBlocks {
            if block.id > lastBlockID { break }
            if case let .chapter(id, title, _) = block {
                let display = (showTranslation ? paginatedTranslatedChapters[id] : nil) ?? title
                let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { latestChapter = trimmed }
            }
        }
        return latestChapter ?? fallbackTitle
    }

    func currentChapterTitle(forPageIndex pageIndex: Int) -> String? {
        Self.resolveChapterTitle(
            forPageIndex: pageIndex,
            pages: renderedPages,
            allBlocks: allBlocks,
            showTranslation: showTranslation,
            paginatedTranslatedTitle: paginatedTranslatedTitle,
            paginatedTranslatedChapters: paginatedTranslatedChapters,
            fallbackNovelTitle: novel?.title
        )
    }

    var currentScrollChapterTitle: String? {
        let combined = allCombinedScrollBlocks
        var latestChapter: String?
        for block in combined {
            if block.id > lastVisibleBlockID { break }
            if case let .chapter(id, title, _) = block {
                let display = (showTranslation ? translatedChapters[id] : nil) ?? title
                let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { latestChapter = trimmed }
            }
        }
        return latestChapter ?? activeScrollNovelTitle ?? ((showTranslation ? translatedTitle : nil) ?? novel?.title)
    }

    var currentLeftPage: NovelRenderedPage? {
        guard renderedPages.indices.contains(currentPageIndex) else { return renderedPages.first }
        return renderedPages[currentPageIndex]
    }

    var currentRightPage: NovelRenderedPage? {
        guard isTwoColumnSpreadActive else { return nil }
        let rightIdx = currentPageIndex + 1
        guard renderedPages.indices.contains(rightIdx) else { return nil }
        return renderedPages[rightIdx]
    }

    var displayedBlocks: [NovelRenderBlock] {
        if isPagedMode, !renderedPages.isEmpty {
            var seen = Set<Int>()
            var blocks: [NovelRenderBlock] = []
            for page in [currentLeftPage, currentRightPage].compactMap({ $0 }) {
                for blockID in page.sourceBlockIDs where seen.insert(blockID).inserted {
                    if let block = blocksByID[blockID] {
                        blocks.append(block)
                    }
                }
            }
            return blocks
        }
        return allCombinedScrollBlocks
    }

    var totalPages: Int {
        max(1, renderedPages.count)
    }

    var totalPixivPages: Int {
        max(1, pixivExplicitPageCount)
    }

    var readingProgressFraction: Double {
        if isPagedMode {
            guard totalPages > 1 else { return 1.0 }
            let lastVisibleIdx = min(totalPages - 1, currentPageIndex + (currentRightPage != nil ? 1 : 0))
            return Double(lastVisibleIdx) / Double(totalPages - 1)
        }
        let blocks = allCombinedScrollBlocks
        guard blocks.count > 1 else { return 0.0 }
        let idx = blocks.firstIndex(where: { $0.id >= lastVisibleBlockID }) ?? (blocks.count - 1)
        return Double(idx) / Double(blocks.count - 1)
    }

    private struct PaginationLayoutSignature: Equatable {
        let novelId: Int
        let blockCount: Int
        let widthPx: Int
        let heightPx: Int
        let safeTopPx: Int
        let safeBottomPx: Int
        let safeLeadingPx: Int
        let safeTrailingPx: Int
        let readingMode: String
        let fontSizeTenth: Int
        let lineSpacingHundredth: Int
        let paragraphSpacingTenth: Int
        let fontFamily: String
        let marginPreset: String
        let isBoldText: Bool
        let isJustifiedText: Bool
        let firstLineIndent: Bool
        let showTranslation: Bool
        let isBilingualMode: Bool
        let bilingualAutoSplitLongParagraphs: Bool
        let themeRaw: String
        let fontRevision: Int
    }

    private struct PaginationSignature: Equatable {
        let layout: PaginationLayoutSignature
        let proseContentRevision: Int
        let titleRevision: Int
    }

    struct PagedLayoutMetrics: Equatable, Sendable {
        let isTwoColumn: Bool
        let horizontalPadding: CGFloat
        let safeTopInset: CGFloat
        let safeBottomInset: CGFloat
        let safeLeadingInset: CGFloat
        let safeTrailingInset: CGFloat
        let headerBandHeight: CGFloat
        let topInset: CGFloat
        let bottomFooterHeight: CGFloat
        let bottomInset: CGFloat
        let columnVerticalPadding: CGFloat
        let sliceSpacing: CGFloat
        let usableWidth: CGFloat
        let usableHeight: CGFloat

        /// Exact vertical chrome for paged illustration/uploaded image cards:
        /// outer padding (10pt × 2) + VStack spacing (8pt) + caption/save footer (~20pt) + 4pt safety = 52pt.
        static let pagedImageCardChromeHeight: CGFloat = 52

        /// Reserved pagination height for an illustration card, clamped cleanly inside `usableHeight`.
        var imageCardReservedHeight: CGFloat {
            let cap: CGFloat = isTwoColumn ? 310 : 350
            let target = min(cap, max(160, floor(usableHeight * 0.60)))
            return min(usableHeight, target)
        }

        /// Maximum image height rendered inside a paged illustration card.
        /// Strictly subtracts `pagedImageCardChromeHeight` so compact/split-screen heights never overflow.
        var imageMaxRenderHeight: CGFloat {
            let imgCap: CGFloat = isTwoColumn ? 250 : 290
            let budget = max(72, floor(imageCardReservedHeight - Self.pagedImageCardChromeHeight))
            return min(imgCap, budget)
        }
    }

    // 用户决策：翻页模式书页（含仿真与覆盖）全屏边缘到边缘铺满，安全区、页眉与页脚收敛到每一张独立书页内部。
    func pagedLayoutMetrics(for size: CGSize) -> PagedLayoutMetrics {
        let safeW = (size.width.isFinite && size.width > 100) ? size.width : max(320, viewportSize.width)
        let safeH = (size.height.isFinite && size.height > 100) ? size.height : max(480, viewportSize.height)
        let safeSize = CGSize(width: safeW, height: safeH)
        let twoCol = isTwoColumnSpreadActive(for: safeSize)
        let isWide = UIDevice.current.isPadOrMac
        let hPad = marginPreset.horizontalPadding(isPadOrMac: isWide)

        let safeTop = max(safeAreaInsets.top.isFinite ? safeAreaInsets.top : 0, isWide ? 16 : 18)
        let safeBottom = max(safeAreaInsets.bottom.isFinite ? safeAreaInsets.bottom : 0, 10)
        let safeLeading = max(safeAreaInsets.leading.isFinite ? safeAreaInsets.leading : 0, 0)
        let safeTrailing = max(safeAreaInsets.trailing.isFinite ? safeAreaInsets.trailing : 0, 0)

        let headerBandHeight: CGFloat = twoCol ? 26 : 28
        let topInset: CGFloat = safeTop + headerBandHeight
        let bottomFooterHeight: CGFloat = 26
        let bottomInset: CGFloat = bottomFooterHeight + safeBottom
        let columnVerticalPadding: CGFloat = 6
        let sliceSpacing: CGFloat = max(4, CGFloat(paragraphSpacing))

        let innerW = max(140, safeW - safeLeading - safeTrailing)
        let usableWidth: CGFloat
        if twoCol {
            let spreadMaxW = min(innerW, 1280)
            usableWidth = max(120, floor((spreadMaxW - hPad * 2 - 49) / 2.0))
        } else {
            usableWidth = max(120, floor(min(innerW, 740) - hPad * 2))
        }
        let usableHeight = max(
            120,
            floor(safeH - topInset - bottomInset - columnVerticalPadding * 2)
        )
        return PagedLayoutMetrics(
            isTwoColumn: twoCol,
            horizontalPadding: hPad,
            safeTopInset: safeTop,
            safeBottomInset: safeBottom,
            safeLeadingInset: safeLeading,
            safeTrailingInset: safeTrailing,
            headerBandHeight: headerBandHeight,
            topInset: topInset,
            bottomFooterHeight: bottomFooterHeight,
            bottomInset: bottomInset,
            columnVerticalPadding: columnVerticalPadding,
            sliceSpacing: sliceSpacing,
            usableWidth: usableWidth,
            usableHeight: usableHeight
        )
    }

    func syncIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isReadingModeActive && keepScreenAwake
    }

    /// Coalesces viewport size and safe-area updates arriving from UIKit (`viewDidLayoutSubviews` /
    /// `viewSafeAreaInsetsDidChange`) and SwiftUI (`GeometryReader`) into a single CoreText relayout pass.
    func scheduleViewportUpdate(size newSize: CGSize, safeAreaInsets newInsets: EdgeInsets? = nil) {
        guard newSize.width.isFinite, newSize.height.isFinite, newSize.width > 100, newSize.height > 100 else { return }
        pendingViewportSize = newSize
        if let newInsets {
            pendingViewportInsets = EdgeInsets(
                top: newInsets.top.isFinite ? max(0, newInsets.top) : 0,
                leading: newInsets.leading.isFinite ? max(0, newInsets.leading) : 0,
                bottom: newInsets.bottom.isFinite ? max(0, newInsets.bottom) : 0,
                trailing: newInsets.trailing.isFinite ? max(0, newInsets.trailing) : 0
            )
        }
        let targetSize = pendingViewportSize ?? viewportSize
        let targetInsets = pendingViewportInsets ?? safeAreaInsets
        let sizeChanged = abs(targetSize.width - viewportSize.width) > 2 || abs(targetSize.height - viewportSize.height) > 2
        let insetsChanged = abs(targetInsets.top - safeAreaInsets.top) > 2
            || abs(targetInsets.bottom - safeAreaInsets.bottom) > 2
            || abs(targetInsets.leading - safeAreaInsets.leading) > 2
            || abs(targetInsets.trailing - safeAreaInsets.trailing) > 2
        let needsInitialLayout = isPagedMode && isReadingModeActive && renderedPages.isEmpty && !allBlocks.isEmpty
        guard sizeChanged || insetsChanged || needsInitialLayout else { return }

        let debounceNs: UInt64 = 32_000_000
        viewportCoalesceTask?.cancel()
        viewportCoalesceTask = Task { @MainActor [weak self] in
            if needsInitialLayout {
                await Task.yield()
            } else {
                try? await Task.sleep(nanoseconds: debounceNs)
            }
            guard !Task.isCancelled, let self else { return }
            self.viewportCoalesceTask = nil
            let finalSize = self.pendingViewportSize ?? self.viewportSize
            let finalInsets = self.pendingViewportInsets ?? self.safeAreaInsets
            self.pendingViewportSize = nil
            self.pendingViewportInsets = nil
            self.applyViewportUpdate(size: finalSize, safeAreaInsets: finalInsets)
        }
    }

    private func applyViewportUpdate(size newSize: CGSize, safeAreaInsets newInsets: EdgeInsets) {
        guard newSize.width.isFinite, newSize.height.isFinite, newSize.width > 100, newSize.height > 100 else { return }
        let cleanInsets = EdgeInsets(
            top: newInsets.top.isFinite ? max(0, newInsets.top) : 0,
            leading: newInsets.leading.isFinite ? max(0, newInsets.leading) : 0,
            bottom: newInsets.bottom.isFinite ? max(0, newInsets.bottom) : 0,
            trailing: newInsets.trailing.isFinite ? max(0, newInsets.trailing) : 0
        )
        let sizeChanged = abs(newSize.width - viewportSize.width) > 2 || abs(newSize.height - viewportSize.height) > 2
        let insetsChanged = abs(cleanInsets.top - safeAreaInsets.top) > 2
            || abs(cleanInsets.bottom - safeAreaInsets.bottom) > 2
            || abs(cleanInsets.leading - safeAreaInsets.leading) > 2
            || abs(cleanInsets.trailing - safeAreaInsets.trailing) > 2
        let hadEmptyPages = isPagedMode && isReadingModeActive && renderedPages.isEmpty && !allBlocks.isEmpty
        guard sizeChanged || insetsChanged || hadEmptyPages else { return }
        if sizeChanged {
            viewportSize = newSize
        }
        if insetsChanged {
            safeAreaInsets = cleanInsets
        }
        if isPagedMode && isReadingModeActive {
            rebuildRenderedPages(preservingPosition: true)
            if hadEmptyPages {
                syncPagedVisibleBlocks(scheduleTranslation: false)
            }
        }
    }

    /// Synchronizes visible block tracking cleanly in paged mode from the active spread
    /// without mutating `@Published` state inside nested `UIPageViewController` child `onAppear`/`onDisappear` callbacks.
    private static func clearEpisodeTranslationCache() {
        episodeTranslationCache.removeAll()
        episodeTranslationCacheOrder.removeAll()
    }

    // 用户决策：翻页模式按话缓存已译快照覆盖所有有效 novelId（含本地调试连载样例），来回切话瞬时还原零闪烁。
    func saveCurrentEpisodeTranslationSnapshot() {
        guard novelId != 0 else { return }
        let hasAny = translatedTitle != nil
            || !translatedChapters.isEmpty
            || !completedProseBlockIDs.isEmpty
        guard hasAny else { return }

        let settingsSnap = TranslationService.shared.settings.snapshot
        // Exclude synthetic `>= 1_000_000` IDs from scroll-appended episodes so Episode 1's snapshot stays pure.
        let primaryChapters = translatedChapters.filter { $0.key < 1_000_000 }
        let primaryCompleted = completedProseBlockIDs.filter { $0 < 1_000_000 }
        let completedBlocks = translatedBlocks.filter { $0.key < 1_000_000 && primaryCompleted.contains($0.key) }
        let entry = EpisodeTranslationSnapshot(
            advancedMode: settingsSnap.novelAdvancedTranslationEnabled,
            targetLanguage: settingsSnap.targetLanguage.rawValue,
            splitLongParagraphs: lastBuiltSplitLongParagraphs,
            blockCount: allBlocks.count,
            translatedTitle: translatedTitle,
            translatedSeriesTitle: translatedSeriesTitle,
            translatedCaption: translatedCaption,
            translatedTags: translatedTags,
            translatedChapters: primaryChapters,
            translatedBlocks: completedBlocks,
            completedProseBlockIDs: primaryCompleted
        )
        Self.episodeTranslationCache[novelId] = entry
        Self.episodeTranslationCacheOrder.removeAll { $0 == novelId }
        Self.episodeTranslationCacheOrder.append(novelId)
        while Self.episodeTranslationCacheOrder.count > Self.maxCachedEpisodeTranslations {
            let evicted = Self.episodeTranslationCacheOrder.removeFirst()
            Self.episodeTranslationCache.removeValue(forKey: evicted)
        }
    }

    private func restoreEpisodeTranslationSnapshotIfAvailable(for targetNovelId: Int) {
        let settingsSnap = TranslationService.shared.settings.snapshot
        if !userManuallyDisabledTranslation && TranslationService.shared.canTranslate {
            lastTranslationAdvancedMode = settingsSnap.novelAdvancedTranslationEnabled
            showTranslation = true
        }
        guard let cached = Self.episodeTranslationCache[targetNovelId],
              cached.advancedMode == settingsSnap.novelAdvancedTranslationEnabled,
              cached.targetLanguage == settingsSnap.targetLanguage.rawValue,
              cached.splitLongParagraphs == lastBuiltSplitLongParagraphs,
              (allBlocks.isEmpty || cached.blockCount == allBlocks.count) else {
            return
        }
        translatedTitle = cached.translatedTitle
        translatedSeriesTitle = cached.translatedSeriesTitle
        translatedCaption = cached.translatedCaption
        translatedTags = cached.translatedTags
        translatedChapters = cached.translatedChapters
        translatedBlocks = cached.translatedBlocks
        completedProseBlockIDs = cached.completedProseBlockIDs
        requestedChapterIDs = Set(cached.translatedChapters.keys)
        translationContentRevision &+= 1
        titleTranslationRevision &+= 1
    }

    /// Returns only finalized prose translations (positive whitelist via `completedProseBlockIDs`),
    /// preventing mid-stream partial outputs from leaking into paged snapshots.
    var completedTranslatedBlocks: [Int: String] {
        translatedBlocks.filter { completedProseBlockIDs.contains($0.key) }
    }

    /// Rebuilds previously deferred upstream pages once the reader flips back into or before a dirty prefix block.
    /// Keeps `dirtyPrefixBlockIDs` / `hasDirtyPrefixPages` intact until `commitRenderedPages` commits `prefixCount == 0`
    /// so cancelling an async rebuild never loses upstream translation updates.
    func reconcileDirtyPrefixPagesIfNeeded() {
        guard isPagedMode, showTranslation, hasDirtyPrefixPages else { return }
        guard let maxDirty = dirtyPrefixBlockIDs.max(),
              let currentFirst = currentLeftPage?.firstSourceBlockID else {
            return
        }
        let currentSpreadIDs = Set([currentLeftPage, currentRightPage].compactMap { $0 }.flatMap(\.sourceBlockIDs))
        let overlapsCurrent = !currentSpreadIDs.isDisjoint(with: dirtyPrefixBlockIDs)
        guard overlapsCurrent || currentFirst <= maxDirty else { return }
        let liveSig = makeCurrentPaginationSignature()
        if backgroundPaginationTask != nil,
           inFlightPaginationPrefixCount == 0,
           inFlightPaginationSignature == liveSig {
            return
        }
        let minDirty = dirtyPrefixBlockIDs.min()
        rebuildRenderedPages(
            preservingPosition: true,
            force: true,
            anchorCurrentSpread: false,
            minDirtyBlockID: minDirty
        )
    }

    func syncPagedVisibleBlocks(scheduleTranslation: Bool = true) {
        guard isPagedMode, isReadingModeActive, !isLoading else { return }
        if needsTitleHeaderRepagination, currentPageIndex == 0 {
            let liveSig = makeCurrentPaginationSignature()
            if !(backgroundPaginationTask != nil && inFlightPaginationPrefixCount == 0 && inFlightPaginationSignature == liveSig) {
                rebuildRenderedPages(preservingPosition: true, force: true)
            }
        } else if hasDirtyPrefixPages {
            reconcileDirtyPrefixPagesIfNeeded()
        }
        var ids = Set<Int>()
        for page in [currentLeftPage, currentRightPage].compactMap({ $0 }) {
            for bid in page.sourceBlockIDs {
                ids.insert(bid)
            }
        }
        visibleBlockIDs = ids
        if let firstBlockID = currentLeftPage?.firstSourceBlockID {
            lastVisibleBlockID = firstBlockID
        }
        if scheduleTranslation && showTranslation {
            scheduleViewportTranslation(immediate: false)
        }
    }

    /// Single coalesced channel for all paged-navigation side effects (visible-block/status sync,
    /// debounced SQLite progress persistence, next-episode prefetch, and viewport translation),
    /// eliminating duplicate writes and redundant translation cancels across page turns.
    func enqueuePageTurnSideEffects(immediateTranslation: Bool = true) {
        guard isPagedMode, isReadingModeActive, !isLoading else { return }
        syncPagedVisibleBlocks(scheduleTranslation: false)
        if immediateTranslation {
            pendingImmediatePageTurnTranslation = true
        }
        guard pageTurnSideEffectsTask == nil else { return }
        pageTurnSideEffectsTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            let runImmediate = self.pendingImmediatePageTurnTranslation
            self.pendingImmediatePageTurnTranslation = false
            self.pageTurnSideEffectsTask = nil
            guard self.isPagedMode, self.isReadingModeActive, !self.isLoading else { return }
            self.scheduleDebouncedProgressSave()
            self.prefetchNextEpisodeIfNeeded()
            if self.showTranslation {
                self.scheduleViewportTranslation(immediate: runImmediate)
            }
        }
    }

    private func nextSpreadPagesForLookahead() -> [NovelRenderedPage] {
        guard isPagedMode, !renderedPages.isEmpty else { return [] }
        let step = spreadPageStep
        let aligned = isTwoColumnSpreadActive ? (currentPageIndex - (currentPageIndex % 2)) : currentPageIndex
        let nextStart = aligned + step
        guard nextStart < renderedPages.count else { return [] }
        var result = [renderedPages[nextStart]]
        if isTwoColumnSpreadActive, nextStart + 1 < renderedPages.count {
            result.append(renderedPages[nextStart + 1])
        }
        // If the immediately next spread is already 100% translated, peek one additional spread ahead
        // (still capped by `pagedLookAheadWindowMaxBlocks`) so brisk consecutive page curls never catch up to untranslated text.
        let nextSpreadNeedsWork = result.contains { page in
            page.sourceBlockIDs.contains { bid in
                guard !completedProseBlockIDs.contains(bid),
                      !retranslatingBlockIDs.contains(bid),
                      !failedProseTranslationIDs.contains(bid),
                      case let .prose(_, _, plain) = blocksByID[bid] else {
                    return false
                }
                return !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        if !nextSpreadNeedsWork {
            let followingStart = nextStart + step
            if followingStart < renderedPages.count {
                result.append(renderedPages[followingStart])
                if isTwoColumnSpreadActive, followingStart + 1 < renderedPages.count {
                    result.append(renderedPages[followingStart + 1])
                }
            }
        }
        return result
    }

    nonisolated static func hasRichInlineSegments(_ segments: [NovelParsedSegment]) -> Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    private struct PrebuiltNovelContent: Sendable {
        let chapters: [NovelChapterAnchor]
        let blocks: [NovelRenderBlock]
        let pixivExplicitPageCount: Int
    }

    private nonisolated static func buildPrebuiltContent(
        from web: PixivNovelWebResponse,
        splitLongParagraphs: Bool = false
    ) -> PrebuiltNovelContent {
        let segments = NovelMarkupParser.parseSegments(from: web)
        let chapters = NovelMarkupParser.extractChapters(from: segments)
        let blocks = buildBlocks(from: segments, includePageDividers: true, splitLongParagraphs: splitLongParagraphs)
        let pageCount = max(1, NovelMarkupParser.splitPages(from: segments).count)
        return PrebuiltNovelContent(
            chapters: chapters,
            blocks: blocks,
            pixivExplicitPageCount: pageCount
        )
    }

    private struct PrecomputedInitialPagination: @unchecked Sendable {
        let pages: [NovelRenderedPage]
        let paginatedTranslatedTitle: String?
        let paginatedTranslatedChapters: [Int: String]
        let layoutKey: InitialPaginationLayoutKey
    }

    private struct InitialPaginationLayoutKey: Equatable, Sendable {
        let novelId: Int
        let widthPx: Int
        let heightPx: Int
        let safeTopPx: Int
        let safeBottomPx: Int
        let safeLeadingPx: Int
        let safeTrailingPx: Int
        let readingMode: String
        let fontSizeTenth: Int
        let lineSpacingHundredth: Int
        let paragraphSpacingTenth: Int
        let fontFamily: String
        let marginPreset: String
        let isBoldText: Bool
        let isJustifiedText: Bool
        let firstLineIndent: Bool
        let showTranslation: Bool
        let isBilingualMode: Bool
        let bilingualAutoSplitLongParagraphs: Bool
        let themeRaw: String
        let fontRevision: Int
    }


    private static let offMainPaginationBlockThreshold = 28

    private func makeCurrentPaginationSignature() -> PaginationSignature {
        PaginationSignature(
            layout: PaginationLayoutSignature(
                novelId: novelId,
                blockCount: allBlocks.count,
                widthPx: Int(viewportSize.width.rounded()),
                heightPx: Int(viewportSize.height.rounded()),
                safeTopPx: Int(safeAreaInsets.top.rounded()),
                safeBottomPx: Int(safeAreaInsets.bottom.rounded()),
                safeLeadingPx: Int(safeAreaInsets.leading.rounded()),
                safeTrailingPx: Int(safeAreaInsets.trailing.rounded()),
                readingMode: readingMode,
                fontSizeTenth: Int((fontSize * 10).rounded()),
                lineSpacingHundredth: Int((lineSpacing * 100).rounded()),
                paragraphSpacingTenth: Int((paragraphSpacing * 10).rounded()),
                fontFamily: fontFamily,
                marginPreset: marginPreset.rawValue,
                isBoldText: isBoldText,
                isJustifiedText: isJustifiedText,
                firstLineIndent: firstLineIndent,
                showTranslation: showTranslation,
                isBilingualMode: isBilingualMode,
                bilingualAutoSplitLongParagraphs: bilingualAutoSplitLongParagraphs,
                themeRaw: readerTheme.rawValue,
                fontRevision: NovelFontManager.shared.fontRevision
            ),
            proseContentRevision: translationContentRevision,
            titleRevision: titleTranslationRevision
        )
    }

    private func makeInitialPaginationLayoutKey(novelId: Int, showTranslation: Bool) -> InitialPaginationLayoutKey {
        InitialPaginationLayoutKey(
            novelId: novelId,
            widthPx: Int(viewportSize.width.rounded()),
            heightPx: Int(viewportSize.height.rounded()),
            safeTopPx: Int(safeAreaInsets.top.rounded()),
            safeBottomPx: Int(safeAreaInsets.bottom.rounded()),
            safeLeadingPx: Int(safeAreaInsets.leading.rounded()),
            safeTrailingPx: Int(safeAreaInsets.trailing.rounded()),
            readingMode: readingMode,
            fontSizeTenth: Int((fontSize * 10).rounded()),
            lineSpacingHundredth: Int((lineSpacing * 100).rounded()),
            paragraphSpacingTenth: Int((paragraphSpacing * 10).rounded()),
            fontFamily: fontFamily,
            marginPreset: marginPreset.rawValue,
            isBoldText: isBoldText,
            isJustifiedText: isJustifiedText,
            firstLineIndent: firstLineIndent,
            showTranslation: showTranslation,
            isBilingualMode: isBilingualMode,
            bilingualAutoSplitLongParagraphs: bilingualAutoSplitLongParagraphs,
            themeRaw: readerTheme.rawValue,
            fontRevision: NovelFontManager.shared.fontRevision
        )
    }

    func ensureRenderedPagesForTOC() {
        guard !allBlocks.isEmpty else { return }
        let sig = makeCurrentPaginationSignature()
        let needsRebuild = renderedPages.isEmpty
            || lastPaginationSignature != sig
            || !uncommittedDirtyBlockIDs.isEmpty
            || uncommittedHeaderDirty
        guard needsRebuild else { return }
        rebuildRenderedPages(
            preservingPosition: true,
            force: true,
            allowAsyncWhenEmpty: true,
            allowScrollModeReschedule: !isPagedMode
        )
    }

    /// Relocates `currentPageIndex` onto the spread containing `blockID` using existing `renderedPages`
    /// (e.g., when switching back from Scroll mode to Paged mode with an unchanged pagination signature).
    func syncCurrentPageToBlock(_ blockID: Int) {
        guard blockID > 0, !renderedPages.isEmpty else { return }
        let twoCol = isTwoColumnSpreadActive
        if let matchedIdx = renderedPages.firstIndex(where: { $0.slices.contains(where: { $0.sourceBlockID >= blockID }) }) {
            currentPageIndex = twoCol ? (matchedIdx - (matchedIdx % 2)) : matchedIdx
        } else {
            let lastIdx = renderedPages.count - 1
            currentPageIndex = twoCol ? (lastIdx - (lastIdx % 2)) : lastIdx
        }
    }

    private func cancelBackgroundPagination() {
        backgroundPaginationTask?.cancel()
        backgroundPaginationTask = nil
        inFlightPaginationSignature = nil
        inFlightPaginationPrefixCount = 0
        paginationGeneration &+= 1
    }

    // 用户决策：小说翻页模式必须按真实屏幕高度与字体排版精确分页（取消 Pixiv [newpage] 强制断页），段落按行精确跨页切分，单页铺满且无页内垂直滚动。
    // 用户决策：分页测量与绘制统一采用 CoreText（NovelCoreTextEngine），确保原文/译文/双语及窄视口均无截断省略号与半行裁剪。
    // 用户决策：后台译文返回时采用前缀页锁死拼接（anchorCurrentSpread），不重排当前视口之前的已分页内容，保持首行位置与双栏奇偶列稳定。
    func rebuildRenderedPages(
        preservingPosition: Bool,
        force: Bool = false,
        anchorCurrentSpread: Bool = false,
        minDirtyBlockID: Int? = nil,
        synchronous: Bool = false,
        allowAsyncWhenEmpty: Bool = false,
        preferredAnchorBlockID: Int? = nil,
        allowScrollModeReschedule: Bool = false
    ) {
        guard !allBlocks.isEmpty else {
            cancelBackgroundPagination()
            renderedPages = []
            currentPageIndex = 0
            lastPaginationSignature = nil
            paginatedTranslatedTitle = nil
            paginatedTranslatedChapters.removeAll()
            return
        }

        let sig = makeCurrentPaginationSignature()
        if !force {
            if lastPaginationSignature == sig, !renderedPages.isEmpty {
                // Cancel any superseded background job (e.g., 16 -> 18 -> 16) so stale results never commit.
                if backgroundPaginationTask != nil && inFlightPaginationSignature != sig {
                    cancelBackgroundPagination()
                }
                if let preferredAnchorBlockID, preferredAnchorBlockID > 0 {
                    syncCurrentPageToBlock(preferredAnchorBlockID)
                }
                return
            }
            if backgroundPaginationTask != nil, inFlightPaginationSignature == sig, preferredAnchorBlockID == nil {
                return
            }
        }

        let metrics = pagedLayoutMetrics(for: viewportSize)
        lastPagedUsableHeight = metrics.usableHeight

        let twoCol = metrics.isTwoColumn

        // Prefix-locked splice boundary for live translation arrivals:
        // keeps pages before the active spread (and the active spread itself when only lookahead pages changed)
        // completely frozen so text on screen never shifts or flips left/right spread parity.
        let alignedCurrentBeforeRebuild = twoCol ? (currentPageIndex - (currentPageIndex % 2)) : currentPageIndex
        let nextPaginatedTranslatedTitle = showTranslation ? translatedTitle : nil
        let nextPaginatedTranslatedChapters = showTranslation ? translatedChapters : [:]
        let titleHeaderChanged = nextPaginatedTranslatedTitle != paginatedTranslatedTitle
        var prefixCount = 0
        var startBlockArrayIdx = 0
        var initialPixivPage = 1

        // Only reuse frozen prefix pages when `renderedPages` matches the live geometry/typography
        // layout signature; any rotation, font, margin, column, or bilingual change forces a clean full rebuild.
        if anchorCurrentSpread,
           preservingPosition,
           isPagedMode,
           !isPinnedToEpisodeEnd,
           !renderedPages.isEmpty,
           lastPaginationSignature?.layout == sig.layout,
           !(titleHeaderChanged && alignedCurrentBeforeRebuild == 0) {
            let spreadStep = twoCol ? 2 : 1
            var candidatePrefix = min(max(0, alignedCurrentBeforeRebuild), renderedPages.count - 1)
            if let minDirty = minDirtyBlockID,
               let dirtyPageIdx = renderedPages.firstIndex(where: { $0.sourceBlockIDs.contains(minDirty) }) {
                let alignedDirty = twoCol ? (dirtyPageIdx - (dirtyPageIdx % 2)) : dirtyPageIdx
                if alignedDirty > candidatePrefix {
                    candidatePrefix = alignedDirty
                }
            }

            // Ensure a clean block boundary (never split one block across frozen prefix & rebuilt suffix).
            while candidatePrefix > 0 {
                guard let firstBlock = renderedPages[candidatePrefix].firstSourceBlockID else {
                    candidatePrefix = 0
                    break
                }
                if renderedPages[candidatePrefix - 1].sourceBlockIDs.contains(firstBlock) {
                    candidatePrefix = max(0, candidatePrefix - spreadStep)
                } else {
                    break
                }
            }

            if candidatePrefix > 0,
               let firstBlock = renderedPages[candidatePrefix].firstSourceBlockID,
               let idxInAll = allBlocks.firstIndex(where: { $0.id == firstBlock }) {
                prefixCount = candidatePrefix
                startBlockArrayIdx = idxInAll
                initialPixivPage = max(1, renderedPages[candidatePrefix - 1].maxPixivPageNumber)
            }
        }

        let remainingBlocks = allBlocks.count - startBlockArrayIdx
        let shouldRunAsync = !synchronous
            && remainingBlocks > Self.offMainPaginationBlockThreshold
            && (!renderedPages.isEmpty || allowAsyncWhenEmpty)

        cancelBackgroundPagination()
        let gen = paginationGeneration

        let job = PaginationJob(
            novelId: novelId,
            novelTitle: novel?.title,
            novelAuthorName: novel?.user.name,
            allBlocks: allBlocks,
            startBlockArrayIdx: startBlockArrayIdx,
            prefixPages: prefixCount > 0 ? Array(renderedPages[0..<prefixCount]) : [],
            initialPixivPage: initialPixivPage,
            metrics: metrics,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            fontFamily: fontFamily,
            isBoldText: isBoldText,
            isJustifiedText: isJustifiedText,
            firstLineIndent: firstLineIndent,
            showTranslation: showTranslation,
            isBilingualMode: isBilingualMode,
            readerTheme: readerTheme,
            paginatedTranslatedTitle: nextPaginatedTranslatedTitle,
            translatedChapters: nextPaginatedTranslatedChapters,
            completedProseBlockIDs: completedProseBlockIDs,
            translatedBlocks: showTranslation ? completedTranslatedBlocks : [:],
            checkCancellation: shouldRunAsync
        )

        // When Page 0 stays frozen (`prefixCount > 0`), preserve the previously baked `titleRevision`
        // so returning to Page 0 accurately detects a deferred title header update.
        let committedSignature = PaginationSignature(
            layout: sig.layout,
            proseContentRevision: sig.proseContentRevision,
            titleRevision: prefixCount > 0 ? (lastPaginationSignature?.titleRevision ?? sig.titleRevision) : sig.titleRevision
        )

        if shouldRunAsync {
            let expectedScope = sessionAccountScope
            inFlightPaginationSignature = committedSignature
            inFlightPaginationPrefixCount = prefixCount
            backgroundPaginationTask = Task { @MainActor [weak self] in
                let pages = await runCancellableDetached(priority: .userInitiated) {
                    Self.computeRenderedPages(job: job)
                }
                guard let self else { return }
                let isCurrentGen = (self.paginationGeneration == gen)
                if isCurrentGen {
                    self.backgroundPaginationTask = nil
                    self.inFlightPaginationSignature = nil
                    self.inFlightPaginationPrefixCount = 0
                }
                guard !Task.isCancelled,
                      isCurrentGen,
                      self.novelId == job.novelId,
                      (self.isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)),
                      !pages.isEmpty else {
                    return
                }
                let liveSig = self.makeCurrentPaginationSignature()
                let layoutMatches = (liveSig.layout == sig.layout)
                let proseMatches = (liveSig.proseContentRevision == sig.proseContentRevision)
                let titleMatches = (prefixCount > 0) || (liveSig.titleRevision == sig.titleRevision)
                guard layoutMatches && proseMatches && titleMatches else {
                    // Reschedule automatically if this current-gen task drifted without a newer task replacing it
                    // so neither layout changes, finalized translations, nor scroll-mode TOC requests can stall.
                    if (self.isPagedMode && (self.isReadingModeActive || !self.renderedPages.isEmpty)) || allowScrollModeReschedule {
                        self.rebuildRenderedPages(
                            preservingPosition: preservingPosition,
                            force: true,
                            anchorCurrentSpread: layoutMatches && anchorCurrentSpread,
                            allowAsyncWhenEmpty: allowAsyncWhenEmpty,
                            preferredAnchorBlockID: preferredAnchorBlockID,
                            allowScrollModeReschedule: allowScrollModeReschedule
                        )
                    }
                    return
                }
                self.commitRenderedPages(
                    pages,
                    signature: committedSignature,
                    twoCol: twoCol,
                    prefixCount: prefixCount,
                    preservingPosition: preservingPosition,
                    anchorCurrentSpread: anchorCurrentSpread,
                    alignedCurrentBeforeRebuild: alignedCurrentBeforeRebuild,
                    nextPaginatedTitle: prefixCount > 0 ? self.paginatedTranslatedTitle : nextPaginatedTranslatedTitle,
                    nextPaginatedChapters: nextPaginatedTranslatedChapters,
                    preferredAnchorBlockID: preferredAnchorBlockID, committedMetrics: metrics
                )
            }
            return
        }

        inFlightPaginationSignature = nil
        inFlightPaginationPrefixCount = 0
        let pages = Self.computeRenderedPages(job: job)
        commitRenderedPages(
            pages,
            signature: committedSignature,
            twoCol: twoCol,
            prefixCount: prefixCount,
            preservingPosition: preservingPosition,
            anchorCurrentSpread: anchorCurrentSpread,
            alignedCurrentBeforeRebuild: alignedCurrentBeforeRebuild,
            nextPaginatedTitle: prefixCount > 0 ? paginatedTranslatedTitle : nextPaginatedTranslatedTitle,
            nextPaginatedChapters: nextPaginatedTranslatedChapters,
            preferredAnchorBlockID: preferredAnchorBlockID, committedMetrics: metrics
        )
    }

    private func commitRenderedPages(
        _ pages: [NovelRenderedPage],
        signature: PaginationSignature,
        twoCol: Bool,
        prefixCount: Int,
        preservingPosition: Bool,
        anchorCurrentSpread: Bool,
        alignedCurrentBeforeRebuild: Int,
        nextPaginatedTitle: String?,
        nextPaginatedChapters: [Int: String],
        preferredAnchorBlockID: Int? = nil, committedMetrics: PagedLayoutMetrics? = nil
    ) {
        let anchorBlockID: Int?
        let anchorRelativeOffset: Double
        if preservingPosition {
            if let preferredAnchorBlockID, preferredAnchorBlockID > 0 {
                anchorBlockID = preferredAnchorBlockID
                anchorRelativeOffset = 0.0
            } else if isPagedMode, let firstSlice = currentLeftPage?.slices.first {
                anchorBlockID = firstSlice.sourceBlockID
                anchorRelativeOffset = firstSlice.relativeOffset
            } else if lastVisibleBlockID > 0 {
                anchorBlockID = lastVisibleBlockID
                anchorRelativeOffset = 0.0
            } else {
                anchorBlockID = nil
                anchorRelativeOffset = 0.0
            }
        } else {
            anchorBlockID = nil
            anchorRelativeOffset = 0.0
        }

        let liveAlignedCurrent = twoCol ? (currentPageIndex - (currentPageIndex % 2)) : currentPageIndex

        lastPaginationSignature = signature
        paginatedTranslatedTitle = nextPaginatedTitle
        paginatedTranslatedChapters = nextPaginatedChapters
        renderedPages = pages
        let nextTotalPages = max(1, pages.count)
        if totalPagesBox.totalPages != nextTotalPages {
            totalPagesBox.totalPages = nextTotalPages
        }
        if prefixCount == 0 {
            dirtyPrefixBlockIDs.removeAll()
            hasDirtyPrefixPages = false
            uncommittedDirtyBlockIDs.removeAll()
            uncommittedHeaderDirty = false
            if nextPaginatedTitle == (showTranslation ? translatedTitle : nil) {
                needsTitleHeaderRepagination = false
            }
        } else if prefixCount < pages.count, let firstRebuiltBlock = pages[prefixCount].firstSourceBlockID {
            let remainingUpstream = uncommittedDirtyBlockIDs.filter { $0 < firstRebuiltBlock }
            if !remainingUpstream.isEmpty {
                dirtyPrefixBlockIDs.formUnion(remainingUpstream)
            }
            uncommittedDirtyBlockIDs.removeAll()
            if uncommittedHeaderDirty {
                needsTitleHeaderRepagination = true
                uncommittedHeaderDirty = false
            }
            dirtyPrefixBlockIDs = dirtyPrefixBlockIDs.filter { $0 < firstRebuiltBlock }
            hasDirtyPrefixPages = !dirtyPrefixBlockIDs.isEmpty
        }

        if anchorCurrentSpread && isPinnedToEpisodeEnd && !pages.isEmpty {
            let lastIdx = pages.count - 1
            currentPageIndex = twoCol ? (lastIdx - (lastIdx % 2)) : lastIdx
            if let firstBlockID = currentLeftPage?.firstSourceBlockID {
                lastVisibleBlockID = firstBlockID
            }
        } else if anchorCurrentSpread && prefixCount > 0 && liveAlignedCurrent < prefixCount {
            let clamped = min(max(0, liveAlignedCurrent), pages.count - 1)
            currentPageIndex = twoCol ? (clamped - (clamped % 2)) : clamped
        } else if anchorCurrentSpread && prefixCount >= alignedCurrentBeforeRebuild && liveAlignedCurrent == alignedCurrentBeforeRebuild {
            let clamped = min(max(0, alignedCurrentBeforeRebuild), pages.count - 1)
            currentPageIndex = twoCol ? (clamped - (clamped % 2)) : clamped
        } else if let anchor = anchorBlockID {
            // Prefer exact block + closest slice offset <= anchorRelativeOffset so repaginating mid-block never jumps backward.
            var matchedIdx: Int?
            if anchorRelativeOffset > 0.01 {
                for (pIdx, page) in pages.enumerated() {
                    if let slice = page.slices.first(where: { $0.sourceBlockID == anchor }) {
                        if slice.relativeOffset <= anchorRelativeOffset + 0.03 {
                            matchedIdx = pIdx
                        } else if matchedIdx == nil {
                            matchedIdx = pIdx
                            break
                        }
                    }
                }
            }
            if matchedIdx == nil {
                matchedIdx = pages.firstIndex(where: { $0.slices.contains(where: { $0.sourceBlockID >= anchor }) })
            }
            if let matchedIdx {
                currentPageIndex = twoCol ? (matchedIdx - (matchedIdx % 2)) : matchedIdx
            } else {
                let clamped = min(max(0, currentPageIndex), pages.count - 1)
                currentPageIndex = twoCol ? (clamped - (clamped % 2)) : clamped
            }
        } else {
            let clamped = min(max(0, currentPageIndex), pages.count - 1)
            currentPageIndex = twoCol ? (clamped - (clamped % 2)) : clamped
        }
        paginationRevision &+= 1
    }

    private func scheduleTranslationRepagination(
        changedBlockID: Int? = nil,
        coalesceWhileStreaming: Bool = false
    ) {
        if let changedBlockID {
            scheduleTranslationRepagination(
                changedBlockIDs: [changedBlockID],
                includeHeader: false,
                coalesceWhileStreaming: coalesceWhileStreaming
            )
        } else {
            scheduleTranslationRepagination(
                changedBlockIDs: [],
                includeHeader: true,
                coalesceWhileStreaming: coalesceWhileStreaming
            )
        }
    }

    private func scheduleTranslationRepagination(
        changedBlockIDs: Set<Int>,
        includeHeader: Bool = false,
        coalesceWhileStreaming: Bool = false
    ) {
        guard isPagedMode, showTranslation else { return }
        if !changedBlockIDs.isEmpty {
            pendingDirtyBlockIDs.formUnion(changedBlockIDs)
        }
        if includeHeader {
            hasPendingHeaderDirty = true
        }
        // If a batch is actively streaming multiple blocks on this page, coalesce into a single calm settle
        // once `onAllFinished` runs (with a 1.35s safety ceiling so long batches still feel responsive).
        if coalesceWhileStreaming && activeProseHandle != nil {
            guard translationRepaginateTask == nil else { return }
            translationRepaginateTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_350_000_000)
                guard !Task.isCancelled, let self, self.isPagedMode, self.showTranslation else { return }
                self.translationRepaginateTask = nil
                self.applyCoalescedTranslationRepagination()
            }
            return
        }
        translationRepaginateTask?.cancel()
        translationRepaginateTask = Task { [weak self] in
            // 1-frame coalescing when a batch finishes (eliminates the old 110ms lag that caused curls to land on stale pages).
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard !Task.isCancelled, let self, self.isPagedMode, self.showTranslation else { return }
            self.translationRepaginateTask = nil
            self.applyCoalescedTranslationRepagination()
        }
    }

    // 用户决策：合并重排使用脏块集合 pendingDirtyBlockIDs 过滤 >= firstVisible 的最小脏块执行前缀锁死重排；
    // 对 < firstVisible 的上游脏块记录 hasDirtyPrefixPages 并在用户向回翻页时定向重建，杜绝批内夹杂旧块号导致丢弃当前屏刚译完段落。
    private func applyCoalescedTranslationRepagination() {
        // Inherit any dirty blocks/header from a previously launched (uncommitted) async pagination
        // so cancelling/superseding it can NEVER drop already-finalized translations.
        let dirtyIDs = pendingDirtyBlockIDs.union(uncommittedDirtyBlockIDs)
        let headerDirty = hasPendingHeaderDirty || uncommittedHeaderDirty
        pendingDirtyBlockIDs.removeAll()
        hasPendingHeaderDirty = false
        uncommittedDirtyBlockIDs = dirtyIDs
        uncommittedHeaderDirty = headerDirty

        if !isPinnedToEpisodeEnd, let firstVisible = currentLeftPage?.firstSourceBlockID {
            let upstreamDirty = dirtyIDs.filter { $0 < firstVisible }
            if !upstreamDirty.isEmpty {
                dirtyPrefixBlockIDs.formUnion(upstreamDirty)
                hasDirtyPrefixPages = true
                uncommittedDirtyBlockIDs.subtract(upstreamDirty)
            }
            if headerDirty && currentPageIndex == 0 {
                rebuildRenderedPages(
                    preservingPosition: true,
                    anchorCurrentSpread: true,
                    minDirtyBlockID: nil
                )
                return
            }
            let forwardDirty = dirtyIDs.filter { $0 >= firstVisible }
            if let minForwardDirty = forwardDirty.min() {
                if headerDirty {
                    needsTitleHeaderRepagination = true
                    uncommittedHeaderDirty = false
                }
                rebuildRenderedPages(
                    preservingPosition: true,
                    anchorCurrentSpread: true,
                    minDirtyBlockID: minForwardDirty
                )
            } else if headerDirty {
                needsTitleHeaderRepagination = true
                uncommittedHeaderDirty = false
            }
            return
        }

        rebuildRenderedPages(
            preservingPosition: true,
            anchorCurrentSpread: true,
            minDirtyBlockID: headerDirty ? nil : dirtyIDs.min()
        )
    }

    private static func extractTranslationCacheInputs(
        from blocks: [NovelRenderBlock]
    ) -> (chapters: [(id: Int, title: String)], prose: [(id: Int, text: String)]) {
        var chapters: [(id: Int, title: String)] = []
        var prose: [(id: Int, text: String)] = []
        for block in blocks {
            switch block {
            case let .chapter(id, title, _):
                chapters.append((id: id, title: title))
            case let .prose(id, _, plainText):
                prose.append((id: id, text: plainText))
            default:
                break
            }
        }
        return (chapters, prose)
    }

    private static func makeTranslationMetadata(
        for detailNovel: PixivNovel,
        web: PixivNovelWebResponse
    ) -> NovelTranslationMetadata {
        NovelTranslationMetadata(
            novelId: detailNovel.id,
            seriesId: detailNovel.series.id ?? web.seriesId,
            seriesTitle: detailNovel.series.title ?? web.seriesTitle,
            title: detailNovel.title,
            caption: detailNovel.caption,
            tags: detailNovel.tags.map(\.name),
            isR18: detailNovel.isR18
        )
    }

    @discardableResult
    private func applyCachedTranslationHydration(
        _ hydration: TranslationService.CachedNovelTranslationHydration?
    ) -> Bool {
        guard let hydration, hydration.hasAny else { return false }
        let settingsSnap = TranslationService.shared.settings.snapshot
        guard hydration.advancedMode == settingsSnap.novelAdvancedTranslationEnabled,
              hydration.targetLanguage == settingsSnap.targetLanguage.rawValue else {
            return false
        }
        var changed = false
        if translatedTitle == nil, let t = hydration.translatedTitle {
            translatedTitle = t
            changed = true
        }
        if translatedSeriesTitle == nil, let st = hydration.translatedSeriesTitle {
            translatedSeriesTitle = st
            changed = true
        }
        for (id, ch) in hydration.translatedChapters where translatedChapters[id] == nil {
            translatedChapters[id] = ch
            requestedChapterIDs.insert(id)
            changed = true
        }
        for (id, text) in hydration.translatedBlocks where !completedProseBlockIDs.contains(id) {
            translatedBlocks[id] = text
            completedProseBlockIDs.insert(id)
            failedProseTranslationIDs.remove(id)
            changed = true
        }
        if changed {
            translationContentRevision &+= 1
            titleTranslationRevision &+= 1
        }
        return changed
    }

    /// Pre-reads L1 + L2 SQLite translation cache for an entire episode before first pagination
    /// so opening or switching episodes never flashes untranslated source text or triggers backward-turn reflows.
    private func preloadDiskTranslationHydration(
        for detailNovel: PixivNovel,
        web: PixivNovelWebResponse,
        prebuiltBlocks: [NovelRenderBlock]? = nil
    ) async -> TranslationService.CachedNovelTranslationHydration? {
        guard !userManuallyDisabledTranslation, TranslationService.shared.canTranslate else {
            return nil
        }
        let blocks: [NovelRenderBlock]
        if let prebuiltBlocks {
            blocks = prebuiltBlocks
        } else {
            let segments = NovelMarkupParser.parseSegments(from: web)
            blocks = Self.buildBlocks(from: segments, includePageDividers: true, splitLongParagraphs: shouldSplitLongParagraphs)
        }
        let inputs = Self.extractTranslationCacheInputs(from: blocks)
        let metadata = Self.makeTranslationMetadata(for: detailNovel, web: web)
        return await TranslationService.shared.lookupCachedNovelTranslations(
            title: detailNovel.title,
            seriesTitle: detailNovel.series.title ?? web.seriesTitle,
            chapters: inputs.chapters,
            proseBlocks: inputs.prose,
            metadata: metadata
        )
    }

    private func hydrateDiskTranslationCacheIfNeeded(
        for detailNovel: PixivNovel,
        web: PixivNovelWebResponse
    ) async {
        guard !userManuallyDisabledTranslation,
              TranslationService.shared.canTranslate,
              warmedDiskTranslationCacheNovelID != detailNovel.id else {
            return
        }
        warmedDiskTranslationCacheNovelID = detailNovel.id

        let needsMore = translatedTitle == nil
            || allBlocks.contains { block in
                switch block {
                case let .chapter(id, _, _):
                    return translatedChapters[id] == nil
                case let .prose(id, _, plain):
                    return !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !completedProseBlockIDs.contains(id)
                default:
                    return false
                }
            }
        guard needsMore else { return }

        let targetId = detailNovel.id
        let expectedScope = sessionAccountScope
        let expectedLoadGen = loadGeneration
        let hydrated = await preloadDiskTranslationHydration(
            for: detailNovel,
            web: web,
            prebuiltBlocks: allBlocks
        )
        guard !Task.isCancelled,
              self.novelId == targetId,
              self.loadGeneration == expectedLoadGen,
              (self.isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
            return
        }
        if applyCachedTranslationHydration(hydrated) {
            saveCurrentEpisodeTranslationSnapshot()
            if isPagedMode && isReadingModeActive {
                rebuildRenderedPages(preservingPosition: true, force: true)
            }
        }
    }

    private func precomputeInitialPaginationIfNeeded(
        for detailNovel: PixivNovel,
        prebuilt: PrebuiltNovelContent,
        preloadedHydration: TranslationService.CachedNovelTranslationHydration?
    ) async -> PrecomputedInitialPagination? {
        // Intentionally skip awaiting pagination while on the Novel Detail landing surface so
        // opening a novel's synopsis/tags is never delayed; a non-blocking background warm-up runs
        // right after `hydrateLoadedContent` reveals the Detail view.
        guard isPagedMode,
              isReadingModeActive,
              prebuilt.blocks.count > Self.offMainPaginationBlockThreshold else {
            return nil
        }

        let settingsSnap = TranslationService.shared.settings.snapshot
        let effectiveShowTranslation = (!userManuallyDisabledTranslation && TranslationService.shared.canTranslate)
            ? true
            : showTranslation

        var mergedTitle: String? = nil
        var mergedChapters: [Int: String] = [:]
        var mergedBlocks: [Int: String] = [:]
        var mergedCompleted: Set<Int> = []

        if effectiveShowTranslation {
            if let cached = Self.episodeTranslationCache[detailNovel.id],
               cached.advancedMode == settingsSnap.novelAdvancedTranslationEnabled,
               cached.targetLanguage == settingsSnap.targetLanguage.rawValue,
               cached.splitLongParagraphs == shouldSplitLongParagraphs,
               cached.blockCount == prebuilt.blocks.count {
                mergedTitle = cached.translatedTitle
                mergedChapters = cached.translatedChapters
                mergedBlocks = cached.translatedBlocks
                mergedCompleted = cached.completedProseBlockIDs
            }
            if let hydration = preloadedHydration,
               hydration.hasAny,
               hydration.advancedMode == settingsSnap.novelAdvancedTranslationEnabled,
               hydration.targetLanguage == settingsSnap.targetLanguage.rawValue {
                if mergedTitle == nil, let t = hydration.translatedTitle {
                    mergedTitle = t
                }
                for (id, ch) in hydration.translatedChapters where mergedChapters[id] == nil {
                    mergedChapters[id] = ch
                }
                for (id, text) in hydration.translatedBlocks where !mergedCompleted.contains(id) {
                    mergedBlocks[id] = text
                    mergedCompleted.insert(id)
                }
            }
        }

        let metrics = pagedLayoutMetrics(for: viewportSize)
        let layoutKey = makeInitialPaginationLayoutKey(
            novelId: detailNovel.id,
            showTranslation: effectiveShowTranslation
        )
        let nextPaginatedTitle = effectiveShowTranslation ? mergedTitle : nil
        let nextPaginatedChapters = effectiveShowTranslation ? mergedChapters : [:]

        let job = PaginationJob(
            novelId: detailNovel.id,
            novelTitle: detailNovel.title,
            novelAuthorName: detailNovel.user.name,
            allBlocks: prebuilt.blocks,
            startBlockArrayIdx: 0,
            prefixPages: [],
            initialPixivPage: 1,
            metrics: metrics,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            fontFamily: fontFamily,
            isBoldText: isBoldText,
            isJustifiedText: isJustifiedText,
            firstLineIndent: firstLineIndent,
            showTranslation: effectiveShowTranslation,
            isBilingualMode: isBilingualMode,
            readerTheme: readerTheme,
            paginatedTranslatedTitle: nextPaginatedTitle,
            translatedChapters: nextPaginatedChapters,
            completedProseBlockIDs: mergedCompleted,
            translatedBlocks: effectiveShowTranslation ? mergedBlocks : [:],
            checkCancellation: true
        )

        let pages = await runCancellableDetached(priority: .userInitiated) {
            Self.computeRenderedPages(job: job)
        }
        guard !Task.isCancelled, !pages.isEmpty else { return nil }
        return PrecomputedInitialPagination(
            pages: pages,
            paginatedTranslatedTitle: nextPaginatedTitle,
            paginatedTranslatedChapters: nextPaginatedChapters,
            layoutKey: layoutKey
        )
    }

    func load(force: Bool = false) async {
        if let sample = ephemeralSample {
            if force || !hasLoadedOnce {
                if force {
                    let freshScope = NovelSeriesLastReadStore.currentScopeSnapshot()
                    sessionAccountScope = freshScope
                    sessionHistoryClearEpoch = NovelSeriesLastReadStore.currentClearEpoch(for: freshScope)
                    sessionNovelDeletionVersions = [
                        novelId: NovelSeriesLastReadStore.currentNovelDeletionVersion(novelId: novelId, for: freshScope)
                    ]
                    sessionContinueClearEpoch = NovelContinueReadingStore.shared.currentClearEpoch(for: freshScope)
                    sessionContinueDeletionVersions = [
                        novelId: NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: novelId, for: freshScope)
                    ]
                    failedScrollAppendIDs.removeAll()
                    warmedDiskTranslationCacheNovelID = nil
                }
                errorMessage = nil
                cancelTranslations()
                let sampleWeb = sample.webData
                let splitLong = shouldSplitLongParagraphs
                let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                    Self.buildPrebuiltContent(from: sampleWeb, splitLongParagraphs: splitLong)
                }
                guard !Task.isCancelled else { return }
                let hydrated = await preloadDiskTranslationHydration(
                    for: sample.novel,
                    web: sampleWeb,
                    prebuiltBlocks: prebuilt.blocks
                )
                guard !Task.isCancelled else { return }
                let precomputed = await precomputeInitialPaginationIfNeeded(
                    for: sample.novel,
                    prebuilt: prebuilt,
                    preloadedHydration: hydrated
                )
                guard !Task.isCancelled else { return }
                hydrateLoadedContent(
                    detailNovel: sample.novel,
                    web: sampleWeb,
                    preloadedHydration: hydrated,
                    didAttemptPreloadedHydration: true,
                    prebuiltContent: prebuilt,
                    precomputedPagination: precomputed
                )
                warmedDiskTranslationCacheNovelID = sample.novel.id
            } else {
                await hydrateDiskTranslationCacheIfNeeded(for: sample.novel, web: sample.webData)
            }
            if !didRunPostLoadSideEffects {
                runPostLoadSideEffects(detailNovel: sample.novel, web: sample.webData)
            }
            return
        }
        // Check already-loaded / in-flight early exits BEFORE mutating session protection fields so SwiftUI `.task`
        // re-entry on reappear can never refresh `sessionHistoryClearEpoch` / deletion versions for an old session.
        if !force && hasLoadedOnce {
            if let detailNovel = novel, let web = webData {
                await hydrateDiskTranslationCacheIfNeeded(for: detailNovel, web: web)
                if !didRunPostLoadSideEffects {
                    runPostLoadSideEffects(detailNovel: detailNovel, web: web)
                }
            }
            return
        }
        if !force && isLoadInFlight {
            return
        }
        if force {
            let freshScope = NovelSeriesLastReadStore.currentScopeSnapshot()
            if !freshScope.matchesActiveSession(sessionAccountScope) {
                // Never reuse an old account's `PixivNovel` bookmark/viewer state across an account switch.
                self.novel = nil
                self.webData = nil
                self.cloudMarkedPagesByNovelId.removeAll()
                self.cloudMarkerMutationGeneration &+= 1
                self.inFlightConfirmedBookmarks.removeAll()
            }
            sessionAccountScope = freshScope
            sessionHistoryClearEpoch = NovelSeriesLastReadStore.currentClearEpoch(for: freshScope)
            sessionNovelDeletionVersions = [
                novelId: NovelSeriesLastReadStore.currentNovelDeletionVersion(novelId: novelId, for: freshScope)
            ]
            sessionContinueClearEpoch = NovelContinueReadingStore.shared.currentClearEpoch(for: freshScope)
            sessionContinueDeletionVersions = [
                novelId: NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: novelId, for: freshScope)
            ]
            failedScrollAppendIDs.removeAll()
            cancelScrollAppendTasks()
            warmedDiskTranslationCacheNovelID = nil
        }

        loadGeneration &+= 1
        let expectedLoadGen = loadGeneration
        let expectedScope = sessionAccountScope
        guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
            return
        }

        isLoadInFlight = true
        defer {
            if self.loadGeneration == expectedLoadGen {
                isLoadInFlight = false
            }
        }

        // Fast-path: hydrate off-main with 0ms loading spinner if preloaded in memory (still enforcing NovelContentFilter).
        if !force, let cached = NovelPreloadCache.shared.take(novelId: novelId) {
            guard NovelContentFilter.shouldDisplay(cached.novel, allowAI: allowAI) else {
                self.novel = nil
                self.webData = nil
                self.isReadingModeActive = false
                self.errorMessage = novelReaderL10n("novel_content_filtered", fallback: "该章节已被当前内容过滤规则隐藏")
                self.isLoading = false
                return
            }
            errorMessage = nil
            cancelTranslations()
            let cachedWeb = cached.webData
            let splitLong = shouldSplitLongParagraphs
            let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                Self.buildPrebuiltContent(from: cachedWeb, splitLongParagraphs: splitLong)
            }
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            let hydrated = await preloadDiskTranslationHydration(
                for: cached.novel,
                web: cachedWeb,
                prebuiltBlocks: prebuilt.blocks
            )
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            let precomputed = await precomputeInitialPaginationIfNeeded(
                for: cached.novel,
                prebuilt: prebuilt,
                preloadedHydration: hydrated
            )
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            hydrateLoadedContent(
                detailNovel: cached.novel,
                web: cachedWeb,
                preloadedHydration: hydrated,
                didAttemptPreloadedHydration: true,
                prebuiltContent: prebuilt,
                precomputedPagination: precomputed
            )
            warmedDiskTranslationCacheNovelID = cached.novel.id
            runPostLoadSideEffects(detailNovel: cached.novel, web: cachedWeb)
            return
        }

        isLoading = true
        errorMessage = nil
        didRunPostLoadSideEffects = false
        cancelTranslations()
        do {
            async let webTask = PixAPRuntime.shared.api.getNovelWebData(id: novelId)
            let detailNovel: PixivNovel
            if let existing = novel {
                detailNovel = existing
            } else {
                detailNovel = try await PixAPRuntime.shared.api.getNovelDetail(id: novelId)
            }
            let web = try await webTask
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            if detailNovel.isBookmarked { NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(novelId: detailNovel.id, tags: detailNovel.tags, isBookmarked: true, expectedScope: expectedScope) }
            guard NovelContentFilter.shouldDisplay(detailNovel, allowAI: allowAI) else {
                self.novel = nil
                self.webData = nil
                self.isReadingModeActive = false
                self.errorMessage = novelReaderL10n("novel_content_filtered", fallback: "该章节已被当前内容过滤规则隐藏")
                self.isLoading = false
                return
            }
            let splitLong = shouldSplitLongParagraphs
            let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                Self.buildPrebuiltContent(from: web, splitLongParagraphs: splitLong)
            }
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            let hydrated = await preloadDiskTranslationHydration(
                for: detailNovel,
                web: web,
                prebuiltBlocks: prebuilt.blocks
            )
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            let precomputed = await precomputeInitialPaginationIfNeeded(
                for: detailNovel,
                prebuilt: prebuilt,
                preloadedHydration: hydrated
            )
            guard !Task.isCancelled,
                  self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            hydrateLoadedContent(
                detailNovel: detailNovel,
                web: web,
                preloadedHydration: hydrated,
                didAttemptPreloadedHydration: true,
                prebuiltContent: prebuilt,
                precomputedPagination: precomputed
            )
            warmedDiskTranslationCacheNovelID = detailNovel.id
            runPostLoadSideEffects(detailNovel: detailNovel, web: web)
        } catch is CancellationError {
            return
        } catch {
            guard self.loadGeneration == expectedLoadGen,
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                return
            }
            if self.allBlocks.isEmpty {
                self.isReadingModeActive = false
            }
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func hydrateLoadedContent(
        detailNovel: PixivNovel,
        web: PixivNovelWebResponse,
        landingAtEnd: Bool = false,
        preferredBlockID: Int? = nil,
        preloadedHydration: TranslationService.CachedNovelTranslationHydration? = nil,
        didAttemptPreloadedHydration: Bool = false,
        prebuiltContent: PrebuiltNovelContent? = nil,
        precomputedPagination: PrecomputedInitialPagination? = nil,
        remappedScrollTranslations: (chapters: [Int: String], blocks: [Int: String])? = nil
    ) {
        self.backgroundPaginationTask?.cancel()
        self.backgroundPaginationTask = nil
        self.paginationGeneration &+= 1
        self.inFlightPaginationSignature = nil
        self.inFlightPaginationPrefixCount = 0
        self.pendingPixivPageJump = nil
        self.pendingLegacyPageIndex = nil

        self.novel = detailNovel
        self.webData = web
        self.hasLoadedOnce = true
        self.hasLocalProgress = false
        self.scrollAppendedEpisodes = []
        self.failedScrollAppendIDs.removeAll()
        self.recordedScrollHistoryIDs = [detailNovel.id]
        self.recordedScrollStatsIDs = [detailNovel.id]
        self.lastRecordedSeriesEpisodeId = 0
        if self.sessionNovelDeletionVersions[detailNovel.id] == nil {
            self.sessionNovelDeletionVersions[detailNovel.id] = NovelSeriesLastReadStore.currentNovelDeletionVersion(
                novelId: detailNovel.id,
                for: self.sessionAccountScope
            )
        }
        if self.sessionContinueDeletionVersions[detailNovel.id] == nil {
            self.sessionContinueDeletionVersions[detailNovel.id] = NovelContinueReadingStore.shared.currentNovelDeletionVersion(
                novelId: detailNovel.id,
                for: self.sessionAccountScope
            )
        }
        self.activeScrollNovelTitle = nil
        self.activeScrollEpisodeID = detailNovel.id
        self.lastNotifiedScrollEpisodeOrdinal = 0
        self.visibleBlockIDs.removeAll()
        self.pendingDirtyBlockIDs.removeAll()
        self.hasPendingHeaderDirty = false
        self.uncommittedDirtyBlockIDs.removeAll()
        self.uncommittedHeaderDirty = false
        self.dirtyPrefixBlockIDs.removeAll()
        self.hasDirtyPrefixPages = false
        self.needsTitleHeaderRepagination = false
        self.isPinnedToEpisodeEnd = landingAtEnd
        self.restoreEpisodeTranslationSnapshotIfAvailable(for: detailNovel.id)
        if let remapped = remappedScrollTranslations {
            for (chID, tr) in remapped.chapters where !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.translatedChapters[chID] = tr
                self.requestedChapterIDs.insert(chID)
            }
            for (bID, tr) in remapped.blocks where !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.translatedBlocks[bID] = tr
                self.completedProseBlockIDs.insert(bID)
            }
            if !remapped.chapters.isEmpty || !remapped.blocks.isEmpty {
                self.translationContentRevision &+= 1
                self.saveCurrentEpisodeTranslationSnapshot()
            }
        }

        let builtBlocks: [NovelRenderBlock]
        if let prebuiltContent {
            self.chapters = prebuiltContent.chapters
            builtBlocks = prebuiltContent.blocks
            self.pixivExplicitPageCount = prebuiltContent.pixivExplicitPageCount
        } else {
            let content = Self.buildPrebuiltContent(from: web, splitLongParagraphs: shouldSplitLongParagraphs)
            self.chapters = content.chapters
            builtBlocks = content.blocks
            self.pixivExplicitPageCount = content.pixivExplicitPageCount
        }
        self.lastBuiltSplitLongParagraphs = shouldSplitLongParagraphs
        self.allBlocks = builtBlocks
        self.blocksByID = Dictionary(uniqueKeysWithValues: builtBlocks.map { ($0.id, $0) })

        if self.showTranslation && TranslationService.shared.canTranslate {
            var hydratedAny = self.applyCachedTranslationHydration(preloadedHydration)
            // Skip redundant synchronous L1 re-scan when `preloadDiskTranslationHydration` already ran off-main (checks L1 + L2).
            if !didAttemptPreloadedHydration {
                let inputs = Self.extractTranslationCacheInputs(from: builtBlocks)
                let metadata = Self.makeTranslationMetadata(for: detailNovel, web: web)
                let syncL1 = TranslationService.shared.lookupCachedNovelTranslationsSync(
                    title: detailNovel.title,
                    seriesTitle: detailNovel.series.title ?? web.seriesTitle,
                    chapters: inputs.chapters,
                    proseBlocks: inputs.prose,
                    metadata: metadata
                )
                if self.applyCachedTranslationHydration(syncL1) {
                    hydratedAny = true
                }
            }
            if hydratedAny {
                self.saveCurrentEpisodeTranslationSnapshot()
            }
        }

        self.currentPageIndex = 0
        self.lastVisibleBlockID = builtBlocks.first?.id ?? 0
        self.lastPaginationSignature = nil

        if isPagedMode && isReadingModeActive {
            let expectedLayoutKey = makeInitialPaginationLayoutKey(
                novelId: detailNovel.id,
                showTranslation: showTranslation
            )
            if let precomputed = precomputedPagination,
               precomputed.layoutKey == expectedLayoutKey,
               !precomputed.pages.isEmpty {
                let metrics = pagedLayoutMetrics(for: viewportSize)
                lastPagedUsableHeight = metrics.usableHeight
                lastPaginationSignature = makeCurrentPaginationSignature()
                paginatedTranslatedTitle = precomputed.paginatedTranslatedTitle
                paginatedTranslatedChapters = precomputed.paginatedTranslatedChapters
                renderedPages = precomputed.pages
                let nextTotalPages = max(1, precomputed.pages.count)
                if totalPagesBox.totalPages != nextTotalPages {
                    totalPagesBox.totalPages = nextTotalPages
                }
                paginationRevision &+= 1
            } else {
                self.rebuildRenderedPages(preservingPosition: false, force: true, synchronous: true)
            }
        } else {
            // Defer CoreText pagination in Scroll mode and on the Novel Detail landing surface.
            self.renderedPages = []
            if self.totalPagesBox.totalPages != 1 {
                self.totalPagesBox.totalPages = 1
            }
            self.paginatedTranslatedTitle = nil
            self.paginatedTranslatedChapters.removeAll()
        }

        if let targetBlockID = preferredBlockID,
           builtBlocks.contains(where: { $0.id == targetBlockID }) {
            self.initialPageOverride = nil
            self.lastVisibleBlockID = targetBlockID
            self.targetScrollBlockID = targetBlockID
            if isPagedMode, let idx = bestRenderedPageIndex(forBlockID: targetBlockID, relativeOffset: 0) {
                self.currentPageIndex = isTwoColumnSpreadActive ? (idx - (idx % 2)) : idx
            }
        } else if landingAtEnd {
            self.initialPageOverride = nil
            if isPagedMode && !renderedPages.isEmpty {
                let lastIdx = renderedPages.count - 1
                self.currentPageIndex = isTwoColumnSpreadActive ? (lastIdx - (lastIdx % 2)) : lastIdx
                if let firstBlockID = currentLeftPage?.firstSourceBlockID {
                    self.lastVisibleBlockID = firstBlockID
                }
            } else if let lastBlock = builtBlocks.last {
                self.lastVisibleBlockID = lastBlock.id
                self.targetScrollBlockID = lastBlock.id
            }
        } else if let overridePage = initialPageOverride, overridePage > 0 {
            self.initialPageOverride = nil
            self.hasLocalProgress = true
            self.cloudMarkedPage = overridePage
            self.jumpToPixivPageNumber(overridePage)
        } else if !isEphemeralPreview, let rawOffset = Self.resolvedSavedOffset(forNovelId: novelId) {
            let savedVal = rawOffset.isFinite ? Int(rawOffset.rounded()) : 0
            if savedVal > 0 {
                self.hasLocalProgress = true
            }
            if savedVal > 0 {
                if allBlocks.contains(where: { $0.id == savedVal }) {
                    self.lastVisibleBlockID = savedVal
                    self.targetScrollBlockID = savedVal
                    if isPagedMode, let idx = bestRenderedPageIndex(forBlockID: savedVal, relativeOffset: 0) {
                        self.currentPageIndex = isTwoColumnSpreadActive ? (idx - (idx % 2)) : idx
                    }
                } else if isPagedMode {
                    if renderedPages.isEmpty {
                        self.pendingLegacyPageIndex = savedVal
                    } else {
                        let clamped = min(max(0, savedVal), max(0, renderedPages.count - 1))
                        self.currentPageIndex = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
                    }
                } else if !allBlocks.isEmpty {
                    let approxIndex = min(allBlocks.count - 1, max(0, savedVal / 420))
                    self.targetScrollBlockID = allBlocks[approxIndex].id
                }
            }
        }
        self.reloadLocalBookmarks()
        self.isLoading = false
        if isPagedMode && isReadingModeActive {
            self.syncPagedVisibleBlocks()
        } else if isPagedMode && !isReadingModeActive
            && renderedPages.isEmpty
            && allBlocks.count > Self.offMainPaginationBlockThreshold
            && viewportSize.width > 100 && viewportSize.height > 100 {
            // Non-blocking background pagination warm-up after Detail view is already visible,
            // so tapping "Start Reading" enters long novels instantaneously with zero Detail delay.
            self.rebuildRenderedPages(preservingPosition: true, force: false, allowAsyncWhenEmpty: true)
        }
    }

    private func runPostLoadSideEffects(detailNovel: PixivNovel, web: PixivNovelWebResponse) {
        guard !didRunPostLoadSideEffects else { return }
        didRunPostLoadSideEffects = true

        if !isEphemeralPreview {
            // Share the same account-scope, clear-epoch, and per-novel deletion guard across both SQLite browsing
            // history and series-resume updates so delayed callbacks never resurrect deleted/cleared records.
            let expectedDelVer = capturedNovelDeletionVersion(for: detailNovel.id)
            if NovelSeriesLastReadStore.isSessionValid(
                expectedScope: sessionAccountScope,
                expectedClearEpoch: sessionHistoryClearEpoch,
                novelId: detailNovel.id,
                expectedNovelDeletionVersion: expectedDelVer
            ) {
                let historyRecord = NovelHistoryRecord(
                    novelId: detailNovel.id,
                    userId: detailNovel.user.id,
                    pictureUrl: detailNovel.imageUrls.medium,
                    title: detailNovel.title,
                    userName: detailNovel.user.name,
                    time: Int64(Date().timeIntervalSince1970 * 1000)
                )
                // Privacy/session check above already passed; commit independent local stores separately so a
                // transient SQLite history error never silently drops local reading stats or series resume.
                _ = try? PixAPRuntime.shared.novelHistoryStore.insert(historyRecord)
                // Only update series "继续阅读" when actually in reading mode so peeking at a chapter's Book Detail
                // synopsis/tags never overwrites the user's real reading progress in the series.
                if isReadingModeActive {
                    updateSeriesLastReadIfNeeded(for: detailNovel, fallbackSeriesId: web.seriesId)
                    upsertContinueReadingIfSessionValid(for: detailNovel)
                }
                PixAPRuntime.shared.recordStatsNovelView(novel: detailNovel)
            }

            // Reset sliding retention timer for this novel's (or series') Story Bible cache on every open
            TranslationService.shared.touchNovelMemory(
                novelId: detailNovel.id,
                seriesId: detailNovel.series.id ?? web.seriesId
            )

            self.checkCloudMarkerInBackground()
        }
        // Auto-start AI translation when opening the novel detail page if enabled in Settings.
        if !userManuallyDisabledTranslation && TranslationService.shared.canTranslate {
            let wasShowing = showTranslation
            lastTranslationAdvancedMode = TranslationService.shared.settings.novelAdvancedTranslationEnabled
            showTranslation = true
            if !wasShowing && isBilingualMode && isPagedMode && isReadingModeActive {
                rebuildRenderedPages(preservingPosition: true)
            }
            scheduleViewportTranslation(immediate: true)
        }
        if !isEphemeralPreview {
            prefetchNextEpisodeIfNeeded()
        }
    }

    func syncAppearanceFromSettings() {
        guard !isSyncingSettings else { return }
        isSyncingSettings = true
        defer { isSyncingSettings = false }

        let s = PixAPRuntime.shared.settings
        var layoutChanged = false

        if abs(fontSize - s.novelFontSize) > 0.001 {
            fontSize = s.novelFontSize
            layoutChanged = true
        }
        if abs(lineSpacing - s.novelLineSpacing) > 0.001 {
            lineSpacing = s.novelLineSpacing
            layoutChanged = true
        }
        if abs(paragraphSpacing - s.novelParagraphSpacing) > 0.001 {
            paragraphSpacing = s.novelParagraphSpacing
            layoutChanged = true
        }
        if fontFamily != s.novelReaderFontFamily {
            fontFamily = s.novelReaderFontFamily
            layoutChanged = true
        }
        if readingMode != s.novelReadingMode {
            readingMode = s.novelReadingMode
            layoutChanged = true
        }
        let nextStyle = NovelPageTurnStyle(persistedRawValue: s.novelPageTurnStyle)
        if pageTurnStyle != nextStyle {
            pageTurnStyle = nextStyle
        }
        let nextTheme = NovelReaderTheme(persistedRawValue: s.novelReaderTheme)
        if readerTheme != nextTheme {
            readerTheme = nextTheme
            layoutChanged = true
        }
        let nextMargin = NovelMarginPreset(rawValue: s.novelMarginPreset) ?? .standard
        if marginPreset != nextMargin {
            marginPreset = nextMargin
            layoutChanged = true
        }
        if isBoldText != s.novelBoldText {
            isBoldText = s.novelBoldText
            layoutChanged = true
        }
        if isJustifiedText != s.novelJustifiedText {
            isJustifiedText = s.novelJustifiedText
            layoutChanged = true
        }
        if firstLineIndent != s.novelFirstLineIndent {
            firstLineIndent = s.novelFirstLineIndent
            layoutChanged = true
        }
        if keepScreenAwake != s.novelKeepScreenAwake {
            keepScreenAwake = s.novelKeepScreenAwake
        }
        if showImmersiveStatusBar != s.novelImmersiveStatusBar {
            showImmersiveStatusBar = s.novelImmersiveStatusBar
        }
        if isBilingualMode != s.novelBilingualMode {
            isBilingualMode = s.novelBilingualMode
            layoutChanged = true
        }
        if bilingualAutoSplitLongParagraphs != s.novelBilingualAutoSplitLongParagraphs {
            bilingualAutoSplitLongParagraphs = s.novelBilingualAutoSplitLongParagraphs
            layoutChanged = true
        }
        syncIdleTimer()
        let didRebuildBlocks = rebuildBlocksForParagraphSplittingIfNeeded()
        if layoutChanged && isPagedMode && isReadingModeActive && !allBlocks.isEmpty {
            if !promoteAppendedScrollEpisodeIfNeededForPagedMode() {
                reloadLocalBookmarks()
                if !didRebuildBlocks {
                    rebuildRenderedPages(preservingPosition: true)
                }
            }
        }
    }

    func persistTypography(repaginate: Bool = false) {
        isSyncingSettings = true
        defer { isSyncingSettings = false }
        let s = PixAPRuntime.shared.settings
        if abs(s.novelFontSize - fontSize) > 0.001 {
            s.novelFontSize = fontSize
        }
        if abs(s.novelLineSpacing - lineSpacing) > 0.001 {
            s.novelLineSpacing = lineSpacing
        }
        if abs(s.novelParagraphSpacing - paragraphSpacing) > 0.001 {
            s.novelParagraphSpacing = paragraphSpacing
        }
        if s.novelReaderFontFamily != fontFamily {
            s.novelReaderFontFamily = fontFamily
        }
        if s.novelReadingMode != readingMode {
            s.novelReadingMode = readingMode
        }
        if s.novelPageTurnStyle != pageTurnStyle.rawValue {
            s.novelPageTurnStyle = pageTurnStyle.rawValue
        }
        if s.novelBilingualMode != isBilingualMode {
            s.novelBilingualMode = isBilingualMode
        }
        if s.novelBilingualAutoSplitLongParagraphs != bilingualAutoSplitLongParagraphs {
            s.novelBilingualAutoSplitLongParagraphs = bilingualAutoSplitLongParagraphs
        }
        if s.novelReaderTheme != readerTheme.rawValue {
            s.novelReaderTheme = readerTheme.rawValue
        } else if readerTheme != .night {
            s.novelLastDayTheme = readerTheme.rawValue
        }
        if s.novelMarginPreset != marginPreset.rawValue {
            s.novelMarginPreset = marginPreset.rawValue
        }
        if s.novelBoldText != isBoldText {
            s.novelBoldText = isBoldText
        }
        if s.novelJustifiedText != isJustifiedText {
            s.novelJustifiedText = isJustifiedText
        }
        if s.novelFirstLineIndent != firstLineIndent {
            s.novelFirstLineIndent = firstLineIndent
        }
        if s.novelKeepScreenAwake != keepScreenAwake {
            s.novelKeepScreenAwake = keepScreenAwake
        }
        if s.novelImmersiveStatusBar != showImmersiveStatusBar {
            s.novelImmersiveStatusBar = showImmersiveStatusBar
        }
        syncIdleTimer()
        if isPagedMode {
            if promoteAppendedScrollEpisodeIfNeededForPagedMode() {
                return
            }
            reloadLocalBookmarks()
        }
        if repaginate && isPagedMode && isReadingModeActive {
            rebuildRenderedPages(preservingPosition: true)
        }
    }

    func selectFont(_ choice: NovelFontChoice) {
        let fontMgr = NovelFontManager.shared
        if fontMgr.isInstalled(choice) {
            fontMgr.clearDownloadError()
            fontFamily = choice.rawValue
            PixAPHaptics.selection()
            persistTypography(repaginate: isPagedMode)
            return
        }
        PixAPHaptics.impact(.light)
        fontMgr.ensureInstalled(choice) { [weak self] success in
            guard let self, success else { return }
            self.fontFamily = choice.rawValue
            self.persistTypography(repaginate: self.isPagedMode)
        }
    }

    var hasRichInlineProse: Bool {
        allBlocks.contains { block in
            if case let .prose(_, segs, _) = block {
                return Self.hasRichInlineSegments(segs)
            }
            return false
        }
    }

    func toggleDayNightTheme() {
        PixAPHaptics.selection()
        let s = PixAPRuntime.shared.settings
        if readerTheme == .night {
            let restored = NovelReaderTheme(persistedRawValue: s.novelLastDayTheme)
            readerTheme = restored == .night ? .sepia : restored
        } else {
            s.novelLastDayTheme = readerTheme.rawValue
            readerTheme = .night
        }
        persistTypography(repaginate: isPagedMode)
    }

    func toggleBilingualMode() {
        PixAPHaptics.selection()
        isBilingualMode.toggle()
        if isBilingualMode && !showTranslation {
            if TranslationService.shared.canTranslate {
                userManuallyDisabledTranslation = false
                showTranslation = true
            } else {
                isBilingualMode = false
                NativeHUD.showInfo(novelReaderL10n("novel_enable_translation_hint", fallback: "请先在「更多 → 翻译」中启用翻译"))
            }
        }
        let didRebuild = rebuildBlocksForParagraphSplittingIfNeeded()
        persistTypography(repaginate: !didRebuild && isPagedMode)
        if !didRebuild && isBilingualMode && showTranslation && TranslationService.shared.canTranslate {
            scheduleViewportTranslation(immediate: true)
        }
    }

    func toggleBilingualAutoSplitLongParagraphs() {
        PixAPHaptics.selection()
        bilingualAutoSplitLongParagraphs.toggle()
        let didRebuild = rebuildBlocksForParagraphSplittingIfNeeded()
        persistTypography(repaginate: !didRebuild && isPagedMode)
    }

    @discardableResult
    private func rebuildBlocksForParagraphSplittingIfNeeded() -> Bool {
        let nextSplit = shouldSplitLongParagraphs
        guard nextSplit != lastBuiltSplitLongParagraphs, let web = webData else { return false }
        lastBuiltSplitLongParagraphs = nextSplit
        let currentRatio = max(0, min(1, readingProgressFraction))
        cancelTranslations()
        let rebuilt = Self.buildPrebuiltContent(from: web, splitLongParagraphs: nextSplit)
        chapters = rebuilt.chapters
        allBlocks = rebuilt.blocks
        var nextBlocksByID = Dictionary(uniqueKeysWithValues: rebuilt.blocks.map { ($0.id, $0) })

        // Rebuild any already-appended continuous-scroll episodes under the same splitting rule so
        // `blocksByID` stays complete and appended episodes remain translatable.
        if !scrollAppendedEpisodes.isEmpty {
            scrollAppendedEpisodes = scrollAppendedEpisodes.map { ep in
                let epSegments = NovelMarkupParser.parseSegments(from: ep.webData)
                let epBlocks = Self.buildBlocks(
                    from: epSegments,
                    includePageDividers: true,
                    idOffset: ep.idOffset,
                    splitLongParagraphs: nextSplit
                )
                for b in epBlocks { nextBlocksByID[b.id] = b }
                return NovelScrollAppendedEpisode(
                    id: ep.id,
                    idOffset: ep.idOffset,
                    prevTitle: ep.prevTitle,
                    novel: ep.novel,
                    webData: ep.webData,
                    episodeOrder: ep.episodeOrder,
                    blocks: epBlocks
                )
            }
        }
        blocksByID = nextBlocksByID
        pixivExplicitPageCount = rebuilt.pixivExplicitPageCount

        // Reset block-ID-keyed caches AND L2 hydration guard so chapter IDs never drift and disk cache hydrates cleanly.
        translatedBlocks.removeAll()
        completedProseBlockIDs.removeAll()
        failedProseTranslationIDs.removeAll()
        translatedChapters.removeAll()
        paginatedTranslatedChapters.removeAll()
        requestedChapterIDs.removeAll()
        warmedDiskTranslationCacheNovelID = nil
        translationContentRevision &+= 1
        titleTranslationRevision &+= 1
        invalidateCombinedScrollBlocksCache()

        // Map previous reading progress ratio onto the rebuilt block ID space so both scroll & async paged modes stay anchored.
        let anchorBlockID: Int? = {
            guard !rebuilt.blocks.isEmpty else { return nil }
            let idx = min(max(0, Int((currentRatio * Double(max(1, rebuilt.blocks.count - 1))).rounded())), rebuilt.blocks.count - 1)
            return rebuilt.blocks[idx].id
        }()
        if let anchorBlockID {
            lastVisibleBlockID = anchorBlockID
        }

        // Immediately hydrate any cached per-paragraph & chapter translations from L1 memory.
        if showTranslation, let detailNovel = novel, TranslationService.shared.canTranslate {
            let inputs = Self.extractTranslationCacheInputs(from: rebuilt.blocks)
            let meta = Self.makeTranslationMetadata(for: detailNovel, web: web)
            if let syncHit = TranslationService.shared.lookupCachedNovelTranslationsSync(
                title: detailNovel.title,
                seriesTitle: detailNovel.series.title ?? web.seriesTitle,
                chapters: inputs.chapters,
                proseBlocks: inputs.prose,
                metadata: meta
            ) {
                translatedBlocks = syncHit.translatedBlocks
                completedProseBlockIDs = Set(syncHit.translatedBlocks.keys)
                translatedChapters = syncHit.translatedChapters
                requestedChapterIDs = Set(syncHit.translatedChapters.keys)
            }
        }

        if isPagedMode && isReadingModeActive && !allBlocks.isEmpty {
            rebuildRenderedPages(
                preservingPosition: true,
                force: true,
                preferredAnchorBlockID: anchorBlockID
            )
        }
        if showTranslation && TranslationService.shared.canTranslate {
            if let detailNovel = novel {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.hydrateDiskTranslationCacheIfNeeded(for: detailNovel, web: web)
                    self.scheduleViewportTranslation(immediate: true)
                }
            } else {
                scheduleViewportTranslation(immediate: true)
            }
        }
        return true
    }

    func toggleTwoColumnSpread() {
        PixAPHaptics.selection()
        if readingMode == "paged_two_col" {
            readingMode = "paged"
        } else {
            readingMode = "paged_two_col"
        }
        persistTypography(repaginate: true)
    }

    func resetTypographyDefaults() {
        PixAPHaptics.impact(.light)
        fontSize = 16.0
        lineSpacing = 1.65
        paragraphSpacing = 10.0
        fontFamily = "system"
        readerTheme = .auto
        marginPreset = .standard
        isBoldText = false
        isJustifiedText = false
        firstLineIndent = false
        persistTypography(repaginate: isPagedMode)
        NativeHUD.showInfo(novelReaderL10n("novel_typography_reset_toast", fallback: "已恢复默认排版"))
    }

    func enterReading(jumpToChapter chapter: NovelChapterAnchor? = nil) {
        didEnterReadingSession = true
        isReadingModeActive = true
        if isPagedMode && chapter == nil && promoteAppendedScrollEpisodeIfNeededForPagedMode() {
            syncIdleTimer()
            return
        }
        if let detailNovel = novel {
            updateSeriesLastReadIfNeeded(for: detailNovel, fallbackSeriesId: webData?.seriesId)
        }
        syncIdleTimer()
        if isPagedMode && !allBlocks.isEmpty {
            let needsPagination = renderedPages.isEmpty
                || lastPaginationSignature != makeCurrentPaginationSignature()
                || !uncommittedDirtyBlockIDs.isEmpty
                || uncommittedHeaderDirty
                || (needsTitleHeaderRepagination && currentPageIndex == 0)
            if needsPagination {
                // Intentionally cancel any unfinished Detail warm-up (aborts within ms at block boundary)
                // and compute exact full pages synchronously rather than stitching partial first-screen pages,
                // which would destabilize total page counts, progress slider, and chapter/scroll anchors.
                rebuildRenderedPages(preservingPosition: true, force: true, synchronous: true)
            }
            if chapter == nil {
                if let pendingPixiv = pendingPixivPageJump {
                    pendingPixivPageJump = nil
                    jumpToPixivPageNumber(pendingPixiv)
                } else if let pendingLegacy = pendingLegacyPageIndex {
                    pendingLegacyPageIndex = nil
                    let clamped = min(max(0, pendingLegacy), max(0, renderedPages.count - 1))
                    currentPageIndex = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
                }
            } else {
                pendingPixivPageJump = nil
                pendingLegacyPageIndex = nil
            }
        }
        if let chapter {
            jumpToChapter(chapter)
        }
        if isPagedMode {
            syncPagedVisibleBlocks()
        }
        if showTranslation {
            scheduleViewportTranslation(immediate: true)
        }
        prefetchNextEpisodeIfNeeded()
    }

    func exitReadingToDetail() {
        saveLocalReadingProgress()
        pauseActiveProseTranslation()
        cancelBackgroundPagination()
        cancelNextEpisodePreload()
        isReadingModeActive = false
        syncIdleTimer()
    }

    // 用户决策：小说系列连载读至后段自动后台轻量预载下一话，切换章节零等待。
    func prefetchNextEpisodeIfNeeded() {
        guard !isEphemeralPreview else { return }
        guard isReadingModeActive, !isLoading else { return }
        guard let next = webData?.seriesNavigation?.nextNovel, next.viewable, next.id != novelId else { return }
        guard preloadedNextNovelID != next.id, nextEpisodePreloadTask == nil else { return }

        let shouldPrefetch: Bool
        if isPagedMode {
            let lastVisibleIdx = min(totalPages - 1, currentPageIndex + (currentRightPage != nil ? 1 : 0))
            shouldPrefetch = lastVisibleIdx >= max(0, totalPages - 3)
        } else {
            shouldPrefetch = readingProgressFraction >= 0.70
        }
        guard shouldPrefetch else { return }

        let nextId = next.id
        if NovelPreloadCache.shared.contains(novelId: nextId) {
            preloadedNextNovelID = nextId
            return
        }

        preloadedNextNovelID = nextId
        let expectedScope = sessionAccountScope
        let expectedToken = NovelPreloadCache.shared.currentMutationToken(for: nextId, scope: expectedScope)
        nextEpisodePreloadTask = Task(priority: .utility) { [weak self] in
            defer { self?.nextEpisodePreloadTask = nil }
            guard !Task.isCancelled else { return }
            do {
                async let detailTask = PixAPRuntime.shared.api.getNovelDetail(id: nextId)
                async let webTask = PixAPRuntime.shared.api.getNovelWebData(id: nextId)
                let (detail, web) = try await (detailTask, webTask)
                guard !Task.isCancelled, NovelContentFilter.shouldDisplay(detail, allowAI: self?.allowAI ?? false) else { return }
                NovelPreloadCache.shared.store(novelId: nextId, novel: detail, webData: web, expectedScope: expectedScope, expectedMutationToken: expectedToken)
            } catch {}
        }
    }

    func cacheCurrentEpisodeForQuickReturnIfNeeded() {
        guard !isEphemeralPreview, var snapshot = novel, let currentWeb = webData else { return }
        if let confirmed = inFlightConfirmedBookmarks[snapshot.id] {
            snapshot.isBookmarked = confirmed.isBookmarked
            snapshot.totalBookmarks = confirmed.totalBookmarks
        }
        NovelPreloadCache.shared.store(novelId: novelId, novel: snapshot, webData: currentWeb, expectedScope: sessionAccountScope)
    }

    func cancelScrollAppendRetry() {
        scrollAppendRetryTask?.cancel()
        scrollAppendRetryTask = nil
    }

    func cancelScrollAppendTasks() {
        appendScrollEpisodeTask?.cancel()
        appendScrollEpisodeTask = nil
        cancelScrollAppendRetry()
        isAppendingNextScrollEpisode = false
        lastFailedScrollAppendNovelId = nil
        scrollAppendRetryNotBefore = 0
    }

    func cancelEpisodeTasks() {
        seriesTOCGeneration &+= 1
        isLoadingSeriesTOC = false
        episodeSwitchTask?.cancel()
        episodeSwitchTask = nil
        cancelScrollAppendTasks()
        viewportCoalesceTask?.cancel()
        viewportCoalesceTask = nil
        pageTurnSideEffectsTask?.cancel()
        pageTurnSideEffectsTask = nil
        backgroundPaginationTask?.cancel()
        backgroundPaginationTask = nil
        inFlightPaginationSignature = nil
        paginationGeneration &+= 1
        pendingImmediatePageTurnTranslation = false
        cloudMarkerTask?.cancel()
        cloudMarkerTask = nil
        cancelNextEpisodePreload()
    }

    func triggerSeamlessEpisodeSwitch(direction: Int) {
        guard direction != 0, !isSwitchingEpisode, !isLoading else { return }
        episodeSwitchTask?.cancel()
        episodeSwitchTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.switchEpisodeSeamlessly(direction: direction)
            if !Task.isCancelled {
                self.episodeSwitchTask = nil
            }
        }
    }

    func cancelNextEpisodePreload() {
        if nextEpisodePreloadTask != nil {
            nextEpisodePreloadTask?.cancel()
            nextEpisodePreloadTask = nil
            if let nextId = preloadedNextNovelID, !NovelPreloadCache.shared.contains(novelId: nextId) {
                preloadedNextNovelID = nil
            }
        }
    }

    func adjustFontSize(delta: Double) {
        let next = min(max(fontSize + delta, 12.0), 32.0)
        guard abs(next - fontSize) > 0.001 else { return }
        fontSize = next
        PixAPHaptics.selection()
        persistTypography(repaginate: isPagedMode)
    }

    func requestAnimatedPageTurn(direction: Int) {
        keyboardTurnRequest = NovelCurlTurnRequest(
            token: keyboardTurnRequest.token &+ 1,
            direction: direction
        )
    }

    // 用户决策：小说翻页严禁触发震动反馈（关闭翻页震动）。
    @discardableResult
    func goToPreviousPage() -> Bool {
        guard isPagedMode, currentPageIndex > 0 else { return false }
        isPinnedToEpisodeEnd = false
        let step = spreadPageStep
        let target = max(0, currentPageIndex - step)
        currentPageIndex = isTwoColumnSpreadActive ? (target - (target % 2)) : target
        if let firstBlockID = currentLeftPage?.firstSourceBlockID {
            lastVisibleBlockID = firstBlockID
        }
        noteManualPageTurnForJumpReturn()
        enqueuePageTurnSideEffects(immediateTranslation: true)
        return true
    }

    // 用户决策：小说翻页严禁触发震动反馈（关闭翻页震动）。
    @discardableResult
    func goToNextPage() -> Bool {
        let step = spreadPageStep
        guard isPagedMode, currentPageIndex + step < totalPages else { return false }
        isPinnedToEpisodeEnd = false
        let target = min(totalPages - 1, currentPageIndex + step)
        currentPageIndex = isTwoColumnSpreadActive ? (target - (target % 2)) : target
        if let firstBlockID = currentLeftPage?.firstSourceBlockID {
            lastVisibleBlockID = firstBlockID
        }
        noteManualPageTurnForJumpReturn()
        enqueuePageTurnSideEffects(immediateTranslation: true)
        return true
    }

    // 用户决策：仿真翻页落地同步页码，同样不触发翻页震动。
    func commitPageTurnToIndex(_ index: Int) {
        guard !renderedPages.isEmpty else { return }
        let clamped = min(max(0, index), renderedPages.count - 1)
        let aligned = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
        guard aligned != currentPageIndex else { return }
        isPinnedToEpisodeEnd = false
        currentPageIndex = aligned
        if let firstBlockID = currentLeftPage?.firstSourceBlockID {
            lastVisibleBlockID = firstBlockID
        }
        noteManualPageTurnForJumpReturn()
        enqueuePageTurnSideEffects(immediateTranslation: true)
    }

    // MARK: - Seamless Series Continuation (Paged Forward/Backward + Continuous Vertical Scroll)

    func showSeamlessTip(_ message: String, icon: String = "book.pages") {
        seamlessTipTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            seamlessTipIcon = icon
            seamlessTipMessage = message
        }
        seamlessTipTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.24)) {
                    self?.seamlessTipMessage = nil
                }
            }
        }
    }

    // 用户决策：系列连载末页无缝续读下一话并短暂提示，且允许从下一话首页上翻返回上一话末页。
    @discardableResult
    func switchEpisodeSeamlessly(direction: Int) async -> Bool {
        guard direction != 0, !isSwitchingEpisode, !isLoading else { return false }
        let expectedScope = sessionAccountScope
        guard isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
            return false
        }
        let targetLink = direction > 0 ? nextViewableEpisode : prevViewableEpisode
        guard let targetLink else { return false }
        let targetId = targetLink.id
        // Capture target episode's deletion version BEFORE async fetch/parse/pagination begins.
        _ = capturedNovelDeletionVersion(for: targetId)

        isSwitchingEpisode = true
        defer { isSwitchingEpisode = false }

        // Save progress, translation memory, and preload cache so flipping back is instantaneous (0ms) with zero repagination jump.
        saveLocalReadingProgress()
        saveCurrentEpisodeTranslationSnapshot()
        cacheCurrentEpisodeForQuickReturnIfNeeded()

        let loadedPair: (novel: PixivNovel, webData: PixivNovelWebResponse)
        if let debugEp = DebugNovelSamples.ephemeralEpisode(forNovelId: targetId) {
            loadedPair = debugEp
        } else if let cached = NovelPreloadCache.shared.take(novelId: targetId) {
            loadedPair = (cached.novel, cached.webData)
        } else {
            do {
                async let detailTask = PixAPRuntime.shared.api.getNovelDetail(id: targetId)
                async let webTask = PixAPRuntime.shared.api.getNovelWebData(id: targetId)
                let (detail, web) = try await (detailTask, webTask)
                guard !Task.isCancelled,
                      (isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
                    return false
                }
                loadedPair = (detail, web)
            } catch is CancellationError {
                return false
            } catch {
                guard !Task.isCancelled,
                      (isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
                    return false
                }
                NativeHUD.showError(novelReaderL10nFormat("novel_load_episode_failed_format", fallback: "加载章节失败：%@", error.localizedDescription))
                return false
            }
        }

        // Enforce the same NovelContentFilter rules during seamless episode switching as in Series TOC / Continue Reading.
        guard NovelContentFilter.shouldDisplay(loadedPair.novel, allowAI: allowAI) else {
            NativeHUD.showInfo(novelReaderL10n("novel_content_filtered", fallback: "该章节已被当前内容过滤规则隐藏"))
            return false
        }

        let targetWeb = loadedPair.webData
        let splitLong = shouldSplitLongParagraphs
        let prebuilt = await runCancellableDetached(priority: .userInitiated) {
            Self.buildPrebuiltContent(from: targetWeb, splitLongParagraphs: splitLong)
        }
        guard !Task.isCancelled,
              (isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
            return false
        }

        let preloadedHydration = await preloadDiskTranslationHydration(
            for: loadedPair.novel,
            web: targetWeb,
            prebuiltBlocks: prebuilt.blocks
        )
        guard !Task.isCancelled,
              (isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
            return false
        }

        let precomputed = await precomputeInitialPaginationIfNeeded(
            for: loadedPair.novel,
            prebuilt: prebuilt,
            preloadedHydration: preloadedHydration
        )
        guard !Task.isCancelled,
              (isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
            return false
        }

        loadGeneration &+= 1
        cancelScrollAppendTasks()
        cancelTranslations()
        cancelNextEpisodePreload()
        dismissJumpReturn()
        translatedTitle = nil
        translatedSeriesTitle = nil
        translatedCaption = nil
        translatedTags.removeAll()
        translatedChapters.removeAll()
        translatedBlocks.removeAll()
        paginatedTranslatedTitle = nil
        paginatedTranslatedChapters.removeAll()
        cloudMarkedPagesByNovelId.removeAll()
        cloudMarkerMutationGeneration &+= 1
        preloadedNextNovelID = nil
        didRunPostLoadSideEffects = false

        novelId = targetId
        activeScrollEpisodeID = targetId
        activeScrollNovelTitle = nil
        warmedDiskTranslationCacheNovelID = targetId
        initialPageOverride = nil
        ephemeralSample = DebugNovelSamples.ephemeralEpisode(forNovelId: targetId)
        hydrateLoadedContent(
            detailNovel: loadedPair.novel,
            web: targetWeb,
            landingAtEnd: direction < 0,
            preloadedHydration: preloadedHydration,
            didAttemptPreloadedHydration: true,
            prebuiltContent: prebuilt,
            precomputedPagination: precomputed
        )
        runPostLoadSideEffects(detailNovel: loadedPair.novel, web: loadedPair.webData)

        let shortTitle = loadedPair.novel.title
        if direction > 0 {
            showSeamlessTip(novelReaderL10nFormat("novel_entered_next_episode_format", fallback: "已进入下一话 · %@", shortTitle), icon: "arrow.right.circle.fill")
        } else {
            showSeamlessTip(novelReaderL10nFormat("novel_returned_prev_episode_format", fallback: "已返回上一话 · %@", shortTitle), icon: "arrow.left.circle.fill")
        }
        return true
    }

    /// Maps any scroll block ID (primary or synthetic appended `>= 1_000_000`) back to its real episode's `novelId` & local block ID.
    func resolveScrollBlockLocation(_ blockID: Int) -> NovelScrollBlockLocation {
        if blockID >= 1_000_000,
           let matched = scrollAppendedEpisodes.first(where: { ep in
               guard let first = ep.blocks.first?.id, let last = ep.blocks.last?.id else { return false }
               return blockID >= first && blockID <= last
           }) {
            let localID = max(1, blockID - matched.idOffset)
            return NovelScrollBlockLocation(novelId: matched.id, localBlockID: localID, episode: matched)
        }
        return NovelScrollBlockLocation(novelId: novelId, localBlockID: max(1, blockID), episode: nil)
    }

    /// When switching from Scroll mode into Paged mode while reading an appended episode,
    /// seamlessly promotes that appended episode to the active novel and lands on its exact local block.
    @discardableResult
    func promoteAppendedScrollEpisodeIfNeededForPagedMode() -> Bool {
        guard isPagedMode, lastVisibleBlockID >= 1_000_000 else { return false }
        let loc = resolveScrollBlockLocation(lastVisibleBlockID)
        guard let ep = loc.episode else { return false }

        // Persist primary episode's translation snapshot & preload cache BEFORE switching to the appended episode.
        saveCurrentEpisodeTranslationSnapshot()
        cacheCurrentEpisodeForQuickReturnIfNeeded()

        // Preserve ONLY finalized (`completedProseBlockIDs`) translations for the appended episode so
        // mid-stream partial outputs never leak into paged mode.
        var remappedBlocks: [Int: String] = [:]
        var remappedChapters: [Int: String] = [:]
        for block in ep.blocks {
            let localID = block.id - ep.idOffset
            if completedProseBlockIDs.contains(block.id), let tr = translatedBlocks[block.id] {
                remappedBlocks[localID] = tr
            }
            if let ch = translatedChapters[block.id] {
                remappedChapters[localID] = ch
            }
        }

        let promotedCloudMarker = cloudMarkedPagesByNovelId[ep.id]
        loadGeneration &+= 1
        cancelTranslations()
        cancelEpisodeTasks()
        dismissJumpReturn()
        translatedTitle = nil
        translatedSeriesTitle = nil
        translatedCaption = nil
        translatedTags.removeAll()
        translatedChapters.removeAll()
        translatedBlocks.removeAll()
        paginatedTranslatedTitle = nil
        paginatedTranslatedChapters.removeAll()
        warmedDiskTranslationCacheNovelID = nil
        cloudMarkedPagesByNovelId = promotedCloudMarker.map { [ep.id: $0] } ?? [:]
        cloudMarkerMutationGeneration &+= 1
        preloadedNextNovelID = nil
        didRunPostLoadSideEffects = false
        initialPageOverride = nil

        novelId = ep.id
        activeScrollEpisodeID = ep.id
        activeScrollNovelTitle = nil
        ephemeralSample = DebugNovelSamples.ephemeralEpisode(forNovelId: ep.id)
        hydrateLoadedContent(
            detailNovel: ep.novel,
            web: ep.webData,
            landingAtEnd: false,
            preferredBlockID: loc.localBlockID,
            remappedScrollTranslations: (chapters: remappedChapters, blocks: remappedBlocks)
        )
        runPostLoadSideEffects(detailNovel: ep.novel, web: ep.webData)
        saveLocalReadingProgress()
        Task { [weak self] in
            await self?.hydrateDiskTranslationCacheIfNeeded(for: ep.novel, web: ep.webData)
        }
        return true
    }

    private func capturedContinueDeletionVersion(for targetNovelId: Int) -> UInt64 {
        if let existing = sessionContinueDeletionVersions[targetNovelId] {
            return existing
        }
        let v = NovelContinueReadingStore.shared.currentNovelDeletionVersion(novelId: targetNovelId, for: sessionAccountScope)
        sessionContinueDeletionVersions[targetNovelId] = v
        return v
    }

    private func upsertContinueReadingIfSessionValid(for targetNovel: PixivNovel) {
        let liveScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let delVer = capturedContinueDeletionVersion(for: targetNovel.id)
        NovelContinueReadingStore.shared.upsert(
            novel: targetNovel,
            liveScope: liveScope,
            expectedScope: sessionAccountScope,
            expectedClearEpoch: sessionContinueClearEpoch,
            expectedNovelDeletionVersion: delVer,
            legacyHistoryProvider: { try PixAPRuntime.shared.novelHistoryStore.all() }
        )
    }

    private func capturedNovelDeletionVersion(for targetNovelId: Int) -> UInt64 {
        if let existing = sessionNovelDeletionVersions[targetNovelId] {
            return existing
        }
        let v = NovelSeriesLastReadStore.currentNovelDeletionVersion(novelId: targetNovelId, for: sessionAccountScope)
        sessionNovelDeletionVersions[targetNovelId] = v
        return v
    }

    private func updateSeriesLastReadIfNeeded(for episodeNovel: PixivNovel, fallbackSeriesId: Int? = nil) {
        guard !isEphemeralPreview else { return }
        guard lastRecordedSeriesEpisodeId != episodeNovel.id else { return }
        guard let sid = episodeNovel.series.id ?? fallbackSeriesId, sid > 0 else { return }
        let expectedDelVer = capturedNovelDeletionVersion(for: episodeNovel.id)
        // Only mark `lastRecordedSeriesEpisodeId` AFTER the store actually commits so rejected writes stay retryable.
        if NovelSeriesLastReadStore.record(
            seriesId: sid,
            novelId: episodeNovel.id,
            expectedScope: sessionAccountScope,
            expectedClearEpoch: sessionHistoryClearEpoch,
            expectedNovelDeletionVersion: expectedDelVer
        ) {
            lastRecordedSeriesEpisodeId = episodeNovel.id
        }
    }

    private func recordScrollHistoryIfNeeded(for episodeNovel: PixivNovel) {
        guard !isEphemeralPreview else { return }
        let expectedDelVer = capturedNovelDeletionVersion(for: episodeNovel.id)
        guard NovelSeriesLastReadStore.isSessionValid(
            expectedScope: sessionAccountScope,
            expectedClearEpoch: sessionHistoryClearEpoch,
            novelId: episodeNovel.id,
            expectedNovelDeletionVersion: expectedDelVer
        ) else { return }
        // Only mark `recordedScrollHistoryIDs` AFTER SQLite insert succeeds so transient DB failures stay retryable.
        if !recordedScrollHistoryIDs.contains(episodeNovel.id) {
            let historyRecord = NovelHistoryRecord(
                novelId: episodeNovel.id,
                userId: episodeNovel.user.id,
                pictureUrl: episodeNovel.imageUrls.medium,
                title: episodeNovel.title,
                userName: episodeNovel.user.name,
                time: Int64(Date().timeIntervalSince1970 * 1000)
            )
            if (try? PixAPRuntime.shared.novelHistoryStore.insert(historyRecord)) != nil {
                recordedScrollHistoryIDs.insert(episodeNovel.id)
            }
        }
        if recordedScrollStatsIDs.insert(episodeNovel.id).inserted {
            PixAPRuntime.shared.recordStatsNovelView(novel: episodeNovel)
        }
        // Always update series recency when switching or revisiting scroll episodes (e.g. 10 -> 11 -> back to 10).
        updateSeriesLastReadIfNeeded(for: episodeNovel, fallbackSeriesId: webData?.seriesId)
        upsertContinueReadingIfSessionValid(for: episodeNovel)
    }

    func retryFailedScrollAppendNow() {
        scrollAppendRetryNotBefore = 0
        lastFailedScrollAppendNovelId = nil
        cancelScrollAppendRetry()
        appendNextScrollEpisodeIfNeeded()
    }

    private func scheduleScrollAppendCooldownRetry(
        expectedNovelId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        cancelScrollAppendRetry()
        scrollAppendRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_100_000_000)
            guard !Task.isCancelled,
                  let self,
                  self.isReaderVisible,
                  self.novelId == expectedNovelId,
                  !self.isPagedMode,
                  self.isReadingModeActive,
                  (self.isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
                return
            }
            self.scrollAppendRetryTask = nil
            self.appendNextScrollEpisodeIfNeeded()
        }
    }

    /// Prepares clean scroll-mode state when transitioning from Paged mode back to Scroll mode:
    /// clears stale paged `visibleBlockIDs`, preserves the current reading anchor via `targetScrollBlockID`,
    /// resets scroll-append cooldowns, and triggers next-episode append if already near the end.
    func prepareForScrollModeFromPaged() {
        guard !isPagedMode else { return }
        cancelScrollAppendRetry()
        lastFailedScrollAppendNovelId = nil
        scrollAppendRetryNotBefore = 0
        failedScrollAppendIDs.removeAll()
        visibleBlockIDs.removeAll()
        let anchorID = lastVisibleBlockID
        if anchorID > 0,
           let firstID = allBlocks.first?.id,
           anchorID != firstID,
           allBlocks.contains(where: { $0.id == anchorID }) {
            targetScrollBlockID = anchorID
        } else {
            targetScrollBlockID = nil
        }
        let tailBlocks = scrollAppendedEpisodes.last?.blocks ?? allBlocks
        if !tailBlocks.isEmpty {
            let triggerIndex = max(0, tailBlocks.count - 5)
            let triggerBlockID = tailBlocks[triggerIndex].id
            if anchorID >= triggerBlockID || tailBlocks.count <= 5 {
                appendNextScrollEpisodeIfNeeded(forceNearBottom: true)
            }
        }
    }

    // 用户决策：上下滚动模式下自动在两话间插入醒目分隔卡片并无缝追加下一话，支持无缝上下滚。
    func appendNextScrollEpisodeIfNeeded(forceNearBottom: Bool = false) {
        guard !isPagedMode, isReadingModeActive, !isLoading, !isAppendingNextScrollEpisode else { return }
        let expectedScope = sessionAccountScope
        guard isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
            return
        }
        guard let next = lastScrollSeriesNavigation?.nextNovel, next.viewable else { return }
        let nextId = next.id
        guard nextId != novelId,
              !failedScrollAppendIDs.contains(nextId),
              Date().timeIntervalSince1970 >= scrollAppendRetryNotBefore,
              !scrollAppendedEpisodes.contains(where: { $0.id == nextId }) else { return }

        if !forceNearBottom {
            // Only append once the user is near the end of the currently loaded bottom episode.
            let tailBlocks = scrollAppendedEpisodes.last?.blocks ?? allBlocks
            guard !tailBlocks.isEmpty else { return }
            let triggerIndex = max(0, tailBlocks.count - 5)
            let triggerBlockID = tailBlocks[triggerIndex].id
            let maxVisible = visibleBlockIDs.max() ?? lastVisibleBlockID
            guard maxVisible >= triggerBlockID else { return }
        }

        cancelScrollAppendRetry()
        lastFailedScrollAppendNovelId = nil
        isAppendingNextScrollEpisode = true
        // Capture appended episode's deletion version BEFORE async fetch/parse begins.
        _ = capturedNovelDeletionVersion(for: nextId)
        let expectedNovelId = self.novelId
        let prevTitle = scrollAppendedEpisodes.last?.novel.title ?? novel?.title
        let epOrder = Int(next.contentOrder)

        appendScrollEpisodeTask?.cancel()
        appendScrollEpisodeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isAppendingNextScrollEpisode = false
                if !Task.isCancelled {
                    self.appendScrollEpisodeTask = nil
                }
            }

            let loadedPair: (novel: PixivNovel, webData: PixivNovelWebResponse)?
            if let debugEp = DebugNovelSamples.ephemeralEpisode(forNovelId: nextId) {
                loadedPair = debugEp
            } else if let cached = NovelPreloadCache.shared.take(novelId: nextId) {
                loadedPair = (cached.novel, cached.webData)
            } else {
                do {
                    async let detailTask = PixAPRuntime.shared.api.getNovelDetail(id: nextId)
                    async let webTask = PixAPRuntime.shared.api.getNovelWebData(id: nextId)
                    let (detail, web) = try await (detailTask, webTask)
                    guard !Task.isCancelled else { return }
                    loadedPair = (detail, web)
                } catch is CancellationError {
                    return
                } catch {
                    loadedPair = nil
                }
            }

            guard !Task.isCancelled,
                  self.novelId == expectedNovelId,
                  (self.isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
                return
            }
            guard let loadedPair else {
                self.scrollAppendRetryNotBefore = Date().timeIntervalSince1970 + 4.0
                self.lastFailedScrollAppendNovelId = nextId
                self.scheduleScrollAppendCooldownRetry(expectedNovelId: expectedNovelId, expectedScope: expectedScope)
                return
            }
            guard NovelContentFilter.shouldDisplay(loadedPair.novel, allowAI: self.allowAI) else {
                self.failedScrollAppendIDs.insert(nextId)
                self.lastFailedScrollAppendNovelId = nil
                return
            }
            guard !self.isPagedMode else { return }
            guard !self.scrollAppendedEpisodes.contains(where: { $0.id == nextId }) else { return }

            let idOffset = (self.scrollAppendedEpisodes.count + 1) * 1_000_000
            let nextWebData = loadedPair.webData
            let splitLong = self.shouldSplitLongParagraphs
            let epBlocks = await runCancellableDetached(priority: .userInitiated) {
                let segments = NovelMarkupParser.parseSegments(from: nextWebData)
                return Self.buildBlocks(from: segments, includePageDividers: true, idOffset: idOffset, splitLongParagraphs: splitLong)
            }
            guard !Task.isCancelled,
                  self.novelId == expectedNovelId,
                  !self.isPagedMode,
                  (self.isEphemeralPreview || NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope)) else {
                return
            }
            guard !self.scrollAppendedEpisodes.contains(where: { $0.id == nextId }) else { return }
            for block in epBlocks {
                self.blocksByID[block.id] = block
            }
            let appended = NovelScrollAppendedEpisode(
                id: nextId,
                idOffset: idOffset,
                prevTitle: prevTitle,
                novel: loadedPair.novel,
                webData: loadedPair.webData,
                episodeOrder: epOrder,
                blocks: epBlocks
            )
            self.lastFailedScrollAppendNovelId = nil
            self.scrollAppendedEpisodes.append(appended)

            // Merge any saved local bookmarks belonging to the appended episode so bookmark indicators stay accurate.
            let appendedBookmarks: [NovelLocalBookmark]
            if self.isEphemeralPreview {
                appendedBookmarks = self.ephemeralBookmarksByNovel[nextId] ?? []
            } else {
                appendedBookmarks = (try? PixAPRuntime.shared.novelBookmarkStore.bookmarks(forNovelId: nextId)) ?? []
            }
            if !appendedBookmarks.isEmpty {
                let existingIDs = Set(self.localBookmarks.map(\.id))
                let fresh = appendedBookmarks.filter { !existingIDs.contains($0.id) }
                if !fresh.isEmpty {
                    self.localBookmarks = (self.localBookmarks + fresh).sorted { $0.createdAt > $1.createdAt }
                }
            }

            if self.showTranslation {
                self.scheduleViewportTranslation(immediate: false)
            }
        }
    }

    func updateActiveScrollEpisodeForVisibleBlock(_ blockID: Int) {
        guard !isPagedMode else { return }
        if blockID < 1_000_000 {
            if activeScrollNovelTitle != nil {
                activeScrollNovelTitle = nil
            }
            if activeScrollEpisodeID != novelId {
                activeScrollEpisodeID = novelId
            }
            if let rootNovel = novel {
                updateSeriesLastReadIfNeeded(for: rootNovel, fallbackSeriesId: webData?.seriesId)
            }
            let newOrdinal = 0
            if lastNotifiedScrollEpisodeOrdinal != newOrdinal {
                let prevOrdinal = lastNotifiedScrollEpisodeOrdinal
                lastNotifiedScrollEpisodeOrdinal = newOrdinal
                if newOrdinal < prevOrdinal,
                   let displayTitle = ((showTranslation ? translatedTitle : nil) ?? novel?.title),
                   !displayTitle.isEmpty {
                    showSeamlessTip(novelReaderL10nFormat("novel_returned_prev_episode_format", fallback: "已返回上一话 · %@", displayTitle), icon: "arrow.left.circle.fill")
                }
            }
            return
        }
        if let (idx, matched) = scrollAppendedEpisodes.enumerated().first(where: { _, ep in
            guard let first = ep.blocks.first?.id, let last = ep.blocks.last?.id else { return false }
            return blockID >= first && blockID <= last
        }) {
            if activeScrollNovelTitle != matched.novel.title {
                activeScrollNovelTitle = matched.novel.title
            }
            if activeScrollEpisodeID != matched.id {
                activeScrollEpisodeID = matched.id
                if !isEphemeralPreview && cloudMarkedPagesByNovelId[matched.id] == nil {
                    checkCloudMarkerInBackground(forNovelId: matched.id, alignViewportOnMatch: false)
                }
            }
            recordScrollHistoryIfNeeded(for: matched.novel)
            let newOrdinal = idx + 1
            if lastNotifiedScrollEpisodeOrdinal != newOrdinal {
                let isForward = newOrdinal > lastNotifiedScrollEpisodeOrdinal
                lastNotifiedScrollEpisodeOrdinal = newOrdinal
                if isForward {
                    showSeamlessTip(novelReaderL10nFormat("novel_entered_next_episode_format", fallback: "已进入下一话 · %@", matched.novel.title), icon: "arrow.right.circle.fill")
                } else {
                    showSeamlessTip(novelReaderL10nFormat("novel_returned_prev_episode_format", fallback: "已返回上一话 · %@", matched.novel.title), icon: "arrow.left.circle.fill")
                }
            }
        }
    }

    // MARK: - Progress Jump Return Capsule

    private func scheduleJumpReturnAutoDismiss() {
        jumpReturnDismissTask?.cancel()
        jumpReturnDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.22)) {
                    self?.jumpReturnOrigin = nil
                }
            }
        }
    }

    // 用户决策：进度拖动、目录或搜索跳转后记录原位置，提供一键「返回原位置」悬浮胶囊。
    func captureJumpOriginIfNeeded() {
        guard isReadingModeActive, !allBlocks.isEmpty else { return }
        // Keep the initial origin intact across consecutive jumps/scrubs while the capsule is still active.
        if jumpReturnOrigin != nil {
            jumpOriginManualTurnsCount = 0
            scheduleJumpReturnAutoDismiss()
            return
        }
        let originLabel: String
        let originBlockID: Int
        let originRelOffset: Double
        if isPagedMode {
            originLabel = novelReaderL10nFormat("novel_page_number_format", fallback: "第 %d 页", currentPageIndex + 1)
            originBlockID = currentLeftPage?.firstSourceBlockID ?? lastVisibleBlockID
            originRelOffset = currentLeftPage?.slices.first?.relativeOffset ?? 0
        } else {
            let pct = Int((readingProgressFraction * 100).rounded())
            originLabel = "\(pct)%"
            originBlockID = max(allBlocks.first?.id ?? 1, lastVisibleBlockID)
            originRelOffset = 0
        }
        let origin = NovelJumpOrigin(
            pageIndex: currentPageIndex,
            blockID: originBlockID,
            relativeOffset: originRelOffset,
            label: originLabel
        )
        jumpOriginManualTurnsCount = 0
        withAnimation(.easeOut(duration: 0.2)) {
            jumpReturnOrigin = origin
        }
        scheduleJumpReturnAutoDismiss()
    }

    func returnToJumpOrigin() {
        guard let origin = jumpReturnOrigin else { return }
        PixAPHaptics.selection()
        dismissJumpReturn()
        if isPagedMode {
            if origin.blockID > 0,
               let resolvedIdx = bestRenderedPageIndex(forBlockID: origin.blockID, relativeOffset: origin.relativeOffset) {
                jumpToRenderedPageIndex(resolvedIdx)
            } else {
                jumpToRenderedPageIndex(origin.pageIndex)
            }
        } else if origin.blockID > 0 {
            lastVisibleBlockID = origin.blockID
            targetScrollBlockID = origin.blockID
            updateActiveScrollEpisodeForVisibleBlock(origin.blockID)
            saveLocalReadingProgress()
        }
    }

    func dismissJumpReturn() {
        jumpReturnDismissTask?.cancel()
        jumpReturnDismissTask = nil
        jumpOriginManualTurnsCount = 0
        if jumpReturnOrigin != nil {
            withAnimation(.easeInOut(duration: 0.18)) {
                jumpReturnOrigin = nil
            }
        }
    }

    private func noteManualPageTurnForJumpReturn() {
        guard jumpReturnOrigin != nil else { return }
        jumpOriginManualTurnsCount += 1
        if jumpOriginManualTurnsCount >= 4 {
            dismissJumpReturn()
        }
    }

    func bestRenderedPageIndex(forBlockID blockID: Int, relativeOffset: Double) -> Int? {
        var matchedIdx: Int?
        for (pIdx, page) in renderedPages.enumerated() {
            if let slice = page.slices.first(where: { $0.sourceBlockID == blockID }) {
                if slice.relativeOffset <= relativeOffset + 0.04 {
                    matchedIdx = pIdx
                } else if matchedIdx == nil {
                    matchedIdx = pIdx
                    break
                }
            }
        }
        if matchedIdx == nil {
            matchedIdx = renderedPages.firstIndex(where: { $0.slices.contains(where: { $0.sourceBlockID >= blockID }) })
        }
        return matchedIdx
    }

    // MARK: - In-Text Full-Text Search

    // 用户决策：小说阅读器顶栏右上角提供文内全文搜索，支持检索原文与译文并高亮直达定位。
    func searchInText(_ rawQuery: String) -> [NovelInTextSearchMatch] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let blocksToSearch = isPagedMode ? allBlocks : allCombinedScrollBlocks
        let totalCount = max(1, blocksToSearch.count)
        var results: [NovelInTextSearchMatch] = []
        let maxResults = 200
        var activeChapter: String?

        var pageSlicesByBlockID: [Int: [(pageIndex: Int, relativeOffset: Double)]] = [:]
        if isPagedMode {
            pageSlicesByBlockID.reserveCapacity(renderedPages.count * 4)
            for (pIdx, page) in renderedPages.enumerated() {
                var seenInPage = Set<Int>()
                for slice in page.slices where seenInPage.insert(slice.sourceBlockID).inserted {
                    pageSlicesByBlockID[slice.sourceBlockID, default: []].append((pIdx, slice.relativeOffset))
                }
            }
        }

        func fastPageIndex(forBlockID blockID: Int, relativeOffset: Double) -> Int? {
            if let candidates = pageSlicesByBlockID[blockID], !candidates.isEmpty {
                var matched: Int?
                for entry in candidates {
                    if entry.relativeOffset <= relativeOffset + 0.04 {
                        matched = entry.pageIndex
                    } else if matched == nil {
                        return entry.pageIndex
                    }
                }
                if let matched { return matched }
            }
            return bestRenderedPageIndex(forBlockID: blockID, relativeOffset: relativeOffset)
        }

        func appendMatches(
            in source: String,
            blockID: Int,
            blockIndex: Int,
            isTranslation: Bool,
            idTag: String = "",
            requiredOverlapUTF16Ranges: [Range<Int>]? = nil
        ) {
            let cleaned = source.replacingOccurrences(of: "\r\n", with: "\n")
            let totalLen = max(1, cleaned.utf16.count)
            var searchStart = cleaned.startIndex
            var occurrence = 0
            while results.count < maxResults,
                  let range = cleaned.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<cleaned.endIndex) {
                let utf16Offset = cleaned.utf16.distance(from: cleaned.startIndex, to: range.lowerBound)
                if let requiredRanges = requiredOverlapUTF16Ranges {
                    let utf16End = cleaned.utf16.distance(from: cleaned.startIndex, to: range.upperBound)
                    let matchUTF16Range = utf16Offset..<max(utf16Offset + 1, utf16End)
                    guard requiredRanges.contains(where: { $0.overlaps(matchUTF16Range) }) else {
                        searchStart = range.upperBound
                        continue
                    }
                }
                let relOffset = Double(utf16Offset) / Double(totalLen)

                let prefixStart = cleaned.index(range.lowerBound, offsetBy: -22, limitedBy: cleaned.startIndex) ?? cleaned.startIndex
                let suffixEnd = cleaned.index(range.upperBound, offsetBy: 38, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
                let rawPrefix = String(cleaned[prefixStart..<range.lowerBound]).replacingOccurrences(of: "\n", with: " ")
                let matchedStr = String(cleaned[range])
                let rawSuffix = String(cleaned[range.upperBound..<suffixEnd]).replacingOccurrences(of: "\n", with: " ")
                let prefix = (prefixStart > cleaned.startIndex ? "…" : "") + rawPrefix
                let suffix = rawSuffix + (suffixEnd < cleaned.endIndex ? "…" : "")

                let locLabel: String
                if isPagedMode, let pageIdx = fastPageIndex(forBlockID: blockID, relativeOffset: relOffset) {
                    locLabel = novelReaderL10nFormat("novel_page_number_format", fallback: "第 %d 页", pageIdx + 1)
                } else {
                    let pct = Int(((Double(blockIndex) / Double(max(1, totalCount - 1))) * 100.0).rounded())
                    locLabel = "\(pct)%"
                }

                results.append(
                    NovelInTextSearchMatch(
                        id: "\(blockID)-\(isTranslation ? "t" : "o")\(idTag)-\(occurrence)",
                        blockID: blockID,
                        relativeOffset: relOffset,
                        locationLabel: locLabel,
                        chapterTitle: activeChapter,
                        prefix: prefix,
                        matchedTerm: matchedStr,
                        suffix: suffix,
                        isFromTranslation: isTranslation
                    )
                )
                occurrence += 1
                searchStart = range.upperBound
            }
        }

        func buildRubySearchString(from segments: [NovelParsedSegment]) -> (text: String, rubyUTF16Ranges: [Range<Int>])? {
            var hasRuby = false
            var combined = ""
            var rubyUTF16Ranges: [Range<Int>] = []
            var utf16Cursor = 0

            func appendPiece(_ raw: String, isRuby: Bool) {
                let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
                let len = normalized.utf16.count
                if isRuby && len > 0 {
                    rubyUTF16Ranges.append(utf16Cursor..<(utf16Cursor + len))
                }
                combined.append(normalized)
                utf16Cursor += len
            }

            for seg in segments {
                switch seg {
                case let .text(str):
                    appendPiece(str, isRuby: false)
                case let .ruby(base, reading):
                    appendPiece(base, isRuby: false)
                    if !reading.isEmpty {
                        hasRuby = true
                        appendPiece("（\(reading)）", isRuby: true)
                    }
                case let .link(title, _):
                    appendPiece(title, isRuby: false)
                case let .pageJump(n):
                    appendPiece(novelReaderL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", n), isRuby: false)
                default:
                    break
                }
            }
            guard hasRuby else { return nil }
            return (combined, rubyUTF16Ranges)
        }

        for (idx, block) in blocksToSearch.enumerated() {
            if results.count >= maxResults { break }
            switch block {
            case let .chapter(id, title, _):
                let display = (showTranslation ? translatedChapters[id] : nil) ?? title
                activeChapter = display
                if showTranslation, let tr = translatedChapters[id], !tr.isEmpty {
                    appendMatches(in: tr, blockID: id, blockIndex: idx, isTranslation: true)
                }
                appendMatches(in: title, blockID: id, blockIndex: idx, isTranslation: false)
            case let .prose(id, segments, plainText):
                if showTranslation, let tr = translatedBlocks[id], !tr.isEmpty {
                    appendMatches(in: tr, blockID: id, blockIndex: idx, isTranslation: true)
                }
                appendMatches(in: plainText, blockID: id, blockIndex: idx, isTranslation: false)
                if let rubySearch = buildRubySearchString(from: segments) {
                    appendMatches(
                        in: rubySearch.text,
                        blockID: id,
                        blockIndex: idx,
                        isTranslation: false,
                        idTag: "rb",
                        requiredOverlapUTF16Ranges: rubySearch.rubyUTF16Ranges
                    )
                }
            default:
                break
            }
        }
        return results
    }

    func jumpToSearchMatch(_ match: NovelInTextSearchMatch) {
        captureJumpOriginIfNeeded()
        if isPagedMode {
            if let pageIdx = bestRenderedPageIndex(forBlockID: match.blockID, relativeOffset: match.relativeOffset) {
                jumpToRenderedPageIndex(pageIdx)
            }
        } else {
            lastVisibleBlockID = match.blockID
            targetScrollBlockID = match.blockID
            updateActiveScrollEpisodeForVisibleBlock(match.blockID)
            saveLocalReadingProgress()
        }
        showSeamlessTip(novelReaderL10nFormat("novel_search_located_format", fallback: "已定位「%@」", match.matchedTerm), icon: "magnifyingglass")
    }

    func jumpToRenderedPageIndex(_ index: Int) {
        guard !renderedPages.isEmpty else { return }
        isPinnedToEpisodeEnd = false
        let clamped = min(max(0, index), renderedPages.count - 1)
        currentPageIndex = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
        if let firstBlockID = currentLeftPage?.firstSourceBlockID {
            lastVisibleBlockID = firstBlockID
        }
        enqueuePageTurnSideEffects(immediateTranslation: true)
    }

    func scrubProgress(fraction: Double) {
        let clamped = min(max(0.0, fraction), 1.0)
        if isPagedMode {
            let idx = Int((clamped * Double(max(0, totalPages - 1))).rounded())
            jumpToRenderedPageIndex(idx)
        } else {
            let blocks = allCombinedScrollBlocks
            guard !blocks.isEmpty else { return }
            let idx = Int((clamped * Double(max(0, blocks.count - 1))).rounded())
            let blockID = blocks[idx].id
            lastVisibleBlockID = blockID
            targetScrollBlockID = blockID
            updateActiveScrollEpisodeForVisibleBlock(blockID)
            saveLocalReadingProgress()
            prefetchNextEpisodeIfNeeded()
        }
    }

    private nonisolated static let progressPersistenceQueue = DispatchQueue(label: "pixap.novel.reader.progress", qos: .utility)
    private nonisolated static let pendingProgressLock = NSLock()
    private nonisolated(unsafe) static var pendingProgressByStoreKey: [String: (version: UInt64, offset: Double)] = [:]

    private static func resolvedSavedOffset(forNovelId id: Int) -> Double? {
        let store = PixAPRuntime.shared.novelViewerStore
        let key = "\(UInt(bitPattern: ObjectIdentifier(store))):\(id)"
        return pendingProgressLock.withLock({ pendingProgressByStoreKey[key]?.offset }) ?? (try? store.offset(forNovelId: id))?.offset
    }
    private static func enqueueProgressOffsetSave(_ offset: Double, forNovelId targetNovelId: Int, store: NovelViewerStore) {
        let key = "\(UInt(bitPattern: ObjectIdentifier(store))):\(targetNovelId)"
        let ver: UInt64 = pendingProgressLock.withLock {
            let next = (pendingProgressByStoreKey[key]?.version ?? 0) &+ 1; pendingProgressByStoreKey[key] = (next, offset); return next
        }
        progressPersistenceQueue.async {
            if (try? store.saveOffset(offset, forNovelId: targetNovelId)) == nil { _ = try? store.saveOffset(offset, forNovelId: targetNovelId) }
            pendingProgressLock.withLock { if pendingProgressByStoreKey[key]?.version == ver { pendingProgressByStoreKey.removeValue(forKey: key) } }
        }
    }

    /// Automatically and silently persists the user's current reading position to `NovelViewerPersist.db`.
    func saveLocalReadingProgress() {
        guard !isEphemeralPreview,
              NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(sessionAccountScope),
              !isLoading, !allBlocks.isEmpty, (didEnterReadingSession || isReadingModeActive) else { return }
        progressSaveDebounceTask?.cancel()
        progressSaveDebounceTask = nil
        let store = PixAPRuntime.shared.novelViewerStore
        if isPagedMode {
            let blockID = currentLeftPage?.firstSourceBlockID ?? max(0, lastVisibleBlockID)
            if currentPageIndex > 0 { hasLocalProgress = true }
            let ratio = renderedPages.count > 1 ? Double(currentPageIndex + 1) / Double(renderedPages.count) : 0.1
            NovelReadingProgressRatioStore.save(ratio: ratio, forNovelId: novelId)
            if let rootNovel = novel {
                upsertContinueReadingIfSessionValid(for: rootNovel)
            }
            guard blockID > 0 else { return }
            Self.enqueueProgressOffsetSave(Double(blockID), forNovelId: novelId, store: store)
        } else {
            let rawBlockID = max(0, lastVisibleBlockID)
            guard rawBlockID > 0 else { return }
            let loc = resolveScrollBlockLocation(rawBlockID)
            let denominator = Double(max(1, loc.episode?.blocks.count ?? allBlocks.count))
            let ratio = Double(max(1, loc.localBlockID)) / denominator
            NovelReadingProgressRatioStore.save(ratio: ratio, forNovelId: loc.novelId)
            if loc.episode != nil || loc.localBlockID > 1 { hasLocalProgress = true }
            if let ep = loc.episode {
                recordScrollHistoryIfNeeded(for: ep.novel)
            } else if let rootNovel = novel {
                updateSeriesLastReadIfNeeded(for: rootNovel, fallbackSeriesId: webData?.seriesId)
                upsertContinueReadingIfSessionValid(for: rootNovel)
            }
            Self.enqueueProgressOffsetSave(Double(loc.localBlockID), forNovelId: loc.novelId, store: store)
        }
    }

    private func scheduleDebouncedProgressSave() {
        guard !isLoading, isReadingModeActive else { return }
        progressSaveDebounceTask?.cancel()
        progressSaveDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.progressSaveDebounceNs)
            if !Task.isCancelled { self?.saveLocalReadingProgress() }
        }
    }

    func jumpToChapter(_ anchor: NovelChapterAnchor) {
        let matchedBlock = allBlocks.first(where: {
            if case let .chapter(_, title, pIdx) = $0 {
                return title == anchor.title && pIdx == anchor.pageIndex
            }
            return false
        })
        if isPagedMode {
            if let bid = matchedBlock?.id,
               let pageIdx = renderedPages.firstIndex(where: { $0.slices.contains(where: { $0.sourceBlockID == bid }) }) {
                jumpToRenderedPageIndex(pageIdx)
            } else {
                jumpToPixivPageNumber(anchor.pageIndex + 1)
            }
        } else if let bid = matchedBlock?.id {
            lastVisibleBlockID = bid
            targetScrollBlockID = bid
        }
    }

    func jumpToPixivPageNumber(_ oneBasedPage: Int) {
        if isPagedMode {
            if renderedPages.isEmpty {
                if isReadingModeActive && !allBlocks.isEmpty {
                    rebuildRenderedPages(preservingPosition: false, force: true, synchronous: true)
                } else {
                    pendingPixivPageJump = oneBasedPage
                    if let match = allBlocks.first(where: {
                        if case let .pageBreak(_, pageNum) = $0 { return pageNum == oneBasedPage }
                        return false
                    }) {
                        lastVisibleBlockID = match.id
                        targetScrollBlockID = match.id
                    }
                    return
                }
            }
            if let idx = renderedPages.firstIndex(where: { $0.maxPixivPageNumber >= oneBasedPage }) {
                jumpToRenderedPageIndex(idx)
            } else {
                jumpToRenderedPageIndex(0)
            }
        } else {
            let activeId = effectiveActiveNovelId
            let targetBlocks: [NovelRenderBlock]
            if activeId != novelId,
               let appended = scrollAppendedEpisodes.first(where: { $0.id == activeId }) {
                targetBlocks = appended.blocks
            } else {
                targetBlocks = allBlocks
            }
            if let match = targetBlocks.first(where: {
                if case let .pageBreak(_, pageNum) = $0 { return pageNum == oneBasedPage }
                return false
            }) {
                lastVisibleBlockID = match.id
                targetScrollBlockID = match.id
            } else if oneBasedPage <= 1, let firstBlock = targetBlocks.first {
                lastVisibleBlockID = firstBlock.id
                targetScrollBlockID = firstBlock.id
            }
        }
    }

    func toggleAITranslation() {
        PixAPHaptics.selection()
        guard TranslationService.shared.isFeatureAvailable else { return }
        if !TranslationService.shared.canTranslate {
            isTranslating = false
            NativeHUD.showInfo(novelReaderL10n("novel_enable_translation_hint", fallback: "请先在「更多 → 翻译」中启用翻译"))
            return
        }
        if showTranslation {
            userManuallyDisabledTranslation = true
            showTranslation = false
            pauseActiveProseTranslation()
            if isPagedMode && isReadingModeActive {
                rebuildRenderedPages(preservingPosition: true)
            }
            NativeHUD.showInfo(novelReaderL10n("novel_switched_to_original", fallback: "已切换为原文"))
            return
        }
        userManuallyDisabledTranslation = false
        failedProseTranslationIDs.removeAll()
        let currentAdv = TranslationService.shared.settings.novelAdvancedTranslationEnabled
        if currentAdv != lastTranslationAdvancedMode {
            // User toggled Standard <-> Advanced in Settings: re-resolve prose under the active mode.
            translatedBlocks.removeAll()
            completedProseBlockIDs.removeAll()
            lastTranslationAdvancedMode = currentAdv
        }
        showTranslation = true
        if let detailNovel = novel, let web = webData {
            let inputs = Self.extractTranslationCacheInputs(from: allBlocks)
            let metadata = Self.makeTranslationMetadata(for: detailNovel, web: web)
            let syncL1 = TranslationService.shared.lookupCachedNovelTranslationsSync(
                title: detailNovel.title,
                seriesTitle: detailNovel.series.title ?? web.seriesTitle,
                chapters: inputs.chapters,
                proseBlocks: inputs.prose,
                metadata: metadata
            )
            if applyCachedTranslationHydration(syncL1) {
                saveCurrentEpisodeTranslationSnapshot()
            }
        }
        if isPagedMode && isReadingModeActive {
            rebuildRenderedPages(preservingPosition: true)
        }
        scheduleViewportTranslation(immediate: true)
        NativeHUD.showInfo(novelReaderL10n(isTranslating ? "novel_translating_current" : "novel_switched_to_translation", fallback: isTranslating ? "正在翻译当前内容…" : "已切换为译文"))
    }

    /// Schedules viewport-bounded translation. During rapid scrolling (`immediate == false`),
    /// waits until scrolling settles before starting from slightly above the visible viewport.
    func scheduleViewportTranslation(immediate: Bool) {
        guard showTranslation, TranslationService.shared.canTranslate else { return }
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        if immediate {
            translateVisibleContentIfNeeded()
            return
        }
        scrollDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.scrollSettleDebounceNs)
            guard !Task.isCancelled else { return }
            self?.translateVisibleContentIfNeeded()
        }
    }

    /// Computes the bounded prose slice starting slightly above the current viewport
    /// (`minVisible - 1`) and extending at most `lookAheadProseBlocks` below (`maxVisible + 2`).
    private func targetProseWindow(from allDisplayedProse: [(id: Int, text: String)]) -> [(id: Int, text: String)] {
        guard !allDisplayedProse.isEmpty else { return [] }
        if isPagedMode {
            // Even in paged mode, keep a sane viewport window if a single page is huge.
            if allDisplayedProse.count <= Self.maxWindowProseBlocks {
                return allDisplayedProse
            }
        }

        let visibleIndices: [Int] = allDisplayedProse.enumerated().compactMap { idx, entry in
            visibleBlockIDs.contains(entry.id) ? idx : nil
        }

        let minVisIdx: Int
        let maxVisIdx: Int
        if let first = visibleIndices.min(), let last = visibleIndices.max() {
            minVisIdx = first
            maxVisIdx = last
        } else if let anchor = allDisplayedProse.firstIndex(where: { $0.id >= lastVisibleBlockID }) {
            minVisIdx = anchor
            maxVisIdx = anchor
        } else {
            minVisIdx = 0
            maxVisIdx = 0
        }

        let startIdx = max(0, minVisIdx - Self.lookBehindProseBlocks)
        let rawEndIdx = min(allDisplayedProse.count - 1, maxVisIdx + Self.lookAheadProseBlocks)
        let cappedEndIdx = min(rawEndIdx, startIdx + Self.maxWindowProseBlocks - 1)
        guard startIdx <= cappedEndIdx else { return [] }
        return Array(allDisplayedProse[startIdx...cappedEndIdx])
    }

    /// Called when turning pages in paged mode, switching reading mode, or after scrolling settles.
    func translateVisibleContentIfNeeded() {
        guard showTranslation, TranslationService.shared.canTranslate else {
            isTranslating = false
            return
        }
        let ctx = TranslationContext(
            artworkTitle: novel?.title,
            knownTags: novel?.tags.map(\.name) ?? [],
            isR18: novel?.isR18 ?? false
        )

        // 1) Header metadata (title, series title, caption, missing tag translations) — once per novel
        if !requestedHeaderTranslation {
            requestedHeaderTranslation = true
            if translatedTitle == nil, let title = novel?.title, !title.isEmpty {
                let h = TranslationService.shared.translate(text: title, priority: .critical, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res {
                        guard let self else { return }
                        self.translatedTitle = out
                        self.titleTranslationRevision &+= 1
                        self.saveCurrentEpisodeTranslationSnapshot()
                        if self.isPagedMode && self.currentPageIndex > 0 {
                            // Never repaginate from Page 0 while reading a later page — defer until returning to Page 0.
                            // Bumping only `titleTranslationRevision` keeps any in-flight prose pagination valid.
                            self.needsTitleHeaderRepagination = true
                        } else {
                            self.scheduleTranslationRepagination(changedBlockID: nil, coalesceWhileStreaming: true)
                        }
                    }
                }
                translationHandles.append(h)
            }
            if translatedSeriesTitle == nil, let stitle = novel?.series.title, !stitle.isEmpty {
                let h = TranslationService.shared.translate(text: stitle, priority: .high, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res { self?.translatedSeriesTitle = out }
                }
                translationHandles.append(h)
            }
            if translatedCaption == nil, let caption = novel?.caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let plainCaption = caption
                    .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !plainCaption.isEmpty {
                    let h = TranslationService.shared.translateLongText(text: plainCaption, context: ctx) { [weak self] text, _, _ in
                        self?.translatedCaption = text
                    }
                    translationHandles.append(h)
                }
            }
            for tag in novel?.tags ?? [] {
                let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard official.isEmpty, translatedTags[tag.name] == nil else { continue }
                let tagName = tag.name
                let h = TranslationService.shared.translate(text: tagName, priority: .high, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res, !out.isEmpty {
                        self?.translatedTags[tagName] = out
                    }
                }
                translationHandles.append(h)
            }
        }

        // 2) Only translate chapters & body prose when actually inside the pure reading surface.
        guard isReadingModeActive else {
            isTranslating = false
            return
        }

        // 2a) Chapter headings near current viewport only (avoid translating 50 off-screen chapters at once)
        let currentVisibleIDs = visibleBlockIDs
        for (blockIdx, block) in displayedBlocks.enumerated() {
            if case let .chapter(id, title, _) = block,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !requestedChapterIDs.contains(id) {
                let nearViewport = currentVisibleIDs.isEmpty
                    ? (blockIdx < 8)
                    : (currentVisibleIDs.contains(id) || abs(id - lastVisibleBlockID) <= 6)
                guard nearViewport else { continue }
                requestedChapterIDs.insert(id)
                let h = TranslationService.shared.translate(text: title, priority: .high, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res, !out.isEmpty {
                        guard let self else { return }
                        self.translatedChapters[id] = out
                        self.translationContentRevision &+= 1
                        self.saveCurrentEpisodeTranslationSnapshot()
                        self.scheduleTranslationRepagination(changedBlockID: id, coalesceWhileStreaming: true)
                    }
                }
                translationHandles.append(h)
            }
        }

        // 3) Body prose blocks strictly bounded to the settled viewport window
        //    In paged mode: prioritize current spread first; once current spread is 100% translated,
        //    silently pre-translate the immediately following spread without shifting the current screen.
        let candidateProse: [(id: Int, text: String)] = {
            let currentDisplayedProse: [(id: Int, text: String)] = displayedBlocks.compactMap { block in
                if case let .prose(id, _, plain) = block, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return (id, plain)
                }
                return nil
            }
            let currentWindow = targetProseWindow(from: currentDisplayedProse)
            let currentRemaining = currentWindow.filter {
                !completedProseBlockIDs.contains($0.id)
                    && !retranslatingBlockIDs.contains($0.id)
                    && !failedProseTranslationIDs.contains($0.id)
            }
            if !currentRemaining.isEmpty || !isPagedMode {
                return currentRemaining
            }
            var seen = Set<Int>()
            var lookaheadProse: [(id: Int, text: String)] = []
            for page in nextSpreadPagesForLookahead() {
                for blockID in page.sourceBlockIDs where seen.insert(blockID).inserted {
                    guard !completedProseBlockIDs.contains(blockID),
                          !retranslatingBlockIDs.contains(blockID),
                          !failedProseTranslationIDs.contains(blockID),
                          case let .prose(id, _, plain) = blocksByID[blockID],
                          !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        continue
                    }
                    lookaheadProse.append((id: id, text: plain))
                    if lookaheadProse.count >= Self.pagedLookAheadWindowMaxBlocks {
                        return lookaheadProse
                    }
                }
            }
            return lookaheadProse
        }()

        guard !candidateProse.isEmpty else {
            if activeProseHandle == nil || activeProseBlockIDs.isSubset(of: completedProseBlockIDs) {
                activeProseHandle = nil
                activeProseBlockIDs.removeAll()
                isTranslating = false
            }
            return
        }

        // When continuous scroll spans an appended episode boundary, isolate each batch to a single episode's metadata.
        let batchProse: [(id: Int, text: String)]
        let metadata: NovelTranslationMetadata
        if !isPagedMode, let firstID = candidateProse.first?.id {
            let firstLoc = resolveScrollBlockLocation(firstID)
            batchProse = candidateProse.filter { resolveScrollBlockLocation($0.id).novelId == firstLoc.novelId }
            metadata = buildTranslationMetadata(forBlockID: firstID)
        } else {
            batchProse = candidateProse
            metadata = buildTranslationMetadata()
        }

        let targetIDs = Set(batchProse.map(\.id))
        // If an active stream is already translating the current viewport window, keep it running.
        if activeProseHandle != nil && isTranslating && !activeProseBlockIDs.isDisjoint(with: targetIDs) {
            return
        }

        proseTranslationGeneration &+= 1
        let generation = proseTranslationGeneration
        isTranslating = true
        lastTranslationAdvancedMode = TranslationService.shared.settings.novelAdvancedTranslationEnabled

        activeProseHandle?.cancel()
        activeProseHandle = nil
        activeProseBlockIDs = targetIDs.union(retranslatingBlockIDs)
        var finishedSynchronously = false
        var completedInBatch = Set<Int>()
        let handle = TranslationService.shared.translateNovelBlocks(
            batchProse,
            metadata: metadata,
            onBlockUpdate: { [weak self] blockID, text, isFinal in
                guard let self, self.proseTranslationGeneration == generation else { return }
                let now = CFAbsoluteTimeGetCurrent()
                if isFinal {
                    self.lastProseEmitTimeByBlock.removeValue(forKey: blockID)
                    self.translatedBlocks[blockID] = text
                    self.completedProseBlockIDs.insert(blockID)
                    self.failedProseTranslationIDs.remove(blockID)
                    completedInBatch.insert(blockID)
                    self.translationContentRevision &+= 1
                    self.scheduleTranslationRepagination(changedBlockID: blockID, coalesceWhileStreaming: true)
                } else if !self.isPagedMode {
                    // Paged mode ignores incomplete streaming text (`completedTranslatedBlocks` only
                    // reads `completedProseBlockIDs`), so skipping mid-stream `@Published` writes in
                    // paged mode eliminates ~33Hz root SwiftUI invalidations while turning/reading pages.
                    let prev = self.lastProseEmitTimeByBlock[blockID] ?? 0
                    if now - prev >= Self.proseStreamEmitIntervalSec {
                        self.lastProseEmitTimeByBlock[blockID] = now
                        self.translatedBlocks[blockID] = text
                    }
                }
            },
            onAllFinished: { [weak self] in
                finishedSynchronously = true
                guard let self, self.proseTranslationGeneration == generation else { return }
                let unfinished = targetIDs.subtracting(completedInBatch)
                if !unfinished.isEmpty {
                    self.failedProseTranslationIDs.formUnion(unfinished)
                }
                self.activeProseHandle = nil
                self.activeProseBlockIDs = self.retranslatingBlockIDs
                self.isTranslating = false
                self.purgeIncompleteStreamingTranslations(excluding: self.retranslatingBlockIDs)
                if !completedInBatch.isEmpty {
                    self.saveCurrentEpisodeTranslationSnapshot()
                    self.scheduleTranslationRepagination(
                        changedBlockIDs: completedInBatch,
                        includeHeader: false,
                        coalesceWhileStreaming: false
                    )
                }
                // Only fill remaining untranslated blocks (or 1-spread lookahead in paged mode) asynchronously.
                guard !completedInBatch.isEmpty, self.showTranslation, self.scrollDebounceTask == nil else { return }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    guard !Task.isCancelled, let self, self.proseTranslationGeneration == generation,
                          self.showTranslation, self.scrollDebounceTask == nil else { return }
                    self.translateVisibleContentIfNeeded()
                }
            }
        )
        if !finishedSynchronously && proseTranslationGeneration == generation {
            activeProseHandle = handle
        }
    }

    private func buildTranslationMetadata(forBlockID blockID: Int? = nil) -> NovelTranslationMetadata {
        if let blockID, blockID >= 1_000_000, let ep = resolveScrollBlockLocation(blockID).episode {
            return NovelTranslationMetadata(
                novelId: ep.novel.id,
                seriesId: ep.novel.series.id ?? ep.webData.seriesId,
                seriesTitle: ep.novel.series.title ?? ep.webData.seriesTitle,
                title: ep.novel.title,
                caption: ep.novel.caption,
                tags: ep.novel.tags.map(\.name),
                isR18: ep.novel.isR18
            )
        }
        return NovelTranslationMetadata(
            novelId: novel?.id ?? novelId,
            seriesId: novel?.series.id ?? webData?.seriesId,
            seriesTitle: novel?.series.title ?? webData?.seriesTitle,
            title: novel?.title ?? "",
            caption: novel?.caption ?? "",
            tags: novel?.tags.map(\.name) ?? [],
            isR18: novel?.isR18 ?? false
        )
    }

    private func purgeIncompleteStreamingTranslations(excluding protectedIDs: Set<Int> = []) {
        let staleKeys = translatedBlocks.keys.filter {
            !completedProseBlockIDs.contains($0) && !protectedIDs.contains($0)
        }
        for key in staleKeys {
            translatedBlocks.removeValue(forKey: key)
            lastProseEmitTimeByBlock.removeValue(forKey: key)
        }
    }

    // 用户决策：小说正文段落支持长按快捷菜单（重新翻译此段、复制原文/译文/双语对照）。
    func retranslateProseBlock(id: Int, plainText: String) {
        guard TranslationService.shared.canTranslate else {
            NativeHUD.showInfo(novelReaderL10n("novel_enable_translation_hint", fallback: "请先在「更多 → 翻译」中启用翻译"))
            return
        }
        let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        PixAPHaptics.impact(.light)
        let wasShowingTranslation = showTranslation
        userManuallyDisabledTranslation = false
        showTranslation = true
        lastTranslationAdvancedMode = TranslationService.shared.settings.novelAdvancedTranslationEnabled
        if !wasShowingTranslation && isBilingualMode && isPagedMode {
            rebuildRenderedPages(preservingPosition: true)
        }

        blockRetranslateHandles[id]?.cancel()
        blockRetranslateHandles.removeValue(forKey: id)
        retranslatingBlockIDs.insert(id)
        activeProseBlockIDs.insert(id)
        completedProseBlockIDs.remove(id)
        failedProseTranslationIDs.remove(id)
        lastProseEmitTimeByBlock.removeValue(forKey: id)

        let metadata = buildTranslationMetadata(forBlockID: id)
        var didReceiveFinalTranslation = false
        var finishedSynchronously = false

        let handle = TranslationService.shared.translateNovelBlocks(
            [(id: id, text: plainText)],
            metadata: metadata,
            forceRefresh: true,
            onBlockUpdate: { [weak self] blockID, text, isFinal in
                guard let self, self.retranslatingBlockIDs.contains(blockID) else { return }
                let now = CFAbsoluteTimeGetCurrent()
                if isFinal {
                    self.lastProseEmitTimeByBlock.removeValue(forKey: blockID)
                    self.translatedBlocks[blockID] = text
                    self.completedProseBlockIDs.insert(blockID)
                    self.failedProseTranslationIDs.remove(blockID)
                    self.translationContentRevision &+= 1
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        didReceiveFinalTranslation = true
                    }
                    self.saveCurrentEpisodeTranslationSnapshot()
                    self.scheduleTranslationRepagination(changedBlockID: blockID, coalesceWhileStreaming: false)
                } else if !self.isPagedMode {
                    // Paged mode ignores incomplete streaming text (`completedTranslatedBlocks` only
                    // reads `completedProseBlockIDs`), so skipping mid-stream `@Published` writes in
                    // paged mode eliminates ~33Hz root SwiftUI invalidations while turning/reading pages.
                    let prev = self.lastProseEmitTimeByBlock[blockID] ?? 0
                    if now - prev >= Self.proseStreamEmitIntervalSec {
                        self.lastProseEmitTimeByBlock[blockID] = now
                        self.translatedBlocks[blockID] = text
                    }
                }
            },
            onAllFinished: { [weak self] in
                finishedSynchronously = true
                guard let self else { return }
                self.blockRetranslateHandles.removeValue(forKey: id)
                let wasActive = self.retranslatingBlockIDs.remove(id) != nil
                if self.activeProseHandle == nil {
                    self.activeProseBlockIDs.remove(id)
                }
                self.purgeIncompleteStreamingTranslations(excluding: self.activeProseBlockIDs.union(self.retranslatingBlockIDs))
                guard wasActive else { return }
                self.scheduleTranslationRepagination(changedBlockID: id, coalesceWhileStreaming: false)
                if didReceiveFinalTranslation {
                    PixAPHaptics.notification(.success)
                    NativeHUD.showSuccess(novelReaderL10n("novel_retranslated_toast", fallback: "已重新翻译"))
                } else {
                    NativeHUD.showInfo(novelReaderL10n("novel_retranslate_empty_toast", fallback: "该段落暂未返回新译文"))
                }
            }
        )
        if !finishedSynchronously {
            blockRetranslateHandles[id] = handle
        }
    }

    func onBlockAppeared(_ blockID: Int) {
        visibleBlockIDs.insert(blockID)
        if let topVisible = visibleBlockIDs.min() {
            lastVisibleBlockID = topVisible
        } else {
            lastVisibleBlockID = blockID
        }
        if !isPagedMode {
            scheduleDebouncedProgressSave()
            prefetchNextEpisodeIfNeeded()
            appendNextScrollEpisodeIfNeeded()
            updateActiveScrollEpisodeForVisibleBlock(lastVisibleBlockID)
        }
        handleViewportChanged()
    }

    func onBlockDisappeared(_ blockID: Int) {
        visibleBlockIDs.remove(blockID)
        if let topVisible = visibleBlockIDs.min() {
            lastVisibleBlockID = topVisible
        }
        if !isPagedMode {
            scheduleDebouncedProgressSave()
            updateActiveScrollEpisodeForVisibleBlock(lastVisibleBlockID)
        }
        handleViewportChanged()
    }

    private func handleViewportChanged() {
        guard showTranslation, !isLoading else { return }
        // Cancel off-screen in-flight prose stream immediately when user scrolls far away
        if activeProseHandle != nil, !visibleBlockIDs.isEmpty, !activeProseBlockIDs.isEmpty {
            let minVis = visibleBlockIDs.min() ?? 0
            let maxVis = visibleBlockIDs.max() ?? 0
            let stillNearby = activeProseBlockIDs.contains { id in
                id >= minVis - 3 && id <= maxVis + 4
            }
            if !stillNearby {
                pauseActiveProseTranslation()
            }
        }
        // Debounce rapid scrolling: only translate once viewport settles
        scheduleViewportTranslation(immediate: false)
    }

    func pauseActiveProseTranslation() {
        proseTranslationGeneration &+= 1
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        activeProseHandle?.cancel()
        activeProseHandle = nil
        activeProseBlockIDs = retranslatingBlockIDs
        isTranslating = false
        purgeIncompleteStreamingTranslations(excluding: retranslatingBlockIDs)
    }

    func cancelTranslations() {
        proseTranslationGeneration &+= 1
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        pageTurnSideEffectsTask?.cancel()
        pageTurnSideEffectsTask = nil
        backgroundPaginationTask?.cancel()
        backgroundPaginationTask = nil
        inFlightPaginationSignature = nil
        paginationGeneration &+= 1
        pendingImmediatePageTurnTranslation = false
        translationRepaginateTask?.cancel()
        translationRepaginateTask = nil
        activeProseHandle?.cancel()
        activeProseHandle = nil
        activeProseBlockIDs.removeAll()
        for h in blockRetranslateHandles.values { h.cancel() }
        blockRetranslateHandles.removeAll()
        retranslatingBlockIDs.removeAll()
        for h in translationHandles { h.cancel() }
        translationHandles.removeAll()
        purgeIncompleteStreamingTranslations()
        pendingDirtyBlockIDs.removeAll()
        hasPendingHeaderDirty = false
        uncommittedDirtyBlockIDs.removeAll()
        uncommittedHeaderDirty = false
        dirtyPrefixBlockIDs.removeAll()
        hasDirtyPrefixPages = false
        requestedHeaderTranslation = false
        requestedChapterIDs.removeAll()
        completedProseBlockIDs.removeAll()
        failedProseTranslationIDs.removeAll()
        isTranslating = false
    }

    func saveUploadedImage(urlString: String) {
        let targetNovelId = novelId
        Task.detached(priority: .userInitiated) {
            do {
                let data: Data
                if let demoURL = DemoAssetBundle.fileURL(for: urlString),
                   let local = try? Data(contentsOf: demoURL) {
                    data = local
                } else {
                    let cachedURL = try await PixAPRuntime.shared.imagePipeline.fetchImageFileURL(for: urlString)
                    data = try Data(contentsOf: cachedURL)
                }
                let ext = URL(string: urlString)?.pathExtension.isEmpty == false
                    ? URL(string: urlString)!.pathExtension
                    : "jpg"
                let fileName = "novel_\(targetNovelId)_\(Int(Date().timeIntervalSince1970)).\(ext)"

                try await PhotosAlbumSaver.saveImageData(data, fileName: fileName, albumName: "PixAP")
                await MainActor.run {
                    NativeHUD.showSuccess(novelReaderL10n("novel_image_saved_photos", fallback: "图片已保存到相册"))
                }
            } catch {
                await MainActor.run {
                    NativeHUD.showError(novelReaderL10nFormat("novel_save_failed_format", fallback: "保存失败：%@", error.localizedDescription))
                }
            }
        }
    }

    private nonisolated static func buildBlocks(
        from segments: [NovelParsedSegment],
        includePageDividers: Bool,
        idOffset: Int = 0,
        splitLongParagraphs: Bool = false
    ) -> [NovelRenderBlock] {
        var blocks: [NovelRenderBlock] = []
        var nextID = idOffset + 1
        var inlineBuffer: [NovelParsedSegment] = []
        var pageIndex = 0

        func flushInline() {
            guard !inlineBuffer.isEmpty else { return }
            let paragraphChunks = splitInlineSegmentsIntoParagraphs(inlineBuffer, splitLong: splitLongParagraphs)
            for chunk in paragraphChunks {
                let plain = chunk.map { seg -> String in
                    switch seg {
                    case let .text(s): return s
                    case let .ruby(base, _): return base
                    case let .link(title, _): return title
                    case let .pageJump(n): return novelReaderL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", n)
                    default: return ""
                    }
                }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !plain.isEmpty {
                    blocks.append(.prose(id: nextID, segments: chunk, plainText: plain))
                    nextID += 1
                }
            }
            inlineBuffer.removeAll(keepingCapacity: true)
        }

        /// Splits inline prose segments strictly on author natural paragraph / newline boundaries.
        /// Only splits long plain-text monolith paragraphs (>280 chars) at sentence boundaries when
        /// `splitLong == true` (mobile bilingual auto-split toggle ON), preserving author intent otherwise.
        func splitInlineSegmentsIntoParagraphs(_ segs: [NovelParsedSegment], splitLong: Bool) -> [[NovelParsedSegment]] {
            var result: [[NovelParsedSegment]] = []
            var current: [NovelParsedSegment] = []

            func hasRichSegments(_ list: [NovelParsedSegment]) -> Bool {
                list.contains { seg in
                    switch seg {
                    case .ruby, .link, .pageJump: return true
                    default: return false
                    }
                }
            }

            func commitCurrent() {
                guard !current.isEmpty else { return }
                if !hasRichSegments(current) {
                    let combined = current.compactMap { seg -> String? in
                        if case let .text(s) = seg { return s }
                        return nil
                    }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        if splitLong && combined.count > NovelParagraphSplitter.defaultMaxParagraphChars {
                            for sentence in NovelParagraphSplitter.splitLongParagraph(combined) {
                                result.append([.text(sentence)])
                            }
                        } else {
                            result.append([.text(combined)])
                        }
                    }
                } else {
                    result.append(current)
                }
                current.removeAll(keepingCapacity: true)
            }

            for seg in segs {
                if case let .text(raw) = seg {
                    let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                    for (idx, lineSub) in lines.enumerated() {
                        if idx > 0 {
                            commitCurrent()
                        }
                        let lineStr = String(lineSub)
                        if !lineStr.isEmpty {
                            current.append(.text(lineStr))
                        }
                    }
                } else {
                    current.append(seg)
                }
            }
            commitCurrent()
            return result
        }

        for seg in segments {
            switch seg {
            case .text, .ruby, .link, .pageJump:
                inlineBuffer.append(seg)
            case .newPage:
                flushInline()
                pageIndex += 1
                if includePageDividers {
                    blocks.append(.pageBreak(id: nextID, pageNumber: pageIndex + 1))
                    nextID += 1
                }
            case let .chapter(title):
                flushInline()
                blocks.append(.chapter(id: nextID, title: title, pageIndex: pageIndex))
                nextID += 1
            case let .pixivImage(illustId, pIdx, previewURL):
                flushInline()
                blocks.append(.pixivImage(id: nextID, illustId: illustId, pageIndex: pIdx, previewURL: previewURL))
                nextID += 1
            case let .uploadedImage(imageId, url):
                flushInline()
                blocks.append(.uploadedImage(id: nextID, imageId: imageId, url: url))
                nextID += 1
            }
        }
        flushInline()
        return blocks
    }
}
