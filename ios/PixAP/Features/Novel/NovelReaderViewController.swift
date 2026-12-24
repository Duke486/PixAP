import CoreText
import PixAPCore
import SwiftUI
import UIKit

func novelReaderL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelReaderL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelReaderL10n(key, fallback: fallback), arguments: args)
}

/// Runs a CPU-heavy synchronous computation off-main while forwarding structured cancellation
/// immediately to the detached worker task so superseded pagination/parsing aborts at once.
private nonisolated func runCancellableDetached<T: Sendable>(
    priority: TaskPriority = .userInitiated,
    _ operation: @escaping @Sendable () -> T
) async -> T {
    let detached = Task.detached(priority: priority) {
        operation()
    }
    return await withTaskCancellationHandler {
        await detached.value
    } onCancel: {
        detached.cancel()
    }
}

// MARK: - Novel Reader Render Blocks

enum NovelRenderBlock: Identifiable, Equatable, Sendable {
    case chapter(id: Int, title: String, pageIndex: Int)
    case pageBreak(id: Int, pageNumber: Int)
    case prose(id: Int, segments: [NovelParsedSegment], plainText: String)
    case pixivImage(id: Int, illustId: Int, pageIndex: Int, previewURL: String?)
    case uploadedImage(id: Int, imageId: String, url: String)

    var id: Int {
        switch self {
        case let .chapter(id, _, _),
             let .pageBreak(id, _),
             let .prose(id, _, _),
             let .pixivImage(id, _, _, _),
             let .uploadedImage(id, _, _):
            return id
        }
    }
}

struct NovelBilingualPair: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let translated: String
    let original: String
    let isContinuation: Bool
    let translatedAttributed: NSAttributedString?
    let originalAttributed: NSAttributedString?
    let translatedHeight: CGFloat
    let originalHeight: CGFloat
}

// 用户决策：小说翻页模式必须按真实屏幕高度与字体排版精确分页（取消 Pixiv [newpage] 强制断页），段落按行精确跨页切分，单页铺满且无页内垂直滚动。
// 用户决策：翻页模式采用 CoreText 测量与绘制完全同源渲染，杜绝段落截断省略号与上下半行裁剪。
enum NovelPageSlice: Identifiable, Equatable, @unchecked Sendable {
    case chapter(
        id: String,
        sourceBlockID: Int,
        title: String,
        translatedTitle: String?,
        pageIndex: Int
    )
    case proseSlice(
        id: String,
        sourceBlockID: Int,
        text: String,
        originalText: String,
        translatedText: String?,
        isShowingTranslation: Bool,
        isContinuation: Bool,
        relativeOffset: Double,
        segments: [NovelParsedSegment],
        attributedSlice: NSAttributedString?,
        measuredHeight: CGFloat
    )
    case bilingualProseSlice(
        id: String,
        sourceBlockID: Int,
        pairs: [NovelBilingualPair],
        originalText: String,
        translatedText: String,
        relativeOffset: Double
    )
    case pixivImage(
        id: String,
        sourceBlockID: Int,
        illustId: Int,
        pageIndex: Int,
        previewURL: String?
    )
    case uploadedImage(
        id: String,
        sourceBlockID: Int,
        imageId: String,
        url: String
    )

    var id: String {
        switch self {
        case let .chapter(id, _, _, _, _),
             let .proseSlice(id, _, _, _, _, _, _, _, _, _, _),
             let .bilingualProseSlice(id, _, _, _, _, _),
             let .pixivImage(id, _, _, _, _),
             let .uploadedImage(id, _, _, _):
            return id
        }
    }

    var sourceBlockID: Int {
        switch self {
        case let .chapter(_, sourceBlockID, _, _, _),
             let .proseSlice(_, sourceBlockID, _, _, _, _, _, _, _, _, _),
             let .bilingualProseSlice(_, sourceBlockID, _, _, _, _),
             let .pixivImage(_, sourceBlockID, _, _, _),
             let .uploadedImage(_, sourceBlockID, _, _):
            return sourceBlockID
        }
    }

    var relativeOffset: Double {
        switch self {
        case let .proseSlice(_, _, _, _, _, _, _, relativeOffset, _, _, _),
             let .bilingualProseSlice(_, _, _, _, _, relativeOffset):
            return relativeOffset
        default:
            return 0.0
        }
    }
}

struct NovelRenderedPage: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let pixivPageNumber: Int
    let maxPixivPageNumber: Int
    let slices: [NovelPageSlice]
    let estimatedUsedHeight: CGFloat
    let hasImage: Bool

    var firstSourceBlockID: Int? {
        slices.first?.sourceBlockID
    }

    var sourceBlockIDs: [Int] {
        var seen = Set<Int>()
        var result: [Int] = []
        result.reserveCapacity(slices.count)
        for slice in slices {
            if seen.insert(slice.sourceBlockID).inserted {
                result.append(slice.sourceBlockID)
            }
        }
        return result
    }
}

struct NovelScrollAppendedEpisode: Identifiable {
    let id: Int // novelId
    let idOffset: Int
    let prevTitle: String?
    var novel: PixivNovel
    let webData: PixivNovelWebResponse
    let episodeOrder: Int?
    let blocks: [NovelRenderBlock]
}

struct NovelScrollBlockLocation {
    let novelId: Int
    let localBlockID: Int
    let episode: NovelScrollAppendedEpisode?
}

struct NovelJumpOrigin: Equatable {
    let pageIndex: Int
    let blockID: Int
    let relativeOffset: Double
    let label: String
}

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
    private static let lookBehindProseBlocks = 1
    private static let lookAheadProseBlocks = 2
    private static let maxWindowProseBlocks = 6
    private static let pagedLookAheadWindowMaxBlocks = 8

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

        let debounceNs = macViewportDebounceNs(hasExistingPagedOutput: isPagedMode && isReadingModeActive && !renderedPages.isEmpty)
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

    func updateViewport(size newSize: CGSize, safeAreaInsets newInsets: EdgeInsets) {
        scheduleViewportUpdate(size: newSize, safeAreaInsets: newInsets)
    }

    func updateViewportSize(_ newSize: CGSize) {
        scheduleViewportUpdate(size: newSize, safeAreaInsets: nil)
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
              cached.targetLanguage == settingsSnap.targetLanguage.rawValue else {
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

    private nonisolated static func buildPrebuiltContent(from web: PixivNovelWebResponse) -> PrebuiltNovelContent {
        let segments = NovelMarkupParser.parseSegments(from: web)
        let chapters = NovelMarkupParser.extractChapters(from: segments)
        let blocks = buildBlocks(from: segments, includePageDividers: true)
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
            cancelBackgroundPagination(); macSetCommittedPaginatedMetrics(nil)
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
        paginatedTranslatedChapters = nextPaginatedChapters; macSetCommittedPaginatedMetrics(committedMetrics)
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
            blocks = Self.buildBlocks(from: segments, includePageDividers: true)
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
               cached.targetLanguage == settingsSnap.targetLanguage.rawValue {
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
                    failedScrollAppendIDs.removeAll()
                    warmedDiskTranslationCacheNovelID = nil
                }
                errorMessage = nil
                cancelTranslations()
                let sampleWeb = sample.webData
                let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                    Self.buildPrebuiltContent(from: sampleWeb)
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
            let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                Self.buildPrebuiltContent(from: cachedWeb)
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
            let prebuilt = await runCancellableDetached(priority: .userInitiated) {
                Self.buildPrebuiltContent(from: web)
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
            let content = Self.buildPrebuiltContent(from: web)
            self.chapters = content.chapters
            builtBlocks = content.blocks
            self.pixivExplicitPageCount = content.pixivExplicitPageCount
        }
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
                paginatedTranslatedChapters = precomputed.paginatedTranslatedChapters; macSetCommittedPaginatedMetrics(metrics)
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
            self.macSetCommittedPaginatedMetrics(nil); self.renderedPages = []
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
        syncIdleTimer()
        if layoutChanged && isPagedMode && isReadingModeActive && !allBlocks.isEmpty {
            if !promoteAppendedScrollEpisodeIfNeededForPagedMode() {
                reloadLocalBookmarks()
                rebuildRenderedPages(preservingPosition: true)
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
        persistTypography(repaginate: isPagedMode)
        if isBilingualMode && showTranslation && TranslationService.shared.canTranslate {
            scheduleViewportTranslation(immediate: true)
        }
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
        let prebuilt = await runCancellableDetached(priority: .userInitiated) {
            Self.buildPrebuiltContent(from: targetWeb)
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
            let epBlocks = await runCancellableDetached(priority: .userInitiated) {
                let segments = NovelMarkupParser.parseSegments(from: nextWebData)
                return Self.buildBlocks(from: segments, includePageDividers: true, idOffset: idOffset)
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
            guard blockID > 0 else { return }
            Self.enqueueProgressOffsetSave(Double(blockID), forNovelId: novelId, store: store)
        } else {
            let rawBlockID = max(0, lastVisibleBlockID)
            guard rawBlockID > 0 else { return }
            let loc = resolveScrollBlockLocation(rawBlockID)
            let ratio = Double(max(1, loc.localBlockID)) / Double(max(1, allBlocks.count))
            NovelReadingProgressRatioStore.save(ratio: ratio, forNovelId: loc.novelId)
            if loc.episode != nil || loc.localBlockID > 1 { hasLocalProgress = true }
            if let ep = loc.episode { recordScrollHistoryIfNeeded(for: ep.novel) }
            else if let rootNovel = novel { updateSeriesLastReadIfNeeded(for: rootNovel, fallbackSeriesId: webData?.seriesId) }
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
        let hasFinderFolder = MacFinderSaveManager.shared.hasConfiguredFolder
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

                if hasFinderFolder {
                    try MacFinderSaveManager.writeToBookmarkedFolder(data: data, relativeFileName: fileName)
                    await MainActor.run {
                        NativeHUD.showSuccess(novelReaderL10n("novel_image_saved_finder", fallback: "已保存到访达目录"))
                    }
                    return
                }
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
        idOffset: Int = 0
    ) -> [NovelRenderBlock] {
        var blocks: [NovelRenderBlock] = []
        var nextID = idOffset + 1
        var inlineBuffer: [NovelParsedSegment] = []
        var pageIndex = 0

        func flushInline() {
            guard !inlineBuffer.isEmpty else { return }
            let chunks = splitInlineSegmentsIntoChunks(inlineBuffer, targetChars: 420)
            for chunk in chunks {
                let plain = chunk.map { seg -> String in
                    switch seg {
                    case let .text(s): return s
                    case let .ruby(base, _): return base
                    case let .link(title, _): return title
                    case let .pageJump(n): return novelReaderL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", n)
                    default: return ""
                    }
                }.joined()
                if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.prose(id: nextID, segments: chunk, plainText: plain))
                    nextID += 1
                }
            }
            inlineBuffer.removeAll(keepingCapacity: true)
        }

        /// Splits long contiguous inline segments on paragraph/newline boundaries into ~420-char blocks
        /// so `LazyVStack` virtualizes smoothly at 120 FPS and viewport-bounded AI translation never
        /// dumps an entire 20k-char chapter into a single TextKit view or API call.
        func splitInlineSegmentsIntoChunks(_ segs: [NovelParsedSegment], targetChars: Int) -> [[NovelParsedSegment]] {
            var result: [[NovelParsedSegment]] = []
            var current: [NovelParsedSegment] = []
            var currentChars = 0

            func commitCurrent() {
                guard !current.isEmpty else { return }
                result.append(current)
                current.removeAll(keepingCapacity: true)
                currentChars = 0
            }

            for seg in segs {
                if case let .text(raw) = seg {
                    let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
                    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                    var pieceBuffer = ""
                    for (idx, lineSub) in lines.enumerated() {
                        let lineStr = String(lineSub)
                        let hasNewline = idx < lines.count - 1
                        let addition = hasNewline ? (lineStr + "\n") : lineStr
                        pieceBuffer.append(addition)
                        currentChars += addition.count

                        let isParagraphBreak = hasNewline && lineStr.trimmingCharacters(in: .whitespaces).isEmpty
                        if currentChars >= targetChars && (hasNewline || isParagraphBreak) {
                            let trimmedPiece = pieceBuffer.trimmingCharacters(in: .newlines)
                            if !trimmedPiece.isEmpty {
                                current.append(.text(trimmedPiece))
                            }
                            pieceBuffer.removeAll(keepingCapacity: true)
                            commitCurrent()
                        }
                    }
                    if !pieceBuffer.isEmpty {
                        current.append(.text(pieceBuffer))
                    }
                } else {
                    current.append(seg)
                    switch seg {
                    case let .ruby(base, _): currentChars += base.count
                    case let .link(title, _): currentChars += title.count
                    case .pageJump: currentChars += 8
                    default: break
                    }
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

// MARK: - Novel Reader UIViewController (Hosts SwiftUI + TextKit 2 + Mac Keyboard Shortcuts)

@MainActor
final class NovelReadingEdgeExitState: ObservableObject {
    @Published var isDragging = false
    @Published var offsetX: CGFloat = 0
    @Published var containerWidth: CGFloat = 393
    @Published var exitCommitTick: UInt64 = 0
    var hasPresentedSheet = false
}

final class NovelReaderViewController: UIViewController,
    UIGestureRecognizerDelegate,
    PixAPEdgeSwipeBackControlling {
    let viewModel: NovelReaderViewModel
    private let startWithSettingsSheet: Bool
    let startWithChromeHidden: Bool
    private var hostingController: UIHostingController<NovelReaderRootView>?
    private var commentsTransition: PadBottomGlassSheetTransition?
    let readingEdgeExitState = NovelReadingEdgeExitState()
    var isOverviewScrolledToTop = true
    var zoomSourceProvider: (() -> UIView?)?
    var zoomEdgeGate: PixAPZoomEdgeHotZoneGateGesture?
    let zoomEdgeDismissDriver = PixAPZoomEdgeDismissDriver()
    private var readingExitEdgePan: UIScreenEdgePanGestureRecognizer?
    private var readingExitSettleTask: Task<Void, Never>?
    let floatingBackButton = UIButton(type: .system)
    var isReaderChromeHidden = false
    // 用户决策：阅读器状态栏时钟与电量监听统一绑定 VC 生命周期并由 NovelStatusClockLease.deinit 兜底关闭，消除后台离屏页多余定时唤醒与电池监听泄漏。
    private let statusClockLease = NovelStatusClockLease()

    // 用户决策：小说正文阅读态左边缘右滑先退回小说详情页，在小说详情页再左边缘右滑才退出整个阅读器。
    var allowsEdgeSwipeBack: Bool {
        !viewModel.isReadingModeActive
    }

    init(
        novelId: Int,
        preloadedNovel: PixivNovel? = nil,
        startInReader: Bool = false,
        initialPage: Int? = nil,
        startWithSettingsSheet: Bool = false,
        startWithChromeHidden: Bool = false,
        allowAI: Bool = false,
        ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)? = nil
    ) {
        self.viewModel = NovelReaderViewModel(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            startInReader: startInReader,
            initialPage: initialPage,
            allowAI: allowAI,
            ephemeralSample: ephemeralSample
        )
        self.startWithSettingsSheet = startWithSettingsSheet
        self.startWithChromeHidden = startWithChromeHidden
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        configureEdgeSwipeBack()

        let rootView = NovelReaderRootView(
            viewModel: viewModel,
            edgeExitState: readingEdgeExitState,
            initialShowSettingsSheet: startWithSettingsSheet,
            initialChromeHidden: startWithChromeHidden,
            onClose: { [weak self] in self?.handleClose() },
            onOpenAuthor: { [weak self] userId in self?.openAuthor(userId) },
            onOpenSeries: { [weak self] seriesId in self?.openSeries(seriesId) },
            onOpenNovel: { [weak self] nextId in self?.switchToNovel(nextId) },
            onOpenArtwork: { [weak self] illustId in self?.openArtwork(illustId) },
            onOpenTag: { [weak self] tag in self?.openNovelTag(tag) },
            onOpenComments: { [weak self] in self?.presentComments() },
            onShare: { [weak self] in self?.shareNovel() },
            onImmersiveStatusBarChanged: { [weak self] enabled in
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.statusClockLease.setActive(enabled)
            },
            onOverviewScrollTopChanged: { [weak self] in self?.isOverviewScrolledToTop = $0 },
            onChromeVisualStateChanged: { [weak self] chromeHidden in
                self?.syncFloatingBackButton(chromeHidden: chromeHidden, animated: true)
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
        self.hostingController = host
        installFloatingBackButton()
        installReadingExitEdgePan()
        installOverviewZoomEdgeGateIfNeeded()
    }

    private func installReadingExitEdgePan() {
        let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleReadingExitEdgePan(_:)))
        edgePan.edges = .left
        edgePan.cancelsTouchesInView = true
        edgePan.delaysTouchesBegan = false
        edgePan.delegate = self
        view.addGestureRecognizer(edgePan)
        readingExitEdgePan = edgePan
    }

    private func canBeginReadingExitEdgePan() -> Bool {
        viewModel.isReadingModeActive
            && !viewModel.isLoading
            && viewModel.errorMessage == nil
            && !readingEdgeExitState.hasPresentedSheet
            && presentedViewController == nil
            && transitionCoordinator == nil
            && (navigationController?.transitionCoordinator == nil)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if isTouchInsideControl(touch) { return false }
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture {
            return gate.evaluateTouch(touch)
        }
        if gestureRecognizer === readingExitEdgePan {
            return canBeginReadingExitEdgePan() && touch.location(in: view).y > view.safeAreaInsets.top + 64
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture { return gate.matchesInwardDirection(in: view) }
        guard gestureRecognizer === readingExitEdgePan, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else { return true }
        guard canBeginReadingExitEdgePan() else { return false }
        let vel = pan.velocity(in: view), tr = pan.translation(in: view)
        let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
        let dx = useVel ? vel.x : tr.x, dy = useVel ? vel.y : tr.y
        return dx > 0 && dx >= abs(dy) * 0.8
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === zoomEdgeGate
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === zoomEdgeGate, other !== gestureRecognizer, other.view?.isDescendant(of: view) == true {
            return other is UIPanGestureRecognizer
        }
        guard gestureRecognizer === readingExitEdgePan, other !== gestureRecognizer, canBeginReadingExitEdgePan() else { return false }
        return other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
    }

    @objc private func handleReadingExitEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        let width = max(1, view.bounds.width)
        let dx = max(0, pan.translation(in: view).x)
        let vx = pan.velocity(in: view).x

        switch pan.state {
        case .began:
            readingExitSettleTask?.cancel(); readingExitSettleTask = nil
            readingEdgeExitState.containerWidth = width; readingEdgeExitState.isDragging = true; readingEdgeExitState.offsetX = min(width, dx)
            floatingBackButton.transform = CGAffineTransform(translationX: readingEdgeExitState.offsetX, y: 0)
        case .changed:
            readingEdgeExitState.containerWidth = width; readingEdgeExitState.offsetX = min(width, dx)
            floatingBackButton.transform = CGAffineTransform(translationX: readingEdgeExitState.offsetX, y: 0)

        case .ended, .cancelled, .failed:
            let shouldCommit = pan.state == .ended && (dx > width * 0.28 || vx > 650)
            readingExitSettleTask?.cancel()
            if shouldCommit {
                isOverviewScrolledToTop = true
                if UIAccessibility.isReduceMotionEnabled {
                    readingEdgeExitState.exitCommitTick &+= 1; readingEdgeExitState.isDragging = false; readingEdgeExitState.offsetX = 0
                    syncFloatingBackButton(chromeHidden: false, animated: false)
                } else {
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) { readingEdgeExitState.offsetX = width }
                    UIView.animate(withDuration: 0.22) { self.floatingBackButton.transform = CGAffineTransform(translationX: width, y: 0) }
                    readingExitSettleTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 230_000_000)
                        guard let self, !Task.isCancelled else { return }
                        self.readingEdgeExitState.exitCommitTick &+= 1; self.readingEdgeExitState.isDragging = false; self.readingEdgeExitState.offsetX = 0
                        self.syncFloatingBackButton(chromeHidden: false, animated: false); self.readingExitSettleTask = nil
                    }
                }
            } else {
                if UIAccessibility.isReduceMotionEnabled {
                    readingEdgeExitState.offsetX = 0; readingEdgeExitState.isDragging = false
                    syncFloatingBackButton(chromeHidden: isReaderChromeHidden, animated: false)
                } else {
                    withAnimation(.spring(duration: 0.28, bounce: 0.08)) { readingEdgeExitState.offsetX = 0 }
                    UIView.animate(withDuration: 0.28) {
                        self.floatingBackButton.transform = self.isReaderChromeHidden ? CGAffineTransform(translationX: 0, y: -24) : .identity
                    }
                    readingExitSettleTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 290_000_000)
                        guard let self, !Task.isCancelled else { return }
                        if self.readingEdgeExitState.offsetX <= 0.5 {
                            self.readingEdgeExitState.isDragging = false; self.syncFloatingBackButton(chromeHidden: self.isReaderChromeHidden, animated: false)
                        }
                        self.readingExitSettleTask = nil
                    }
                }
            }

        default:
            break
        }
    }

    private func configureEdgeSwipeBack() {
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil && preferredTransition == nil)
        } else if preferredTransition == nil { enableModalEdgeSwipeBack() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewModel.isReaderVisible = true
        configureEdgeSwipeBack()
        if !viewModel.isPagedMode && viewModel.lastFailedScrollAppendNovelId != nil {
            viewModel.appendNextScrollEpisodeIfNeeded()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncHostGeometryToViewModel()
        becomeFirstResponder()
        viewModel.syncIdleTimer()
        statusClockLease.setActive(viewModel.showImmersiveStatusBar)
        if viewModel.showTranslation && !viewModel.isLoading {
            viewModel.scheduleViewportTranslation(immediate: true)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncHostGeometryToViewModel()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        syncHostGeometryToViewModel()
    }

    private func syncHostGeometryToViewModel() {
        let size = view.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 100, size.height > 100 else { return }
        let ui = view.safeAreaInsets
        let insets = EdgeInsets(
            top: max(0, ui.top),
            leading: max(0, ui.left),
            bottom: max(0, ui.bottom),
            trailing: max(0, ui.right)
        )
        viewModel.scheduleViewportUpdate(size: size, safeAreaInsets: insets)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewModel.isReaderVisible = false
        readingExitSettleTask?.cancel()
        readingExitSettleTask = nil
        readingEdgeExitState.isDragging = false
        readingEdgeExitState.offsetX = 0
        UIApplication.shared.isIdleTimerDisabled = false
        statusClockLease.setActive(false)
        viewModel.saveLocalReadingProgress()
        if isMovingFromParent || isBeingDismissed || (navigationController?.isBeingDismissed ?? false) {
            viewModel.cancelEpisodeTasks()
            viewModel.cancelTranslations()
        } else {
            viewModel.cancelScrollAppendRetry()
            viewModel.pauseActiveProseTranslation()
        }
    }

    // MARK: - Mac Catalyst & Hardware Keyboard Shortcuts

    override var keyCommands: [UIKeyCommand]? {
        #if targetEnvironment(macCatalyst)
        return buildMacKeyCommands()
        #else
        [
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_close_reader", fallback: "关闭阅读器"), action: #selector(handleClose), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_prev_page_or_episode", fallback: "上一页 / 上一话"), action: #selector(handlePreviousKey), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_next_page_or_episode", fallback: "下一页 / 下一话"), action: #selector(handleNextKey), input: UIKeyCommand.inputRightArrow, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_bookmark_novel", fallback: "收藏小说"), action: #selector(handleBookmarkKey), input: "l", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_sync_cloud_marker", fallback: "同步云端书签"), action: #selector(handleSavePositionKey), input: "s", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_increase_font", fallback: "增大字号"), action: #selector(handleIncreaseFontKey), input: "+", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_decrease_font", fallback: "减小字号"), action: #selector(handleDecreaseFontKey), input: "-", modifierFlags: .command),
        ]
        #endif
    }

    @objc func handleClose() {
        guard !isBeingDismissed, !(navigationController?.isBeingDismissed ?? false) else { return }
        statusClockLease.setActive(false); viewModel.saveLocalReadingProgress()
        viewModel.cancelEpisodeTasks(); viewModel.cancelTranslations()
        if let nav = navigationController, nav.viewControllers.count > 1 { nav.popViewController(animated: true) }
        else { (navigationController ?? self).dismiss(animated: true) }
    }

    @objc func handlePreviousKey() {
        if viewModel.isReadingModeActive && viewModel.isPagedMode {
            if viewModel.canGoToPreviousPage {
                viewModel.requestAnimatedPageTurn(direction: -1)
                return
            }
            if viewModel.prevViewableEpisode != nil {
                viewModel.triggerSeamlessEpisodeSwitch(direction: -1)
                return
            }
        }
        if !macSkipsSeriesSwitchOnArrowKey, let prev = viewModel.webData?.seriesNavigation?.prevNovel, prev.viewable {
            switchToNovel(prev.id)
        }
    }

    @objc func handleNextKey() {
        if viewModel.isReadingModeActive && viewModel.isPagedMode {
            if viewModel.canGoToNextPage {
                viewModel.requestAnimatedPageTurn(direction: 1)
                return
            }
            if viewModel.nextViewableEpisode != nil {
                viewModel.triggerSeamlessEpisodeSwitch(direction: 1)
                return
            }
        }
        if !macSkipsSeriesSwitchOnArrowKey, let next = viewModel.webData?.seriesNavigation?.nextNovel, next.viewable {
            switchToNovel(next.id)
        }
    }

    @objc func handleBookmarkKey() {
        Task { await viewModel.toggleBookmark() }
    }

    @objc func handleSavePositionKey() {
        Task { await viewModel.toggleCloudMarker() }
    }

    @objc func handleIncreaseFontKey() {
        viewModel.adjustFontSize(delta: 2)
    }

    @objc func handleDecreaseFontKey() {
        viewModel.adjustFontSize(delta: -2)
    }

    private func openAuthor(_ userId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        PixAPProfileZoomPresenter.present(UserProfileViewController(userId: userId), userId: userId, from: self)
    }

    private func openSeries(_ seriesId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let vc = NovelSeriesViewController(seriesId: seriesId, allowAI: viewModel.allowAI)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func switchToNovel(_ nextId: Int) {
        guard let nav = navigationController, nav.topViewController === self else { return }
        let performReplace = { [weak self, weak nav] in
            guard let self, let nav, nav.topViewController === self else { return }
            self.viewModel.saveLocalReadingProgress()
            self.viewModel.saveCurrentEpisodeTranslationSnapshot()
            self.viewModel.cacheCurrentEpisodeForQuickReturnIfNeeded()
            let keepReading = self.viewModel.isReadingModeActive
            self.viewModel.cancelEpisodeTasks()
            self.viewModel.cancelTranslations()
            let debugSample = DebugNovelSamples.ephemeralEpisode(forNovelId: nextId)
            let vc = NovelReaderViewController(
                novelId: nextId,
                preloadedNovel: debugSample?.novel,
                startInReader: keepReading,
                allowAI: self.viewModel.allowAI,
                ephemeralSample: debugSample
            )
            vc.zoomSourceProvider = self.zoomSourceProvider
            // 用户决策：上下话及目录同级切话为原地替换而非新增导航层级，禁止播放侧入推栈动画，改用轻量原地淡入过渡。
            var stack = nav.viewControllers
            if !stack.isEmpty { stack.removeLast() }
            stack.append(vc)
            if UIAccessibility.isReduceMotionEnabled {
                nav.setViewControllers(stack, animated: false)
            } else {
                UIView.transition(with: nav.view, duration: 0.18, options: [.transitionCrossDissolve, .allowAnimatedContent]) {
                    nav.setViewControllers(stack, animated: false)
                }
            }
        }
        if let presented = nav.presentedViewController ?? presentedViewController {
            // Avoid double-dismissing an already-dismissing SwiftUI sheet: calling `self.dismiss`
            // while a child presentation is dismissing forwards up to `nav.presentingViewController`
            // and closes the entire Novel modal back to the More page.
            if presented.isBeingDismissed {
                if let coordinator = presented.transitionCoordinator {
                    coordinator.animate(alongsideTransition: nil) { _ in
                        DispatchQueue.main.async(execute: performReplace)
                    }
                } else {
                    DispatchQueue.main.async(execute: performReplace)
                }
            } else {
                presented.dismiss(animated: false, completion: performReplace)
            }
        } else {
            performReplace()
        }
    }

    private var isOpeningEmbeddedArtwork = false

    private func openArtwork(_ illustId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        guard !isOpeningEmbeddedArtwork, presentedViewController == nil else { return }
        isOpeningEmbeddedArtwork = true
        Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in self?.isOpeningEmbeddedArtwork = false }
            }
            do {
                let illust = try await PixAPRuntime.shared.api.getIllustDetail(id: illustId)
                let card = await MainActor.run { NativeCoreService.shared.cardItem(from: illust) }
                await MainActor.run { [weak self] in
                    guard let self,
                          self.viewIfLoaded?.window != nil,
                          !self.isBeingDismissed,
                          self.presentedViewController == nil else { return }
                    let pager = ArtworkPagerViewController(
                        items: [card],
                        initialIndex: 0,
                        nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
                        zoomSource: nil
                    )
                    pager.modalPresentationStyle = .fullScreen
                    self.present(pager, animated: true)
                }
            } catch {
                await MainActor.run {
                    NativeHUD.showError(novelReaderL10nFormat("novel_open_artwork_failed_format", fallback: "无法打开插画 #%d", illustId))
                }
            }
        }
    }

    private func openNovelTag(_ tag: String) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        SearchResultViewController.pendingInitialDomainIndex = 2
        let vc = SearchResultViewController(word: tag)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func presentComments() {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let activeNovel = viewModel.effectiveActiveNovel
        let ctx = TranslationContext(
            artworkTitle: activeNovel?.title,
            knownTags: activeNovel?.tags.map(\.name) ?? [],
            isR18: activeNovel?.isR18 ?? false
        )
        let commentsVC = ArtworkCommentsSheetController(
            artworkID: viewModel.effectiveActiveNovelId,
            translationContext: ctx,
            isNovel: true
        )
        let nav = UINavigationController(rootViewController: commentsVC)
        nav.view.backgroundColor = .clear
        if UIDevice.current.isPadOrMac {
            let transition = PadBottomGlassSheetTransition(preferredWidth: 520)
            self.commentsTransition = transition
            nav.modalPresentationStyle = .custom
            nav.transitioningDelegate = transition
        } else {
            nav.modalPresentationStyle = .pageSheet
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            }
        }
        present(nav, animated: true)
    }

    private func shareNovel() {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let activeId = viewModel.effectiveActiveNovelId
        let link = "https://www.pixiv.net/novel/show.php?id=\(activeId)"
        let title = viewModel.effectiveActiveNovel?.title ?? novelReaderL10n("novel_default_share_title", fallback: "Pixiv 小说")
        let av = UIActivityViewController(activityItems: ["\(title)\n\(link)"], applicationActivities: nil)
        if let pop = av.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: 72, width: 1, height: 1)
        }
        present(av, animated: true)
    }
}

