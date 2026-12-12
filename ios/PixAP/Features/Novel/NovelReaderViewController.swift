import CoreText
import PixAPCore
import SwiftUI
import UIKit

private func novelReaderL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelReaderL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelReaderL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Novel Reader Render Blocks

enum NovelRenderBlock: Identifiable, Equatable {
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

struct NovelBilingualPair: Identifiable, Equatable {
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
enum NovelPageSlice: Identifiable, Equatable {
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

struct NovelRenderedPage: Identifiable, Equatable {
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
    let novel: PixivNovel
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
    private var blocksByID: [Int: NovelRenderBlock] = [:]
    private var combinedScrollBlocksCache: [NovelRenderBlock]?
    private var pendingViewportSize: CGSize?
    private var pendingViewportInsets: EdgeInsets?
    private var viewportCoalesceTask: Task<Void, Never>?
    private var pageTurnSideEffectsTask: Task<Void, Never>?
    private var pendingImmediatePageTurnTranslation = false
    private var translationRepaginateTask: Task<Void, Never>?
    private var translationContentRevision: Int = 0 {
        didSet { invalidateCombinedScrollBlocksCache() }
    }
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
    private var lastNotifiedScrollEpisodeOrdinal: Int = 0
    private var failedScrollAppendIDs: Set<Int> = []
    private var recordedScrollHistoryIDs: Set<Int> = []

    // 用户决策：进度拖动、目录或文内搜索跳转后提供「返回原位置」悬浮胶囊。
    @Published var jumpReturnOrigin: NovelJumpOrigin?
    private var jumpReturnDismissTask: Task<Void, Never>?
    private var jumpOriginManualTurnsCount: Int = 0

    // 用户决策：小说阅读器支持本地多书签持久化与快捷增删跳转。
    @Published var localBookmarks: [NovelLocalBookmark] = []
    private var ephemeralBookmarksByNovel: [Int: [NovelLocalBookmark]] = [:]
    private var nextEphemeralBookmarkID: Int = -1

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
        didSet { invalidateCombinedScrollBlocksCache() }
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
    @Published var cloudMarkedPage: Int?
    @Published var isUpdatingCloudMarker = false
    @Published var targetScrollBlockID: Int?
    var lastVisibleBlockID: Int = 0
    private var visibleBlockIDs: Set<Int> = []
    private var scrollDebounceTask: Task<Void, Never>?
    private var progressSaveDebounceTask: Task<Void, Never>?
    private var cloudMarkerTask: Task<Void, Never>?
    private var didEnterReadingSession = false
    private var initialPageOverride: Int?
    private var ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)?

    var isEphemeralPreview: Bool { ephemeralSample != nil }
    var isCloudMarked: Bool { cloudMarkedPage != nil }

    // Lazy Series TOC (fetched only when the user opens the Directory sheet)
    @Published var seriesEpisodes: [PixivNovel] = []
    @Published var seriesNextURL: String?
    @Published var isLoadingSeriesTOC = false
    private var didLoadSeriesTOC = false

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

    func loadSeriesTOCIfNeeded() async {
        guard let sid = resolvedSeriesId, !didLoadSeriesTOC, !isLoadingSeriesTOC else { return }
        if let debugEpisodes = DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) {
            seriesEpisodes = debugEpisodes
            seriesNextURL = nil
            didLoadSeriesTOC = true
            return
        }
        isLoadingSeriesTOC = true
        defer { isLoadingSeriesTOC = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelSeries(seriesId: sid) {
            seriesEpisodes = resp.novels
            seriesNextURL = resp.nextUrl
            didLoadSeriesTOC = true
        }
    }

    func loadMoreSeriesTOC() async {
        guard let sid = resolvedSeriesId,
              let next = seriesNextURL, !next.isEmpty,
              !isLoadingSeriesTOC else { return }
        isLoadingSeriesTOC = true
        defer { isLoadingSeriesTOC = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelSeries(seriesId: sid, nextURL: next) {
            let existing = Set(seriesEpisodes.map(\.id))
            seriesEpisodes.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            seriesNextURL = resp.nextUrl
        }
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
    private var dirtyPrefixBlockIDs: Set<Int> = []
    private var hasDirtyPrefixPages = false
    private var needsTitleHeaderRepagination = false
    private var isPinnedToEpisodeEnd = false
    private var translationCacheObserver: NSObjectProtocol?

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
        ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)? = nil
    ) {
        self.novelId = novelId
        self.activeScrollEpisodeID = novelId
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
        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cats = AppSettingsStore.changeCategory(from: note)
            guard cats.contains(.novelReader) else { return }
            MainActor.assumeIsolated {
                self?.syncAppearanceFromSettings()
            }
        }

        self.translationCacheObserver = NotificationCenter.default.addObserver(
            forName: .pixapTranslationCacheDidClear,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                NovelReaderViewModel.clearEpisodeTranslationCache()
            }
        }