// MARK: - SwiftUI Reader Surface

private enum NovelReaderCopy {
    static func illustLabel(_ id: Int) -> String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Artwork #\(id)"
        case .ja: return "イラスト #\(id)"
        case .ko: return "일러스트 #\(id)"
        case .zhTW: return "插畫 #\(id)"
        case .zhCN: return "插画 #\(id)"
        }
    }

    static var tapToViewArtwork: String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Tap to view"
        case .ja: return "タップして表示"
        case .ko: return "탭하여 보기"
        case .zhTW: return "輕點查看作品"
        case .zhCN: return "轻点查看作品"
        }
    }

    static var saveImage: String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Save Image"
        case .ja: return "画像を保存"
        case .ko: return "이미지 저장"
        case .zhTW: return "儲存插圖"
        case .zhCN: return "保存插图"
        }
    }

    static var twoColumnLabel: String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Two-Column"
        case .ja: return "見開き表示"
        case .ko: return "두 쪽 보기"
        case .zhTW: return "雙欄閱讀"
        case .zhCN: return "双栏阅读"
        }
    }

    static func singlePageLabel(_ page: Int) -> String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Page \(page)"
        case .ja: return "\(page) ページ"
        case .ko: return "\(page) 페이지"
        case .zhTW: return "第 \(page) 頁"
        case .zhCN: return "第 \(page) 页"
        }
    }

    static func totalPagesLabel(_ total: Int) -> String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "\(total) pages"
        case .ja: return "全 \(total) ページ"
        case .ko: return "총 \(total) 페이지"
        case .zhTW: return "共 \(total) 頁"
        case .zhCN: return "共 \(total) 页"
        }
    }

    static func pageFractionLabel(_ page: Int, total: Int) -> String {
        switch PixAPRuntime.shared.settings.language {
        case .enUS: return "Page \(page) / \(total)"
        case .ja: return "\(page) / \(total) ページ"
        case .ko: return "\(page) / \(total) 페이지"
        case .zhTW: return "第 \(page) / \(total) 頁"
        case .zhCN: return "第 \(page) / \(total) 页"
        }
    }
}

private struct NovelReaderRootView: View {
    @ObservedObject var viewModel: NovelReaderViewModel
    @ObservedObject var edgeExitState: NovelReadingEdgeExitState
    @ObservedObject private var fontManager = NovelFontManager.shared
    @Environment(\.colorScheme) private var systemColorScheme
    var initialShowSettingsSheet: Bool = false
    var initialChromeHidden: Bool = false
    let onClose: () -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSeries: (Int) -> Void
    let onOpenNovel: (Int) -> Void
    let onOpenArtwork: (Int) -> Void
    let onOpenTag: (String) -> Void
    let onOpenComments: () -> Void
    let onShare: () -> Void
    let onImmersiveStatusBarChanged: (Bool) -> Void
    var onOverviewScrollTopChanged: ((Bool) -> Void)? = nil
    var onChromeVisualStateChanged: ((Bool) -> Void)? = nil

    @State private var showSettingsSheet = false
    @State private var showTOCSheet = false
    @State private var pendingTOCOpenNovelId: Int?
    @State private var showSearchSheet = false
    @State private var lastSearchQuery: String = ""
    @State private var tocSelectedTab = 0 // 0=目录(系列+章节), 1=页面, 2=书签
    @State private var pendingExternalURL: URL?
    @State private var chromeHidden: Bool = false
    @State private var didApplyInitialChromeState = false
    @State private var pageTurnFeedback: String?
    @State private var pageTurnFeedbackTask: Task<Void, Never>?
    @State private var stageTurnRequest = NovelCurlTurnRequest()
    @State private var stageResetToken: UInt64 = 0
    @State private var curlTurnRequest = NovelCurlTurnRequest()
    @State private var isScrubbingProgress = false
    @State private var scrubFraction: Double = 0
    @State private var screenBrightness: Double = 0.5

    private var effectiveReaderDark: Bool {
        switch viewModel.readerTheme {
        case .night: return true
        case .paper, .sepia, .sage: return false
        case .auto: return systemColorScheme == .dark
        }
    }

    private var activeBackgroundColor: Color {
        viewModel.isReadingModeActive
            ? viewModel.readerTheme.backgroundColor
            : Color.pixapGroupedBackground
    }

    private var cardSurfaceColor: Color {
        viewModel.isReadingModeActive
            ? viewModel.readerTheme.surfaceColor
            : Color.pixapCardBackground
    }

    private var pageRangeLabel: String {
        if viewModel.isTwoColumnSpreadActive, let right = viewModel.currentRightPage {
            return "\(viewModel.currentPageIndex + 1)-\(right.id + 1) / \(viewModel.totalPages)"
        }
        return "\(viewModel.currentPageIndex + 1) / \(viewModel.totalPages)"
    }

    private func previewPageRangeLabel(for fraction: Double) -> String {
        let total = viewModel.totalPages
        let clamped = min(max(0.0, fraction), 1.0)
        let rawIdx = Int((clamped * Double(max(0, total - 1))).rounded())
        if viewModel.isTwoColumnSpreadActive {
            let leftIdx = rawIdx - (rawIdx % 2)
            if leftIdx + 1 < total {
                return "\(leftIdx + 1)-\(leftIdx + 2) / \(total)"
            }
            return "\(min(leftIdx + 1, total)) / \(total)"
        }
        return "\(min(rawIdx + 1, total)) / \(total)"
    }

    private func readCurrentScreenBrightness() -> Double {
        #if !targetEnvironment(macCatalyst)
        if let screen = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen {
            return Double(screen.brightness)
        }
        #endif
        return 0.5
    }

    private func applyScreenBrightness(_ value: Double) {
        #if !targetEnvironment(macCatalyst)
        if let screen = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen {
            screen.brightness = CGFloat(min(max(value, 0.05), 1.0))
        }
        #endif
    }

    private func resetPageTurnDragState() {
        stageResetToken &+= 1
    }

    private func performAnimatedPageTurn(
        direction: Int,
        pageWidth _: CGFloat,
        velocityX _: CGFloat = 0,
        fromDrag _: Bool = false
    ) {
        guard direction != 0 else { return }
        if viewModel.pageTurnStyle == .curl {
            curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: direction)
            return
        }
        stageTurnRequest = NovelCurlTurnRequest(token: stageTurnRequest.token &+ 1, direction: direction)
    }

    private func animateToNextPage(pageWidth: CGFloat) {
        performAnimatedPageTurn(direction: 1, pageWidth: pageWidth)
    }

    private func animateToPreviousPage(pageWidth: CGFloat) {
        performAnimatedPageTurn(direction: -1, pageWidth: pageWidth)
    }

    private func showPageTurnHUD() {
        let text = pageRangeLabel
        pageTurnFeedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            pageTurnFeedback = text
        }
        pageTurnFeedbackTask = Task {
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.22)) {
                    pageTurnFeedback = nil
                }
            }
        }
    }

    var body: some View {
        let isInteractiveReadingExit = viewModel.isReadingModeActive
            && !viewModel.isLoading
            && viewModel.errorMessage == nil
            && edgeExitState.isDragging
        let exitProgress = isInteractiveReadingExit
            ? min(max(0, edgeExitState.offsetX / max(1, edgeExitState.containerWidth)), 1)
            : 0

        ZStack(alignment: .top) {
            if isInteractiveReadingExit {
                ZStack(alignment: .top) {
                    Color.pixapGroupedBackground
                        .ignoresSafeArea()
                    novelDetailSurface
                }
                .offset(x: -edgeExitState.containerWidth * 0.25 * (1 - exitProgress))
                .allowsHitTesting(false)

                Color.black
                    .opacity(0.22 * (1 - exitProgress))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            ZStack(alignment: .top) {
                activeBackgroundColor
                    .ignoresSafeArea()

                if viewModel.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(novelReaderL10n("novel_loading_text", fallback: "正在载入小说…"))
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text(novelReaderL10n("board_load_failed", fallback: "加载失败"))
                            .font(.headline)
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button(novelReaderL10n("retry", fallback: "重试")) {
                            Task { await viewModel.load(force: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if viewModel.isReadingModeActive {
                    readerScrollContent
                } else {
                    novelDetailSurface
                }

                if !viewModel.isReadingModeActive || !chromeHidden {
                    topFloatingChrome
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(21)
                }

                if viewModel.isReadingModeActive && !viewModel.isLoading && viewModel.errorMessage == nil && !chromeHidden {
                    VStack {
                        Spacer()
                        bottomReaderDock
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
                }

                if let tip = viewModel.seamlessTipMessage, viewModel.isReadingModeActive {
                    NovelSeamlessEpisodeTipPill(message: tip, systemImage: viewModel.seamlessTipIcon)
                        .padding(.top, chromeHidden ? 16 : 62)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(25)
                }

                if let origin = viewModel.jumpReturnOrigin,
                   viewModel.isReadingModeActive && !viewModel.isLoading && viewModel.errorMessage == nil {
                    VStack {
                        Spacer()
                        NovelJumpReturnCapsule(
                            originLabel: origin.label,
                            onReturn: {
                                resetPageTurnDragState()
                                viewModel.returnToJumpOrigin()
                            },
                            onDismiss: {
                                viewModel.dismissJumpReturn()
                            }
                        )
                        .padding(.bottom, chromeHidden ? 44 : 132)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(24)
                }

                if let feedback = pageTurnFeedback, viewModel.isReadingModeActive, chromeHidden, viewModel.jumpReturnOrigin == nil {
                    VStack {
                        Spacer()
                        Text(feedback)
                            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .padding(.bottom, 28)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .offset(x: isInteractiveReadingExit ? edgeExitState.offsetX : 0)
            .shadow(
                color: isInteractiveReadingExit ? Color.black.opacity(0.22 * (1 - exitProgress)) : .clear,
                radius: isInteractiveReadingExit ? 16 : 0,
                x: isInteractiveReadingExit ? -4 : 0,
                y: 0
            )
        }
        .preferredColorScheme(viewModel.isReadingModeActive ? viewModel.readerTheme.preferredColorScheme : nil)
        .onAppear {
            edgeExitState.hasPresentedSheet = showSettingsSheet || showTOCSheet || showSearchSheet
        }
        .onChange(of: edgeExitState.exitCommitTick) { _, _ in
            showSettingsSheet = false; showTOCSheet = false; showSearchSheet = false; chromeHidden = false
            onOverviewScrollTopChanged?(true)
            withAnimation(.easeInOut(duration: 0.2)) { viewModel.exitReadingToDetail() }
            onChromeVisualStateChanged?(false)
        }
        .onChange(of: chromeHidden) { _, nextHidden in onChromeVisualStateChanged?(nextHidden) }
        .onChange(of: viewModel.readerTheme) { _, _ in onChromeVisualStateChanged?(chromeHidden) }
        .onChange(of: showSettingsSheet) { _, _ in
            edgeExitState.hasPresentedSheet = showSettingsSheet || showTOCSheet || showSearchSheet
        }
        .onChange(of: showTOCSheet) { _, _ in
            edgeExitState.hasPresentedSheet = showSettingsSheet || showTOCSheet || showSearchSheet
        }
        .onChange(of: showSearchSheet) { _, _ in
            edgeExitState.hasPresentedSheet = showSettingsSheet || showTOCSheet || showSearchSheet
        }
        .task {
            screenBrightness = readCurrentScreenBrightness()
            if initialChromeHidden && !didApplyInitialChromeState {
                didApplyInitialChromeState = true
                chromeHidden = true
            }
            await viewModel.load()
            if initialShowSettingsSheet {
                showSettingsSheet = true
            }
        }
        .onChange(of: viewModel.showImmersiveStatusBar) { _, enabled in
            onImmersiveStatusBarChanged(enabled)
        }
        .onChange(of: viewModel.isReadingModeActive) { _, isActive in
            if !isActive {
                showSettingsSheet = false
                showTOCSheet = false
                pendingTOCOpenNovelId = nil
                showSearchSheet = false
                onOverviewScrollTopChanged?(true)
            }
            onChromeVisualStateChanged?(chromeHidden)
        }
        .onDisappear {
            // 用户决策：翻译与预载任务生命周期统一由 NovelReaderViewController.viewWillDisappear（区分永久退出与临时遮挡）及 deinit 管理，避免看图/点标签返回后清空已译状态。
            showSettingsSheet = false
        }
        // 用户决策：阅读器设置与目录弹窗在 iPhone 与 iPad 上均居中底部弹出（禁止左右停靠侧栏），并保持模态交互防穿透。
        .sheet(isPresented: $showSettingsSheet) {
            readerTypographySheet
                .presentationSizing(.form)
                .presentationDetents([.height(UIDevice.current.isPadOrMac ? 565 : 590), .large])
                .presentationBackgroundInteraction(.disabled)
                .presentationDragIndicator(.visible).macSheetSize(width: 520, height: 600)
                .onAppear {
                    screenBrightness = readCurrentScreenBrightness()
                    fontManager.refreshInstalledChoices()
                    fontManager.reactivatePersistedFontsIfNeeded()
                }
        }
        .sheet(isPresented: $showTOCSheet, onDismiss: {
            if let targetId = pendingTOCOpenNovelId {
                pendingTOCOpenNovelId = nil
                onOpenNovel(targetId)
            }
        }) {
            tocSheet
                .presentationSizing(.form)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible).macSheetSize(width: 560, height: 660)
        }
        .sheet(isPresented: $showSearchSheet) {
            NovelInTextSearchSheet(
                initialQuery: lastSearchQuery,
                onSearch: { query in
                    viewModel.searchInText(query)
                },
                onSelectMatch: { match, query in
                    lastSearchQuery = query
                    showSearchSheet = false
                    resetPageTurnDragState()
                    viewModel.jumpToSearchMatch(match)
                },
                onClose: {
                    showSearchSheet = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible).macFormSheetSize(width: 560, height: 640)
        }
        .alert(
            novelReaderL10n("novel_open_external_link_title", fallback: "打开外部链接"),
            isPresented: Binding(
                get: { pendingExternalURL != nil },
                set: { if !$0 { pendingExternalURL = nil } }
            ),
            presenting: pendingExternalURL
        ) { url in
            Button(novelReaderL10n("open_action", fallback: "打开")) {
                UIApplication.shared.open(url)
            }
            Button(novelReaderL10n("cancel", fallback: "取消"), role: .cancel) {}
        } message: { url in
            Text(url.absoluteString)
        }
    }

    private var topFloatingChrome: some View {
        let isWide = UIDevice.current.isPadOrMac
        return HStack(spacing: 8) {
            // Leading slot reserved for NovelReaderViewController's native UIKit glass back UIButton
            // so taps are never dropped by SwiftUI re-renders, UIPageViewController, or edge-pan gestures.
            Color.clear
                .frame(width: 40, height: 40)
                .allowsHitTesting(false)

            if viewModel.isReadingModeActive, let novel = viewModel.novel {
                let scrollActive = (!viewModel.isPagedMode ? viewModel.activeScrollNovelTitle : nil)
                let titleText = scrollActive ?? ((viewModel.showTranslation ? viewModel.translatedTitle : nil) ?? novel.title)
                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
            }

            Spacer(minLength: 4)

            if viewModel.canShowAITranslate && !viewModel.isLoading && viewModel.errorMessage == nil {
                let isActive = viewModel.showTranslation
                Button {
                    viewModel.toggleAITranslation()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isTranslating {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Color.accentColor)
                        } else {
                            PixAPTranslateIcon(size: 14.5, lineWidth: 1.45)
                        }
                        if isWide {
                            Text(novelReaderL10n(isActive ? "novel_preview_translated" : "novel_translate_short_button", fallback: isActive ? "译文" : "AI 译"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(isActive ? Color.accentColor : .primary)
                    .padding(.horizontal, isWide ? 12 : 0)
                    .frame(minWidth: 40, minHeight: 40)
                    .background(
                        isActive ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isActive ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .contentShape(Capsule())
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel(novelReaderL10n(isActive ? "novel_switch_to_original_a11y" : "novel_enable_translation_a11y", fallback: isActive ? "切换为原文" : "开启翻译"))
                .accessibilityValue(novelReaderL10n(isActive ? "novel_state_enabled" : "novel_state_disabled", fallback: isActive ? "已开启" : "已关闭"))
            }

            HStack(spacing: 2) {
                if viewModel.isReadingModeActive {
                    // 用户决策：小说阅读器顶栏右上角提供文内全文搜索按钮。
                    Button {
                        showSearchSheet = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(novelReaderL10n("novel_in_text_search_title", fallback: "文内搜索"))

                    // 用户决策：支持本地多书签（轻点增删当前页本地书签，长按菜单可管理全部本地书签或同步云端书签）。
                    let hasLocalBookmark = viewModel.currentLocalBookmark != nil
                    Button {
                        viewModel.toggleCurrentPageLocalBookmark()
                    } label: {
                        Group {
                            if viewModel.isUpdatingCloudMarker {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: hasLocalBookmark ? "bookmark.fill" : "bookmark")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(hasLocalBookmark ? Color.accentColor : .primary)
                            }
                        }
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isUpdatingCloudMarker)
                    .accessibilityLabel(novelReaderL10n(hasLocalBookmark ? "novel_remove_local_bookmark_action" : "novel_add_local_bookmark_action", fallback: hasLocalBookmark ? "移除当前页本地书签" : "添加当前页本地书签"))
                    .contextMenu {
                        let lang = PixAPRuntime.shared.settings.language
                        let curPage = viewModel.currentOneBasedPage()
                        Button {
                            viewModel.toggleCurrentPageLocalBookmark()
                        } label: {
                            Label(
                                novelReaderL10n(viewModel.currentLocalBookmark != nil ? "novel_remove_local_bookmark_action" : "novel_add_local_bookmark_action", fallback: viewModel.currentLocalBookmark != nil ? "移除当前页本地书签" : "添加当前页本地书签"),
                                systemImage: viewModel.currentLocalBookmark != nil ? "bookmark.slash" : "bookmark.fill"
                            )
                        }
                        Button {
                            tocSelectedTab = 2
                            showTOCSheet = true
                        } label: {
                            Label(novelReaderL10nFormat("novel_manage_bookmarks_count_format", fallback: "管理书签（%d）", viewModel.localBookmarks.count), systemImage: "list.bullet")
                        }
                        Divider()
                        Button {
                            Task { await viewModel.syncCloudMarker(page: curPage) }
                        } label: {
                            Label(
                                String(
                                    format: PixAPL10n.text("novel_cloud_marker_sync_page", language: lang, fallback: "同步云端书签到第 %d 页"),
                                    curPage
                                ),
                                systemImage: "icloud.and.arrow.up"
                            )
                        }
                        if let markedPage = viewModel.cloudMarkedPage {
                            if markedPage != curPage {
                                Button {
                                    viewModel.captureJumpOriginIfNeeded()
                                    viewModel.jumpToPixivPageNumber(markedPage)
                                } label: {
                                    Label(
                                        String(
                                            format: PixAPL10n.text("novel_cloud_marker_jump_page", language: lang, fallback: "跳转到云端书签（第 %d 页）"),
                                            markedPage
                                        ),
                                        systemImage: "arrow.uturn.backward"
                                    )
                                }
                            }
                            Button(role: .destructive) {
                                Task { await viewModel.removeCloudMarker() }
                            } label: {
                                Label(
                                    PixAPL10n.text("novel_cloud_marker_remove_action", language: lang, fallback: "移除云端书签"),
                                    systemImage: "bookmark.slash"
                                )
                            }
                        }
                    }
                    // 用户决策：底栏已有「排版」入口，移除阅读器右上角重复的排版调整按钮。
                } else {
                    // 用户决策：小说详情单点心形收藏遵循「默认私密收藏」开关，长按菜单保留显式公开/私密选项。
                    let activeBookmarked = viewModel.effectiveActiveNovel?.isBookmarked ?? false
                    Button {
                        Task { await viewModel.toggleBookmark() }
                    } label: {
                        Image(systemName: activeBookmarked ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(activeBookmarked ? .pink : .primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            Task { await viewModel.toggleBookmark(isPrivate: false) }
                        } label: {
                            Label(novelReaderL10n(activeBookmarked ? "unbookmark" : "public_bookmark", fallback: activeBookmarked ? "取消收藏" : "公开收藏"), systemImage: "heart")
                        }
                        if !activeBookmarked {
                            Button {
                                Task { await viewModel.toggleBookmark(isPrivate: true) }
                            } label: {
                                Label(novelReaderL10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock")
                            }
                        }
                    }

                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 40)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    /// Ergonomic bottom floating Liquid Glass reader dock (thumb-reachable).
    private var bottomReaderDock: some View {
        let isPadLandscape = UIDevice.current.isPadOrMac && viewModel.viewportSize.width >= 720 && viewModel.viewportSize.width > viewModel.viewportSize.height
        let displayFraction = isScrubbingProgress ? scrubFraction : viewModel.readingProgressFraction
        let percent = Int((displayFraction * 100).rounded())
        let displayPageRange = isScrubbingProgress ? previewPageRangeLabel(for: scrubFraction) : pageRangeLabel
        let progressText = viewModel.isPagedMode
            ? "\(displayPageRange) · \(percent)%"
            : "\(percent)%"

        return VStack(spacing: 8) {
            // Scrubber + Page Arrows
            HStack(spacing: 10) {
                if viewModel.isPagedMode {
                    let canGoPrev = viewModel.canGoToPreviousPage || viewModel.prevViewableEpisode != nil
                    Button {
                        animateToPreviousPage(pageWidth: max(viewModel.viewportSize.width, 320))
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(canGoPrev ? .primary : .tertiary)
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canGoPrev)
                }

                // 用户决策：进度条拖动期间仅做轻量页码预览，推迟 SQLite 进度落盘与 AI 翻译调度至松手（onEditingChanged(false)），消除拖动掉帧与请求风暴。
                Slider(
                    value: Binding(
                        get: { isScrubbingProgress ? scrubFraction : viewModel.readingProgressFraction },
                        set: { newVal in
                            if !isScrubbingProgress {
                                viewModel.captureJumpOriginIfNeeded()
                            }
                            scrubFraction = newVal
                        }
                    ),
                    in: 0...1
                ) { editing in
                    if editing && !isScrubbingProgress {
                        viewModel.captureJumpOriginIfNeeded()
                        scrubFraction = viewModel.readingProgressFraction
                    }
                    isScrubbingProgress = editing
                    if !editing {
                        resetPageTurnDragState()
                        viewModel.scrubProgress(fraction: scrubFraction)
                    }
                }
                .tint(.accentColor)

                Text(progressText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()

                if viewModel.isPagedMode {
                    let canGoNext = viewModel.canGoToNextPage || viewModel.nextViewableEpisode != nil
                    Button {
                        animateToNextPage(pageWidth: max(viewModel.viewportSize.width, 320))
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(canGoNext ? .primary : .tertiary)
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canGoNext)
                }
            }
            .padding(.leading, viewModel.isPagedMode ? 14 : 26)
            .padding(.trailing, 14)

            // Quick Action Row
            HStack(spacing: 4) {
                dockActionButton(
                    icon: "list.bullet",
                    label: novelReaderL10n("novel_toc_title", fallback: "目录"),
                    isActive: false
                ) {
                    showTOCSheet = true
                }

                dockActionButton(
                    icon: viewModel.readerTheme == .night ? "sun.max.fill" : "moon.fill",
                    label: novelReaderL10n(viewModel.readerTheme == .night ? "novel_theme_day" : "novel_theme_night", fallback: viewModel.readerTheme == .night ? "日间" : "纯黑"),
                    isActive: viewModel.readerTheme == .night
                ) {
                    viewModel.toggleDayNightTheme()
                }

                if isPadLandscape {
                    dockActionButton(
                        icon: viewModel.isTwoColumnSpreadActive ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                        label: novelReaderL10n(viewModel.isTwoColumnSpreadActive ? "portrait_layout_double" : "portrait_layout_single", fallback: viewModel.isTwoColumnSpreadActive ? "双栏" : "单栏"),
                        isActive: viewModel.isTwoColumnSpreadActive
                    ) {
                        viewModel.toggleTwoColumnSpread()
                    }
                }

                dockActionButton(
                    icon: "textformat.size",
                    label: novelReaderL10n("novel_typography_short", fallback: "排版"),
                    isActive: showSettingsSheet
                ) {
                    showSettingsSheet = true
                }

                // 用户决策：阅读器底栏评论按钮对齐作品详情页 CommentCountBarButton，使用 bubble.right + 无底色圆体粗字右上肩标。
                dockActionButton(
                    icon: "bubble.right",
                    label: novelReaderL10n("comments", fallback: "评论"),
                    isActive: false,
                    badgeCount: viewModel.effectiveActiveNovel?.totalComments
                ) {
                    onOpenComments()
                }
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: UIDevice.current.isPadOrMac ? 540 : .infinity)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func formattedDockBadgeCount(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        if count < 1000 {
            return "\(count)"
        } else if count < 10_000 {
            let tenths = (count % 1000) / 100
            return tenths > 0 ? "\(count / 1000).\(tenths)k" : "\(count / 1000)k"
        }
        return "\(count / 1000)k"
    }

    private func dockActionButton(
        icon: String,
        label: String,
        isActive: Bool,
        badgeCount: Int? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16.5, weight: .medium))
                    .frame(height: 20)
                    .overlay(alignment: .topTrailing) {
                        if let badge = formattedDockBadgeCount(badgeCount) {
                            Color.clear
                                .frame(width: 0, height: 0)
                                .overlay(alignment: .topLeading) {
                                    Text(badge)
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(.primary)
                                        .fixedSize()
                                        .offset(x: -1, y: -4)
                                }
                        }
                    }
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(isActive ? Color.accentColor : .primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Dedicated Novel Detail Surface (Separated from Pure Reading)

    @ViewBuilder
    private var novelDetailSurface: some View {
        if let novel = viewModel.novel {
            let displayTitle = (viewModel.showTranslation ? viewModel.translatedTitle : nil) ?? novel.title
            let origTitle: String? = (viewModel.showTranslation && viewModel.translatedTitle != nil && viewModel.translatedTitle != novel.title)
                ? novel.title
                : nil
            let validSeriesId: Int? = {
                guard let sid = novel.series.id,
                      (sid > 0 || DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) != nil),
                      let stitle = novel.series.title, !stitle.isEmpty else {
                    return nil
                }
                return sid
            }()
            let displaySeriesTitle: String? = validSeriesId == nil
                ? nil
                : ((viewModel.showTranslation ? viewModel.translatedSeriesTitle : nil) ?? novel.series.title)
            let cleanedCaption = NovelTextMetadataHelper.cleanSynopsis(from: novel.caption)
            let displayCaption = cleanedCaption.isEmpty
                ? ""
                : ((viewModel.showTranslation ? viewModel.translatedCaption : nil) ?? cleanedCaption)

            NovelBookDetailSurfaceView(
                novel: novel,
                allowAI: viewModel.allowAI,
                displayTitle: displayTitle,
                originalTitleIfDifferent: origTitle,
                displaySeriesTitle: displaySeriesTitle,
                seriesId: validSeriesId,
                displayCaption: displayCaption,
                hasProgress: viewModel.hasLocalProgress || viewModel.isCloudMarked,
                chapters: viewModel.chapters,
                displayChapterTitle: { viewModel.displayChapterTitle(for: $0) },
                onStartReading: {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        chromeHidden = false
                        viewModel.enterReading()
                    }
                },
                onJumpChapter: { chapter in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        chromeHidden = false
                        viewModel.enterReading(jumpToChapter: chapter)
                    }
                },
                onOpenAuthor: {
                    onOpenAuthor(novel.user.id)
                },
                onOpenSeries: { sid in
                    if viewModel.isEphemeralPreview {
                        tocSelectedTab = 0
                        showTOCSheet = true
                    } else {
                        onOpenSeries(sid)
                    }
                },
                onOpenComments: onOpenComments,
                onOverviewScrollTopChanged: onOverviewScrollTopChanged,
                tagsContent: {
                    novelTagsRow(novel)
                },
                seriesNavContent: {
                    if let nav = viewModel.webData?.seriesNavigation,
                       (nav.prevNovel != nil || nav.nextNovel != nil) {
                        seriesNavigationCard(nav)
                    }
                }
            )
        } else {
            Color.clear
        }
    }

    // MARK: - Pure Immersive Reading Surface (Scroll, Single-Page & iPad/Mac Landscape Two-Column Spread)
    // 用户决策：翻页模式（仿真、覆盖、平移、淡入、无）覆盖全屏边缘到边缘（含状态栏与底部安全区），安全区与页眉页脚收敛到每一张独立书页内。

    private var readerScrollContent: some View {
        Group {
            if viewModel.isPagedMode {
                GeometryReader { fullGeo in
                    let size = fullGeo.size
                    let isTwoColSpread = viewModel.macResolvedIsTwoColumnSpread(for: size)
                    if size.width.isFinite && size.height.isFinite && size.width > 1 && size.height > 1 {
                        pagedReadingSurface(size: size, isTwoColumn: isTwoColSpread)
                            .onAppear {
                                viewModel.scheduleViewportUpdate(size: size)
                                viewModel.syncPagedVisibleBlocks(scheduleTranslation: false)
                            }
                            .onChange(of: size) { _, nextSize in
                                resetPageTurnDragState()
                                viewModel.scheduleViewportUpdate(size: nextSize)
                            }
                    } else {
                        viewModel.readerTheme.backgroundColor
                    }
                }
                .ignoresSafeArea()
            } else {
                verticalScrollReadingSurface
            }
        }
        .onChange(of: fontManager.fontRevision) { _, _ in
            if viewModel.isPagedMode && viewModel.isReadingModeActive {
                viewModel.rebuildRenderedPages(preservingPosition: true)
            }
        }
        .onChange(of: viewModel.novelId) { _, _ in
            pageTurnFeedbackTask?.cancel()
            pageTurnFeedbackTask = nil
            pageTurnFeedback = nil
            resetPageTurnDragState()
        }
        .onChange(of: viewModel.currentPageIndex) { _, _ in
            viewModel.enqueuePageTurnSideEffects(immediateTranslation: true)
        }
        .onChange(of: viewModel.readingMode) { oldMode, _ in
            resetPageTurnDragState()
            if !viewModel.promoteAppendedScrollEpisodeIfNeededForPagedMode() {
                if viewModel.isPagedMode {
                    viewModel.reloadLocalBookmarks()
                    // When transitioning from Scroll mode back to Paged mode, always anchor to the
                    // latest scrolled `lastVisibleBlockID` even if the cached pagination signature matches.
                    let scrollAnchor: Int? = (oldMode == "scroll" && viewModel.lastVisibleBlockID > 0)
                        ? viewModel.lastVisibleBlockID
                        : nil
                    viewModel.rebuildRenderedPages(
                        preservingPosition: true,
                        preferredAnchorBlockID: scrollAnchor
                    )
                    viewModel.enqueuePageTurnSideEffects(immediateTranslation: true)
                } else {
                    viewModel.prepareForScrollModeFromPaged()
                    viewModel.saveLocalReadingProgress()
                    if viewModel.showTranslation {
                        viewModel.scheduleViewportTranslation(immediate: true)
                    }
                }
            }
        }
        .onChange(of: viewModel.pageTurnStyle) { _, _ in
            resetPageTurnDragState()
        }
        .onChange(of: viewModel.keyboardTurnRequest) { _, req in
            guard req.direction != 0, viewModel.isReadingModeActive, viewModel.isPagedMode else { return }
            performAnimatedPageTurn(
                direction: req.direction,
                pageWidth: max(viewModel.viewportSize.width, 320)
            )
        }
    }

    private func scrollPrevEpisodeBanner(_ prev: PixivNovelNavLink, theme: NovelReaderTheme) -> some View {
        let prevTitle = prev.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let prevDisplay = (prevTitle?.isEmpty == false)
            ? (prevTitle ?? "")
            : novelReaderL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", prev.contentOrder)
        return Button {
            viewModel.triggerSeamlessEpisodeSwitch(direction: -1)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.up.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(novelReaderL10n("novel_previous_episode", fallback: "上一话"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.secondaryTextColor)
                    Text(prevDisplay)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineLimit(1)
                }
                Spacer()
                if viewModel.isSwitchingEpisode {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.6))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isSwitchingEpisode)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func scrollBottomAppendFooter(theme: NovelReaderTheme) -> some View {
        Color.clear
            .frame(height: 1)
            .id("scroll-append-sentinel-\(viewModel.novelId)-\(viewModel.scrollAppendedEpisodes.count)")
            .onAppear {
                viewModel.appendNextScrollEpisodeIfNeeded(forceNearBottom: true)
            }

        if viewModel.isAppendingNextScrollEpisode {
            HStack(spacing: 8) {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Text(novelReaderL10n("novel_loading_next_episode", fallback: "正在衔接下一话…"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.secondaryTextColor)
                Spacer()
            }
            .padding(.vertical, 16)
        } else if viewModel.lastFailedScrollAppendNovelId != nil {
            NovelPaginationFooterView(hasMore: true, isLoading: false, isRetry: true) {
                viewModel.retryFailedScrollAppendNow()
            }
            .padding(.vertical, 8)
        }
    }

    /// Smooth continuous vertical scroll reader with seamless multi-episode continuation
    /// and optional immersive bottom status bar.
    private var verticalScrollReadingSurface: some View {
        let theme = viewModel.readerTheme
        let hPad = viewModel.marginPreset.horizontalPadding(isPadOrMac: UIDevice.current.isPadOrMac)
        let blockSpacing = max(6, CGFloat(viewModel.paragraphSpacing) + 4)
        let scrollPercent = Int((viewModel.readingProgressFraction * 100).rounded())

        return ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: blockSpacing) {
                        Color.clear.frame(height: 58)

                        if let prev = viewModel.prevViewableEpisode {
                            scrollPrevEpisodeBanner(prev, theme: theme)
                        }

                        if let novel = viewModel.novel {
                            readerBookTitleHeader(novel: novel, theme: theme)
                        }

                        ForEach(viewModel.allBlocks) { block in
                            renderBlock(block, episodeNovelID: viewModel.novelId)
                                .id(block.id)
                                .onAppear { viewModel.onBlockAppeared(block.id) }
                                .onDisappear { viewModel.onBlockDisappeared(block.id) }
                        }

                        // 用户决策：上下滚动模式下系列连载两话之间插入明显区分的美观提示卡片，无缝上下滚。
                        ForEach(viewModel.scrollAppendedEpisodes) { episode in
                            NovelScrollEpisodeDividerCard(
                                previousTitle: episode.prevTitle,
                                nextTitle: episode.novel.title,
                                episodeOrder: episode.episodeOrder,
                                fontFamily: viewModel.fontFamily,
                                theme: theme,
                                isDarkSurface: effectiveReaderDark
                            )
                            ForEach(episode.blocks) { block in
                                renderBlock(block, episodeNovelID: episode.id)
                                    .id(block.id)
                                    .onAppear { viewModel.onBlockAppeared(block.id) }
                                    .onDisappear { viewModel.onBlockDisappeared(block.id) }
                            }
                        }

                        scrollBottomAppendFooter(theme: theme)

                        if let nav = viewModel.lastScrollSeriesNavigation,
                           (nav.prevNovel != nil || nav.nextNovel != nil) {
                            seriesNavigationCard(nav)
                        }

                        commentsFooterButton
                            .padding(.bottom, 120)
                    }
                    .padding(.horizontal, hPad)
                    .frame(maxWidth: 740)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !NovelProseMenuCoordinator.wasRecentlyTriggered else { return }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            chromeHidden.toggle()
                        }
                    }
                }
                .id(viewModel.novelId)
                .onChange(of: viewModel.targetScrollBlockID, initial: true) { oldTarget, target in
                    guard let target else { return }
                    let isInitialMount = (oldTarget == target)
                    let anchor: UnitPoint = (target == viewModel.allBlocks.last?.id) ? .bottom : .top
                    let performScroll = {
                        if isInitialMount {
                            proxy.scrollTo(target, anchor: anchor)
                        } else {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(target, anchor: anchor)
                            }
                        }
                        if viewModel.targetScrollBlockID == target {
                            viewModel.targetScrollBlockID = nil
                        }
                    }
                    if isInitialMount {
                        DispatchQueue.main.async {
                            performScroll()
                        }
                    } else {
                        performScroll()
                    }
                }
            }

            // 用户决策：沉浸态状态栏信息（可开关），滚动模式沉浸阅读时于底部轻量展示章节名、进度、时间与电量。
            if chromeHidden && viewModel.showImmersiveStatusBar {
                HStack(spacing: 10) {
                    Text(viewModel.currentScrollChapterTitle ?? "")
                        .font(NovelTypography.swiftUIFont(size: 11, family: viewModel.fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    NovelImmersiveStatusInfoView(
                        fontFamily: viewModel.fontFamily,
                        textColor: theme.secondaryTextColor.opacity(0.75),
                        trailingText: "\(scrollPercent)%"
                    )
                }
                .padding(.horizontal, hPad)
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    LinearGradient(
                        colors: [theme.backgroundColor.opacity(0), theme.backgroundColor.opacity(0.92), theme.backgroundColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .bottom)
                )
                .allowsHitTesting(false)
            }
        }
    }

    /// Mature-reader full-screen edge-to-edge paginated surface supporting 5 page-turn animations
    /// (Curl 3D, Cover, Slide, Asymmetric Fade, None) across single-column and iPad/Mac two-column spreads.
    @ViewBuilder
    private func pagedReadingSurface(size: CGSize, isTwoColumn: Bool) -> some View {
        let theme = viewModel.readerTheme
        let metrics = viewModel.macResolvedPagedLayoutMetrics(for: size)
        let pageWidth = max(size.width, 1)
        let step = isTwoColumn ? 2 : 1
        let prevIndex = max(0, viewModel.currentPageIndex - step)
        let nextIndex = viewModel.currentPageIndex + step
        let canPrev = viewModel.canGoToPreviousPage
        let canNext = viewModel.canGoToNextPage
        let isDark = effectiveReaderDark
        let vm = viewModel
        let chromeHiddenSnapshot = chromeHidden
        let fontRevisionSnapshot = fontManager.fontRevision
        let openArtworkAction = onOpenArtwork
        let openNovelAction = onOpenNovel
        let openCommentsAction = onOpenComments
        let openExternalURLAction: (URL) -> Void = { url in
            pendingExternalURL = url
        }

        let pagesSnapshot = vm.renderedPages
        let allBlocksSnapshot = vm.allBlocks
        let totalPagesSnapshot = vm.totalPages
        let currentIdxSnapshot = vm.currentPageIndex
        let novelSnapshot = vm.novel
        let seriesNavSnapshot = vm.webData?.seriesNavigation
        let showTranslationSnapshot = vm.showTranslation
        let isBilingualSnapshot = vm.isBilingualMode
        let translatedTitleSnapshot = vm.paginatedTranslatedTitle
        let translatedChaptersSnapshot = vm.paginatedTranslatedChapters
        let translatedBlocksSnapshot = vm.completedTranslatedBlocks
        let totalPagesBoxRef = vm.totalPagesBox
        let retranslatingSnapshot = vm.retranslatingBlockIDs
        let showStatusBarSnapshot = vm.showImmersiveStatusBar
        let fontSizeSnapshot = vm.fontSize
        let lineSpacingSnapshot = vm.lineSpacing
        let paraSpacingSnapshot = vm.paragraphSpacing
        let fontFamilySnapshot = vm.fontFamily
        let isBoldSnapshot = vm.isBoldText
        let isJustifiedSnapshot = vm.isJustifiedText
        let firstLineIndentSnapshot = vm.firstLineIndent
        let novelIdSnapshot = vm.novelId
        let paginationRevSnapshot = vm.paginationRevision

        let resolveChapterTitleSnapshot: (Int) -> String? = { slotIndex in
            NovelReaderViewModel.resolveChapterTitle(
                forPageIndex: slotIndex,
                pages: pagesSnapshot,
                allBlocks: allBlocksSnapshot,
                showTranslation: showTranslationSnapshot,
                paginatedTranslatedTitle: translatedTitleSnapshot,
                paginatedTranslatedChapters: translatedChaptersSnapshot,
                fallbackNovelTitle: novelSnapshot?.title
            )
        }

        let makeSlotSnapshotView: (Int, Bool) -> NovelReaderCurlPageSnapshotView = { slotIndex, isLive in
            NovelReaderCurlPageSnapshotView(
                slotIndex: slotIndex,
                isTwoColumn: isTwoColumn,
                pages: pagesSnapshot,
                totalPages: totalPagesSnapshot,
                totalPagesBox: totalPagesBoxRef,
                novel: novelSnapshot,
                seriesNavigation: seriesNavSnapshot,
                chapterTitle: resolveChapterTitleSnapshot(slotIndex),
                metrics: metrics,
                theme: theme,
                isDarkSurface: isDark,
                chromeHidden: chromeHiddenSnapshot,
                showImmersiveStatusBar: showStatusBarSnapshot,
                isLivePage: isLive,
                novelId: novelIdSnapshot,
                paginationRevision: paginationRevSnapshot,
                showTranslation: showTranslationSnapshot,
                isBilingualMode: isBilingualSnapshot,
                translatedTitle: translatedTitleSnapshot,
                translatedChapters: translatedChaptersSnapshot,
                translatedBlocks: translatedBlocksSnapshot,
                retranslatingBlockIDs: retranslatingSnapshot,
                fontSize: fontSizeSnapshot,
                lineSpacing: lineSpacingSnapshot,
                paragraphSpacing: paraSpacingSnapshot,
                fontFamily: fontFamilySnapshot,
                isBoldText: isBoldSnapshot,
                isJustifiedText: isJustifiedSnapshot,
                firstLineIndent: firstLineIndentSnapshot,
                fontRevision: fontRevisionSnapshot,
                onOpenArtwork: openArtworkAction,
                onOpenNovel: openNovelAction,
                onOpenComments: openCommentsAction,
                onSaveUploadedImage: { url in vm.saveUploadedImage(urlString: url) },
                onTapLink: { url in
                    if url.scheme == "pixap-novel", url.host == "jump",
                       let pageNum = Int(url.lastPathComponent) {
                        vm.captureJumpOriginIfNeeded()
                        vm.jumpToPixivPageNumber(pageNum)
                    } else {
                        openExternalURLAction(url)
                    }
                },
                onRetranslate: { blockID, plainText in
                    vm.retranslateProseBlock(id: blockID, plainText: plainText)
                }
            )
        }

        if viewModel.pageTurnStyle == .curl {
            let curlVersion: Int = {
                var hasher = Hasher()
                hasher.combine(vm.novelId)
                hasher.combine(vm.paginationRevision)
                hasher.combine(theme.rawValue)
                hasher.combine(isDark)
                hasher.combine(chromeHiddenSnapshot)
                hasher.combine(vm.showImmersiveStatusBar)
                hasher.combine(vm.retranslatingBlockIDs.sorted())
                vm.macCombineLayoutSize(into: &hasher, size: size, metrics: metrics)
                hasher.combine(Int(metrics.safeTopInset.rounded()))
                hasher.combine(Int(metrics.safeBottomInset.rounded()))
                hasher.combine(vm.showTranslation)
                hasher.combine(vm.isBilingualMode)
                hasher.combine(fontRevisionSnapshot)
                return hasher.finalize()
            }()

            let computeSlotContentHash: (Int) -> Int = { slotIndex in
                var hasher = Hasher()
                hasher.combine(novelIdSnapshot)
                hasher.combine(slotIndex)
                hasher.combine(isTwoColumn)
                hasher.combine(theme.rawValue)
                hasher.combine(isDark)
                hasher.combine(chromeHiddenSnapshot)
                hasher.combine(showStatusBarSnapshot)
                vm.macCombineLayoutSize(into: &hasher, size: size, metrics: metrics)
                hasher.combine(Int(metrics.safeTopInset.rounded()))
                hasher.combine(Int(metrics.safeBottomInset.rounded()))
                hasher.combine(Int(metrics.usableWidth.rounded()))
                hasher.combine(Int(metrics.usableHeight.rounded()))
                hasher.combine(showTranslationSnapshot)
                hasher.combine(isBilingualSnapshot)
                hasher.combine(Int((fontSizeSnapshot * 10).rounded()))
                hasher.combine(Int((lineSpacingSnapshot * 100).rounded()))
                hasher.combine(Int((paraSpacingSnapshot * 10).rounded()))
                hasher.combine(fontFamilySnapshot)
                hasher.combine(isBoldSnapshot)
                hasher.combine(isJustifiedSnapshot)
                hasher.combine(firstLineIndentSnapshot)
                hasher.combine(fontRevisionSnapshot)
                hasher.combine(resolveChapterTitleSnapshot(slotIndex) ?? "")

                let page: NovelRenderedPage? = pagesSnapshot.indices.contains(slotIndex) ? pagesSnapshot[slotIndex] : nil
                let isLeftHalf = slotIndex % 2 == 0
                let isFinalPage = isTwoColumn
                    ? (!isLeftHalf && (slotIndex + 1 >= totalPagesSnapshot))
                    : ((page?.id ?? slotIndex) + 1 >= totalPagesSnapshot)
                hasher.combine(isFinalPage)
                // 用户决策：不将易变的 totalPagesSnapshot 混入页面正文宿主哈希（页脚总页数改由 NovelTotalPagesBox 原地更新），消除单栏仿真模式后台预译时的整页销毁闪烁。
                if slotIndex == 0 {
                    hasher.combine(novelSnapshot?.title ?? "")
                    hasher.combine(translatedTitleSnapshot ?? "")
                }
                if isFinalPage || (page == nil && isTwoColumn && !isLeftHalf) {
                    hasher.combine(seriesNavSnapshot?.prevNovel?.id ?? 0)
                    hasher.combine(seriesNavSnapshot?.nextNovel?.id ?? 0)
                    hasher.combine(novelSnapshot?.totalComments ?? 0)
                }
                if let page {
                    hasher.combine(page.id)
                    hasher.combine(page.hasImage)
                    hasher.combine(Int(page.estimatedUsedHeight.rounded()))
                    hasher.combine(page.slices.count)
                    for slice in page.slices {
                        hasher.combine(slice.id)
                        hasher.combine(slice.sourceBlockID)
                        hasher.combine(retranslatingSnapshot.contains(slice.sourceBlockID))
                        switch slice {
                        case let .chapter(_, _, title, translatedTitle, _):
                            hasher.combine(title)
                            hasher.combine(translatedTitle ?? "")
                        case let .proseSlice(_, _, text, _, _, isShowingTranslation, _, _, _, _, measuredHeight):
                            hasher.combine(isShowingTranslation)
                            hasher.combine(Int(measuredHeight.rounded()))
                            hasher.combine(NovelTypography.stableTextFingerprint(text))
                        case let .bilingualProseSlice(_, _, pairs, _, _, _):
                            hasher.combine(pairs.count)
                            for pair in pairs {
                                hasher.combine(pair.id)
                                hasher.combine(NovelTypography.stableTextFingerprint(pair.translated))
                                hasher.combine(NovelTypography.stableTextFingerprint(pair.original))
                            }
                        case let .pixivImage(_, _, illustId, _, _):
                            hasher.combine(illustId)
                        case let .uploadedImage(_, _, imageId, _):
                            hasher.combine(imageId)
                        }
                    }
                } else {
                    hasher.combine(-1)
                }
                return hasher.finalize()
            }

            NovelPageCurlView(
                currentPageIndex: currentIdxSnapshot,
                totalPages: totalPagesSnapshot,
                isTwoColumn: isTwoColumn,
                theme: theme,
                contentVersion: curlVersion,
                turnRequest: curlTurnRequest,
                allowsTapZones: true,
                leftTapRatio: 0.24,
                rightTapRatio: 0.76,
                onCommitPageIndex: { newIndex in
                    viewModel.commitPageTurnToIndex(newIndex)
                    showPageTurnHUD()
                },
                onCenterTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeHidden.toggle()
                    }
                },
                onBoundaryTurn: { dir in
                    viewModel.triggerSeamlessEpisodeSwitch(direction: dir)
                },
                slotContentHash: computeSlotContentHash,
                pageBuilder: { slotIndex in
                    makeSlotSnapshotView(slotIndex, true)
                }
            )
            .onMacScrollPageTurn { vm.macHandleScrollPageTurn($0) }.id(isTwoColumn)
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
        } else {
            // Isolated lightweight SwiftUI stage for Cover / Slide / Fade / None — owns drag & animation
            // progress locally so 120Hz interactive swipes on iPad never re-evaluate NovelReaderRootView.body.
            NovelReaderNonCurlStageView(
                size: size,
                pageWidth: pageWidth,
                isTwoColumn: isTwoColumn,
                pageTurnStyle: viewModel.pageTurnStyle,
                theme: theme,
                isDark: isDark,
                currentPageIndex: currentIdxSnapshot,
                prevIndex: prevIndex,
                nextIndex: nextIndex,
                canPrev: canPrev,
                canNext: canNext,
                hasPrevEpisode: viewModel.prevViewableEpisode != nil,
                hasNextEpisode: viewModel.nextViewableEpisode != nil,
                turnRequest: stageTurnRequest,
                resetToken: stageResetToken,
                makeSlotView: makeSlotSnapshotView,
                canMoveInDirection: { direction in
                    direction > 0 ? vm.canGoToNextPage : vm.canGoToPreviousPage
                },
                onCommitTurn: { direction in
                    if direction > 0 {
                        if viewModel.goToNextPage() { showPageTurnHUD() }
                    } else if direction < 0 {
                        if viewModel.goToPreviousPage() { showPageTurnHUD() }
                    }
                },
                onToggleChrome: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeHidden.toggle()
                    }
                },
                onSwitchEpisode: { dir in
                    viewModel.triggerSeamlessEpisodeSwitch(direction: dir)
                }
            )
            .onMacScrollPageTurnIfNeeded { vm.macHandleScrollPageTurn($0) }.frame(width: size.width, height: size.height)
            .ignoresSafeArea()
        }
    }

    private func readerBookTitleHeader(novel: PixivNovel, theme: NovelReaderTheme) -> some View {
        let translated = viewModel.showTranslation ? viewModel.translatedTitle : nil
        return VStack(alignment: .leading, spacing: 6) {
            Text(translated ?? novel.title)
                .font(NovelTypography.swiftUIFont(size: min(26, viewModel.fontSize + 5), family: viewModel.fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if viewModel.showTranslation && viewModel.isBilingualMode,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novel.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(novel.title)
                    .font(NovelTypography.swiftUIFont(size: max(12, viewModel.fontSize - 1.5), family: viewModel.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(novel.user.name)
                .font(NovelTypography.swiftUIFont(size: max(12.5, viewModel.fontSize - 3.5), family: viewModel.fontFamily, bold: false))
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(theme.secondaryTextColor.opacity(0.22))
                .frame(height: 0.5)
                .padding(.top, 6)
        }
        .padding(.bottom, 4)
    }

    private func novelTagsRow(_ novel: PixivNovel) -> some View {
        PixAPFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
            if novel.isAI {
                Text(novelReaderL10n("ai_generated_badge", fallback: "AI 生成"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            ForEach(Array(novel.tags.enumerated()), id: \.offset) { _, tag in
                novelTagChip(tag)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func novelTagChip(_ tag: PixivTag) -> some View {
        let displayText: String = {
            if viewModel.showTranslation {
                if let tr = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
                    return tr
                }
                if let ai = viewModel.translatedTags[tag.name]?.trimmingCharacters(in: .whitespacesAndNewlines), !ai.isEmpty {
                    return ai
                }
            }
            return tag.name
        }()

        return Button {
            onOpenTag(tag.name)
        } label: {
            Text("#\(displayText)")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(novelReaderL10n("novel_copy_tag_action", fallback: "复制标签")) {
                UIPasteboard.general.string = tag.name
                NativeHUD.showSuccess(novelReaderL10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
            }
            if !viewModel.isEphemeralPreview {
                Button(novelReaderL10n("mute_tag", fallback: "屏蔽标签"), role: .destructive) {
                    _ = try? PixAPRuntime.shared.muteStore.addBanTag(
                        name: tag.name,
                        translateName: tag.translatedName ?? ""
                    )
                    NativeHUD.showInfo(novelReaderL10nFormat("novel_tag_muted_format", fallback: "已屏蔽标签 #%@", tag.name))
                }
            }
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: NovelRenderBlock, episodeNovelID: Int) -> some View {
        switch block {
        case let .chapter(id, title, _):
            let translatedChapter = viewModel.showTranslation ? viewModel.translatedChapters[id] : nil
            let displayTitle = translatedChapter ?? title
            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(NovelTypography.swiftUIFont(size: min(26, viewModel.fontSize + 4), family: viewModel.fontFamily, bold: true))
                    .foregroundStyle(viewModel.readerTheme.primaryTextColor)
                    .textSelection(.enabled)
                if viewModel.showTranslation && viewModel.isBilingualMode,
                   let tr = translatedChapter,
                   tr.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                    Text(title)
                        .font(NovelTypography.swiftUIFont(size: max(12, viewModel.fontSize - 2), family: viewModel.fontFamily, bold: false))
                        .foregroundStyle(viewModel.readerTheme.secondaryTextColor)
                        .textSelection(.enabled)
                }
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 44, height: 2.5)
                    .clipShape(Capsule())
            }
            .padding(.top, 10)

        case let .pageBreak(_, pageNumber):
            HStack(spacing: 12) {
                Rectangle().fill(viewModel.readerTheme.secondaryTextColor.opacity(0.22)).frame(height: 0.5)
                Text(novelReaderL10nFormat("novel_page_number_format", fallback: "第 %d 页", pageNumber))
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                    .foregroundStyle(viewModel.readerTheme.secondaryTextColor)
                Rectangle().fill(viewModel.readerTheme.secondaryTextColor.opacity(0.22)).frame(height: 0.5)
            }
            .padding(.vertical, 8)

        case let .prose(id, segments, plainText):
            NovelProseBlockRow(
                novelId: episodeNovelID,
                blockID: id,
                segments: segments,
                plainText: plainText,
                translatedOverride: viewModel.showTranslation ? viewModel.translatedBlocks[id] : nil,
                isBilingualMode: viewModel.isBilingualMode,
                isRetranslating: viewModel.retranslatingBlockIDs.contains(id),
                canRetranslate: TranslationService.shared.canTranslate,
                fontSize: viewModel.fontSize,
                lineSpacing: viewModel.lineSpacing,
                paragraphSpacing: viewModel.paragraphSpacing,
                fontFamily: viewModel.fontFamily,
                isBoldText: viewModel.isBoldText,
                isJustifiedText: viewModel.isJustifiedText,
                firstLineIndent: viewModel.firstLineIndent,
                fontRevision: fontManager.fontRevision,
                theme: viewModel.readerTheme,
                onTapLink: { url in
                    if url.scheme == "pixap-novel", url.host == "jump",
                       let pageNum = Int(url.lastPathComponent) {
                        viewModel.captureJumpOriginIfNeeded()
                        viewModel.jumpToPixivPageNumber(pageNum)
                    } else {
                        pendingExternalURL = url
                    }
                },
                onRetranslate: {
                    viewModel.retranslateProseBlock(id: id, plainText: plainText)
                }
            )

        case let .pixivImage(_, illustId, _, previewURL):
            Button {
                onOpenArtwork(illustId)
            } label: {
                VStack(alignment: .center, spacing: 8) {
                    NovelAsyncImageView(source: previewURL, contentMode: .fit, cornerRadius: 14)
                        .frame(maxHeight: 380)
                    HStack(spacing: 10) {
                        Label(NovelReaderCopy.illustLabel(illustId), systemImage: "photo")
                        Text("·")
                        Text(NovelReaderCopy.tapToViewArtwork)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(cardSurfaceColor)
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .center)

        case let .uploadedImage(_, _, url):
            VStack(alignment: .trailing, spacing: 6) {
                NovelAsyncImageView(source: url, contentMode: .fit, cornerRadius: 14)
                    .frame(maxHeight: 420)
                    .contextMenu {
                        Button {
                            viewModel.saveUploadedImage(urlString: url)
                        } label: {
                            Label(NovelReaderCopy.saveImage, systemImage: "square.and.arrow.down")
                        }
                    }
                Button {
                    viewModel.saveUploadedImage(urlString: url)
                } label: {
                    Label(NovelReaderCopy.saveImage, systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(cardSurfaceColor)
            )
        }
    }

    private func seriesNavigationCard(_ nav: PixivNovelSeriesNavigation) -> some View {
        NovelSeriesNavCardView(
            nav: nav,
            showTranslation: viewModel.showTranslation,
            cardSurfaceColor: cardSurfaceColor,
            onOpenNovel: onOpenNovel
        )
    }

    private var commentsFooterButton: some View {
        Button(action: onOpenComments) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                Text(novelReaderL10nFormat("novel_view_comments_count_format", fallback: "查看评论 (%d)", viewModel.effectiveActiveNovel?.totalComments ?? 0))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    /// Compact live reading appearance & typography panel.
    /// Leaves the novel page visible above the sheet so every change previews in real time.
    private var readerTypographySheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    Text(novelReaderL10n("novel_theme_and_typography", fallback: "主题与排版"))
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    Button {
                        viewModel.resetTypographyDefaults()
                    } label: {
                        Text(novelReaderL10n("novel_reset_defaults", fallback: "恢复默认"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showSettingsSheet = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
                .padding(.top, 4)

                // 1) Screen Brightness (iPhone / iPad)
                #if !targetEnvironment(macCatalyst)
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { screenBrightness },
                            set: { val in
                                screenBrightness = val
                                applyScreenBrightness(val)
                            }
                        ),
                        in: 0.05...1.0
                    )
                    .tint(.accentColor)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                #endif

                // 2) Shared Appearance, Typography & Page-Turn Controls (100% synced with Preferences -> 小说阅读设置)
                NovelReaderAppearanceControls(
                    fontSize: $viewModel.fontSize,
                    lineSpacing: $viewModel.lineSpacing,
                    paragraphSpacing: $viewModel.paragraphSpacing,
                    fontFamily: viewModel.fontFamily,
                    readingMode: $viewModel.readingMode,
                    pageTurnStyle: $viewModel.pageTurnStyle,
                    readerTheme: $viewModel.readerTheme,
                    marginPreset: $viewModel.marginPreset,
                    isBoldText: $viewModel.isBoldText,
                    isJustifiedText: $viewModel.isJustifiedText,
                    firstLineIndent: $viewModel.firstLineIndent,
                    keepScreenAwake: $viewModel.keepScreenAwake,
                    showImmersiveStatusBar: $viewModel.showImmersiveStatusBar,
                    isBilingualMode: viewModel.isBilingualMode,
                    showBilingualToggle: viewModel.canShowAITranslate,
                    onAdjustFontSize: { delta in
                        viewModel.adjustFontSize(delta: delta)
                    },
                    onCommitFontSizeSlider: {
                        viewModel.persistTypography(repaginate: viewModel.isPagedMode)
                    },
                    onSelectFont: { choice in
                        viewModel.selectFont(choice)
                    },
                    onToggleBilingual: {
                        viewModel.toggleBilingualMode()
                    },
                    onChanged: { repaginate in
                        viewModel.persistTypography(
                            repaginate: repaginate && viewModel.isPagedMode
                        )
                    }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
    }

    private var tocSheet: some View {
        let hasSeries = viewModel.resolvedSeriesId != nil
        let hasChapters = !viewModel.chapters.isEmpty
        return NavigationStack {
            VStack(spacing: 0) {
                LiquidGlassSegmentedBar(
                    titles: [
                        novelReaderL10n("novel_toc_title", fallback: "目录"),
                        novelReaderL10n("novel_toc_tab_pages", fallback: "页面"),
                        novelReaderL10n("novel_toc_tab_bookmarks", fallback: "书签"),
                    ],
                    selectedIndex: $tocSelectedTab,
                    height: PixAPLayoutTokens.segmentHeightPage
                )
                .frame(maxWidth: 320)
                .frame(height: PixAPLayoutTokens.segmentHeightPage)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                List {
                    if tocSelectedTab == 0 {
                        // 1) In-novel `[chapter:]` headings
                        if hasChapters {
                            Section(novelReaderL10nFormat("novel_toc_chapters_section_format", fallback: "本文章节（%d）", viewModel.chapters.count)) {
                                ForEach(Array(viewModel.chapters.enumerated()), id: \.element.id) { idx, chapter in
                                    Button {
                                        showTOCSheet = false
                                        viewModel.captureJumpOriginIfNeeded()
                                        resetPageTurnDragState()
                                        viewModel.jumpToChapter(chapter)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .frame(width: 24, alignment: .leading)
                                            Text(viewModel.displayChapterTitle(for: chapter))
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                            }
                        }

                        // 2) Series Episodes (loaded lazily when TOC opens)
                        if hasSeries {
                            let seriesHeader = (viewModel.showTranslation ? viewModel.translatedSeriesTitle : nil)
                                ?? viewModel.resolvedSeriesTitle
                                ?? novelReaderL10n("series_badge", fallback: "系列")
                            Section(novelReaderL10nFormat("novel_toc_series_section_format", fallback: "系列全话 · %@", seriesHeader)) {
                                if viewModel.isLoadingSeriesTOC && viewModel.seriesEpisodes.isEmpty {
                                    HStack(spacing: 10) {
                                        ProgressView().controlSize(.small)
                                        Text(novelReaderL10n("novel_toc_loading_series", fallback: "正在加载系列目录…"))
                                            .font(.system(size: 14))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                } else if viewModel.seriesEpisodes.isEmpty {
                                    let hasNext = (viewModel.seriesNextURL?.isEmpty == false)
                                    let hasErr = (viewModel.seriesTOCError?.isEmpty == false)
                                    HStack {
                                        Text(
                                            viewModel.seriesTOCError
                                                ?? (hasNext
                                                    ? novelReaderL10n("novel_filtered_page_continue_hint", fallback: "当前已加载范围均已按过滤规则隐藏")
                                                    : novelReaderL10n("novel_toc_no_more_episodes", fallback: "暂无更多系列话数"))
                                        )
                                        .font(.system(size: 14)).foregroundStyle(.secondary)
                                        if hasNext || hasErr {
                                            Spacer()
                                            Button(novelReaderL10n(hasErr ? "retry" : "novel_continue_loading", fallback: hasErr ? "重试" : "继续加载")) {
                                                Task { await viewModel.loadMoreSeriesTOC() }
                                            }
                                            .font(.system(size: 13.5, weight: .semibold))
                                        }
                                    }
                                } else {
                                    ForEach(Array(viewModel.seriesEpisodes.enumerated()), id: \.element.id) { idx, ep in
                                        let isCurrent = ep.id == viewModel.novelId
                                        Button {
                                            if !isCurrent {
                                                pendingTOCOpenNovelId = ep.id
                                            }
                                            showTOCSheet = false
                                        } label: {
                                            NovelTOCEpisodeRowView(
                                                indexOneBased: viewModel.seriesEpisodeOrderById[ep.id] ?? (idx + 1),
                                                episode: ep, isCurrent: isCurrent, showTranslation: viewModel.showTranslation
                                            )
                                            .padding(.vertical, 2)
                                        }
                                        .onAppear {
                                            if ep.id == viewModel.seriesEpisodes.last?.id, viewModel.seriesTOCError == nil {
                                                Task { await viewModel.loadMoreSeriesTOC() }
                                            }
                                        }
                                    }
                                    if viewModel.isLoadingSeriesTOC {
                                        HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                                    } else if viewModel.seriesNextURL?.isEmpty == false {
                                        let hasErr = (viewModel.seriesTOCError?.isEmpty == false)
                                        Button {
                                            Task { await viewModel.loadMoreSeriesTOC() }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: hasErr ? "arrow.clockwise" : "arrow.down.circle")
                                                Text(novelReaderL10n(hasErr ? "retry" : "novel_continue_loading", fallback: hasErr ? "重试" : "继续加载"))
                                            }
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(Color.accentColor)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                        }
                                    }
                                }
                            }
                        }

                        // Fallback when a standalone novel has neither `[chapter:]` tags nor a Series
                        if !hasChapters && !hasSeries {
                            Section(novelReaderL10nFormat("novel_toc_outline_pages_format", fallback: "全篇页面大纲（共 %d 页）", viewModel.totalPages)) {
                                ForEach(viewModel.renderedPages) { page in
                                    tocPageRow(page: page)
                                }
                            }
                        }
                    } else if tocSelectedTab == 1 {
                        Section(novelReaderL10nFormat("novel_toc_total_pages_format", fallback: "全篇共 %d 页", viewModel.totalPages)) {
                            ForEach(viewModel.renderedPages) { page in
                                tocPageRow(page: page)
                            }
                        }
                    } else {
                        // 用户决策：本地多书签管理（支持添加多条本地书签、摘录预览、点击跳转及左滑删除）。
                        Section {
                            Button {
                                viewModel.addCurrentPageLocalBookmark()
                            } label: {
                                Label(novelReaderL10n("novel_toc_add_local_bookmark", fallback: "添加当前位置为本地书签"), systemImage: "bookmark.badge.plus")
                                    .foregroundStyle(Color.accentColor)
                            }

                            if viewModel.localBookmarks.isEmpty {
                                Text(novelReaderL10n("novel_toc_local_bookmarks_empty", fallback: "暂无本地书签，可随时点击右上角书签按钮添加"))
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 2)
                            } else {
                                ForEach(viewModel.localBookmarks) { bm in
                                    Button {
                                        showTOCSheet = false
                                        resetPageTurnDragState()
                                        viewModel.jumpToLocalBookmark(bm)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                Text(viewModel.bookmarkLocationLabel(for: bm))
                                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                                    .foregroundStyle(Color.accentColor)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Color.accentColor.opacity(0.12), in: Capsule())

                                                if !bm.chapterTitle.isEmpty {
                                                    Text(bm.chapterTitle)
                                                        .font(.system(size: 12.5, weight: .medium))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                                Text(Self.formatBookmarkDate(bm.createdAt))
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.tertiary)
                                            }
                                            if !bm.excerpt.isEmpty {
                                                Text(bm.excerpt)
                                                    .font(.system(size: 14))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                            }
                                        }
                                        .padding(.vertical, 3)
                                    }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) { viewModel.deleteLocalBookmark(bm) } label: { Label(novelReaderL10n("delete", fallback: "删除"), systemImage: "trash") }
                                    }
                                    .macNovelDeleteContextMenu { viewModel.deleteLocalBookmark(bm) }
                                }
                            }
                        } header: {
                            Text(novelReaderL10nFormat("novel_toc_local_bookmarks_section_format", fallback: "本地书签（%d）", viewModel.localBookmarks.count))
                        }

                        Section(novelReaderL10n("novel_toc_cloud_marker_section", fallback: "Pixiv 云端书签")) {
                            let curPixivPage = viewModel.currentOneBasedPage()
                            if let marked = viewModel.cloudMarkedPage {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(novelReaderL10nFormat("novel_cloud_marker_synced_page_format", fallback: "已同步至第 %d 页（原文分页）", marked))
                                            .font(.system(size: 15, weight: .semibold))
                                        Text(novelReaderL10n("novel_cloud_marker_subtitle", fallback: "Pixiv 官方云端书签，跨设备同步"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)

                                Button {
                                    showTOCSheet = false
                                    viewModel.captureJumpOriginIfNeeded()
                                    resetPageTurnDragState()
                                    viewModel.jumpToPixivPageNumber(marked)
                                } label: {
                                    Label(novelReaderL10n("novel_cloud_marker_jump_action", fallback: "跳转到书签位置"), systemImage: "arrow.uturn.backward")
                                }

                                if marked != curPixivPage {
                                    Button {
                                        Task { await viewModel.syncCloudMarker(page: curPixivPage) }
                                    } label: {
                                        Label(novelReaderL10nFormat("novel_cloud_marker_update_page_format", fallback: "更新云端书签到当前第 %d 页", curPixivPage), systemImage: "arrow.triangle.2.circlepath")
                                    }
                                }

                                Button(role: .destructive) {
                                    Task { await viewModel.removeCloudMarker() }
                                } label: {
                                    Label(novelReaderL10n("novel_cloud_marker_remove_action", fallback: "移除云端书签"), systemImage: "bookmark.slash")
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(novelReaderL10n("novel_cloud_marker_none_title", fallback: "暂无云端书签"))
                                        .font(.system(size: 15, weight: .medium))
                                    Text(novelReaderL10n("novel_cloud_marker_none_desc", fallback: "点击下方按钮可将当前阅读页同步到 Pixiv 账号云端书签。"))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)

                                Button {
                                    Task { await viewModel.syncCloudMarker(page: curPixivPage) }
                                } label: {
                                    Label(novelReaderL10nFormat("novel_cloud_marker_sync_page", fallback: "同步云端书签到第 %d 页", curPixivPage), systemImage: "bookmark.fill")
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in viewModel.reapplySeriesTOCFilter() }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(novelReaderL10n("novel_toc_title", fallback: "目录"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(novelReaderL10n("close", fallback: "关闭")) { showTOCSheet = false }
                }
            }
            .task {
                if tocSelectedTab == 1 || (!hasChapters && !hasSeries) {
                    viewModel.ensureRenderedPagesForTOC()
                }
                await viewModel.loadSeriesTOCIfNeeded()
            }
            .onChange(of: tocSelectedTab) { _, nextTab in
                if nextTab == 1 || (!hasChapters && !hasSeries) {
                    viewModel.ensureRenderedPagesForTOC()
                }
            }
        }
    }

    private func tocPageRow(page: NovelRenderedPage) -> some View {
        let isActive: Bool = {
            if viewModel.isPagedMode {
                return viewModel.currentPageIndex == page.id
                    || (viewModel.isTwoColumnSpreadActive && viewModel.currentPageIndex + 1 == page.id)
            }
            return page.slices.contains(where: { $0.sourceBlockID == viewModel.lastVisibleBlockID })
        }()
        let snippet = viewModel.pageSnippet(for: page)
        return Button {
            showTOCSheet = false
            viewModel.captureJumpOriginIfNeeded()
            resetPageTurnDragState()
            if viewModel.isPagedMode {
                viewModel.jumpToRenderedPageIndex(page.id)
            } else if let firstBlockID = page.firstSourceBlockID {
                viewModel.lastVisibleBlockID = firstBlockID
                viewModel.targetScrollBlockID = firstBlockID
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(novelReaderL10nFormat("novel_page_number_format", fallback: "第 %d 页", page.id + 1))
                        .font(.system(size: 14.5, weight: isActive ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(isActive ? Color.accentColor : .primary)
                    if !snippet.isEmpty {
                        Text(snippet)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private static let bookmarkDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private static func formatBookmarkDate(_ epochMs: Int64) -> String {
        bookmarkDateFormatter.string(from: Date(timeIntervalSince1970: Double(epochMs) / 1000.0))
    }
}

/// Lightweight prose block view that renders plain text & translated prose with native SwiftUI
/// `Text` (120 FPS in `LazyVStack`, zero UIViewRepresentable sizing overhead) and falls back to
/// cached `NovelTextKit2View` only when original inline ruby or clickable links are present.
// 用户决策：小说正文段落支持长按快捷菜单（重新翻译此段、复制原文/译文/双语对照）。
struct NovelProseBlockRow: View, Equatable {
    let novelId: Int
    let blockID: Int
    let segments: [NovelParsedSegment]
    let plainText: String
    let translatedOverride: String?
    let isBilingualMode: Bool
    let isRetranslating: Bool
    let canRetranslate: Bool
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let theme: NovelReaderTheme
    let onTapLink: (URL) -> Void
    let onRetranslate: () -> Void

    static func == (lhs: NovelProseBlockRow, rhs: NovelProseBlockRow) -> Bool {
        lhs.novelId == rhs.novelId
            && lhs.blockID == rhs.blockID
            && lhs.plainText == rhs.plainText
            && lhs.translatedOverride == rhs.translatedOverride
            && lhs.isBilingualMode == rhs.isBilingualMode
            && lhs.isRetranslating == rhs.isRetranslating
            && lhs.canRetranslate == rhs.canRetranslate
            && lhs.fontSize == rhs.fontSize
            && lhs.lineSpacing == rhs.lineSpacing
            && lhs.paragraphSpacing == rhs.paragraphSpacing
            && lhs.fontFamily == rhs.fontFamily
            && lhs.isBoldText == rhs.isBoldText
            && lhs.isJustifiedText == rhs.isJustifiedText
            && lhs.firstLineIndent == rhs.firstLineIndent
            && lhs.fontRevision == rhs.fontRevision
            && lhs.theme == rhs.theme
    }

    private var hasRichInlineSegments: Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    private nonisolated static func hasRichSegments(_ segments: [NovelParsedSegment]) -> Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    /// Splits inline prose segments by newline boundaries while preserving ruby annotations,
    /// external links (`[[jumpuri:...]]`), and page jumps (`[jump:N]`) per paragraph.
    private nonisolated static func splitSegmentsIntoParagraphs(
        _ segments: [NovelParsedSegment]
    ) -> [(plain: String, segments: [NovelParsedSegment])] {
        var result: [(plain: String, segments: [NovelParsedSegment])] = []
        var currentSegs: [NovelParsedSegment] = []
        var currentPlain = ""

        func trimEdgeWhitespace(from segs: [NovelParsedSegment]) -> [NovelParsedSegment] {
            var out = segs
            while let first = out.first, case let .text(str) = first {
                let trimmed = String(str.drop(while: { $0.isWhitespace || $0.isNewline }))
                if trimmed.isEmpty {
                    out.removeFirst()
                } else {
                    out[0] = .text(trimmed)
                    break
                }
            }
            while let last = out.last, case let .text(str) = last {
                var end = str.endIndex
                while end > str.startIndex {
                    let prev = str.index(before: end)
                    if str[prev].isWhitespace || str[prev].isNewline {
                        end = prev
                    } else {
                        break
                    }
                }
                let trimmed = String(str[..<end])
                if trimmed.isEmpty {
                    out.removeLast()
                } else {
                    out[out.count - 1] = .text(trimmed)
                    break
                }
            }
            return out
        }

        func flush() {
            let trimmedPlain = currentPlain.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPlain.isEmpty {
                let cleanedSegs = trimEdgeWhitespace(from: currentSegs)
                result.append((plain: trimmedPlain, segments: cleanedSegs))
            }
            currentSegs.removeAll(keepingCapacity: true)
            currentPlain.removeAll(keepingCapacity: true)
        }

        for seg in segments {
            switch seg {
            case let .text(raw):
                let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
                let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                for (idx, part) in parts.enumerated() {
                    if idx > 0 {
                        flush()
                    }
                    let piece = String(part)
                    if !piece.isEmpty {
                        currentSegs.append(.text(piece))
                        currentPlain.append(piece)
                    }
                }
            case let .ruby(base, _):
                currentSegs.append(seg)
                currentPlain.append(base)
            case let .link(title, _):
                currentSegs.append(seg)
                currentPlain.append(title)
            case let .pageJump(n):
                currentSegs.append(seg)
                currentPlain.append(novelReaderL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", n))
            default:
                break
            }
        }
        flush()
        return result
    }

    /// Builds paragraph-aligned bilingual pairs while preserving original inline ruby, `[jump:N]`,
    /// and external links on the original-text side whenever present.
    nonisolated static func richBilingualPairs(
        translated: String,
        original: String,
        originalSegments: [NovelParsedSegment]
    ) -> [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)] {
        guard hasRichSegments(originalSegments) else {
            return bilingualPairs(translated: translated, original: original).map {
                (translated: $0.translated, original: $0.original, originalSegments: nil)
            }
        }

        let tParas = translated
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let oRichParas = splitSegmentsIntoParagraphs(originalSegments)
        guard !tParas.isEmpty, !oRichParas.isEmpty else {
            return bilingualPairs(translated: translated, original: original).map {
                (translated: $0.translated, original: $0.original, originalSegments: nil)
            }
        }
        guard tParas.joined(separator: "\n") != oRichParas.map(\.plain).joined(separator: "\n") else {
            return []
        }

        let tCount = tParas.count
        let oCount = oRichParas.count
        if tCount == oCount {
            return zip(tParas, oRichParas).map {
                (translated: $0, original: $1.plain, originalSegments: hasRichSegments($1.segments) ? $1.segments : nil)
            }
        }

        var pairs: [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)] = []
        if tCount < oCount {
            pairs.reserveCapacity(tCount)
            for i in 0..<tCount {
                let start = (i * oCount) / tCount
                let end = ((i + 1) * oCount) / tCount
                let slice = oRichParas[start..<end]
                let origPlain = slice.map(\.plain).joined(separator: "\n")
                var mergedSegs: [NovelParsedSegment] = []
                for (offset, item) in slice.enumerated() {
                    if offset > 0 {
                        mergedSegs.append(.text("\n"))
                    }
                    mergedSegs.append(contentsOf: item.segments)
                }
                pairs.append((
                    translated: tParas[i],
                    original: origPlain,
                    originalSegments: hasRichSegments(mergedSegs) ? mergedSegs : nil
                ))
            }
        } else {
            pairs.reserveCapacity(oCount)
            for i in 0..<oCount {
                let start = (i * tCount) / oCount
                let end = ((i + 1) * tCount) / oCount
                let transSlice = tParas[start..<end].joined(separator: "\n")
                let item = oRichParas[i]
                pairs.append((
                    translated: transSlice,
                    original: item.plain,
                    originalSegments: hasRichSegments(item.segments) ? item.segments : nil
                ))
            }
        }
        return pairs
    }

    nonisolated static func bilingualPairs(translated: String, original: String) -> [(translated: String, original: String)] {
        let tParas = translated
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let oParas = original
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tParas.isEmpty, !oParas.isEmpty else { return [] }
        guard tParas.joined(separator: "\n") != oParas.joined(separator: "\n") else { return [] }

        let tCount = tParas.count
        let oCount = oParas.count
        if tCount == oCount {
            return zip(tParas, oParas).map { (translated: $0, original: $1) }
        }
        var pairs: [(translated: String, original: String)] = []
        if tCount < oCount {
            pairs.reserveCapacity(tCount)
            for i in 0..<tCount {
                let start = (i * oCount) / tCount
                let end = ((i + 1) * oCount) / tCount
                let origSlice = oParas[start..<end].joined(separator: "\n")
                pairs.append((translated: tParas[i], original: origSlice))
            }
        } else {
            pairs.reserveCapacity(oCount)
            for i in 0..<oCount {
                let start = (i * tCount) / oCount
                let end = ((i + 1) * tCount) / oCount
                let transSlice = tParas[start..<end].joined(separator: "\n")
                pairs.append((translated: transSlice, original: oParas[i]))
            }
        }
        return pairs
    }

    private var trimmedTranslation: String? {
        guard let raw = translatedOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func formattedBilingualCopy(translated: String) -> String {
        let pairs = Self.bilingualPairs(translated: translated, original: plainText)
        if !pairs.isEmpty {
            return pairs.map { pair in
                pair.translated == pair.original
                    ? pair.translated
                    : "\(pair.translated)\n\(pair.original)"
            }.joined(separator: "\n\n")
        }
        let cleanTrans = NovelTypography.formatProse(translated, firstLineIndent: false)
        let cleanOrig = NovelTypography.formatProse(plainText, firstLineIndent: false)
        return cleanTrans == cleanOrig ? cleanTrans : "\(cleanTrans)\n\(cleanOrig)"
    }

    @ViewBuilder
    private func renderPlainProse(
        _ formatted: String,
        size: Double,
        bold: Bool,
        color: Color,
        uiColor: UIColor,
        extraLineSpacing: CGFloat,
        keyTag: String,
        attachParagraphMenu: Bool = false,
        isTranslatedBlock: Bool = false
    ) -> some View {
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))
        if isJustifiedText {
            let lines = formatted.components(separatedBy: "\n")
            if attachParagraphMenu && lines.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(" ")
                                .font(NovelTypography.swiftUIFont(size: size, family: fontFamily, bold: bold))
                                .lineSpacing(extraLineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityHidden(true)
                        } else {
                            let fingerprint = NovelTypography.stableTextFingerprint(line)
                            let key = "\(novelId)|\(blockID)|\(keyTag)-p\(idx)|\(Int(size * 10))|\(Int(lineSpacing * 100))|\(Int(extraLineSpacing * 10))|\(Int(paraGap * 10))|\(fontFamily)|\(bold ? 1 : 0)|j|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                            let attr = NovelTypography.buildPlainAttributedProse(
                                text: line,
                                fontSize: size,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: extraLineSpacing,
                                paragraphSpacing: 0,
                                fontFamily: fontFamily,
                                bold: bold,
                                justified: true,
                                textColor: uiColor
                            )
                            NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                                .contentShape(Rectangle())
                                .modifier(paragraphActionMenu(for: line, isTranslated: isTranslatedBlock))
                        }
                    }
                }
            } else {
                let fingerprint = NovelTypography.stableTextFingerprint(formatted)
                let key = "\(novelId)|\(blockID)|\(keyTag)|\(Int(size * 10))|\(Int(lineSpacing * 100))|\(Int(extraLineSpacing * 10))|\(Int(paraGap * 10))|\(fontFamily)|\(bold ? 1 : 0)|j|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                let attr = NovelTypography.buildPlainAttributedProse(
                    text: formatted,
                    fontSize: size,
                    lineSpacing: lineSpacing,
                    extraLineSpacingOverride: extraLineSpacing,
                    paragraphSpacing: paraGap,
                    fontFamily: fontFamily,
                    bold: bold,
                    justified: true,
                    textColor: uiColor
                )
                if attachParagraphMenu {
                    NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                        .contentShape(Rectangle())
                        .modifier(paragraphActionMenu(for: formatted, isTranslated: isTranslatedBlock))
                } else {
                    NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                }
            }
        } else {
            let font = NovelTypography.swiftUIFont(size: size, family: fontFamily, bold: bold)
            let lines = formatted.components(separatedBy: "\n")
            if lines.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(" ")
                                .font(font)
                                .lineSpacing(extraLineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityHidden(true)
                        } else if attachParagraphMenu {
                            Text(line)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading).macTextSelectionEnabled()
                                .contentShape(Rectangle())
                                .modifier(paragraphActionMenu(for: line, isTranslated: isTranslatedBlock))
                        } else {
                            Text(line)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading).macTextSelectionEnabled()
                        }
                    }
                }
            } else if attachParagraphMenu {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).macTextSelectionEnabled()
                    .contentShape(Rectangle())
                    .modifier(paragraphActionMenu(for: formatted, isTranslated: isTranslatedBlock))
            } else {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).macTextSelectionEnabled()
            }
        }
    }

    private func paragraphActionMenu(
        for paragraphDisplayText: String,
        isTranslated: Bool
    ) -> NovelProseActionMenuModifier {
        let cleanParagraph = NovelTypography.formatProse(paragraphDisplayText, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if isTranslated, let translatedBlock = trimmedTranslation {
            // Defer O(L²) bilingual paragraph alignment until the user actually invokes a copy action
            // inside the long-press menu instead of running it eagerly per line inside SwiftUI `body`.
            return NovelProseActionMenuModifier(
                excerptText: cleanParagraph,
                secondaryExcerptText: nil,
                originalText: plainText,
                translatedText: cleanParagraph,
                bilingualCopyText: nil,
                lazyOriginalMatchContext: (translatedBlock: translatedBlock, originalBlock: plainText),
                theme: theme,
                fontFamily: fontFamily,
                fontSize: fontSize,
                canRetranslate: canRetranslate,
                isRetranslating: isRetranslating,
                onRetranslate: onRetranslate
            )
        } else {
            return NovelProseActionMenuModifier(
                excerptText: cleanParagraph,
                secondaryExcerptText: nil,
                originalText: cleanParagraph,
                translatedText: nil,
                bilingualCopyText: nil,
                theme: theme,
                fontFamily: fontFamily,
                fontSize: fontSize,
                canRetranslate: canRetranslate,
                isRetranslating: isRetranslating,
                onRetranslate: onRetranslate
            )
        }
    }

    @ViewBuilder
    private var proseContent: some View {
        let extraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))
        if let translated = trimmedTranslation {
            let pairs = isBilingualMode
                ? Self.richBilingualPairs(translated: translated, original: plainText, originalSegments: segments)
                : []
            if isBilingualMode && !pairs.isEmpty {
                let origFontSize = max(12.0, fontSize - 2.0)
                let origLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
                // 用户决策：双语对照采用逐段交错排版（每段译文紧跟对应原文），避免长块译文把原文顶出屏幕。
                VStack(alignment: .leading, spacing: max(8, paraGap + 2)) {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { idx, pair in
                        let pairTranslatedClean = NovelTypography.formatProse(pair.translated, firstLineIndent: false)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let pairOriginalClean = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let pairBilingualCopy = pairTranslatedClean == pairOriginalClean
                            ? pairTranslatedClean
                            : "\(pairTranslatedClean)\n\(pairOriginalClean)"
                        VStack(alignment: .leading, spacing: 5) {
                            renderPlainProse(
                                NovelTypography.formatProse(pair.translated, firstLineIndent: firstLineIndent),
                                size: fontSize,
                                bold: isBoldText,
                                color: theme.primaryTextColor,
                                uiColor: theme.primaryUITextColor,
                                extraLineSpacing: extraLineSpacing,
                                keyTag: "bt-\(idx)"
                            )

                            let origSegs = pair.originalSegments
                            let hasRichOrig = origSegs.map { Self.hasRichSegments($0) } ?? false
                            if pair.translated != pair.original || hasRichOrig {
                                Group {
                                    if hasRichOrig, let origSegs {
                                        let attr = NovelTypography.buildAttributedProse(
                                            segments: origSegs,
                                            fontSize: origFontSize,
                                            lineSpacing: lineSpacing,
                                            extraLineSpacingOverride: origLineSpacing,
                                            paragraphSpacing: paraGap,
                                            fontFamily: fontFamily,
                                            bold: false,
                                            firstLineIndent: false,
                                            justified: isJustifiedText,
                                            textColor: theme.secondaryUITextColor,
                                            secondaryColor: theme.secondaryUITextColor.withAlphaComponent(0.82),
                                            translatedOverride: nil
                                        )
                                        let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                                        let key = "\(novelId)|\(blockID)|bo-rich-\(idx)|\(Int(origFontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isJustifiedText ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                                        NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                                    } else {
                                        renderPlainProse(
                                            NovelTypography.formatProse(pair.original, firstLineIndent: false),
                                            size: origFontSize,
                                            bold: false,
                                            color: theme.secondaryTextColor,
                                            uiColor: theme.secondaryUITextColor,
                                            extraLineSpacing: origLineSpacing,
                                            keyTag: "bo-\(idx)"
                                        )
                                    }
                                }
                                .padding(.leading, 10)
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                                        .fill(theme.secondaryTextColor.opacity(0.28))
                                        .frame(width: 2)
                                        .padding(.vertical, 2)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .modifier(
                            NovelProseActionMenuModifier(
                                excerptText: pairTranslatedClean.isEmpty ? pairOriginalClean : pairTranslatedClean,
                                secondaryExcerptText: (pairOriginalClean.isEmpty || pairOriginalClean == pairTranslatedClean) ? nil : pairOriginalClean,
                                originalText: pairOriginalClean.isEmpty ? plainText : pairOriginalClean,
                                translatedText: pairTranslatedClean.isEmpty ? nil : pairTranslatedClean,
                                bilingualCopyText: pairBilingualCopy,
                                theme: theme,
                                fontFamily: fontFamily,
                                fontSize: fontSize,
                                canRetranslate: canRetranslate,
                                isRetranslating: isRetranslating,
                                onRetranslate: onRetranslate
                            )
                        )
                    }
                }
            } else {
                renderPlainProse(
                    NovelTypography.formatProse(translated, firstLineIndent: firstLineIndent),
                    size: fontSize,
                    bold: isBoldText,
                    color: theme.primaryTextColor,
                    uiColor: theme.primaryUITextColor,
                    extraLineSpacing: extraLineSpacing,
                    keyTag: "tr",
                    attachParagraphMenu: true,
                    isTranslatedBlock: true
                )
            }
        } else if !hasRichInlineSegments {
            renderPlainProse(
                NovelTypography.formatProse(plainText, firstLineIndent: firstLineIndent),
                size: fontSize,
                bold: isBoldText,
                color: theme.primaryTextColor,
                uiColor: theme.primaryUITextColor,
                extraLineSpacing: extraLineSpacing,
                keyTag: "pl",
                attachParagraphMenu: true,
                isTranslatedBlock: false
            )
        } else {
            let richParas = Self.splitSegmentsIntoParagraphs(segments)
            if richParas.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(richParas.enumerated()), id: \.offset) { idx, item in
                        let attr = NovelTypography.buildAttributedProse(
                            segments: item.segments,
                            fontSize: fontSize,
                            lineSpacing: lineSpacing,
                            paragraphSpacing: 0,
                            fontFamily: fontFamily,
                            bold: isBoldText,
                            firstLineIndent: firstLineIndent,
                            justified: isJustifiedText,
                            textColor: theme.primaryUITextColor,
                            secondaryColor: theme.secondaryUITextColor,
                            translatedOverride: nil
                        )
                        let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                        let key = "\(novelId)|\(blockID)|rich-\(idx)|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                        NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                            .contentShape(Rectangle())
                            .modifier(paragraphActionMenu(for: item.plain, isTranslated: false))
                    }
                }
            } else {
                let attr = NovelTypography.buildAttributedProse(
                    segments: segments,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    paragraphSpacing: paraGap,
                    fontFamily: fontFamily,
                    bold: isBoldText,
                    firstLineIndent: firstLineIndent,
                    justified: isJustifiedText,
                    textColor: theme.primaryUITextColor,
                    secondaryColor: theme.secondaryUITextColor,
                    translatedOverride: nil
                )
                let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                let key = "\(novelId)|\(blockID)|rich|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                    .contentShape(Rectangle())
                    .modifier(paragraphActionMenu(for: plainText, isTranslated: false))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isRetranslating {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.accentColor)
                    Text(novelReaderL10n("novel_retranslating_paragraph", fallback: "正在重新翻译此段…"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor)
                }
                .transition(.opacity)
            }

            proseContent
                .opacity(isRetranslating ? 0.72 : 1.0)
        }
    }
}

/// Shared paragraph-matching and native `UIMenu` builder for CoreText & SwiftUI paragraph context menus.
@MainActor
private enum NovelProseMenuBuilder {
    private static func normalizedForMatch(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{3000}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchedOriginalParagraph(
        forTouchedTranslated touched: String,
        translatedBlock: String,
        originalBlock: String
    ) -> String? {
        let needle = normalizedForMatch(touched)
        guard !needle.isEmpty else { return nil }
        let pairs = NovelProseBlockRow.bilingualPairs(translated: translatedBlock, original: originalBlock)
        guard !pairs.isEmpty else { return nil }
        if let exact = pairs.first(where: { normalizedForMatch($0.translated) == needle }) {
            return exact.original
        }
        if let containing = pairs.first(where: {
            let candidate = normalizedForMatch($0.translated)
            return !candidate.isEmpty && (candidate.contains(needle) || needle.contains(candidate))
        }) {
            return containing.original
        }
        return nil
    }

    static func makeUIMenu(
        touchedParagraph: String,
        originalBlockText: String,
        translatedBlockText: String?,
        canRetranslate: Bool,
        isRetranslating: Bool,
        onRetranslate: @escaping () -> Void
    ) -> UIMenu {
        let cleanTouched = NovelTypography.formatProse(touchedParagraph, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var copyActions: [UIAction] = []

        if let translatedBlock = translatedBlockText, !translatedBlock.isEmpty {
            let matchedOrig = matchedOriginalParagraph(
                forTouchedTranslated: cleanTouched,
                translatedBlock: translatedBlock,
                originalBlock: originalBlockText
            )
            let origForCopy = NovelTypography.formatProse(matchedOrig ?? originalBlockText, firstLineIndent: false)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_translation", fallback: "复制译文"),
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = cleanTouched
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_translation", fallback: "已复制译文"))
            })

            let bilingualCopy = cleanTouched == origForCopy ? cleanTouched : "\(cleanTouched)\n\(origForCopy)"
            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_bilingual", fallback: "复制双语对照"),
                image: UIImage(systemName: "rectangle.split.1x2")
            ) { _ in
                UIPasteboard.general.string = bilingualCopy
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_bilingual", fallback: "已复制双语对照"))
            })

            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_original", fallback: "复制原文"),
                image: UIImage(systemName: "doc.plaintext")
            ) { _ in
                UIPasteboard.general.string = origForCopy
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
            })
        } else {
            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_original", fallback: "复制原文"),
                image: UIImage(systemName: "doc.plaintext")
            ) { _ in
                UIPasteboard.general.string = cleanTouched
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
            })
        }

        var children: [UIMenuElement] = copyActions
        if canRetranslate {
            let retranslateAction = UIAction(
                title: novelReaderL10n(
                    isRetranslating ? "novel_retranslating_short" : "novel_retranslate_block",
                    fallback: isRetranslating ? "正在重新翻译…" : "重新翻译此段"
                ),
                image: UIImage(systemName: "arrow.clockwise"),
                attributes: isRetranslating ? [.disabled] : []
            ) { _ in
                onRetranslate()
            }
            children.append(UIMenu(options: .displayInline, children: [retranslateAction]))
        }
        return UIMenu(children: children)
    }
}

/// Native iOS `.contextMenu` attached at single-paragraph granularity with a compact themed excerpt preview.
/// Preserves Apple's fluid spring lift, backdrop blur, and Liquid Glass menu morph animation
/// while ensuring only the touched paragraph shrinks and previews — never an entire page or multi-paragraph chunk.
// 用户决策：小说段落长按必须按单个自然段触发原生 `.contextMenu`（单段缩小 + 单段预览卡），严禁对整页或整块多段正文触发缩小预览。
private struct NovelProseActionMenuModifier: ViewModifier {
    let excerptText: String
    let secondaryExcerptText: String?
    let originalText: String
    let translatedText: String?
    let bilingualCopyText: String?
    var lazyOriginalMatchContext: (translatedBlock: String, originalBlock: String)? = nil
    let theme: NovelReaderTheme
    let fontFamily: String
    let fontSize: Double
    let canRetranslate: Bool
    let isRetranslating: Bool
    let onRetranslate: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    private var effectiveColorScheme: ColorScheme {
        switch theme {
        case .night: return .dark
        case .paper, .sepia, .sage: return .light
        case .auto: return systemColorScheme
        }
    }

    private func clampedExcerpt(_ raw: String, limit: Int) -> String {
        let formatted = NovelTypography.formatProse(raw, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if formatted.count <= limit { return formatted }
        return String(formatted.prefix(limit)) + "…"
    }

    private var previewExcerpt: String {
        clampedExcerpt(excerptText, limit: secondaryExcerptText == nil ? 220 : 140)
    }

    private var secondaryPreviewExcerpt: String? {
        guard let secondary = secondaryExcerptText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !secondary.isEmpty else { return nil }
        return clampedExcerpt(secondary, limit: 120)
    }

    func body(content: Content) -> some View {
        content
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contextMenu {
                if let translated = translatedText {
                    Button {
                        NovelProseMenuCoordinator.markLongPressTriggered()
                        UIPasteboard.general.string = NovelTypography.formatProse(translated, firstLineIndent: false)
                        PixAPHaptics.selection()
                        NativeHUD.showSuccess(novelReaderL10n("novel_copied_translation", fallback: "已复制译文"))
                    } label: {
                        Label(novelReaderL10n("novel_copy_translation", fallback: "复制译文"), systemImage: "doc.on.doc")
                    }

                    if bilingualCopyText != nil || lazyOriginalMatchContext != nil {
                        Button {
                            NovelProseMenuCoordinator.markLongPressTriggered()
                            let bilingual: String
                            if let precomputed = bilingualCopyText {
                                bilingual = precomputed
                            } else if let ctx = lazyOriginalMatchContext {
                                let matched = NovelProseMenuBuilder.matchedOriginalParagraph(
                                    forTouchedTranslated: translated,
                                    translatedBlock: ctx.translatedBlock,
                                    originalBlock: ctx.originalBlock
                                ) ?? ctx.originalBlock
                                bilingual = translated == matched ? translated : "\(translated)\n\(matched)"
                            } else {
                                bilingual = translated
                            }
                            UIPasteboard.general.string = bilingual
                            PixAPHaptics.selection()
                            NativeHUD.showSuccess(novelReaderL10n("novel_copied_bilingual", fallback: "已复制双语对照"))
                        } label: {
                            Label(novelReaderL10n("novel_copy_bilingual", fallback: "复制双语对照"), systemImage: "rectangle.split.1x2")
                        }
                    }
                }

                Button {
                    NovelProseMenuCoordinator.markLongPressTriggered()
                    let resolvedOriginal: String
                    if let ctx = lazyOriginalMatchContext, let translated = translatedText {
                        resolvedOriginal = NovelProseMenuBuilder.matchedOriginalParagraph(
                            forTouchedTranslated: translated,
                            translatedBlock: ctx.translatedBlock,
                            originalBlock: ctx.originalBlock
                        ) ?? ctx.originalBlock
                    } else {
                        resolvedOriginal = originalText
                    }
                    UIPasteboard.general.string = NovelTypography.formatProse(resolvedOriginal, firstLineIndent: false)
                    PixAPHaptics.selection()
                    NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
                } label: {
                    Label(novelReaderL10n("novel_copy_original", fallback: "复制原文"), systemImage: "doc.plaintext")
                }

                if canRetranslate {
                    Divider()
                    Button {
                        NovelProseMenuCoordinator.markLongPressTriggered()
                        onRetranslate()
                    } label: {
                        Label(
                            novelReaderL10n(
                                isRetranslating ? "novel_retranslating_short" : "novel_retranslate_block",
                                fallback: isRetranslating ? "正在重新翻译…" : "重新翻译此段"
                            ),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .disabled(isRetranslating)
                }
            } preview: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(previewExcerpt)
                        .font(NovelTypography.swiftUIFont(size: min(max(fontSize, 14.5), 18.0), family: fontFamily, bold: false))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(5)
                        .lineLimit(secondaryPreviewExcerpt == nil ? 6 : 4)
                        .multilineTextAlignment(.leading)

                    if let secondary = secondaryPreviewExcerpt {
                        Text(secondary)
                            .font(NovelTypography.swiftUIFont(size: min(max(fontSize - 2.0, 12.5), 15.5), family: fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor)
                            .lineSpacing(4)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(theme.secondaryTextColor.opacity(0.28))
                                    .frame(width: 2)
                                    .padding(.vertical, 2)
                            }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .frame(minWidth: 260, idealWidth: 316, maxWidth: 340, alignment: .leading)
                .background(theme.backgroundColor)
                .environment(\.colorScheme, effectiveColorScheme)
            }
    }
}

/// Lightweight observable container for total rendered pages so paged footers refresh
/// `"X / N"` and percentage labels in place without invalidating the 3D curl page host hash.
@MainActor
final class NovelTotalPagesBox: ObservableObject {
    @Published var totalPages: Int

    init(totalPages: Int) {
        self.totalPages = max(1, totalPages)
    }
}

/// Tiny leaf footer view observing `NovelTotalPagesBox` so total-page changes during background
/// pre-translation never trigger re-layout or destruction of the main CoreText prose column.
private struct NovelPagedFooterTotalPagesView: View {
    let pageIndexZeroBased: Int
    let isTwoColumnBlankEnding: Bool
    let fontFamily: String
    let textColor: Color
    let chromeHidden: Bool
    let showImmersiveStatusBar: Bool
    let isLivePage: Bool
    @ObservedObject var totalPagesBox: NovelTotalPagesBox

    private var liveTotalPages: Int {
        max(1, totalPagesBox.totalPages)
    }

    private var liveProgressPercent: Int {
        guard liveTotalPages > 1 else { return 100 }
        let idx = min(liveTotalPages - 1, max(0, pageIndexZeroBased))
        return Int(((Double(idx) / Double(liveTotalPages - 1)) * 100.0).rounded())
    }

    var body: some View {
        if isTwoColumnBlankEnding {
            let label = NovelReaderCopy.totalPagesLabel(liveTotalPages)
            if chromeHidden && showImmersiveStatusBar {
                NovelImmersiveStatusInfoView(
                    fontFamily: fontFamily,
                    textColor: textColor,
                    trailingText: label,
                    isLive: isLivePage
                )
            } else {
                Text(label)
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                    .foregroundStyle(textColor)
            }
        } else {
            HStack {
                Text(NovelReaderCopy.pageFractionLabel(pageIndexZeroBased + 1, total: liveTotalPages))
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                    .foregroundStyle(textColor)
                Spacer()
                if chromeHidden && showImmersiveStatusBar {
                    NovelImmersiveStatusInfoView(
                        fontFamily: fontFamily,
                        textColor: textColor,
                        trailingText: "\(liveProgressPercent)%",
                        isLive: isLivePage
                    )
                } else {
                    Text("\(liveProgressPercent)%")
                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                        .foregroundStyle(textColor)
                }
            }
        }
    }
}

/// Standalone value-snapshot page view rendered inside `NovelPageCurlView`'s child `UIHostingController`.
/// Never captures or invokes methods on `NovelReaderRootView` (`@State` / `@Environment`), eliminating
/// SwiftUI nested-hosting-controller re-entrancy crashes while filling 100% of the screen edge-to-edge.
struct NovelReaderCurlPageSnapshotView: View {
    let slotIndex: Int
    let isTwoColumn: Bool
    let pages: [NovelRenderedPage]
    let totalPages: Int
    let totalPagesBox: NovelTotalPagesBox
    let novel: PixivNovel?
    let seriesNavigation: PixivNovelSeriesNavigation?
    let chapterTitle: String?
    let metrics: NovelReaderViewModel.PagedLayoutMetrics
    let theme: NovelReaderTheme
    let isDarkSurface: Bool
    let chromeHidden: Bool
    let showImmersiveStatusBar: Bool
    let isLivePage: Bool
    let novelId: Int
    let paginationRevision: Int
    let showTranslation: Bool
    let isBilingualMode: Bool
    let translatedTitle: String?
    let translatedChapters: [Int: String]
    let translatedBlocks: [Int: String]
    let retranslatingBlockIDs: Set<Int>
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let onOpenArtwork: (Int) -> Void
    let onOpenNovel: (Int) -> Void
    let onOpenComments: () -> Void
    let onSaveUploadedImage: (String) -> Void
    let onTapLink: (URL) -> Void
    let onRetranslate: (Int, String) -> Void

    private var page: NovelRenderedPage? {
        pages.indices.contains(slotIndex) ? pages[slotIndex] : nil
    }

    private var isLeftHalf: Bool {
        slotIndex % 2 == 0
    }

    private var isFinalPage: Bool {
        if isTwoColumn {
            return !isLeftHalf && (slotIndex + 1 >= totalPages)
        }
        return (page?.id ?? slotIndex) + 1 >= totalPages
    }

    var body: some View {
        let hPad = metrics.horizontalPadding
        VStack(spacing: 0) {
            // Full-bleed top band containing safe-area inset + running chapter header
            VStack(spacing: 0) {
                Color.clear.frame(height: metrics.safeTopInset)
                Group {
                    if chromeHidden && showImmersiveStatusBar && slotIndex > (isTwoColumn ? (isLeftHalf ? 0 : 1) : 0) {
                        HStack {
                            if !isTwoColumn || isLeftHalf {
                                if let chapterTitle {
                                    Text(chapterTitle)
                                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                                        .lineLimit(1)
                                }
                                Spacer()
                            } else {
                                Spacer()
                                Text(NovelReaderCopy.twoColumnLabel)
                                    .font(NovelTypography.swiftUIFont(size: 11, family: fontFamily, bold: false))
                                    .foregroundStyle(theme.secondaryTextColor.opacity(0.6))
                            }
                        }
                        .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset + hPad)
                        .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset + hPad)
                        .frame(maxWidth: isTwoColumn ? 640 : 740, maxHeight: .infinity, alignment: .center)
                        .frame(maxWidth: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .trailing : .leading) : .center)
                    } else {
                        Color.clear
                    }
                }
                .frame(height: metrics.headerBandHeight)
            }
            .frame(height: metrics.topInset)

            // Main page prose column
            Group {
                if let page {
                    pageColumnBody(page: page)
                        .frame(width: metrics.usableWidth, alignment: .topLeading)
                        .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset)
                        .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset)
                        .frame(maxWidth: isTwoColumn ? 640 : .infinity, maxHeight: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .topTrailing : .topLeading) : .top)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .topTrailing : .topLeading) : .top)
                } else if isTwoColumn && !isLeftHalf {
                    VStack(alignment: .leading, spacing: 14) {
                        Spacer(minLength: 24)
                        Text(novelReaderL10n("novel_the_end", fallback: "全篇完"))
                            .font(NovelTypography.swiftUIFont(size: 13, family: fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor)
                            .frame(maxWidth: .infinity, alignment: .center)
                        if let nav = seriesNavigation, (nav.prevNovel != nil || nav.nextNovel != nil) {
                            endingNavigationCard(nav)
                        }
                        endingCommentsButton
                        Spacer()
                    }
                    .padding(.leading, 24)
                    .padding(.trailing, metrics.safeTrailingInset + hPad)
                    .frame(maxWidth: 640, maxHeight: .infinity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
            }

            // Full-bleed bottom footer band containing page number / status info + bottom safe-area inset
            VStack(spacing: 0) {
                HStack {
                    if isTwoColumn {
                        if isLeftHalf {
                            Text(NovelReaderCopy.singlePageLabel(slotIndex + 1))
                                .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                            Spacer()
                        } else {
                            Spacer()
                            if page != nil {
                                let label = NovelReaderCopy.singlePageLabel(slotIndex + 1)
                                if chromeHidden && showImmersiveStatusBar {
                                    NovelImmersiveStatusInfoView(
                                        fontFamily: fontFamily,
                                        textColor: theme.secondaryTextColor.opacity(0.72),
                                        trailingText: label,
                                        isLive: isLivePage
                                    )
                                } else {
                                    Text(label)
                                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                        .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                                }
                            } else {
                                NovelPagedFooterTotalPagesView(
                                    pageIndexZeroBased: slotIndex,
                                    isTwoColumnBlankEnding: true,
                                    fontFamily: fontFamily,
                                    textColor: theme.secondaryTextColor.opacity(0.72),
                                    chromeHidden: chromeHidden,
                                    showImmersiveStatusBar: showImmersiveStatusBar,
                                    isLivePage: isLivePage,
                                    totalPagesBox: totalPagesBox
                                )
                            }
                        }
                    } else {
                        NovelPagedFooterTotalPagesView(
                            pageIndexZeroBased: page?.id ?? slotIndex,
                            isTwoColumnBlankEnding: false,
                            fontFamily: fontFamily,
                            textColor: theme.secondaryTextColor.opacity(0.72),
                            chromeHidden: chromeHidden,
                            showImmersiveStatusBar: showImmersiveStatusBar,
                            isLivePage: isLivePage,
                            totalPagesBox: totalPagesBox
                        )
                    }
                }
                .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset + hPad)
                .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset + hPad)
                .frame(maxWidth: isTwoColumn ? 640 : 740)
                .frame(maxWidth: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .trailing : .leading) : .center)
                .frame(height: metrics.bottomFooterHeight, alignment: .center)

                Color.clear.frame(height: metrics.safeBottomInset)
            }
            .frame(height: metrics.bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
        .overlay(alignment: isLeftHalf ? .trailing : .leading) {
            if isTwoColumn {
                HStack(spacing: 0) {
                    if !isLeftHalf {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(width: 0.75)
                    }
                    LinearGradient(
                        colors: isLeftHalf
                            ? [.clear, Color.black.opacity(isDarkSurface ? 0.16 : 0.045)]
                            : [Color.black.opacity(isDarkSurface ? 0.16 : 0.045), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 10)
                }
                .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, isDarkSurface ? .dark : .light)
    }

    @ViewBuilder
    private func pageColumnBody(page: NovelRenderedPage) -> some View {
        let needsEndingFallbackScroll = isFinalPage
            && (page.hasImage || (page.estimatedUsedHeight + 165) > metrics.usableHeight)

        let stack = VStack(alignment: .leading, spacing: metrics.sliceSpacing) {
            if page.id == 0, let novel {
                bookTitleHeader(novel: novel)
            }
            ForEach(page.slices) { slice in
                sliceRow(slice)
            }
            if isFinalPage {
                if let nav = seriesNavigation, (nav.prevNovel != nil || nav.nextNovel != nil) {
                    endingNavigationCard(nav)
                        .padding(.top, 8)
                }
                endingCommentsButton
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, metrics.columnVerticalPadding)
        .frame(width: metrics.usableWidth, alignment: .topLeading)

        if needsEndingFallbackScroll {
            ScrollView(.vertical, showsIndicators: false) {
                stack
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            stack
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
    }

    private func bookTitleHeader(novel: PixivNovel) -> some View {
        let translated = showTranslation ? translatedTitle : nil
        return VStack(alignment: .leading, spacing: 6) {
            Text(translated ?? novel.title)
                .font(NovelTypography.swiftUIFont(size: min(26, fontSize + 5), family: fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showTranslation && isBilingualMode,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novel.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(novel.title)
                    .font(NovelTypography.swiftUIFont(size: max(12, fontSize - 1.5), family: fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(novel.user.name)
                .font(NovelTypography.swiftUIFont(size: max(12.5, fontSize - 3.5), family: fontFamily, bold: false))
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(theme.secondaryTextColor.opacity(0.22))
                .frame(height: 0.5)
                .padding(.top, 6)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func sliceRow(_ slice: NovelPageSlice) -> some View {
        switch slice {
        case let .chapter(_, _, title, translatedTitle, _):
            // Render strictly from the paginated slice's measured translation so headers never expand ahead of repagination.
            let liveTranslated = showTranslation ? translatedTitle : nil
            let displayTitle = liveTranslated ?? title
            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(NovelTypography.swiftUIFont(size: min(26, fontSize + 4), family: fontFamily, bold: true))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showTranslation && isBilingualMode,
                   let tr = liveTranslated,
                   tr.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                    Text(title)
                        .font(NovelTypography.swiftUIFont(size: max(12, fontSize - 2), family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 44, height: 2.5)
                    .clipShape(Capsule())
            }
            .padding(.top, 10)

        case let .proseSlice(sliceID, sourceBlockID, text, originalText, translatedText, _, _, _, _, attributedSlice, measuredHeight):
            let liveTranslation = showTranslation
                ? (translatedBlocks[sourceBlockID] ?? translatedText)
                : nil
            NovelPagedProseSliceRow(
                novelId: novelId,
                paginationRevision: paginationRevision,
                sliceID: sliceID,
                sourceBlockID: sourceBlockID,
                displayText: text,
                attributedSlice: attributedSlice,
                measuredHeight: measuredHeight,
                usableWidth: metrics.usableWidth,
                bilingualPairs: nil,
                originalBlockText: originalText,
                liveTranslatedBlockText: liveTranslation,
                isRetranslating: retranslatingBlockIDs.contains(sourceBlockID),
                canRetranslate: TranslationService.shared.canTranslate,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing,
                fontFamily: fontFamily,
                isBoldText: isBoldText,
                isJustifiedText: isJustifiedText,
                firstLineIndent: firstLineIndent,
                fontRevision: fontRevision,
                theme: theme,
                onTapLink: onTapLink,
                onRetranslate: { onRetranslate(sourceBlockID, originalText) }
            )

        case let .bilingualProseSlice(sliceID, sourceBlockID, pairs, originalText, translatedText, _):
            let liveTranslation = showTranslation
                ? (translatedBlocks[sourceBlockID] ?? translatedText)
                : translatedText
            NovelPagedProseSliceRow(
                novelId: novelId,
                paginationRevision: paginationRevision,
                sliceID: sliceID,
                sourceBlockID: sourceBlockID,
                displayText: "",
                attributedSlice: nil,
                measuredHeight: 0,
                usableWidth: metrics.usableWidth,
                bilingualPairs: pairs,
                originalBlockText: originalText,
                liveTranslatedBlockText: liveTranslation,
                isRetranslating: retranslatingBlockIDs.contains(sourceBlockID),
                canRetranslate: TranslationService.shared.canTranslate,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing,
                fontFamily: fontFamily,
                isBoldText: isBoldText,
                isJustifiedText: isJustifiedText,
                firstLineIndent: firstLineIndent,
                fontRevision: fontRevision,
                theme: theme,
                onTapLink: onTapLink,
                onRetranslate: { onRetranslate(sourceBlockID, originalText) }
            )

        case let .pixivImage(_, _, illustId, _, previewURL):
            let imgMaxH = metrics.imageMaxRenderHeight
            Button {
                onOpenArtwork(illustId)
            } label: {
                VStack(alignment: .center, spacing: 8) {
                    NovelAsyncImageView(
                        source: previewURL,
                        contentMode: .fit,
                        cornerRadius: 14,
                        placeholderMinHeight: min(140, imgMaxH)
                    )
                    .frame(maxHeight: imgMaxH)
                    HStack(spacing: 10) {
                        Label(NovelReaderCopy.illustLabel(illustId), systemImage: "photo")
                        Text("·")
                        Text(NovelReaderCopy.tapToViewArtwork)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
                .padding(10)
                .frame(maxHeight: metrics.imageCardReservedHeight)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.surfaceColor)
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .center)

        case let .uploadedImage(_, _, _, url):
            let imgMaxH = metrics.imageMaxRenderHeight
            VStack(alignment: .trailing, spacing: 6) {
                NovelAsyncImageView(
                    source: url,
                    contentMode: .fit,
                    cornerRadius: 14,
                    placeholderMinHeight: min(140, imgMaxH)
                )
                .frame(maxHeight: imgMaxH)
                .contextMenu {
                    Button {
                        onSaveUploadedImage(url)
                    } label: {
                        Label(NovelReaderCopy.saveImage, systemImage: "square.and.arrow.down")
                    }
                }
                Button {
                    onSaveUploadedImage(url)
                } label: {
                    Label(NovelReaderCopy.saveImage, systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .frame(maxHeight: metrics.imageCardReservedHeight)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.surfaceColor)
            )
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func endingNavigationCard(_ nav: PixivNovelSeriesNavigation) -> some View {
        NovelSeriesNavCardView(
            nav: nav,
            showTranslation: showTranslation,
            cardSurfaceColor: theme.surfaceColor,
            onOpenNovel: onOpenNovel
        )
    }

    private var endingCommentsButton: some View {
        Button(action: onOpenComments) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                Text(novelReaderL10nFormat("novel_view_comments_count_format", fallback: "查看评论 (%d)", novel?.totalComments ?? 0))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Screen-fitted paged prose slice view backed by pixel-identical CoreText measurement & `CTFrameDraw` rendering.
/// Renders pre-formatted single-language slices, bilingual pair slices, or rich ruby/link slices
/// with 0% `...` truncation and 0% vertical half-line clipping, while preserving the full block-level
/// long-press context menu (retranslate & copy original / translation / bilingual).
private struct NovelPagedProseSliceRow: View, Equatable {
    let novelId: Int
    let paginationRevision: Int
    let sliceID: String
    let sourceBlockID: Int
    let displayText: String
    let attributedSlice: NSAttributedString?
    let measuredHeight: CGFloat
    let usableWidth: CGFloat
    let bilingualPairs: [NovelBilingualPair]?
    let originalBlockText: String
    let liveTranslatedBlockText: String?
    let isRetranslating: Bool
    let canRetranslate: Bool
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let theme: NovelReaderTheme
    let onTapLink: (URL) -> Void
    let onRetranslate: () -> Void

    static func == (lhs: NovelPagedProseSliceRow, rhs: NovelPagedProseSliceRow) -> Bool {
        lhs.novelId == rhs.novelId
            && lhs.paginationRevision == rhs.paginationRevision
            && lhs.sliceID == rhs.sliceID
            && lhs.sourceBlockID == rhs.sourceBlockID
            && lhs.displayText == rhs.displayText
            && lhs.attributedSlice == rhs.attributedSlice
            && abs(lhs.measuredHeight - rhs.measuredHeight) < 0.5
            && abs(lhs.usableWidth - rhs.usableWidth) < 0.5
            && lhs.bilingualPairs == rhs.bilingualPairs
            && lhs.originalBlockText == rhs.originalBlockText
            && lhs.liveTranslatedBlockText == rhs.liveTranslatedBlockText
            && lhs.isRetranslating == rhs.isRetranslating
            && lhs.canRetranslate == rhs.canRetranslate
            && lhs.fontSize == rhs.fontSize
            && lhs.lineSpacing == rhs.lineSpacing
            && lhs.paragraphSpacing == rhs.paragraphSpacing
            && lhs.fontFamily == rhs.fontFamily
            && lhs.isBoldText == rhs.isBoldText
            && lhs.isJustifiedText == rhs.isJustifiedText
            && lhs.firstLineIndent == rhs.firstLineIndent
            && lhs.fontRevision == rhs.fontRevision
            && lhs.theme == rhs.theme
    }

    private var trimmedTranslation: String? {
        guard let raw = liveTranslatedBlockText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func formattedBilingualCopy(translated: String) -> String {
        let pairs = NovelProseBlockRow.bilingualPairs(translated: translated, original: originalBlockText)
        if !pairs.isEmpty {
            return pairs.map { pair in
                pair.translated == pair.original
                    ? pair.translated
                    : "\(pair.translated)\n\(pair.original)"
            }.joined(separator: "\n\n")
        }
        let cleanTrans = NovelTypography.formatProse(translated, firstLineIndent: false)
        let cleanOrig = NovelTypography.formatProse(originalBlockText, firstLineIndent: false)
        return cleanTrans == cleanOrig ? cleanTrans : "\(cleanTrans)\n\(cleanOrig)"
    }

    private func makeSingleParagraphMenuHandler() -> NovelCoreTextParagraphMenuHandler {
        let currentTheme = theme
        let origBlock = originalBlockText
        let transBlock = trimmedTranslation
        let allowRetranslate = canRetranslate
        let retranslating = isRetranslating
        let retranslateAction = onRetranslate
        return NovelCoreTextParagraphMenuHandler(
            backgroundColor: { currentTheme.backgroundUIColor },
            interfaceStyle: currentTheme.uiUserInterfaceStyle,
            makeMenu: { paragraphText in
                NovelProseMenuBuilder.makeUIMenu(
                    touchedParagraph: paragraphText,
                    originalBlockText: origBlock,
                    translatedBlockText: transBlock,
                    canRetranslate: allowRetranslate,
                    isRetranslating: retranslating,
                    onRetranslate: retranslateAction
                )
            },
            onInteractionTriggered: {
                NovelProseMenuCoordinator.markLongPressTriggered()
            }
        )
    }

    @ViewBuilder
    private func renderCoreTextSlice(
        attributed: NSAttributedString,
        width: CGFloat,
        height: CGFloat,
        keyTag: String,
        allowLinks: Bool,
        paragraphMenuHandler: NovelCoreTextParagraphMenuHandler? = nil
    ) -> some View {
        let safeW = max(60, floor(width))
        let safeH = height > 0 ? height : NovelCoreTextEngine.measureHeight(attributed: attributed, width: safeW)
        let fingerprint = NovelTypography.stableTextFingerprint(attributed.string)
        let key = "\(novelId)|\(paginationRevision)|\(sliceID)|\(keyTag)|\(Int(safeW))|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paragraphSpacing * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
        NovelCoreTextSliceView(
            contentKey: key,
            attributedText: attributed,
            preferredWidth: safeW,
            premeasuredHeight: safeH,
            onTapLink: allowLinks ? onTapLink : nil,
            paragraphMenuHandler: paragraphMenuHandler
        )
        .frame(width: safeW, height: max(1, safeH), alignment: .topLeading)
    }

    @ViewBuilder
    private var sliceContent: some View {
        let extraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))

        if let pairs = bilingualPairs, !pairs.isEmpty {
            let origFontSize = max(12.0, fontSize - 2.0)
            let origLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
            let origWidth = max(60, usableWidth - 10)
            VStack(alignment: .leading, spacing: max(8, paraGap + 2)) {
                ForEach(pairs) { pair in
                    let pairTransClean = NovelTypography.formatProse(pair.translated, firstLineIndent: false)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let pairOrigClean = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let pairBilingualCopy: String? = {
                        guard !pairTransClean.isEmpty else { return nil }
                        if pairOrigClean.isEmpty || pairTransClean == pairOrigClean {
                            return pairTransClean
                        }
                        return "\(pairTransClean)\n\(pairOrigClean)"
                    }()
                    VStack(alignment: .leading, spacing: 5) {
                        if !pair.translated.isEmpty {
                            let tAttr = pair.translatedAttributed ?? NovelTypography.buildPlainAttributedProse(
                                text: pair.translated,
                                fontSize: fontSize,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: extraLineSpacing,
                                paragraphSpacing: paraGap,
                                fontFamily: fontFamily,
                                bold: isBoldText,
                                justified: isJustifiedText,
                                textColor: theme.primaryUITextColor
                            )
                            renderCoreTextSlice(
                                attributed: tAttr,
                                width: usableWidth,
                                height: pair.translatedHeight,
                                keyTag: "pt-\(pair.id)",
                                allowLinks: false
                            )
                        }
                        if !pair.original.isEmpty {
                            let oAttr = pair.originalAttributed ?? NovelTypography.buildPlainAttributedProse(
                                text: pair.original,
                                fontSize: origFontSize,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: origLineSpacing,
                                paragraphSpacing: paraGap,
                                fontFamily: fontFamily,
                                bold: false,
                                justified: isJustifiedText,
                                textColor: theme.secondaryUITextColor
                            )
                            renderCoreTextSlice(
                                attributed: oAttr,
                                width: origWidth,
                                height: pair.originalHeight,
                                keyTag: "po-\(pair.id)",
                                allowLinks: true
                            )
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(theme.secondaryTextColor.opacity(0.28))
                                    .frame(width: 2)
                                    .padding(.vertical, 2)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .modifier(
                        NovelProseActionMenuModifier(
                            excerptText: pairTransClean.isEmpty ? pairOrigClean : pairTransClean,
                            secondaryExcerptText: (pairOrigClean.isEmpty || pairOrigClean == pairTransClean) ? nil : pairOrigClean,
                            originalText: pairOrigClean.isEmpty ? originalBlockText : pairOrigClean,
                            translatedText: pairTransClean.isEmpty ? nil : pairTransClean,
                            bilingualCopyText: pairBilingualCopy,
                            theme: theme,
                            fontFamily: fontFamily,
                            fontSize: fontSize,
                            canRetranslate: canRetranslate,
                            isRetranslating: isRetranslating,
                            onRetranslate: onRetranslate
                        )
                    )
                }
            }
        } else if let attributedSlice {
            renderCoreTextSlice(
                attributed: attributedSlice,
                width: usableWidth,
                height: measuredHeight,
                keyTag: "ct",
                allowLinks: true,
                paragraphMenuHandler: makeSingleParagraphMenuHandler()
            )
        } else {
            let fallbackAttr = NovelTypography.buildPlainAttributedProse(
                text: displayText,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                extraLineSpacingOverride: extraLineSpacing,
                paragraphSpacing: paraGap,
                fontFamily: fontFamily,
                bold: isBoldText,
                justified: isJustifiedText,
                textColor: theme.primaryUITextColor
            )
            renderCoreTextSlice(
                attributed: fallbackAttr,
                width: usableWidth,
                height: measuredHeight,
                keyTag: "pl",
                allowLinks: false,
                paragraphMenuHandler: makeSingleParagraphMenuHandler()
            )
        }
    }

    var body: some View {
        sliceContent
            .opacity(isRetranslating ? 0.72 : 1.0)
            .overlay(alignment: .topTrailing) {
                if isRetranslating {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Color.accentColor)
                        Text(novelReaderL10n("novel_retranslating_badge", fallback: "重译中…"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.surfaceColor.opacity(0.92), in: Capsule())
                    .allowsHitTesting(false)
                }
            }
    }
}