        if let sample = ephemeralSample {
            hydrateLoadedContent(detailNovel: sample.novel, web: sample.webData)
        } else if let cached = NovelPreloadCache.shared.take(novelId: novelId) {
            // Hydrate instantaneously if this episode was preloaded in the background while reading the previous episode.
            hydrateLoadedContent(detailNovel: cached.novel, web: cached.webData)
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        if let translationCacheObserver {
            NotificationCenter.default.removeObserver(translationCacheObserver)
        }
        seamlessTipTask?.cancel()
        episodeSwitchTask?.cancel()
        appendScrollEpisodeTask?.cancel()
        jumpReturnDismissTask?.cancel()
        scrollDebounceTask?.cancel()
        progressSaveDebounceTask?.cancel()
        viewportCoalesceTask?.cancel()
        pageTurnSideEffectsTask?.cancel()
        cloudMarkerTask?.cancel()
        nextEpisodePreloadTask?.cancel()
        translationRepaginateTask?.cancel()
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

    private struct PaginationSignature: Equatable {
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
        let translationContentRevision: Int
    }

    struct PagedLayoutMetrics: Equatable {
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
        let needsInitialLayout = renderedPages.isEmpty && !allBlocks.isEmpty
        guard sizeChanged || insetsChanged || needsInitialLayout else { return }

        viewportCoalesceTask?.cancel()
        viewportCoalesceTask = Task { @MainActor [weak self] in
            if needsInitialLayout {
                await Task.yield()
            } else {
                try? await Task.sleep(nanoseconds: 32_000_000)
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
        let hadEmptyPages = renderedPages.isEmpty && !allBlocks.isEmpty
        guard sizeChanged || insetsChanged || hadEmptyPages else { return }
        if sizeChanged {
            viewportSize = newSize
        }
        if insetsChanged {
            safeAreaInsets = cleanInsets
        }
        rebuildRenderedPages(preservingPosition: true)
        if hadEmptyPages && isPagedMode && isReadingModeActive {
            syncPagedVisibleBlocks(scheduleTranslation: false)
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
        let completedBlocks = translatedBlocks.filter { completedProseBlockIDs.contains($0.key) }
        let entry = EpisodeTranslationSnapshot(
            advancedMode: settingsSnap.novelAdvancedTranslationEnabled,
            targetLanguage: settingsSnap.targetLanguage.rawValue,
            translatedTitle: translatedTitle,
            translatedSeriesTitle: translatedSeriesTitle,
            translatedCaption: translatedCaption,
            translatedTags: translatedTags,
            translatedChapters: translatedChapters,
            translatedBlocks: completedBlocks,
            completedProseBlockIDs: completedProseBlockIDs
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
    }

    /// Returns only finalized prose translations (positive whitelist via `completedProseBlockIDs`),
    /// preventing mid-stream partial outputs from leaking into paged snapshots.
    var completedTranslatedBlocks: [Int: String] {
        translatedBlocks.filter { completedProseBlockIDs.contains($0.key) }
    }

    /// Rebuilds previously deferred upstream pages once the reader flips back into or before a dirty prefix block.
    func reconcileDirtyPrefixPagesIfNeeded() {
        guard isPagedMode, showTranslation, hasDirtyPrefixPages else { return }
        guard let maxDirty = dirtyPrefixBlockIDs.max(),
              let currentFirst = currentLeftPage?.firstSourceBlockID else {
            return
        }
        let currentSpreadIDs = Set([currentLeftPage, currentRightPage].compactMap { $0 }.flatMap(\.sourceBlockIDs))
        let overlapsCurrent = !currentSpreadIDs.isDisjoint(with: dirtyPrefixBlockIDs)
        guard overlapsCurrent || currentFirst <= maxDirty else { return }
        let minDirty = dirtyPrefixBlockIDs.min()
        dirtyPrefixBlockIDs.removeAll()
        hasDirtyPrefixPages = false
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
            needsTitleHeaderRepagination = false
            rebuildRenderedPages(preservingPosition: true, force: true)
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

    private static func hasRichInlineSegments(_ segments: [NovelParsedSegment]) -> Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    // 用户决策：小说翻页模式必须按真实屏幕高度与字体排版精确分页（取消 Pixiv [newpage] 强制断页），段落按行精确跨页切分，单页铺满且无页内垂直滚动。
    // 用户决策：分页测量与绘制统一采用 CoreText（NovelCoreTextEngine），确保原文/译文/双语及窄视口均无截断省略号与半行裁剪。
    // 用户决策：后台译文返回时采用前缀页锁死拼接（anchorCurrentSpread），不重排当前视口之前的已分页内容，保持首行位置与双栏奇偶列稳定。
    func rebuildRenderedPages(
        preservingPosition: Bool,
        force: Bool = false,
        anchorCurrentSpread: Bool = false,
        minDirtyBlockID: Int? = nil
    ) {
        guard !allBlocks.isEmpty else {
            renderedPages = []
            currentPageIndex = 0
            lastPaginationSignature = nil
            paginatedTranslatedTitle = nil
            paginatedTranslatedChapters.removeAll()
            return
        }

        let sig = PaginationSignature(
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
            fontRevision: NovelFontManager.shared.fontRevision,
            translationContentRevision: translationContentRevision
        )
        if !force, lastPaginationSignature == sig, !renderedPages.isEmpty {
            return
        }
        lastPaginationSignature = sig

        let anchorBlockID: Int?
        let anchorRelativeOffset: Double
        if preservingPosition {
            if isPagedMode, let firstSlice = currentLeftPage?.slices.first {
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

        let metrics = pagedLayoutMetrics(for: viewportSize)
        lastPagedUsableHeight = metrics.usableHeight

        let twoCol = metrics.isTwoColumn
        let usableWidth = metrics.usableWidth
        let usableHeight = metrics.usableHeight
        let sliceSpacing = metrics.sliceSpacing

        // Prefix-locked splice boundary for live translation arrivals:
        // keeps pages before the active spread (and the active spread itself when only lookahead pages changed)
        // completely frozen so text on screen never shifts or flips left/right spread parity.
        let alignedCurrentBeforeRebuild = twoCol ? (currentPageIndex - (currentPageIndex % 2)) : currentPageIndex
        let titleHeaderChanged = (showTranslation ? translatedTitle : nil) != paginatedTranslatedTitle
        var prefixCount = 0
        var startBlockArrayIdx = 0
        var initialPixivPage = 1

        if anchorCurrentSpread,
           preservingPosition,
           isPagedMode,
           !isPinnedToEpisodeEnd,
           !renderedPages.isEmpty,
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

        let bodyFont = NovelTypography.font(
            size: fontSize,
            family: fontFamily,
            weight: isBoldText ? .semibold : .regular
        )
        let bodyExtraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let bodyLinePitch = bodyFont.lineHeight + bodyExtraLineSpacing
        let paraSpacing = CGFloat(min(max(paragraphSpacing, 0), 28))
        let justified = isJustifiedText

        let origFontSize = max(12.0, fontSize - 2.0)
        let origFont = NovelTypography.font(size: origFontSize, family: fontFamily, weight: .regular)
        let origExtraLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
        let origMeasureWidth = max(60, usableWidth - 10)

        let bilingualActive = showTranslation && isBilingualMode
        paginatedTranslatedTitle = showTranslation ? translatedTitle : nil
        paginatedTranslatedChapters = showTranslation ? translatedChapters : [:]

        // Measure exact Page 0 book title header height with CoreText
        let page0HeaderHeight: CGFloat = {
            guard let novel else { return 0 }
            let translated = paginatedTranslatedTitle
            let primaryTitle = translated ?? novel.title
            let titleFont = NovelTypography.font(size: min(26, fontSize + 5), family: fontFamily, weight: .semibold)
            var h = NovelCoreTextEngine.measurePlainTextHeight(primaryTitle, font: titleFont, extraLineSpacing: 0, width: usableWidth)
            if bilingualActive,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novel.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                let subFont = NovelTypography.font(size: max(12, fontSize - 1.5), family: fontFamily, weight: .regular)
                h += 6 + NovelCoreTextEngine.measurePlainTextHeight(novel.title, font: subFont, extraLineSpacing: 0, width: usableWidth)
            }
            let authorFont = NovelTypography.font(size: max(12.5, fontSize - 3.5), family: fontFamily, weight: .regular)
            h += 6 + NovelCoreTextEngine.measurePlainTextHeight(novel.user.name, font: authorFont, extraLineSpacing: 0, width: usableWidth)
            // Divider (0.5pt + 6pt top padding + 6pt VStack spacing) + bottom padding (4pt) + VStack sliceSpacing + 2pt safety
            h += 12.5 + 4 + sliceSpacing + 2
            return ceil(h)
        }()

        var pages: [NovelRenderedPage] = prefixCount > 0 ? Array(renderedPages[0..<prefixCount]) : []
        var currentSlices: [NovelPageSlice] = []
        var usedHeight: CGFloat = prefixCount > 0 ? 0 : page0HeaderHeight
        var currentHasImage = false
        var pixivPage = initialPixivPage
        var pageStartPixivPage = initialPixivPage
        var pageMaxPixivPage = initialPixivPage
        var sliceSerial = 0

        func pageHasHeaderOrSlices() -> Bool {
            !currentSlices.isEmpty || (pages.isEmpty && page0HeaderHeight > 0)
        }

        func commitPage(allowTitleOnlyPage0: Bool = false) {
            let canCommit = !currentSlices.isEmpty || (allowTitleOnlyPage0 && pages.isEmpty && page0HeaderHeight > 0)
            guard canCommit else { return }
            pages.append(
                NovelRenderedPage(
                    id: pages.count,
                    pixivPageNumber: pageStartPixivPage,
                    maxPixivPageNumber: max(pageStartPixivPage, pageMaxPixivPage),
                    slices: currentSlices,
                    estimatedUsedHeight: usedHeight,
                    hasImage: currentHasImage
                )
            )
            currentSlices.removeAll(keepingCapacity: true)
            usedHeight = 0
            currentHasImage = false
            pageStartPixivPage = pixivPage
            pageMaxPixivPage = pixivPage
        }

        func appendSlice(_ slice: NovelPageSlice, addedHeight: CGFloat, isImage: Bool = false) {
            if currentSlices.isEmpty {
                pageStartPixivPage = pixivPage
                pageMaxPixivPage = pixivPage
            } else {
                pageMaxPixivPage = max(pageMaxPixivPage, pixivPage)
            }
            let gap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
            currentSlices.append(slice)
            usedHeight += gap + addedHeight
            if isImage { currentHasImage = true }
        }

        func skipLeadingNewlines(in nsText: NSString, from start: Int) -> Int {
            var idx = start
            while idx < nsText.length && nsText.character(at: idx) == 0x0A {
                idx += 1
            }
            return idx
        }

        func paginatePlainProse(
            blockID: Int,
            displayRaw: String,
            originalText: String,
            translatedText: String?,
            isShowingTranslation: Bool,
            segments: [NovelParsedSegment]
        ) {
            let formatted = NovelTypography.formatProse(displayRaw, firstLineIndent: firstLineIndent)
            guard !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            let fullAttr = NovelTypography.buildPlainAttributedProse(
                text: formatted,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                extraLineSpacingOverride: bodyExtraLineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: fontFamily,
                bold: isBoldText,
                justified: justified,
                textColor: readerTheme.primaryUITextColor
            )
            let nsText = fullAttr.string as NSString
            let totalLength = nsText.length
            guard totalLength > 0 else { return }

            let framesetter = CTFramesetterCreateWithAttributedString(fullAttr)

            var offset = 0
            while offset < totalLength {
                if currentSlices.isEmpty {
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    guard offset < totalLength else { break }
                }

                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let remainingHeight = usableHeight - usedHeight - topGap
                let hasOccupied = pageHasHeaderOrSlices()

                guard let fitted = NovelCoreTextEngine.nextFittedSlice(
                    framesetter: framesetter,
                    nsText: nsText,
                    offset: offset,
                    width: usableWidth,
                    maxHeight: remainingHeight,
                    fallbackFont: bodyFont,
                    forceAtLeastOneLine: !hasOccupied
                ) else {
                    if hasOccupied {
                        commitPage(allowTitleOnlyPage0: true)
                        continue
                    } else {
                        break
                    }
                }

                let sliceStart = offset
                let rawEnd = min(totalLength, offset + fitted.length)
                let isContinuation = sliceStart > 0 && nsText.character(at: sliceStart - 1) != 0x0A

                var displayEnd = rawEnd
                while displayEnd > sliceStart && nsText.character(at: displayEnd - 1) == 0x0A {
                    displayEnd -= 1
                }

                if displayEnd > sliceStart {
                    let subRange = NSRange(location: sliceStart, length: displayEnd - sliceStart)
                    let rawSub = fullAttr.attributedSubstring(from: subRange)
                    let sliceAttr: NSAttributedString
                    var didModifyIndent = false
                    if isContinuation && firstLineIndent {
                        let mutableSub = NSMutableAttributedString(attributedString: rawSub)
                        let subNS = mutableSub.string as NSString
                        let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                        if let existingPara = mutableSub.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                           existingPara.firstLineHeadIndent > 0,
                           let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle {
                            copiedPara.firstLineHeadIndent = 0
                            mutableSub.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                            didModifyIndent = true
                        }
                        sliceAttr = didModifyIndent ? mutableSub : rawSub
                    } else {
                        sliceAttr = rawSub
                    }
                    let sliceText = sliceAttr.string
                    if !sliceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sliceSerial += 1
                        let relOffset = Double(sliceStart) / Double(max(1, totalLength))
                        let sliceHeight = (!didModifyIndent && (rawEnd - displayEnd) <= 1)
                            ? fitted.height
                            : NovelCoreTextEngine.measureHeight(attributed: sliceAttr, width: usableWidth)
                        appendSlice(
                            .proseSlice(
                                id: "p-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                text: sliceText,
                                originalText: originalText,
                                translatedText: translatedText,
                                isShowingTranslation: isShowingTranslation,
                                isContinuation: isContinuation,
                                relativeOffset: relOffset,
                                segments: segments,
                                attributedSlice: sliceAttr,
                                measuredHeight: sliceHeight
                            ),
                            addedHeight: sliceHeight
                        )
                    }
                }

                offset = max(rawEnd, sliceStart + 1)
                if offset < totalLength {
                    if nsText.character(at: offset) == 0x0A {
                        offset += 1
                    }
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    if offset < totalLength {
                        commitPage()
                    }
                }
            }
        }

        func paginateRichAttributedProse(
            blockID: Int,
            segments: [NovelParsedSegment],
            originalText: String
        ) {
            let fullAttr = NovelTypography.buildAttributedProse(
                segments: segments,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: fontFamily,
                bold: isBoldText,
                firstLineIndent: firstLineIndent,
                justified: justified,
                textColor: readerTheme.primaryUITextColor,
                secondaryColor: readerTheme.secondaryUITextColor,
                translatedOverride: nil
            )
            let nsText = fullAttr.string as NSString
            let totalLength = nsText.length
            guard totalLength > 0 else { return }

            let framesetter = CTFramesetterCreateWithAttributedString(fullAttr)
            var offset = 0
            while offset < totalLength {
                if currentSlices.isEmpty {
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    guard offset < totalLength else { break }
                }
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let remainingHeight = usableHeight - usedHeight - topGap
                let hasOccupied = pageHasHeaderOrSlices()

                guard let fitted = NovelCoreTextEngine.nextFittedSlice(
                    framesetter: framesetter,
                    nsText: nsText,
                    offset: offset,
                    width: usableWidth,
                    maxHeight: remainingHeight,
                    fallbackFont: bodyFont,
                    forceAtLeastOneLine: !hasOccupied
                ) else {
                    if hasOccupied {
                        commitPage(allowTitleOnlyPage0: true)
                        continue
                    } else {
                        break
                    }
                }

                let sliceStart = offset
                let rawEnd = min(totalLength, offset + fitted.length)
                let isContinuation = sliceStart > 0 && nsText.character(at: sliceStart - 1) != 0x0A

                var displayEnd = rawEnd
                while displayEnd > sliceStart && nsText.character(at: displayEnd - 1) == 0x0A {
                    displayEnd -= 1
                }

                if displayEnd > sliceStart {
                    let subRange = NSRange(location: sliceStart, length: displayEnd - sliceStart)
                    let mutableSub = NSMutableAttributedString(attributedString: fullAttr.attributedSubstring(from: subRange))
                    var didModifyIndent = false
                    if isContinuation && firstLineIndent {
                        // Clear firstLineHeadIndent on the first paragraph of a mid-paragraph continuation slice
                        let subNS = mutableSub.string as NSString
                        let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                        if let existingPara = mutableSub.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                           existingPara.firstLineHeadIndent > 0,
                           let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle {
                            copiedPara.firstLineHeadIndent = 0
                            mutableSub.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                            didModifyIndent = true
                        }
                    }
                    let slicePlain = mutableSub.string
                    if !slicePlain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sliceSerial += 1
                        let relOffset = Double(sliceStart) / Double(max(1, totalLength))
                        let exactH = (!didModifyIndent && (rawEnd - displayEnd) <= 1)
                            ? fitted.height
                            : NovelCoreTextEngine.measureHeight(attributed: mutableSub, width: usableWidth)
                        appendSlice(
                            .proseSlice(
                                id: "r-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                text: slicePlain,
                                originalText: originalText,
                                translatedText: nil,
                                isShowingTranslation: false,
                                isContinuation: isContinuation,
                                relativeOffset: relOffset,
                                segments: segments,
                                attributedSlice: mutableSub,
                                measuredHeight: exactH
                            ),
                            addedHeight: exactH
                        )
                    }
                }

                offset = max(rawEnd, sliceStart + 1)
                if offset < totalLength {
                    if nsText.character(at: offset) == 0x0A {
                        offset += 1
                    }
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    if offset < totalLength {
                        commitPage()
                    }
                }
            }
        }

        func paginateBilingualProse(
            blockID: Int,
            translatedText: String,
            originalText: String,
            pairs: [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)]
        ) {
            let totalPairs = max(1, pairs.count)
            var pendingPairs: [NovelBilingualPair] = []
            var pendingHeight: CGFloat = 0
            var pendingFirstPairIndex = 0
            var pairSerial = 0

            func flushPending() {
                guard !pendingPairs.isEmpty else { return }
                sliceSerial += 1
                let relOffset = Double(pendingFirstPairIndex) / Double(totalPairs)
                appendSlice(
                    .bilingualProseSlice(
                        id: "b-\(blockID)-\(sliceSerial)",
                        sourceBlockID: blockID,
                        pairs: pendingPairs,
                        originalText: originalText,
                        translatedText: translatedText,
                        relativeOffset: relOffset
                    ),
                    addedHeight: pendingHeight
                )
                pendingPairs.removeAll(keepingCapacity: true)
                pendingHeight = 0
            }

            // 用户决策：双语翻页排版遇到当前页剩余空间不足以容纳整段时，必须在当前页剩余空间内按行精确拆分并平滑续接至下一页，严禁整段踢走留下大片空白。
            func strippingFirstParagraphIndent(from attr: NSAttributedString, clearIndent: Bool) -> (attributed: NSAttributedString, didModify: Bool) {
                guard clearIndent && firstLineIndent && attr.length > 0 else { return (attr, false) }
                guard let existingPara = attr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                      existingPara.firstLineHeadIndent > 0,
                      let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle else {
                    return (attr, false)
                }
                let mutable = NSMutableAttributedString(attributedString: attr)
                let subNS = mutable.string as NSString
                let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                copiedPara.firstLineHeadIndent = 0
                mutable.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                return (mutable, true)
            }

            func splitOversizedPair(
                pairIndex: Int,
                tFullAttr: NSAttributedString,
                oFullAttr: NSAttributedString,
                showOrig: Bool
            ) {
                let tNS = tFullAttr.string as NSString
                let oNS = (showOrig ? oFullAttr.string : "") as NSString
                let tFS = CTFramesetterCreateWithAttributedString(tFullAttr)
                let oFS = CTFramesetterCreateWithAttributedString(oFullAttr)

                var tOffset = 0
                var oOffset = 0
                var firstChunk = true

                while tOffset < tNS.length || oOffset < oNS.length {
                    tOffset = skipLeadingNewlines(in: tNS, from: tOffset)
                    oOffset = skipLeadingNewlines(in: oNS, from: oOffset)
                    guard tOffset < tNS.length || oOffset < oNS.length else { break }

                    let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                    let avail = usableHeight - usedHeight - topGap
                    let hasOccupied = pageHasHeaderOrSlices()
                    let hasT = tOffset < tNS.length
                    let hasO = oOffset < oNS.length

                    let minT = hasT
                        ? NovelCoreTextEngine.firstLineMinHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth, fallbackFont: bodyFont)
                        : 0
                    let minO = hasO
                        ? NovelCoreTextEngine.firstLineMinHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth, fallbackFont: origFont)
                        : 0

                    var tSliceText = ""
                    var tSliceAttr: NSAttributedString? = nil
                    var tUsedH: CGFloat = 0
                    var oSliceText = ""
                    var oSliceAttr: NSAttributedString? = nil
                    var oUsedH: CGFloat = 0

                    if hasT && hasO {
                        if (minT + 5 + minO) <= avail {
                            // Measure remaining height directly on the existing CTFramesetters (zero redundant allocations).
                            let remTH = NovelCoreTextEngine.measureRemainingHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth)
                            let remOH = NovelCoreTextEngine.measureRemainingHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth)
                            let idealOReserve = min(remOH, max(minO, floor((avail - 5) * 0.44)))
                            let maxTBudget = max(minT, avail - 5 - minO)
                            let tBudget = min(remTH, min(maxTBudget, max(minT, avail - 5 - idealOReserve)))
                            if let tFit = NovelCoreTextEngine.nextFittedSlice(
                                framesetter: tFS,
                                nsText: tNS,
                                offset: tOffset,
                                width: usableWidth,
                                maxHeight: tBudget,
                                fallbackFont: bodyFont,
                                forceAtLeastOneLine: true
                            ) {
                                let end = min(tNS.length, tOffset + tFit.length)
                                var trimEnd = end
                                while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                                if trimEnd > tOffset {
                                    let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                    let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                    let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                    tSliceText = sub.string
                                    tSliceAttr = sub
                                    tUsedH = (!didModify && (end - trimEnd) <= 1)
                                        ? tFit.height
                                        : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                                }
                                tOffset = max(end, tOffset + 1)
                            }

                            let oBudget = max(minO, avail - tUsedH - (tUsedH > 0 ? 5 : 0))
                            if let oFit = NovelCoreTextEngine.nextFittedSlice(
                                framesetter: oFS,
                                nsText: oNS,
                                offset: oOffset,
                                width: origMeasureWidth,
                                maxHeight: oBudget,
                                fallbackFont: origFont,
                                forceAtLeastOneLine: true
                            ) {
                                let end = min(oNS.length, oOffset + oFit.length)
                                var trimEnd = end
                                while trimEnd > oOffset && oNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                                if trimEnd > oOffset {
                                    let sub = oFullAttr.attributedSubstring(from: NSRange(location: oOffset, length: trimEnd - oOffset))
                                    oSliceText = sub.string
                                    oSliceAttr = sub
                                    oUsedH = (end - trimEnd) <= 1
                                        ? oFit.height
                                        : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                                }
                                oOffset = max(end, oOffset + 1)
                            }
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        } else {
                            // Narrow viewport + large font where 1 line of translation + 1 line of original won't both fit:
                            // render translation lines cleanly on this page, then original on the following page (zero clipping!).
                            if let tFit = NovelCoreTextEngine.nextFittedSlice(
                                framesetter: tFS,
                                nsText: tNS,
                                offset: tOffset,
                                width: usableWidth,
                                maxHeight: avail,
                                fallbackFont: bodyFont,
                                forceAtLeastOneLine: true
                            ) {
                                let end = min(tNS.length, tOffset + tFit.length)
                                var trimEnd = end
                                while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                                if trimEnd > tOffset {
                                    let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                    let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                    let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                    tSliceText = sub.string
                                    tSliceAttr = sub
                                    tUsedH = (!didModify && (end - trimEnd) <= 1)
                                        ? tFit.height
                                        : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                                }
                                tOffset = max(end, tOffset + 1)
                            }
                        }
                    } else if hasT {
                        if minT > avail && hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                        if let tFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: tFS,
                            nsText: tNS,
                            offset: tOffset,
                            width: usableWidth,
                            maxHeight: avail,
                            fallbackFont: bodyFont,
                            forceAtLeastOneLine: !hasOccupied
                        ) {
                            let end = min(tNS.length, tOffset + tFit.length)
                            var trimEnd = end
                            while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > tOffset {
                                let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                tSliceText = sub.string
                                tSliceAttr = sub
                                tUsedH = (!didModify && (end - trimEnd) <= 1)
                                    ? tFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                            }
                            tOffset = max(end, tOffset + 1)
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                    } else if hasO {
                        if minO > avail && hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                        if let oFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: oFS,
                            nsText: oNS,
                            offset: oOffset,
                            width: origMeasureWidth,
                            maxHeight: avail,
                            fallbackFont: origFont,
                            forceAtLeastOneLine: !hasOccupied
                        ) {
                            let end = min(oNS.length, oOffset + oFit.length)
                            var trimEnd = end
                            while trimEnd > oOffset && oNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > oOffset {
                                let sub = oFullAttr.attributedSubstring(from: NSRange(location: oOffset, length: trimEnd - oOffset))
                                oSliceText = sub.string
                                oSliceAttr = sub
                                oUsedH = (end - trimEnd) <= 1
                                    ? oFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                            }
                            oOffset = max(end, oOffset + 1)
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                    }

                    if !tSliceText.isEmpty || !oSliceText.isEmpty {
                        pairSerial += 1
                        sliceSerial += 1
                        let subPair = NovelBilingualPair(
                            id: pairSerial,
                            translated: tSliceText,
                            original: oSliceText,
                            isContinuation: !firstChunk,
                            translatedAttributed: tSliceAttr,
                            originalAttributed: oSliceAttr,
                            translatedHeight: tUsedH,
                            originalHeight: oUsedH
                        )
                        let subH = tUsedH + (!tSliceText.isEmpty && !oSliceText.isEmpty ? 5 : 0) + oUsedH
                        let relOffset = Double(pairIndex) / Double(totalPairs)
                        appendSlice(
                            .bilingualProseSlice(
                                id: "b-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                pairs: [subPair],
                                originalText: originalText,
                                translatedText: translatedText,
                                relativeOffset: relOffset
                            ),
                            addedHeight: subH
                        )
                        firstChunk = false
                    }

                    if tOffset < tNS.length || oOffset < oNS.length {
                        commitPage()
                    }
                }
            }

            for (idx, pair) in pairs.enumerated() {
                let tFormatted = NovelTypography.formatProse(pair.translated, firstLineIndent: firstLineIndent)
                let oFormatted = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                let tAttr = NovelTypography.buildPlainAttributedProse(
                    text: tFormatted,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    extraLineSpacingOverride: bodyExtraLineSpacing,
                    paragraphSpacing: paraSpacing,
                    fontFamily: fontFamily,
                    bold: isBoldText,
                    justified: justified,
                    textColor: readerTheme.primaryUITextColor
                )
                let origSegs = pair.originalSegments
                let hasRichOrig = origSegs.map { Self.hasRichInlineSegments($0) } ?? false
                let showOrig = !oFormatted.isEmpty && (pair.translated != pair.original || hasRichOrig)
                let oAttr: NSAttributedString
                if showOrig, hasRichOrig, let origSegs {
                    oAttr = NovelTypography.buildAttributedProse(
                        segments: origSegs,
                        fontSize: origFontSize,
                        lineSpacing: lineSpacing,
                        extraLineSpacingOverride: origExtraLineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: fontFamily,
                        bold: false,
                        firstLineIndent: false,
                        justified: justified,
                        textColor: readerTheme.secondaryUITextColor,
                        secondaryColor: readerTheme.secondaryUITextColor.withAlphaComponent(0.82),
                        translatedOverride: nil
                    )
                } else {
                    oAttr = NovelTypography.buildPlainAttributedProse(
                        text: showOrig ? oFormatted : "",
                        fontSize: origFontSize,
                        lineSpacing: lineSpacing,
                        extraLineSpacingOverride: origExtraLineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: fontFamily,
                        bold: false,
                        justified: justified,
                        textColor: readerTheme.secondaryUITextColor
                    )
                }

                let tH = NovelCoreTextEngine.measureHeight(attributed: tAttr, width: usableWidth)
                let oH = showOrig ? NovelCoreTextEngine.measureHeight(attributed: oAttr, width: origMeasureWidth) : 0
                let pairHeight = tH + (showOrig ? (5 + oH) : 0)

                let baseGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let interPairGap: CGFloat = pendingPairs.isEmpty ? 0 : max(8, paraSpacing + 2)
                let projectedHeight = usedHeight + (pendingPairs.isEmpty ? baseGap : (baseGap + pendingHeight)) + interPairGap + pairHeight

                if projectedHeight > usableHeight {
                    // Flush already-fitted pairs onto the current page first, WITHOUT abandoning remaining space.
                    flushPending()

                    let topGapAfterFlush: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                    let availAfterFlush = usableHeight - usedHeight - topGapAfterFlush

                    if pairHeight > availAfterFlush {
                        let tNS = tAttr.string as NSString
                        let oNS = (showOrig ? oAttr.string : "") as NSString
                        let tFS = CTFramesetterCreateWithAttributedString(tAttr)
                        let minT = tNS.length > 0
                            ? NovelCoreTextEngine.firstLineMinHeight(framesetter: tFS, totalLength: tNS.length, offset: 0, width: usableWidth, fallbackFont: bodyFont)
                            : 0
                        let minO: CGFloat = (showOrig && oNS.length > 0)
                            ? NovelCoreTextEngine.firstLineMinHeight(framesetter: CTFramesetterCreateWithAttributedString(oAttr), totalLength: oNS.length, offset: 0, width: origMeasureWidth, fallbackFont: origFont)
                            : 0
                        let minRequired = minT + (showOrig && minO > 0 ? (5 + minO) : 0)

                        if !pageHasHeaderOrSlices() || availAfterFlush >= minRequired {
                            // Split cleanly across the remaining space of the current page instead of kicking the entire paragraph off-screen.
                            splitOversizedPair(
                                pairIndex: idx,
                                tFullAttr: tAttr,
                                oFullAttr: oAttr,
                                showOrig: showOrig
                            )
                            continue
                        } else {
                            // Fewer than one bilingual line left on this page: advance cleanly to the next page.
                            commitPage(allowTitleOnlyPage0: true)
                            let freshAvail = usableHeight - usedHeight
                            if pairHeight > freshAvail {
                                splitOversizedPair(
                                    pairIndex: idx,
                                    tFullAttr: tAttr,
                                    oFullAttr: oAttr,
                                    showOrig: showOrig
                                )
                                continue
                            }
                        }
                    }
                }

                if pendingPairs.isEmpty {
                    pendingFirstPairIndex = idx
                } else {
                    pendingHeight += max(8, paraSpacing + 2)
                }
                pairSerial += 1
                pendingPairs.append(
                    NovelBilingualPair(
                        id: pairSerial,
                        translated: tFormatted,
                        original: showOrig ? oFormatted : "",
                        isContinuation: false,
                        translatedAttributed: tAttr,
                        originalAttributed: showOrig ? oAttr : nil,
                        translatedHeight: tH,
                        originalHeight: oH
                    )
                )
                pendingHeight += pairHeight
            }
            flushPending()
        }

        for block in allBlocks[startBlockArrayIdx...] {
            switch block {
            case let .pageBreak(_, pageNum):
                // Never force a screen page break on Pixiv `[newpage]` — track Pixiv page silently for cloud bookmarks.
                pixivPage = max(pixivPage + 1, pageNum)
                continue

            case let .chapter(id, title, pageIndex):
                let translatedChapter = showTranslation ? translatedChapters[id] : nil
                let displayTitle = translatedChapter ?? title
                let chTitleFont = NovelTypography.font(size: min(26, fontSize + 4), family: fontFamily, weight: .semibold)
                var chHeight = NovelCoreTextEngine.measurePlainTextHeight(displayTitle, font: chTitleFont, extraLineSpacing: 0, width: usableWidth)
                if bilingualActive,
                   let tr = translatedChapter,
                   tr.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                    let chSubFont = NovelTypography.font(size: max(12, fontSize - 2), family: fontFamily, weight: .regular)
                    chHeight += 6 + NovelCoreTextEngine.measurePlainTextHeight(title, font: chSubFont, extraLineSpacing: 0, width: usableWidth)
                }
                // Accent capsule bar (2.5pt + 6pt VStack spacing) + top padding (10pt) + 2pt safety
                chHeight += 8.5 + 10 + 2

                // Only break before a chapter heading if the current page already used > 78% of its vertical height
                // OR there isn't room for the heading + at least 2–3 lines of body below it (preventing orphan headings).
                let minFollowingBody = bodyLinePitch * 2.5 + sliceSpacing
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight > usableHeight * 0.78 || (usedHeight + topGap + chHeight + minFollowingBody) > usableHeight) {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .chapter(
                        id: "c-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        title: title,
                        translatedTitle: translatedChapter,
                        pageIndex: pageIndex
                    ),
                    addedHeight: chHeight
                )

            case let .prose(id, segments, plainText):
                // 用户决策：翻页分页严禁以未完成的流式中间态译文参与排版，采用正向白名单仅读取已进入 completedProseBlockIDs 的定稿译文。
                let trimmedTranslation: String? = {
                    guard showTranslation,
                          completedProseBlockIDs.contains(id),
                          let raw = translatedBlocks[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !raw.isEmpty else { return nil }
                    return raw
                }()

                if bilingualActive, let translated = trimmedTranslation {
                    let pairs = NovelProseBlockRow.richBilingualPairs(
                        translated: translated,
                        original: plainText,
                        originalSegments: segments
                    )
                    if !pairs.isEmpty {
                        paginateBilingualProse(
                            blockID: id,
                            translatedText: translated,
                            originalText: plainText,
                            pairs: pairs
                        )
                        continue
                    }
                }

                let trimmedPlain = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let translated = trimmedTranslation,
                   translated != trimmedPlain || !Self.hasRichInlineSegments(segments) {
                    paginatePlainProse(
                        blockID: id,
                        displayRaw: translated,
                        originalText: plainText,
                        translatedText: translated,
                        isShowingTranslation: true,
                        segments: segments
                    )
                } else if Self.hasRichInlineSegments(segments) {
                    paginateRichAttributedProse(
                        blockID: id,
                        segments: segments,
                        originalText: plainText
                    )
                } else {
                    paginatePlainProse(
                        blockID: id,
                        displayRaw: plainText,
                        originalText: plainText,
                        translatedText: nil,
                        isShowingTranslation: false,
                        segments: segments
                    )
                }

            case let .pixivImage(id, illustId, pageIndex, previewURL):
                let cardHeight = metrics.imageCardReservedHeight
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight + topGap + cardHeight) > usableHeight {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .pixivImage(
                        id: "pi-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        illustId: illustId,
                        pageIndex: pageIndex,
                        previewURL: previewURL
                    ),
                    addedHeight: cardHeight,
                    isImage: true
                )

            case let .uploadedImage(id, imageId, url):
                let cardHeight = metrics.imageCardReservedHeight
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight + topGap + cardHeight) > usableHeight {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .uploadedImage(
                        id: "ui-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        imageId: imageId,
                        url: url
                    ),
                    addedHeight: cardHeight,
                    isImage: true
                )
            }
        }
        commitPage()

        if pages.isEmpty {
            pages = [
                NovelRenderedPage(
                    id: 0,
                    pixivPageNumber: 1,
                    maxPixivPageNumber: 1,
                    slices: [],
                    estimatedUsedHeight: 0,
                    hasImage: false
                ),
            ]
        }
        renderedPages = pages
        let nextTotalPages = max(1, pages.count)
        if totalPagesBox.totalPages != nextTotalPages {
            totalPagesBox.totalPages = nextTotalPages
        }
        if prefixCount == 0 {
            dirtyPrefixBlockIDs.removeAll()
            hasDirtyPrefixPages = false
        } else if prefixCount < pages.count, let firstRebuiltBlock = pages[prefixCount].firstSourceBlockID {
            dirtyPrefixBlockIDs = dirtyPrefixBlockIDs.filter { $0 < firstRebuiltBlock }
            hasDirtyPrefixPages = !dirtyPrefixBlockIDs.isEmpty
        }

        if anchorCurrentSpread && isPinnedToEpisodeEnd && !pages.isEmpty {
            let lastIdx = pages.count - 1
            currentPageIndex = twoCol ? (lastIdx - (lastIdx % 2)) : lastIdx
            if let firstBlockID = currentLeftPage?.firstSourceBlockID {
                lastVisibleBlockID = firstBlockID
            }
        } else if anchorCurrentSpread && prefixCount >= alignedCurrentBeforeRebuild {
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
        let dirtyIDs = pendingDirtyBlockIDs
        let headerDirty = hasPendingHeaderDirty
        pendingDirtyBlockIDs.removeAll()
        hasPendingHeaderDirty = false

        if !isPinnedToEpisodeEnd, let firstVisible = currentLeftPage?.firstSourceBlockID {
            let upstreamDirty = dirtyIDs.filter { $0 < firstVisible }
            if !upstreamDirty.isEmpty {
                dirtyPrefixBlockIDs.formUnion(upstreamDirty)
                hasDirtyPrefixPages = true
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
                rebuildRenderedPages(
                    preservingPosition: true,
                    anchorCurrentSpread: true,
                    minDirtyBlockID: minForwardDirty
                )
            } else if headerDirty {
                needsTitleHeaderRepagination = true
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
        let hydrated = await preloadDiskTranslationHydration(
            for: detailNovel,
            web: web,
            prebuiltBlocks: allBlocks
        )
        guard !Task.isCancelled, self.novelId == targetId else { return }
        if applyCachedTranslationHydration(hydrated) {
            saveCurrentEpisodeTranslationSnapshot()
            if isPagedMode {
                rebuildRenderedPages(preservingPosition: true, force: true)
            }
        }
    }

    func load(force: Bool = false) async {
        if force {
            failedScrollAppendIDs.removeAll()
            warmedDiskTranslationCacheNovelID = nil
        }
        if let sample = ephemeralSample {
            if force || !hasLoadedOnce {
                errorMessage = nil
                cancelTranslations()
                let hydrated = await preloadDiskTranslationHydration(for: sample.novel, web: sample.webData)
                hydrateLoadedContent(
                    detailNovel: sample.novel,
                    web: sample.webData,
                    preloadedHydration: hydrated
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

        // Fast-path: hydrate instantaneously with 0ms loading spinner if preloaded in memory.
        if !force, let cached = NovelPreloadCache.shared.take(novelId: novelId) {
            errorMessage = nil
            cancelTranslations()
            let hydrated = await preloadDiskTranslationHydration(for: cached.novel, web: cached.webData)
            hydrateLoadedContent(
                detailNovel: cached.novel,
                web: cached.webData,
                preloadedHydration: hydrated
            )
            warmedDiskTranslationCacheNovelID = cached.novel.id
            runPostLoadSideEffects(detailNovel: cached.novel, web: cached.webData)
            return
        }

        isLoadInFlight = true
        defer { isLoadInFlight = false }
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
            let hydrated = await preloadDiskTranslationHydration(for: detailNovel, web: web)
            hydrateLoadedContent(
                detailNovel: detailNovel,
                web: web,
                preloadedHydration: hydrated
            )
            warmedDiskTranslationCacheNovelID = detailNovel.id
            runPostLoadSideEffects(detailNovel: detailNovel, web: web)
        } catch {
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
        remappedScrollTranslations: (chapters: [Int: String], blocks: [Int: String])? = nil
    ) {
        self.novel = detailNovel
        self.webData = web
        self.hasLoadedOnce = true
        self.scrollAppendedEpisodes = []
        self.failedScrollAppendIDs.removeAll()
        self.recordedScrollHistoryIDs = [detailNovel.id]
        self.activeScrollNovelTitle = nil
        self.activeScrollEpisodeID = detailNovel.id
        self.lastNotifiedScrollEpisodeOrdinal = 0
        self.visibleBlockIDs.removeAll()
        self.pendingDirtyBlockIDs.removeAll()
        self.hasPendingHeaderDirty = false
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

        let segments = NovelMarkupParser.parseSegments(from: web)
        self.chapters = NovelMarkupParser.extractChapters(from: segments)
        let builtBlocks = Self.buildBlocks(from: segments, includePageDividers: true)
        self.allBlocks = builtBlocks
        self.blocksByID = Dictionary(uniqueKeysWithValues: builtBlocks.map { ($0.id, $0) })
        self.pixivExplicitPageCount = max(1, NovelMarkupParser.splitPages(from: segments).count)

        if self.showTranslation && TranslationService.shared.canTranslate {
            var hydratedAny = self.applyCachedTranslationHydration(preloadedHydration)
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
            if hydratedAny {
                self.saveCurrentEpisodeTranslationSnapshot()
            }
        }

        self.currentPageIndex = 0
        self.lastVisibleBlockID = builtBlocks.first?.id ?? 0
        self.lastPaginationSignature = nil
        self.rebuildRenderedPages(preservingPosition: false, force: true)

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
        } else if !isEphemeralPreview, let saved = try? PixAPRuntime.shared.novelViewerStore.offset(forNovelId: novelId) {
            let savedVal = saved.offset.isFinite ? Int(saved.offset.rounded()) : 0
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
                    let clamped = min(max(0, savedVal), max(0, renderedPages.count - 1))
                    self.currentPageIndex = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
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
        }
    }

    private func runPostLoadSideEffects(detailNovel: PixivNovel, web: PixivNovelWebResponse) {
        guard !didRunPostLoadSideEffects else { return }
        didRunPostLoadSideEffects = true

        if !isEphemeralPreview {
            // Persist into `Novelpersist.db` history
            let historyRecord = NovelHistoryRecord(
                novelId: detailNovel.id,
                userId: detailNovel.user.id,
                pictureUrl: detailNovel.imageUrls.medium,
                title: detailNovel.title,
                userName: detailNovel.user.name,
                time: Int64(Date().timeIntervalSince1970 * 1000)
            )
            _ = try? PixAPRuntime.shared.novelHistoryStore.insert(historyRecord)
            PixAPRuntime.shared.recordStatsNovelView(novel: detailNovel)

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
            if !wasShowing && isBilingualMode && isPagedMode {
                rebuildRenderedPages(preservingPosition: true)
            }
            scheduleViewportTranslation(immediate: true)
        }
        if !isEphemeralPreview {
            prefetchNextEpisodeIfNeeded()
        }
    }

    private func checkCloudMarkerInBackground() {
        cloudMarkerTask?.cancel()
        let targetNovelId = novelId
        cloudMarkerTask = Task { [weak self] in
            guard let self else { return }
            var cursor: String? = nil
            var pagesChecked = 0
            while pagesChecked < 2 {
                pagesChecked += 1
                guard !Task.isCancelled else { return }
                guard let resp = try? await PixAPRuntime.shared.api.getNovelMarkers(nextURL: cursor) else { return }
                if let match = resp.markedNovels.first(where: { $0.novel.id == targetNovelId }) {
                    guard !Task.isCancelled else { return }
                    self.cloudMarkedPage = match.novelMarker.page
                    // If no local reading progress existed yet and no override was given, align to the cloud marker page.
                    if self.initialPageOverride == nil,
                       !self.hasLocalProgress,
                       !self.didEnterReadingSession,
                       match.novelMarker.page > 1 {
                        self.hasLocalProgress = true
                        self.jumpToPixivPageNumber(match.novelMarker.page)
                    }
                    return
                }
                guard let next = resp.nextUrl, !next.isEmpty else { return }
                cursor = next
            }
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
        if layoutChanged && isPagedMode && !allBlocks.isEmpty {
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
        if repaginate {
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
        persistTypography(repaginate: true)
        NativeHUD.showInfo(novelReaderL10n("novel_typography_reset_toast", fallback: "已恢复默认排版"))
    }

    func enterReading(jumpToChapter chapter: NovelChapterAnchor? = nil) {
        didEnterReadingSession = true
        isReadingModeActive = true
        syncIdleTimer()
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
        nextEpisodePreloadTask = Task(priority: .utility) { [weak self] in
            defer { self?.nextEpisodePreloadTask = nil }
            guard !Task.isCancelled else { return }
            do {
                async let detailTask = PixAPRuntime.shared.api.getNovelDetail(id: nextId)
                async let webTask = PixAPRuntime.shared.api.getNovelWebData(id: nextId)
                let (detail, web) = try await (detailTask, webTask)
                guard !Task.isCancelled else { return }
                NovelPreloadCache.shared.store(novelId: nextId, novel: detail, webData: web)
            } catch {
                // Silent best-effort preload: never surface errors or retry-spam the API.
            }
        }
    }

    func cancelEpisodeTasks() {
        episodeSwitchTask?.cancel()
        episodeSwitchTask = nil
        appendScrollEpisodeTask?.cancel()
        appendScrollEpisodeTask = nil
        viewportCoalesceTask?.cancel()
        viewportCoalesceTask = nil
        pageTurnSideEffectsTask?.cancel()
        pageTurnSideEffectsTask = nil
        pendingImmediatePageTurnTranslation = false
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
        let targetLink = direction > 0 ? nextViewableEpisode : prevViewableEpisode
        guard let targetLink else { return false }
        let targetId = targetLink.id

        isSwitchingEpisode = true
        defer { isSwitchingEpisode = false }

        // Save progress, translation memory, and preload cache so flipping back is instantaneous (0ms) with zero repagination jump.
        saveLocalReadingProgress()
        saveCurrentEpisodeTranslationSnapshot()
        if let currentNovel = novel, let currentWeb = webData, !isEphemeralPreview {
            NovelPreloadCache.shared.store(novelId: novelId, novel: currentNovel, webData: currentWeb)
        }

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
                guard !Task.isCancelled else { return false }
                loadedPair = (detail, web)
            } catch is CancellationError {
                return false
            } catch {
                guard !Task.isCancelled else { return false }
                NativeHUD.showError(novelReaderL10nFormat("novel_load_episode_failed_format", fallback: "加载章节失败：%@", error.localizedDescription))
                return false
            }
        }

        let preloadedHydration = await preloadDiskTranslationHydration(
            for: loadedPair.novel,
            web: loadedPair.webData
        )
        guard !Task.isCancelled else { return false }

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
        cloudMarkedPage = nil
        preloadedNextNovelID = nil
        didRunPostLoadSideEffects = false

        novelId = targetId
        warmedDiskTranslationCacheNovelID = targetId
        initialPageOverride = nil
        ephemeralSample = DebugNovelSamples.ephemeralEpisode(forNovelId: targetId)
        hydrateLoadedContent(
            detailNovel: loadedPair.novel,
            web: loadedPair.webData,
            landingAtEnd: direction < 0,
            preloadedHydration: preloadedHydration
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
        if let currentNovel = novel, let currentWeb = webData, !isEphemeralPreview {
            NovelPreloadCache.shared.store(novelId: novelId, novel: currentNovel, webData: currentWeb)
        }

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
        cloudMarkedPage = nil
        preloadedNextNovelID = nil
        didRunPostLoadSideEffects = false
        initialPageOverride = nil

        novelId = ep.id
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
        return true
    }

    private func recordScrollHistoryIfNeeded(for episodeNovel: PixivNovel) {
        guard !isEphemeralPreview else { return }
        guard recordedScrollHistoryIDs.insert(episodeNovel.id).inserted else { return }
        let historyRecord = NovelHistoryRecord(
            novelId: episodeNovel.id,
            userId: episodeNovel.user.id,
            pictureUrl: episodeNovel.imageUrls.medium,
            title: episodeNovel.title,
            userName: episodeNovel.user.name,
            time: Int64(Date().timeIntervalSince1970 * 1000)
        )
        _ = try? PixAPRuntime.shared.novelHistoryStore.insert(historyRecord)
        PixAPRuntime.shared.recordStatsNovelView(novel: episodeNovel)
    }

    // 用户决策：上下滚动模式下自动在两话间插入醒目分隔卡片并无缝追加下一话，支持无缝上下滚。
    func appendNextScrollEpisodeIfNeeded() {
        guard !isPagedMode, isReadingModeActive, !isLoading, !isAppendingNextScrollEpisode else { return }
        guard let next = lastScrollSeriesNavigation?.nextNovel, next.viewable else { return }
        let nextId = next.id
        guard nextId != novelId,
              !failedScrollAppendIDs.contains(nextId),
              !scrollAppendedEpisodes.contains(where: { $0.id == nextId }) else { return }

        // Only append once the user is near the end of the currently loaded bottom episode.
        let tailBlocks = scrollAppendedEpisodes.last?.blocks ?? allBlocks
        guard !tailBlocks.isEmpty else { return }
        let triggerIndex = max(0, tailBlocks.count - 5)
        let triggerBlockID = tailBlocks[triggerIndex].id
        let maxVisible = visibleBlockIDs.max() ?? lastVisibleBlockID
        guard maxVisible >= triggerBlockID else { return }

        isAppendingNextScrollEpisode = true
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

            guard !Task.isCancelled, self.novelId == expectedNovelId else { return }
            guard let loadedPair else {
                self.failedScrollAppendIDs.insert(nextId)
                return
            }
            guard !self.isPagedMode else { return }
            guard !self.scrollAppendedEpisodes.contains(where: { $0.id == nextId }) else { return }

            let segments = NovelMarkupParser.parseSegments(from: loadedPair.webData)
            let idOffset = (self.scrollAppendedEpisodes.count + 1) * 1_000_000
            let epBlocks = Self.buildBlocks(from: segments, includePageDividers: true, idOffset: idOffset)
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

    // MARK: - Local Multi-Bookmarks

    // 用户决策：小说阅读器支持本地多书签持久化与快捷增删跳转。
    func reloadLocalBookmarks() {
        if isEphemeralPreview {
            localBookmarks = ephemeralBookmarksByNovel[novelId] ?? []
            return
        }
        localBookmarks = (try? PixAPRuntime.shared.novelBookmarkStore.bookmarks(forNovelId: novelId)) ?? []
    }

    var currentLocalBookmark: NovelLocalBookmark? {
        if isPagedMode {
            let visiblePages = [currentLeftPage, currentRightPage].compactMap { $0 }
            for page in visiblePages {
                let pageIDs = Set(page.sourceBlockIDs)
                if let match = localBookmarks.first(where: { bm in
                    guard bm.novelId == novelId else { return false }
                    if bm.pageHint == page.id + 1 && pageIDs.contains(bm.blockId) { return true }
                    return page.slices.contains(where: { slice in
                        slice.sourceBlockID == bm.blockId && abs(slice.relativeOffset - bm.relativeOffset) < 0.08
                    })
                }) {
                    return match
                }
            }
            return nil
        }
        let loc = resolveScrollBlockLocation(max(1, lastVisibleBlockID))
        return localBookmarks.first(where: { $0.novelId == loc.novelId && $0.blockId == loc.localBlockID })
    }

    func toggleCurrentPageLocalBookmark() {
        if let existing = currentLocalBookmark {
            deleteLocalBookmark(existing)
            PixAPHaptics.impact(.light)
            NativeHUD.showInfo(novelReaderL10n("novel_local_bookmark_removed", fallback: "已移除此页书签"))
        } else {
            addCurrentPageLocalBookmark()
        }
    }

    func addCurrentPageLocalBookmark() {
        let targetNovelId: Int
        let blockId: Int
        let relOffset: Double
        let pageHint: Int
        let chapterTitle: String
        let excerpt: String

        if isPagedMode, let page = currentLeftPage {
            let firstSlice = page.slices.first
            targetNovelId = novelId
            blockId = firstSlice?.sourceBlockID ?? max(1, lastVisibleBlockID)
            relOffset = firstSlice?.relativeOffset ?? 0
            pageHint = page.id + 1
            chapterTitle = currentChapterTitle(forPageIndex: page.id) ?? (novel?.title ?? "")
            excerpt = pageSnippet(for: page)
        } else {
            let rawBlockID = max(allBlocks.first?.id ?? 1, lastVisibleBlockID)
            let loc = resolveScrollBlockLocation(rawBlockID)
            targetNovelId = loc.novelId
            blockId = loc.localBlockID
            relOffset = 0
            if let ep = loc.episode {
                pageHint = 0
                var epChapter: String?
                for b in ep.blocks {
                    if b.id > rawBlockID { break }
                    if case let .chapter(cid, title, _) = b {
                        let disp = (showTranslation ? translatedChapters[cid] : nil) ?? title
                        if !disp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            epChapter = disp
                        }
                    }
                }
                chapterTitle = epChapter ?? ep.novel.title
            } else {
                if let renderedIdx = bestRenderedPageIndex(forBlockID: loc.localBlockID, relativeOffset: 0) {
                    pageHint = renderedIdx + 1
                } else {
                    pageHint = currentOneBasedPage()
                }
                chapterTitle = currentScrollChapterTitle ?? (novel?.title ?? "")
            }
            if let block = blocksByID[rawBlockID] {
                switch block {
                case let .chapter(_, title, _):
                    excerpt = String(title.prefix(52))
                case let .prose(id, _, plain):
                    let raw = (showTranslation ? translatedBlocks[id] : nil) ?? plain
                    excerpt = String(raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(52))
                default:
                    excerpt = chapterTitle
                }
            } else {
                excerpt = chapterTitle
            }
        }

        if isEphemeralPreview {
            let item = NovelLocalBookmark(
                id: nextEphemeralBookmarkID,
                novelId: targetNovelId,
                blockId: blockId,
                relativeOffset: relOffset,
                pageHint: pageHint,
                chapterTitle: chapterTitle,
                excerpt: excerpt
            )
            nextEphemeralBookmarkID -= 1
            var list = ephemeralBookmarksByNovel[targetNovelId] ?? []
            list.insert(item, at: 0)
            ephemeralBookmarksByNovel[targetNovelId] = list
            localBookmarks.insert(item, at: 0)
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelReaderL10n("novel_local_bookmark_added", fallback: "已添加本地书签"))
            return
        }

        if let saved = try? PixAPRuntime.shared.novelBookmarkStore.addBookmark(
            novelId: targetNovelId,
            blockId: blockId,
            relativeOffset: relOffset,
            pageHint: pageHint,
            chapterTitle: chapterTitle,
            excerpt: excerpt
        ) {
            localBookmarks.insert(saved, at: 0)
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelReaderL10n("novel_local_bookmark_added", fallback: "已添加本地书签"))
        }
    }

    func deleteLocalBookmark(_ bookmark: NovelLocalBookmark) {
        if isEphemeralPreview {
            var list = ephemeralBookmarksByNovel[bookmark.novelId] ?? []
            list.removeAll { $0.id == bookmark.id }
            ephemeralBookmarksByNovel[bookmark.novelId] = list
            localBookmarks.removeAll { $0.id == bookmark.id }
            return
        }
        try? PixAPRuntime.shared.novelBookmarkStore.deleteBookmark(id: bookmark.id)
        localBookmarks.removeAll { $0.id == bookmark.id }
    }

    func jumpToLocalBookmark(_ bookmark: NovelLocalBookmark) {
        captureJumpOriginIfNeeded()
        if bookmark.novelId != novelId,
           !isPagedMode,
           let ep = scrollAppendedEpisodes.first(where: { $0.id == bookmark.novelId }) {
            let syntheticID = ep.idOffset + bookmark.blockId
            lastVisibleBlockID = syntheticID
            targetScrollBlockID = syntheticID
            updateActiveScrollEpisodeForVisibleBlock(syntheticID)
            saveLocalReadingProgress()
            return
        }
        if isPagedMode {
            guard bookmark.novelId == novelId else { return }
            if let exactIdx = bestRenderedPageIndex(forBlockID: bookmark.blockId, relativeOffset: bookmark.relativeOffset) {
                jumpToRenderedPageIndex(exactIdx)
            } else {
                jumpToRenderedPageIndex(max(0, bookmark.pageHint - 1))
            }
        } else {
            lastVisibleBlockID = bookmark.blockId
            targetScrollBlockID = bookmark.blockId
            updateActiveScrollEpisodeForVisibleBlock(bookmark.blockId)
            saveLocalReadingProgress()
        }
    }

    func bookmarkLocationLabel(for bookmark: NovelLocalBookmark) -> String {
        if bookmark.novelId != novelId,
           let ep = scrollAppendedEpisodes.first(where: { $0.id == bookmark.novelId }) {
            let syntheticID = ep.idOffset + bookmark.blockId
            let idx = ep.blocks.firstIndex(where: { $0.id >= syntheticID }) ?? max(0, ep.blocks.count - 1)
            let pct = ep.blocks.count > 1
                ? Int(((Double(idx) / Double(ep.blocks.count - 1)) * 100.0).rounded())
                : 0
            if let order = ep.episodeOrder, order > 0 {
                return novelReaderL10nFormat("novel_episode_order_percent_format", fallback: "第 %d 话 · %d%%", order, pct)
            }
            return "\(pct)%"
        }
        if isPagedMode {
            let resolvedPage = bestRenderedPageIndex(forBlockID: bookmark.blockId, relativeOffset: bookmark.relativeOffset)
                .map { $0 + 1 } ?? max(1, bookmark.pageHint)
            return novelReaderL10nFormat("novel_page_number_format", fallback: "第 %d 页", resolvedPage)
        }
        let pct: Int = {
            guard allBlocks.count > 1 else { return 0 }
            let idx = allBlocks.firstIndex(where: { $0.id >= bookmark.blockId }) ?? (allBlocks.count - 1)
            return Int(((Double(idx) / Double(allBlocks.count - 1)) * 100.0).rounded())
        }()
        if bookmark.pageHint > 1 {
            return novelReaderL10nFormat("novel_page_percent_format", fallback: "第 %d 页 · %d%%", bookmark.pageHint, pct)
        }
        return "\(pct)%"
    }

    private func bestRenderedPageIndex(forBlockID blockID: Int, relativeOffset: Double) -> Int? {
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
                if isPagedMode, let pageIdx = bestRenderedPageIndex(forBlockID: blockID, relativeOffset: relOffset) {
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

    func currentOneBasedPage() -> Int {
        if isPagedMode {
            return min(max(1, currentLeftPage?.pixivPageNumber ?? 1), totalPixivPages)
        }
        var page = 1
        for block in allBlocks {
            if case let .pageBreak(id, pageNum) = block, id <= lastVisibleBlockID {
                page = max(page, pageNum)
            }
        }
        return min(max(1, page), totalPixivPages)
    }

    // 用户决策：小说单点收藏遵循偏好设置中的「默认私密收藏」开关，长按菜单保留显式公开/私密选项。
    func toggleBookmark(isPrivate: Bool? = nil) async {
        guard var current = novel else { return }
        let resolvedPrivate = isPrivate ?? PixAPRuntime.shared.settings.defaultPrivateLike
        let nextState = !current.isBookmarked
        current.isBookmarked = nextState
        current.totalBookmarks = max(0, current.totalBookmarks + (nextState ? 1 : -1))
        novel = current
        let bookmarkSuccessToast = nextState
            ? novelReaderL10n(resolvedPrivate ? "novel_bookmarked_private" : "novel_bookmarked_public", fallback: resolvedPrivate ? "已悄悄收藏" : "已收藏小说")
            : novelReaderL10n("bookmark_removed", fallback: "已取消收藏")
        if isEphemeralPreview {
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(bookmarkSuccessToast)
            return
        }
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: current.id,
                bookmarked: nextState,
                restrict: resolvedPrivate ? "private" : "public"
            )
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(bookmarkSuccessToast)
        } catch {
            current.isBookmarked = !nextState
            current.totalBookmarks = max(0, current.totalBookmarks + (nextState ? -1 : 1))
            novel = current
            NativeHUD.showError(error.localizedDescription)
        }
    }

    /// Toggles or syncs the official Pixiv cloud novel marker for the current reading page.
    func toggleCloudMarker() async {
        guard !isUpdatingCloudMarker else { return }
        let page = currentOneBasedPage()
        if let existing = cloudMarkedPage, existing == page {
            await removeCloudMarker()
        } else {
            await syncCloudMarker(page: page)
        }
    }

    func syncCloudMarker(page: Int) async {
        guard !isUpdatingCloudMarker else { return }
        isUpdatingCloudMarker = true
        defer { isUpdatingCloudMarker = false }
        let clampedPage = min(max(1, page), totalPixivPages)
        if isEphemeralPreview {
            cloudMarkedPage = clampedPage
            PixAPHaptics.notification(.success)
            let lang = PixAPRuntime.shared.settings.language
            let fmt = PixAPL10n.text("novel_cloud_marker_saved", language: lang, fallback: "已同步云端书签（第 %d 页）")
            NativeHUD.showSuccess(String(format: fmt, clampedPage))
            return
        }
        do {
            try await PixAPRuntime.shared.api.addNovelMarker(novelId: novelId, page: clampedPage)
            cloudMarkedPage = clampedPage
            saveLocalReadingProgress()
            PixAPHaptics.notification(.success)
            let lang = PixAPRuntime.shared.settings.language
            let fmt = PixAPL10n.text("novel_cloud_marker_saved", language: lang, fallback: "已同步云端书签（第 %d 页）")
            NativeHUD.showSuccess(String(format: fmt, clampedPage))
        } catch {
            PixAPHaptics.notification(.error)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func removeCloudMarker() async {
        guard !isUpdatingCloudMarker else { return }
        isUpdatingCloudMarker = true
        defer { isUpdatingCloudMarker = false }
        if isEphemeralPreview {
            cloudMarkedPage = nil
            PixAPHaptics.impact(.light)
            let lang = PixAPRuntime.shared.settings.language
            NativeHUD.showInfo(PixAPL10n.text("novel_cloud_marker_removed", language: lang, fallback: "已移除云端书签"))
            return
        }
        do {
            try await PixAPRuntime.shared.api.deleteNovelMarker(novelId: novelId)
            cloudMarkedPage = nil
            PixAPHaptics.impact(.light)
            let lang = PixAPRuntime.shared.settings.language
            NativeHUD.showInfo(PixAPL10n.text("novel_cloud_marker_removed", language: lang, fallback: "已移除云端书签"))
        } catch {
            PixAPHaptics.notification(.error)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    /// Automatically and silently persists the user's current reading position to `NovelViewerPersist.db`.
    func saveLocalReadingProgress() {
        guard !isEphemeralPreview else { return }
        guard !isLoading, !allBlocks.isEmpty, (didEnterReadingSession || isReadingModeActive) else { return }
        progressSaveDebounceTask?.cancel()
        progressSaveDebounceTask = nil
        if isPagedMode {
            let blockID = currentLeftPage?.firstSourceBlockID ?? max(0, lastVisibleBlockID)
            if currentPageIndex > 0 { hasLocalProgress = true }
            guard blockID > 0 else { return }
            try? PixAPRuntime.shared.novelViewerStore.saveOffset(Double(blockID), forNovelId: novelId)
        } else {
            let rawBlockID = max(0, lastVisibleBlockID)
            guard rawBlockID > 0 else { return }
            let loc = resolveScrollBlockLocation(rawBlockID)
            if loc.episode != nil || loc.localBlockID > 1 {
                hasLocalProgress = true
            }
            if let ep = loc.episode {
                recordScrollHistoryIfNeeded(for: ep.novel)
            }
            try? PixAPRuntime.shared.novelViewerStore.saveOffset(Double(loc.localBlockID), forNovelId: loc.novelId)
        }
    }

    private func scheduleDebouncedProgressSave() {
        guard !isLoading, isReadingModeActive else { return }
        progressSaveDebounceTask?.cancel()
        progressSaveDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.progressSaveDebounceNs)
            guard !Task.isCancelled else { return }
            self?.saveLocalReadingProgress()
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
            if let idx = renderedPages.firstIndex(where: { $0.maxPixivPageNumber >= oneBasedPage }) {
                jumpToRenderedPageIndex(idx)
            } else {
                jumpToRenderedPageIndex(0)
            }
        } else if let match = allBlocks.first(where: {
            if case let .pageBreak(_, pageNum) = $0 { return pageNum == oneBasedPage }
            return false
        }) {
            lastVisibleBlockID = match.id
            targetScrollBlockID = match.id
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
            if isPagedMode {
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
        if isPagedMode {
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
                        self.translationContentRevision &+= 1
                        self.saveCurrentEpisodeTranslationSnapshot()
                        if self.isPagedMode && self.currentPageIndex > 0 {
                            // Never repaginate from Page 0 while reading a later page — defer until returning to Page 0.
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
                } else {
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
                } else {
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
        dirtyPrefixBlockIDs.removeAll()
        hasDirtyPrefixPages = false
        requestedHeaderTranslation = false
        requestedChapterIDs.removeAll()
        completedProseBlockIDs.removeAll()
        failedProseTranslationIDs.removeAll()
        isTranslating = false
    }

    func saveUploadedImage(urlString: String) {
        Task {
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
                let fileName = "novel_\(novelId)_\(Int(Date().timeIntervalSince1970)).\(ext)"

                if MacFinderSaveManager.shared.hasConfiguredFolder {
                    try MacFinderSaveManager.writeToBookmarkedFolder(data: data, relativeFileName: fileName)
                    NativeHUD.showSuccess(novelReaderL10n("novel_image_saved_finder", fallback: "已保存到访达目录"))
                    return
                }
                try await PhotosAlbumSaver.saveImageData(data, fileName: fileName, albumName: "PixAP")
                NativeHUD.showSuccess(novelReaderL10n("novel_image_saved_photos", fallback: "图片已保存到相册"))
            } catch {
                NativeHUD.showError(novelReaderL10nFormat("novel_save_failed_format", fallback: "保存失败：%@", error.localizedDescription))
            }
        }
    }

    private static func buildBlocks(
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
private final class NovelReadingEdgeExitState: ObservableObject {
    @Published var isDragging = false
    @Published var offsetX: CGFloat = 0
    @Published var containerWidth: CGFloat = 393
    var hasPresentedSheet = false
    var onExitCommitted: (() -> Void)?
}

final class NovelReaderViewController: UIViewController,
    UIGestureRecognizerDelegate,
    PixAPEdgeSwipeBackControlling {
    private let viewModel: NovelReaderViewModel
    private let startWithSettingsSheet: Bool
    private let startWithChromeHidden: Bool
    private var hostingController: UIHostingController<NovelReaderRootView>?
    private var commentsTransition: PadBottomGlassSheetTransition?
    private let readingEdgeExitState = NovelReadingEdgeExitState()
    private var readingExitEdgePan: UIScreenEdgePanGestureRecognizer?
    private var readingExitSettleTask: Task<Void, Never>?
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
        ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)? = nil
    ) {
        self.viewModel = NovelReaderViewModel(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            startInReader: startInReader,
            initialPage: initialPage,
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
        installReadingExitEdgePan()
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
        if gestureRecognizer === readingExitEdgePan {
            return canBeginReadingExitEdgePan()
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === readingExitEdgePan,
              let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else {
            return true
        }
        guard canBeginReadingExitEdgePan() else { return false }
        let vel = pan.velocity(in: view)
        let tr = pan.translation(in: view)
        let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
        let dx = useVel ? vel.x : tr.x
        let dy = useVel ? vel.y : tr.y
        return dx > 0 && dx >= abs(dy) * 0.8
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === readingExitEdgePan,
              otherGestureRecognizer !== gestureRecognizer,
              canBeginReadingExitEdgePan() else {
            return false
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
            && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
    }

    @objc private func handleReadingExitEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        let width = max(1, view.bounds.width)
        let dx = max(0, pan.translation(in: view).x)
        let vx = pan.velocity(in: view).x

        switch pan.state {
        case .began:
            readingExitSettleTask?.cancel()
            readingExitSettleTask = nil
            readingEdgeExitState.containerWidth = width
            readingEdgeExitState.isDragging = true
            readingEdgeExitState.offsetX = min(width, dx)

        case .changed:
            readingEdgeExitState.containerWidth = width
            readingEdgeExitState.offsetX = min(width, dx)

        case .ended, .cancelled, .failed:
            let shouldCommit = pan.state == .ended && (dx > width * 0.28 || vx > 650)
            readingExitSettleTask?.cancel()
            if shouldCommit {
                if UIAccessibility.isReduceMotionEnabled {
                    readingEdgeExitState.onExitCommitted?()
                    readingEdgeExitState.isDragging = false
                    readingEdgeExitState.offsetX = 0
                } else {
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) {
                        readingEdgeExitState.offsetX = width
                    }
                    readingExitSettleTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 230_000_000)
                        guard let self, !Task.isCancelled else { return }
                        self.readingEdgeExitState.onExitCommitted?()
                        self.readingEdgeExitState.isDragging = false
                        self.readingEdgeExitState.offsetX = 0
                        self.readingExitSettleTask = nil
                    }
                }
            } else {
                if UIAccessibility.isReduceMotionEnabled {
                    readingEdgeExitState.offsetX = 0
                    readingEdgeExitState.isDragging = false
                } else {
                    withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                        readingEdgeExitState.offsetX = 0
                    }
                    readingExitSettleTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 290_000_000)
                        guard let self, !Task.isCancelled else { return }
                        if self.readingEdgeExitState.offsetX <= 0.5 {
                            self.readingEdgeExitState.isDragging = false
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
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureEdgeSwipeBack()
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
            viewModel.pauseActiveProseTranslation()
        }
    }

    // MARK: - Mac Catalyst & Hardware Keyboard Shortcuts

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_close_reader", fallback: "关闭阅读器"), action: #selector(handleClose), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_prev_page_or_episode", fallback: "上一页 / 上一话"), action: #selector(handlePreviousKey), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_next_page_or_episode", fallback: "下一页 / 下一话"), action: #selector(handleNextKey), input: UIKeyCommand.inputRightArrow, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_bookmark_novel", fallback: "收藏小说"), action: #selector(handleBookmarkKey), input: "l", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_sync_cloud_marker", fallback: "同步云端书签"), action: #selector(handleSavePositionKey), input: "s", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_increase_font", fallback: "增大字号"), action: #selector(handleIncreaseFontKey), input: "+", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_decrease_font", fallback: "减小字号"), action: #selector(handleDecreaseFontKey), input: "-", modifierFlags: .command),
        ]
    }

    @objc private func handleClose() {
        statusClockLease.setActive(false)
        viewModel.saveLocalReadingProgress()
        viewModel.cancelEpisodeTasks()
        viewModel.cancelTranslations()
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handlePreviousKey() {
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
        if let prev = viewModel.webData?.seriesNavigation?.prevNovel, prev.viewable {
            switchToNovel(prev.id)
        }
    }

    @objc private func handleNextKey() {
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
        if let next = viewModel.webData?.seriesNavigation?.nextNovel, next.viewable {
            switchToNovel(next.id)
        }
    }

    @objc private func handleBookmarkKey() {
        Task { await viewModel.toggleBookmark() }
    }

    @objc private func handleSavePositionKey() {
        Task { await viewModel.toggleCloudMarker() }
    }

    @objc private func handleIncreaseFontKey() {
        viewModel.adjustFontSize(delta: 2)
    }

    @objc private func handleDecreaseFontKey() {
        viewModel.adjustFontSize(delta: -2)
    }

    private func openAuthor(_ userId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let vc = UserProfileViewController(userId: userId)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .overFullScreen
        present(nav, animated: true)
    }

    private func openSeries(_ seriesId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let vc = NovelSeriesViewController(seriesId: seriesId)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func switchToNovel(_ nextId: Int) {
        viewModel.saveLocalReadingProgress()
        viewModel.saveCurrentEpisodeTranslationSnapshot()
        if let currentNovel = viewModel.novel, let currentWeb = viewModel.webData, !viewModel.isEphemeralPreview {
            NovelPreloadCache.shared.store(novelId: viewModel.novelId, novel: currentNovel, webData: currentWeb)
        }
        let keepReading = viewModel.isReadingModeActive
        viewModel.cancelEpisodeTasks()
        viewModel.cancelTranslations()
        let debugSample = DebugNovelSamples.ephemeralEpisode(forNovelId: nextId)
        let vc = NovelReaderViewController(
            novelId: nextId,
            preloadedNovel: debugSample?.novel,
            startInReader: keepReading,
            ephemeralSample: debugSample
        )
        if let nav = navigationController {
            var stack = nav.viewControllers
            if !stack.isEmpty { stack.removeLast() }
            stack.append(vc)
            nav.setViewControllers(stack, animated: true)
        }
    }

    private func openArtwork(_ illustId: Int) {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        Task {
            do {
                let illust = try await PixAPRuntime.shared.api.getIllustDetail(id: illustId)
                let card = await MainActor.run { NativeCoreService.shared.cardItem(from: illust) }
                await MainActor.run { [weak self] in
                    guard let self else { return }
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
        let vc = NovelSearchResultViewController(keyword: tag)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func presentComments() {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let ctx = TranslationContext(
            artworkTitle: viewModel.novel?.title,
            knownTags: viewModel.novel?.tags.map(\.name) ?? [],
            isR18: viewModel.novel?.isR18 ?? false
        )
        let commentsVC = ArtworkCommentsSheetController(
            artworkID: viewModel.novelId,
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
                sheet.preferredCornerRadius = 28
            }
        }
        present(nav, animated: true)
    }

    private func shareNovel() {
        guard !viewModel.isEphemeralPreview else {
            NativeHUD.showInfo(novelReaderL10n("novel_debug_sample_preview_only", fallback: "调试示例仅用于本地阅读预览"))
            return
        }
        let link = "https://www.pixiv.net/novel/show.php?id=\(viewModel.novelId)"
        let title = viewModel.novel?.title ?? novelReaderL10n("novel_default_share_title", fallback: "Pixiv 小说")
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

    @State private var showSettingsSheet = false
    @State private var showTOCSheet = false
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
            edgeExitState.onExitCommitted = {
                showSettingsSheet = false
                showTOCSheet = false
                showSearchSheet = false
                chromeHidden = false
                viewModel.exitReadingToDetail()
            }
            edgeExitState.hasPresentedSheet = showSettingsSheet || showTOCSheet || showSearchSheet
        }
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
                showSearchSheet = false
            }
        }
        .onDisappear {
            // 用户决策：翻译与预载任务生命周期统一由 NovelReaderViewController.viewWillDisappear（区分永久退出与临时遮挡）及 deinit 管理，避免看图/点标签返回后清空已译状态。
            showSettingsSheet = false
        }
        // 用户决策：阅读器设置弹窗为模态交互，点击设置窗口外的任何位置必须立即收起阅读器设置，禁止穿透触发背景返回等操作。
        .sheet(isPresented: $showSettingsSheet) {
            readerTypographySheet
                .presentationDetents([.height(UIDevice.current.isPadOrMac ? 565 : 590), .large])
                .presentationBackgroundInteraction(.disabled)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .onAppear {
                    screenBrightness = readCurrentScreenBrightness()
                    fontManager.refreshInstalledChoices()
                    fontManager.reactivatePersistedFontsIfNeeded()
                }
        }
        .sheet(isPresented: $showTOCSheet) {
            tocSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
            .presentationDragIndicator(.visible)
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
            Button {
                showSettingsSheet = false
                showTOCSheet = false
                showSearchSheet = false
                if viewModel.isReadingModeActive {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeHidden = false
                        viewModel.exitReadingToDetail()
                    }
                } else {
                    onClose()
                }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)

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
                            Image(systemName: "translate")
                                .font(.system(size: 14, weight: .semibold))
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

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "textformat.size")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    // 用户决策：小说详情单点心形收藏遵循「默认私密收藏」开关，长按菜单保留显式公开/私密选项。
                    Button {
                        Task { await viewModel.toggleBookmark() }
                    } label: {
                        Image(systemName: (viewModel.novel?.isBookmarked ?? false) ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle((viewModel.novel?.isBookmarked ?? false) ? .pink : .primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            Task { await viewModel.toggleBookmark(isPrivate: false) }
                        } label: {
                            let isBookmarked = viewModel.novel?.isBookmarked ?? false
                            Label(novelReaderL10n(isBookmarked ? "unbookmark" : "public_bookmark", fallback: isBookmarked ? "取消收藏" : "公开收藏"), systemImage: "heart")
                        }
                        if !(viewModel.novel?.isBookmarked ?? false) {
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

                dockActionButton(
                    icon: "bubble.left.and.bubble.right",
                    label: novelReaderL10n("comments", fallback: "评论"),
                    isActive: false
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

    private func dockActionButton(icon: String, label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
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

    private var novelDetailSurface: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color.clear.frame(height: 56)

                if let novel = viewModel.novel {
                    novelHeaderCard(novel)

                    // Primary Reading Action Bar
                    HStack(spacing: 10) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                chromeHidden = false
                                viewModel.enterReading()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "book.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(novelReaderL10n((viewModel.hasLocalProgress || viewModel.isCloudMarked) ? "novel_continue_reading" : "novel_start_reading", fallback: (viewModel.hasLocalProgress || viewModel.isCloudMarked) ? "继续阅读" : "开始阅读"))
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.accentColor, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(action: onOpenComments) {
                            HStack(spacing: 6) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("\(novel.totalComments)")
                                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(Color.pixapCardBackground, in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // Chapter TOC Preview on Detail Page (tap any chapter to jump straight into reading)
                    if !viewModel.chapters.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(novelReaderL10n("novel_chapter_toc_title", fallback: "章节目录"), systemImage: "list.bullet")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(novelReaderL10nFormat("novel_chapters_count_format", fallback: "共 %d 章", viewModel.chapters.count))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                            VStack(spacing: 0) {
                                ForEach(Array(viewModel.chapters.prefix(8).enumerated()), id: \.element.id) { idx, chapter in
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.22)) {
                                            chromeHidden = false
                                            viewModel.enterReading(jumpToChapter: chapter)
                                        }
                                    } label: {
                                        HStack {
                                            Text(chapter.title)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.vertical, 10)
                                    }
                                    .buttonStyle(.plain)
                                    if idx < min(viewModel.chapters.count, 8) - 1 {
                                        Divider()
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.pixapCardBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                    }
                }

                if let nav = viewModel.webData?.seriesNavigation,
                   (nav.prevNovel != nil || nav.nextNovel != nil) {
                    seriesNavigationCard(nav)
                }

                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, UIDevice.current.isPadOrMac ? 32 : 16)
            .frame(maxWidth: 740)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Pure Immersive Reading Surface (Scroll, Single-Page & iPad/Mac Landscape Two-Column Spread)
    // 用户决策：翻页模式（仿真、覆盖、平移、淡入、无）覆盖全屏边缘到边缘（含状态栏与底部安全区），安全区与页眉页脚收敛到每一张独立书页内。

    private var readerScrollContent: some View {
        Group {
            if viewModel.isPagedMode {
                GeometryReader { fullGeo in
                    let size = fullGeo.size
                    let isTwoColSpread = viewModel.isTwoColumnSpreadActive(for: size)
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
            if viewModel.isPagedMode {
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
        .onChange(of: viewModel.readingMode) { _, _ in
            resetPageTurnDragState()
            if !viewModel.promoteAppendedScrollEpisodeIfNeededForPagedMode() {
                if viewModel.isPagedMode {
                    viewModel.reloadLocalBookmarks()
                }
                viewModel.rebuildRenderedPages(preservingPosition: true)
                if viewModel.isPagedMode {
                    viewModel.enqueuePageTurnSideEffects(immediateTranslation: true)
                } else {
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
                        }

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
                .onChange(of: viewModel.targetScrollBlockID, initial: true) { oldTarget, target in
                    guard let target else { return }
                    let isInitialMount = (oldTarget == target)
                    let performScroll = {
                        if isInitialMount {
                            proxy.scrollTo(target, anchor: .top)
                        } else {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(target, anchor: .top)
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
        let metrics = viewModel.pagedLayoutMetrics(for: size)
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
                hasher.combine(Int(size.width.rounded()))
                hasher.combine(Int(size.height.rounded()))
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
                hasher.combine(Int(size.width.rounded()))
                hasher.combine(Int(size.height.rounded()))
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
            .id(isTwoColumn)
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
            .frame(width: size.width, height: size.height)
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

    private func novelHeaderCard(_ novel: PixivNovel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                NovelAsyncImageView(source: novel.imageUrls.medium, contentMode: .fill)
                    .frame(width: 96, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )

                VStack(alignment: .leading, spacing: 8) {
                    Text((viewModel.showTranslation ? viewModel.translatedTitle : nil) ?? novel.title)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)

                    if viewModel.showTranslation, let trans = viewModel.translatedTitle, trans != novel.title {
                        Text(novel.title)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        onOpenAuthor(novel.user.id)
                    } label: {
                        HStack(spacing: 8) {
                            NovelAsyncImageView(source: novel.user.profileImageUrls.medium, contentMode: .fill)
                                .frame(width: 24, height: 24)
                                .clipShape(Circle())
                            Text(novel.user.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    if let sid = novel.series.id,
                       (sid > 0 || DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) != nil),
                       let stitle = novel.series.title, !stitle.isEmpty {
                        Button {
                            if viewModel.isEphemeralPreview {
                                tocSelectedTab = 0
                                showTOCSheet = true
                            } else {
                                onOpenSeries(sid)
                            }
                        } label: {
                            Label((viewModel.showTranslation ? viewModel.translatedSeriesTitle : nil) ?? stitle, systemImage: "books.vertical")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 12) {
                        Label("\(novel.totalBookmarks)", systemImage: "heart")
                        Label("\(novel.totalView)", systemImage: "eye")
                        Text(String(novel.createDate.prefix(10)))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }

            if !novel.tags.isEmpty {
                novelTagsRow(novel)
            }

            novelCaptionBlock(novel)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.pixapCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func novelCaptionBlock(_ novel: PixivNovel) -> some View {
        let rawCaption = novel.caption
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawCaption.isEmpty {
            let displayCaption: String = (viewModel.showTranslation ? viewModel.translatedCaption : nil) ?? rawCaption
            Text(displayCaption)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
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
        HStack(spacing: 12) {
            if let prev = nav.prevNovel {
                Button {
                    if prev.viewable { onOpenNovel(prev.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(novelReaderL10n("novel_previous_episode", fallback: "上一话"), systemImage: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(prev.title ?? novelReaderL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", prev.contentOrder))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!prev.viewable)
                .opacity(prev.viewable ? 1 : 0.45)
            }
            if let next = nav.nextNovel {
                Button {
                    if next.viewable { onOpenNovel(next.id) }
                } label: {
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(novelReaderL10n("novel_next_episode", fallback: "下一话"))
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        Text(next.title ?? novelReaderL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", next.contentOrder))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(12)
                    .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!next.viewable)
                .opacity(next.viewable ? 1 : 0.45)
            }
        }
        .padding(.top, 8)
    }

    private var commentsFooterButton: some View {
        Button(action: onOpenComments) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                Text(novelReaderL10nFormat("novel_view_comments_count_format", fallback: "查看评论 (%d)", viewModel.novel?.totalComments ?? 0))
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
                            repaginate: repaginate || viewModel.isPagedMode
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
                    height: 36
                )
                .frame(maxWidth: 320)
                .frame(height: 36)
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
                                    Text(novelReaderL10n("novel_toc_no_more_episodes", fallback: "暂无更多系列话数"))
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(Array(viewModel.seriesEpisodes.enumerated()), id: \.element.id) { idx, ep in
                                        let isCurrent = ep.id == viewModel.novelId
                                        Button {
                                            showTOCSheet = false
                                            if !isCurrent {
                                                onOpenNovel(ep.id)
                                            }
                                        } label: {
                                            HStack(spacing: 10) {
                                                Text("\(idx + 1)")
                                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                                    .frame(width: 26, alignment: .leading)
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(ep.title)
                                                        .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                                                        .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                                        .lineLimit(2)
                                                    Text(novelReaderL10nFormat("novel_word_count_format", fallback: "%d 字", ep.textLength))
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                if isCurrent {
                                                    Text(novelReaderL10n("novel_toc_current_badge", fallback: "当前"))
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(Color.accentColor)
                                                        .padding(.horizontal, 8)
                                                        .padding(.vertical, 3)
                                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                                }
                                            }
                                            .padding(.vertical, 2)
                                        }
                                        .onAppear {
                                            if ep.id == viewModel.seriesEpisodes.last?.id {
                                                Task { await viewModel.loadMoreSeriesTOC() }
                                            }
                                        }
                                    }
                                    if viewModel.isLoadingSeriesTOC {
                                        HStack {
                                            Spacer()
                                            ProgressView().controlSize(.small)
                                            Spacer()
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
                                        Button(role: .destructive) {
                                            viewModel.deleteLocalBookmark(bm)
                                        } label: {
                                            Label(novelReaderL10n("delete", fallback: "删除"), systemImage: "trash")
                                        }
                                    }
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
                await viewModel.loadSeriesTOCIfNeeded()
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
private struct NovelProseBlockRow: View, Equatable {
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

    private static func hasRichSegments(_ segments: [NovelParsedSegment]) -> Bool {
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
    private static func splitSegmentsIntoParagraphs(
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
    static func richBilingualPairs(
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

    static func bilingualPairs(translated: String, original: String) -> [(translated: String, original: String)] {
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
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .modifier(paragraphActionMenu(for: line, isTranslated: isTranslatedBlock))
                        } else {
                            Text(line)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else if attachParagraphMenu {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(paragraphActionMenu(for: formatted, isTranslated: isTranslatedBlock))
            } else {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            let matchedOrig = NovelProseMenuBuilder.matchedOriginalParagraph(
                forTouchedTranslated: cleanParagraph,
                translatedBlock: translatedBlock,
                originalBlock: plainText
            )
            let origCopy = matchedOrig ?? plainText
            let bilingualCopy = cleanParagraph == origCopy ? cleanParagraph : "\(cleanParagraph)\n\(origCopy)"
            return NovelProseActionMenuModifier(
                excerptText: cleanParagraph,
                secondaryExcerptText: nil,
                originalText: origCopy,
                translatedText: cleanParagraph,
                bilingualCopyText: bilingualCopy,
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

                    if let bilingual = bilingualCopyText {
                        Button {
                            NovelProseMenuCoordinator.markLongPressTriggered()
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
                    UIPasteboard.general.string = NovelTypography.formatProse(originalText, firstLineIndent: false)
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

/// Lightweight standalone full-bleed spread wrapper (1 or 2 `NovelReaderCurlPageSnapshotView` pages)
/// creating a clean SwiftUI graph boundary so Cover / Slide / Fade / None modes stay tiny on the stack.
private struct NovelReaderBookSpreadView: View {
    let spreadStartIndex: Int
    let isTwoColumn: Bool
    let size: CGSize
    let isLive: Bool
    let makeSlotView: (Int, Bool) -> NovelReaderCurlPageSnapshotView

    var body: some View {
        if isTwoColumn {
            HStack(spacing: 0) {
                makeSlotView(spreadStartIndex, isLive)
                    .frame(width: max(1, size.width * 0.5), height: max(1, size.height))
                makeSlotView(spreadStartIndex + 1, isLive)
                    .frame(width: max(1, size.width * 0.5), height: max(1, size.height))
            }
            .frame(width: max(1, size.width), height: max(1, size.height))
        } else {
            makeSlotView(spreadStartIndex, isLive)
                .frame(width: max(1, size.width), height: max(1, size.height))
        }
    }
}

/// Isolated SwiftUI stage for Cover, Slide, Fade, and None page-turn animations.
/// Owns `pageTurnProgress` locally (so 120Hz interactive swipes on iPad never trigger root view re-evaluation)
/// and uses a single 3-slot GPU-composited spread stack (`prev`, `current`, `next`).
private struct NovelReaderNonCurlStageView: View {
    let size: CGSize
    let pageWidth: CGFloat
    let isTwoColumn: Bool
    let pageTurnStyle: NovelPageTurnStyle
    let theme: NovelReaderTheme
    let isDark: Bool
    let currentPageIndex: Int
    let prevIndex: Int
    let nextIndex: Int
    let canPrev: Bool
    let canNext: Bool
    let hasPrevEpisode: Bool
    let hasNextEpisode: Bool
    let turnRequest: NovelCurlTurnRequest
    let resetToken: UInt64

    let makeSlotView: (Int, Bool) -> NovelReaderCurlPageSnapshotView
    let canMoveInDirection: (_ direction: Int) -> Bool
    let onCommitTurn: (_ direction: Int) -> Void
    let onToggleChrome: () -> Void
    let onSwitchEpisode: (_ direction: Int) -> Void

    @State private var pageTurnProgress: CGFloat = 0 // -1 (to next) ... 0 (rest) ... +1 (to prev)
    @State private var isDraggingPage = false
    @State private var inFlightTurnDirection: Int = 0
    @State private var isSnapBackAnimating = false
    @State private var pageTurnAnimationToken: UInt64 = 0

    private var isActivelyTurning: Bool {
        pageTurnStyle != .none
            && (isDraggingPage || inFlightTurnDirection != 0 || isSnapBackAnimating || abs(pageTurnProgress) > 0.0005)
    }

    @ViewBuilder
    private func spreadView(startIndex: Int, isLive: Bool, composited: Bool) -> some View {
        let spread = NovelReaderBookSpreadView(
            spreadStartIndex: startIndex,
            isTwoColumn: isTwoColumn,
            size: size,
            isLive: isLive,
            makeSlotView: makeSlotView
        )
        if composited {
            spread.compositingGroup()
        } else {
            spread
        }
    }

    private func triggerSnapBackAnimation() {
        guard abs(pageTurnProgress) > 0.0005 else {
            isSnapBackAnimating = false
            pageTurnProgress = 0
            return
        }
        pageTurnAnimationToken &+= 1
        let token = pageTurnAnimationToken
        isSnapBackAnimating = true
        withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: pageTurnProgress)) {
            pageTurnProgress = 0
        } completion: {
            if pageTurnAnimationToken == token {
                isSnapBackAnimating = false
            }
        }
    }

    private func flushInFlightTurnIfNeeded() {
        isSnapBackAnimating = false
        guard inFlightTurnDirection != 0 else { return }
        let dir = inFlightTurnDirection
        inFlightTurnDirection = 0
        pageTurnAnimationToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            onCommitTurn(dir)
            pageTurnProgress = 0
        }
    }

    private func resetLocalDragState() {
        inFlightTurnDirection = 0
        isDraggingPage = false
        isSnapBackAnimating = false
        pageTurnAnimationToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            pageTurnProgress = 0
        }
    }

    private func performLocalAnimatedTurn(
        direction: Int,
        velocityX: CGFloat = 0,
        fromDrag: Bool = false
    ) {
        guard direction != 0 else { return }
        flushInFlightTurnIfNeeded()
        // 用户决策：冲刷在途翻页后必须通过闭包实时查询最新边界，避免读取旧帧快照 canNext/canPrev 引发末页空翻回弹。
        let canMove = canMoveInDirection(direction)
        guard canMove else {
            let canSeamless = direction > 0 ? hasNextEpisode : hasPrevEpisode
            triggerSnapBackAnimation()
            if canSeamless {
                onSwitchEpisode(direction)
            }
            return
        }

        if pageTurnStyle == .none {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                onCommitTurn(direction)
                pageTurnProgress = 0
            }
            return
        }

        pageTurnAnimationToken &+= 1
        let token = pageTurnAnimationToken
        let wasAlreadyActive = isActivelyTurning
        inFlightTurnDirection = direction
        let target: CGFloat = direction > 0 ? -1.0 : 1.0
        let remaining = max(0, 1.0 - abs(pageTurnProgress))
        let animation: Animation = fromDrag
            ? NovelPageTurnTiming.releaseCommitAnimation(
                style: pageTurnStyle,
                remainingProgress: remaining,
                pageWidth: pageWidth,
                velocityX: velocityX
            )
            : (pageTurnStyle == .fade ? NovelPageTurnTiming.tapFadeCurve : NovelPageTurnTiming.tapSlideCurve)

        let startAnimation: () -> Void = {
            guard pageTurnAnimationToken == token else { return }
            withAnimation(animation) {
                pageTurnProgress = target
            } completion: {
                guard pageTurnAnimationToken == token else { return }
                inFlightTurnDirection = 0
                isSnapBackAnimating = false
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    onCommitTurn(direction)
                    pageTurnProgress = 0
                }
            }
        }

        if fromDrag || wasAlreadyActive {
            startAnimation()
        } else {
            // Mount neighbor spread & activate compositingGroup on frame 0 before running the turn curve
            // so idle reading stays at 0 offscreen GPU backing stores without skipping the animation.
            DispatchQueue.main.async {
                startAnimation()
            }
        }
    }

    private var stageContent: some View {
        let p = pageTurnProgress
        let active = isActivelyTurning
        return ZStack {
            switch pageTurnStyle {
            case .cover:
                if active && canNext {
                    let f = p < 0 ? min(1, -p) : 0
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(
                            Color.black.opacity(p < 0 ? (1.0 - Double(f)) * (isDark ? 0.22 : 0.09) : 0)
                                .allowsHitTesting(false)
                        )
                        .allowsHitTesting(false)
                        .zIndex(0)
                }

                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .overlay(
                        Color.black.opacity(p > 0 && canPrev ? Double(min(1, p)) * (isDark ? 0.22 : 0.09) : 0)
                            .allowsHitTesting(false)
                    )
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 24,
                                isDarkTheme: isDark,
                                isCoverStyle: true
                            )
                            .offset(x: 24)
                        }
                    }
                    .offset(x: (p < 0 || !canPrev) ? p * pageWidth : 0)
                    .zIndex(1)

                if active && canPrev {
                    let b = p > 0 ? min(1, p) : 0
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: b,
                                    width: 24,
                                    isDarkTheme: isDark,
                                    isCoverStyle: true
                                )
                                .offset(x: 24)
                            }
                        }
                        .offset(x: p > 0 ? (-1.0 + b) * pageWidth : -pageWidth)
                        .allowsHitTesting(false)
                        .zIndex(2)
                }

            case .slide:
                if active && canPrev {
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: min(1, p),
                                    width: 14,
                                    isDarkTheme: isDark,
                                    isCoverStyle: false
                                )
                                .offset(x: 14)
                            }
                        }
                        .offset(x: (-1.0 + p) * pageWidth)
                        .allowsHitTesting(false)
                }

                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 14,
                                isDarkTheme: isDark,
                                isCoverStyle: false
                            )
                            .offset(x: 14)
                        }
                    }
                    .offset(x: p * pageWidth)
                    .zIndex(1)

                if active && canNext {
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .offset(x: (1.0 + p) * pageWidth)
                        .allowsHitTesting(false)
                }

            case .fade:
                let validFade = (p < 0 && canNext) || (p > 0 && canPrev)
                if active && canPrev {
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p > 0 ? min(1, p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                }
                if active && canNext {
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p < 0 ? min(1, -p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                }
                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .modifier(NovelFadePhaseModifier(progress: validFade ? min(1, abs(p)) : 0, isIncoming: false))
                    .offset(x: validFade ? 0 : p * 20)

            case .none, .curl:
                spreadView(startIndex: currentPageIndex, isLive: true, composited: false)
                    .background(theme.backgroundColor)
            }
        }
    }

    var body: some View {
        stageContent
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard !NovelProseMenuCoordinator.wasRecentlyTriggered else { return }
                let ratio = location.x / pageWidth
                if ratio < 0.24 {
                    performLocalAnimatedTurn(direction: -1, fromDrag: false)
                } else if ratio > 0.76 {
                    performLocalAnimatedTurn(direction: 1, fromDrag: false)
                } else {
                    onToggleChrome()
                }
            }
            .gesture(
                NovelHorizontalPagePanGesture(
                    leftEdgeExclusionWidth: 28,
                    horizontalBias: 1.15,
                    onChanged: { dx, _ in
                        if inFlightTurnDirection != 0 {
                            flushInFlightTurnIfNeeded()
                        }
                        if !isDraggingPage {
                            isDraggingPage = true
                        }
                        let liveCanPrev = canMoveInDirection(-1)
                        let liveCanNext = canMoveInDirection(1)
                        if (dx > 0 && !liveCanPrev) || (dx < 0 && !liveCanNext) {
                            pageTurnProgress = NovelPageTurnTiming.rubberBandProgress(dx: dx, pageWidth: pageWidth)
                        } else if pageTurnStyle == .none {
                            pageTurnProgress = 0
                        } else if pageTurnStyle == .fade {
                            let fadeSpan = min(pageWidth * 0.50, 260)
                            pageTurnProgress = max(-1, min(1, dx / max(fadeSpan, 1)))
                        } else {
                            // Gently boost wide-screen (iPad/Mac) horizontal drag responsiveness so thumb swipes feel effortless.
                            let dragScale: CGFloat = pageWidth > 500 ? 1.35 : 1.0
                            pageTurnProgress = max(-1, min(1, (dx * dragScale) / max(pageWidth, 1)))
                        }
                    },
                    onEnded: { dx, vx in
                        guard isDraggingPage else { return }
                        isDraggingPage = false
                        let liveCanPrev = canMoveInDirection(-1)
                        let liveCanNext = canMoveInDirection(1)
                        let decision = NovelPageTurnTiming.evaluateDragCommit(
                            dx: dx,
                            velocityX: vx,
                            pageWidth: pageWidth,
                            canGoNext: liveCanNext,
                            canGoPrev: liveCanPrev
                        )
                        if decision != 0 {
                            performLocalAnimatedTurn(direction: decision, velocityX: vx, fromDrag: true)
                        } else {
                            triggerSnapBackAnimation()
                            if !liveCanNext && hasNextEpisode && (dx < -54 || vx < -320) {
                                onSwitchEpisode(1)
                            } else if !liveCanPrev && hasPrevEpisode && (dx > 54 || vx > 320) {
                                onSwitchEpisode(-1)
                            }
                        }
                    },
                    onCancelled: {
                        guard isDraggingPage else { return }
                        isDraggingPage = false
                        if inFlightTurnDirection == 0 && abs(pageTurnProgress) > 0.001 {
                            triggerSnapBackAnimation()
                        }
                    }
                )
            )
            .onChange(of: turnRequest) { _, req in
                guard req.direction != 0 else { return }
                performLocalAnimatedTurn(direction: req.direction, fromDrag: false)
            }
            .onChange(of: resetToken) { _, _ in
                resetLocalDragState()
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
private struct NovelReaderCurlPageSnapshotView: View {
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
        HStack(spacing: 12) {
            if let prev = nav.prevNovel {
                Button {
                    if prev.viewable { onOpenNovel(prev.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(novelReaderL10n("novel_previous_episode", fallback: "上一话"), systemImage: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(prev.title ?? novelReaderL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", prev.contentOrder))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!prev.viewable)
                .opacity(prev.viewable ? 1 : 0.45)
            }
            if let next = nav.nextNovel {
                Button {
                    if next.viewable { onOpenNovel(next.id) }
                } label: {
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(novelReaderL10n("novel_next_episode", fallback: "下一话"))
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        Text(next.title ?? novelReaderL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", next.contentOrder))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(12)
                    .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!next.viewable)
                .opacity(next.viewable ? 1 : 0.45)
            }
        }
        .padding(.top, 8)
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
